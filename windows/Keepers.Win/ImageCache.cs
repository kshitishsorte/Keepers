using System.IO;
using System.Windows;
using System.Windows.Media;
using System.Windows.Media.Imaging;

namespace Keepers.Win;

/// <summary>
/// Decodes images off the UI thread, keeps the most recent ones, and skips work nobody wants any more
/// (e.g. when arrowing quickly through many photos). Files are opened so they can still be moved while reading.
/// </summary>
public sealed class ImageCache
{
    readonly int _capacity;
    readonly Func<int?> _maxPixel;     // null = original resolution
    readonly SemaphoreSlim _gate;
    readonly object _lock = new();
    readonly Dictionary<string, LinkedListNode<(string key, BitmapSource img)>> _map = new();
    readonly LinkedList<(string key, BitmapSource img)> _lru = new();
    readonly Dictionary<string, List<Action<BitmapSource?>>> _waiters = new();
    HashSet<string> _wanted = new();

    public ImageCache(int capacity, int concurrency, Func<int?> maxPixel)
    {
        _capacity = capacity;
        _gate = new SemaphoreSlim(concurrency);
        _maxPixel = maxPixel;
    }

    public BitmapSource? Cached(string key)
    {
        lock (_lock)
        {
            if (!_map.TryGetValue(key, out var node)) return null;
            _lru.Remove(node);
            _lru.AddFirst(node);
            return node.Value.img;
        }
    }

    public void SetWanted(IEnumerable<string> keys) { lock (_lock) _wanted = new HashSet<string>(keys); }
    public void AddWanted(string key) { lock (_lock) _wanted.Add(key); }

    /// <summary>Callback runs on the UI thread.</summary>
    public void Load(string key, string path, Action<BitmapSource?>? done = null)
    {
        if (Cached(key) is { } hit) { done?.Invoke(hit); return; }
        lock (_lock)
        {
            if (_waiters.TryGetValue(key, out var list)) { if (done is not null) list.Add(done); return; }
            _waiters[key] = done is null ? new() : new() { done };
        }
        var ui = Application.Current.Dispatcher;
        Task.Run(async () =>
        {
            await _gate.WaitAsync();
            BitmapSource? img = null;
            try
            {
                bool wanted;
                lock (_lock) wanted = _wanted.Contains(key);
                if (wanted) img = Decode(path, _maxPixel());
            }
            catch { /* unreadable or moved: report null */ }
            finally { _gate.Release(); }

            List<Action<BitmapSource?>> cbs;
            lock (_lock)
            {
                if (img is not null) Put(key, img);
                _waiters.Remove(key, out var l);
                cbs = l ?? new();
            }
            if (cbs.Count > 0) _ = ui.BeginInvoke(() => { foreach (var cb in cbs) cb(img); });
        });
    }

    public Task<BitmapSource?> LoadAsync(string key, string path)
    {
        var tcs = new TaskCompletionSource<BitmapSource?>();
        Load(key, path, img => tcs.TrySetResult(img));
        return tcs.Task;
    }

    void Put(string key, BitmapSource img)
    {
        if (_map.TryGetValue(key, out var old)) _lru.Remove(old);
        _map[key] = _lru.AddFirst((key, img));
        while (_lru.Count > _capacity)
        {
            var last = _lru.Last!;
            _lru.RemoveLast();
            _map.Remove(last.Value.key);
        }
    }

    static FileStream Open(string path) =>
        new(path, FileMode.Open, FileAccess.Read, FileShare.ReadWrite | FileShare.Delete, 1 << 16, FileOptions.SequentialScan);

    /// <summary>Decodes at up to maxPixel on the long side (null = full resolution), applying camera rotation.</summary>
    public static BitmapSource Decode(string path, int? maxPixel)
    {
        int pw, ph;
        ushort orientation = 1;
        using (var s = Open(path))
        {
            var frame = BitmapDecoder.Create(s, BitmapCreateOptions.DelayCreation, BitmapCacheOption.None).Frames[0];
            pw = frame.PixelWidth;
            ph = frame.PixelHeight;
            try { if (frame.Metadata is BitmapMetadata md && md.GetQuery("System.Photo.Orientation") is ushort o) orientation = o; }
            catch { /* no orientation tag */ }
        }

        var bi = new BitmapImage();
        using (var s = Open(path))
        {
            bi.BeginInit();
            bi.CacheOption = BitmapCacheOption.OnLoad;
            bi.StreamSource = s;
            if (maxPixel is int m && Math.Max(pw, ph) > m)
            {
                if (pw >= ph) bi.DecodePixelWidth = m; else bi.DecodePixelHeight = m;
            }
            bi.EndInit();
        }
        bi.Freeze();

        Transform? t = orientation switch
        {
            2 => new ScaleTransform(-1, 1),
            3 => new RotateTransform(180),
            4 => new ScaleTransform(1, -1),
            5 => new TransformGroup { Children = { new ScaleTransform(-1, 1), new RotateTransform(270) } },
            6 => new RotateTransform(90),
            7 => new TransformGroup { Children = { new ScaleTransform(-1, 1), new RotateTransform(90) } },
            8 => new RotateTransform(270),
            _ => null,
        };
        if (t is null) return bi;
        var rotated = new CachedBitmap(new TransformedBitmap(bi, t), BitmapCreateOptions.None, BitmapCacheOption.OnLoad);
        rotated.Freeze();
        return rotated;
    }
}

public static class Images
{
    /// <summary>Pixels on the long side of the biggest screen area, so "fit to window" is as sharp as the screen allows.</summary>
    public static int ScreenPixels()
    {
        var scale = 1.0;
        if (Application.Current?.MainWindow is { } w && PresentationSource.FromVisual(w) is { CompositionTarget: { } ct })
            scale = ct.TransformToDevice.M11;
        var dips = Math.Max(SystemParameters.VirtualScreenWidth, SystemParameters.VirtualScreenHeight);
        return (int)Math.Ceiling(Math.Max(dips * scale, 1920));
    }

    static int _screen = 3000;
    public static void UpdateScreen() => _screen = ScreenPixels();

    public static readonly ImageCache Display = new(14, 3, () => _screen);
    public static readonly ImageCache Full = new(3, 1, () => null);
    public static readonly ImageCache Thumb = new(800, 4, () => 220);
}
