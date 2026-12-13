using System.IO;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Controls.Primitives;
using System.Windows.Input;
using System.Windows.Interop;
using System.Windows.Media;
using System.Windows.Media.Animation;
using System.Windows.Media.Imaging;
using System.Windows.Threading;
using Keepers.Core;

namespace Keepers.Win;

public partial class MainWindow : Window
{
    const string MainBucket = "__main__";
    static readonly string LastFolderFile =
        Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ApplicationData), "Keepers", "last-folder.txt");

    Project? _project;
    string? _setupTarget;
    List<string> _subs = new();
    string? _sub;
    /// <summary>Folders the user folded in the sidebar. Everything starts unfolded.</summary>
    readonly HashSet<string> _collapsed = new(StringComparer.OrdinalIgnoreCase);
    string _bucket = MainBucket;
    List<PhotoItem> _all = new();
    string? _currentId;
    int _scanToken;
    bool _loading, _updatingUi, _dialogOpen;
    /// <summary>The folder holding the sorting folders can't be found; nothing is shown or moved until it's located.</summary>
    bool _missing;
    /// <summary>Setup only: where the sorting folders go. null = next to the main folder.</summary>
    string? _setupDest;
    readonly Dictionary<string, Stack<(string id, string folder)>> _undo = new();
    readonly Dictionary<string, string> _lastPosition = new();
    readonly DispatcherTimer _stripTimer = new() { Interval = TimeSpan.FromSeconds(2) };
    readonly DispatcherTimer _toastTimer = new() { Interval = TimeSpan.FromSeconds(4) };

    public MainWindow()
    {
        InitializeComponent();
        SourceInitialized += (_, _) =>
        {
            DarkTitleBar.Apply(this);
            Images.UpdateScreen();
            HwndSource.FromHwnd(new WindowInteropHelper(this).Handle)?.AddHook(WndProc);
            AddCaptureMenuItem();
        };
        PreviewKeyDown += OnKey;
        Activated += (_, _) => { if (!_dialogOpen) Refresh(); };
        Photo.ZoomStarted += LoadFullResolution;
        _stripTimer.Tick += (_, _) => FadeStrip();
        _toastTimer.Tick += (_, _) => { _toastTimer.Stop(); Toast.Visibility = Visibility.Collapsed; };

        if (Environment.GetEnvironmentVariable("KEEPERS_SNAPSHOT") is { Length: > 0 } snap)
            ContentRendered += (_, _) => RunSnapshot(snap);

        var env = Environment.GetEnvironmentVariable("KEEPERS_FOLDER");
        var last = File.Exists(LastFolderFile) ? File.ReadAllText(LastFolderFile).Trim() : null;
        if ((env ?? last) is { Length: > 0 } path && Directory.Exists(path)) Open(path, remember: env is null);
        else ShowPanel();
    }

    // ───────────── panels

    void ShowPanel()
    {
        WelcomePanel.Visibility = _project is null && _setupTarget is null ? Visibility.Visible : Visibility.Collapsed;
        SetupPanel.Visibility = _setupTarget is not null ? Visibility.Visible : Visibility.Collapsed;
        MainPanel.Visibility = _project is not null && _setupTarget is null ? Visibility.Visible : Visibility.Collapsed;
        Title = _project is not null && _setupTarget is null ? $"Keepers — {_project.Name}" : "Keepers";
    }

    void ChooseFolder_Click(object sender, RoutedEventArgs e) => ChooseFolder();

    void ChooseFolder()
    {
        var dlg = new Microsoft.Win32.OpenFolderDialog { Title = "Choose the folder that holds the photos you want to sort" };
        _dialogOpen = true;
        var ok = dlg.ShowDialog(this) == true;
        _dialogOpen = false;
        if (ok) Open(dlg.FolderName, remember: true);
    }

    void Open(string path, bool remember)
    {
        try
        {
            if (Project.Load(path) is { } p) { _setupTarget = null; Activate(p, remember); }
            else StartSetup(path);
        }
        catch (Exception ex)
        {
            WelcomeError.Text = "Couldn’t read Keepers settings in this folder: " + ex.Message;
            ShowPanel();
        }
    }

    void StartSetup(string path)
    {
        _setupTarget = Path.TrimEndingDirectorySeparator(Path.GetFullPath(path));
        SetupPath.Text = _setupTarget;
        SetupError.Text = "";
        var subs = Project.SubfolderNames(_setupTarget);
        MirrorBox.Visibility = subs.Count > 0 ? Visibility.Visible : Visibility.Collapsed;
        MirrorTitle.Text = $"This folder has {subs.Count} subfolder{(subs.Count == 1 ? "" : "s")}";
        MirrorList.Text = string.Join(", ", subs.Take(6)) + (subs.Count > 6 ? ", …" : "");
        MirrorYes.IsChecked = true;
        UpdateMirrorExample();
        _setupDest = null;
        SetupEditor.Bind([], Path.GetDirectoryName(_setupTarget) ?? _setupTarget, null);
        UpdateSetupDest();
        ShowPanel();
    }

    void UpdateSetupDest()
    {
        if (_setupTarget is null) return;
        var shown = _setupDest ?? Path.GetDirectoryName(_setupTarget) ?? _setupTarget;
        DestPath.Text = shown;
        DestDefault.Visibility = _setupDest is null ? Visibility.Collapsed : Visibility.Visible;
        DestNote.Visibility = _setupDest is null ? Visibility.Visible : Visibility.Collapsed;
        SetupEditor.SetParent(shown);
    }

    void DestChange_Click(object sender, RoutedEventArgs e)
    {
        if (_setupTarget is null) return;
        var parent = Path.GetDirectoryName(_setupTarget) ?? _setupTarget;
        var dlg = new Microsoft.Win32.OpenFolderDialog { Title = "Choose where the sorting folders should be made", InitialDirectory = _setupDest ?? parent };
        _dialogOpen = true;
        var ok = dlg.ShowDialog(this) == true;
        _dialogOpen = false;
        if (!ok) return;
        if (Project.ValidateDestination(dlg.FolderName, _setupTarget, SetupEditor.Folders) is { } err) { SetupError.Text = err; return; }
        SetupError.Text = "";
        var chosen = Path.TrimEndingDirectorySeparator(Path.GetFullPath(dlg.FolderName));
        _setupDest = string.Equals(chosen, parent, StringComparison.OrdinalIgnoreCase) ? null : chosen;
        UpdateSetupDest();
    }

    void DestDefault_Click(object sender, RoutedEventArgs e) { _setupDest = null; UpdateSetupDest(); }

    void Mirror_Changed(object sender, RoutedEventArgs e) => UpdateMirrorExample();

    void UpdateMirrorExample()
    {
        if (_setupTarget is null || MirrorExample is null) return;
        var subs = Project.SubfolderNames(_setupTarget);
        if (subs.Count == 0) return;
        MirrorExample.Text = MirrorYes.IsChecked == true
            ? $"e.g. a photo from “{subs[0]}” goes to Album\\{subs[0]}\\."
            : $"e.g. a photo from “{subs[0]}” goes straight into Album\\. If two photos share a name, the subfolder name is added in front.";
    }

    void CancelSetup_Click(object sender, RoutedEventArgs e) { _setupTarget = null; ShowPanel(); }

    void StartSorting_Click(object sender, RoutedEventArgs e)
    {
        if (_setupTarget is null) return;
        try
        {
            bool? mirror = MirrorBox.Visibility == Visibility.Visible ? MirrorYes.IsChecked == true : null;
            var p = Project.Create(_setupTarget, mirror, SetupEditor.Folders, _setupDest);
            _setupTarget = null;
            Activate(p, remember: true);
        }
        catch (Exception ex) { SetupError.Text = ex.Message; }
    }

    void Activate(Project p, bool remember)
    {
        if (remember)
        {
            Directory.CreateDirectory(Path.GetDirectoryName(LastFolderFile)!);
            File.WriteAllText(LastFolderFile, p.Main);
        }
        _project = p;
        _undo.Clear();
        _lastPosition.Clear();
        _all = new();
        _currentId = null;
        _sub = null;
        _collapsed.Clear();
        _bucket = MainBucket;
        ShowPanel();
        BuildBucketBar();
        _missing = p.DestinationMissing;
        if (_missing)
        {
            _subs = new();
            FillSubList();
            Photo.Show(null, null);
            UpdateUi();
            WhenShown(HandleMissing);
            return;
        }
        RefreshSubfolders();
        OpenSubfolder();
    }

    /// <summary>Runs once the window is on screen (dialogs need a visible owner).</summary>
    void WhenShown(Action a)
    {
        if (IsLoaded && IsVisible) { Dispatcher.BeginInvoke(a, DispatcherPriority.Background); return; }
        void Once(object? s, EventArgs e) { ContentRendered -= Once; Dispatcher.BeginInvoke(a, DispatcherPriority.Background); }
        ContentRendered += Once;
    }

    /// <summary>The destination can't be found: ask the user to locate it, try again, or open another folder.</summary>
    void HandleMissing()
    {
        if (_project is not { } p || _dialogOpen) return;
        if (!p.DestinationMissing) { Recovered(); return; }
        _missing = true;
        _dialogOpen = true;
        var choice = MissingDestinationDialog.Ask(this, p);
        _dialogOpen = false;
        switch (choice)
        {
            case MissingChoice.Locate:
                var names = string.Join(", ", p.Folders.Select(f => f.Name));
                var dlg = new Microsoft.Win32.OpenFolderDialog { Title = $"Find the folder that holds {names}" };
                _dialogOpen = true;
                var ok = dlg.ShowDialog(this) == true;
                if (ok && p.FoldersFoundIn(dlg.FolderName) == 0)
                    ok = ConfirmDialog.Ask(this, $"None of your sorting folders are in “{Path.GetFileName(Path.TrimEndingDirectorySeparator(dlg.FolderName))}”.",
                        $"Looking for: {names}. Use this folder anyway? New, empty sorting folders will be made there when you sort.", "Use Anyway");
                _dialogOpen = false;
                if (ok)
                {
                    try { p.RelocateDestination(dlg.FolderName); } catch (Exception ex) { Flash(ex.Message); }
                }
                break;
            case MissingChoice.OpenOther:
                ChooseFolder();
                if (_project != p || _setupTarget is not null) return;   // something else is open now
                break;
        }
        if (p.DestinationMissing) WhenShown(HandleMissing);
        else Recovered();
    }

    void Recovered()
    {
        if (!_missing) return;
        _missing = false;
        RefreshSubfolders();
        OpenSubfolder();
    }

    // ───────────── derived

    IReadOnlyList<SortFolder> Folders => _project?.Folders ?? [];
    List<PhotoItem> Visible => _bucket == MainBucket ? _all : _all.Where(p => p.IsIn(_bucket)).ToList();
    PhotoItem? Current => _all.FirstOrDefault(p => p.Name == _currentId);
    int? CurrentIndex(List<PhotoItem> v) { var i = v.FindIndex(p => p.Name == _currentId); return i < 0 ? null : i; }
    string Sub => _sub ?? "";
    string KeyOf(PhotoItem p) => (_project?.Main ?? "") + "|" + Sub + "/" + p.Name;
    string? PathOf(PhotoItem p) => _project?.ReadPath(p, Sub);
    /// <summary>Full name for titles: "Wedding / Ceremony".</summary>
    string LabelFor(string s) => s.Length == 0 ? _project?.Name ?? "Photos" : s.Replace("/", " / ");
    int Count(string bucket) => bucket == MainBucket ? _all.Count : _all.Count(p => p.IsIn(bucket));

    // ───────────── loading

    void RefreshSubfolders()
    {
        if (_project is null) return;
        _subs = _project.Subfolders();
        if (_sub is null || !_subs.Contains(_sub)) _sub = _subs.FirstOrDefault();
        FillSubList();

        if (_project.Config.Mirror is null && _subs.Any(s => s.Length > 0) && !_dialogOpen)
        {
            _dialogOpen = true;
            var answer = MirrorDialog.Ask(this);
            _dialogOpen = false;
            try { _project.SetMirror(answer); } catch (Exception ex) { Flash(ex.Message); }
        }
    }

    /// <summary>Sidebar rows: indented by depth; folders with subfolders get an arrow that folds them.
    /// Clicking the name opens the folder, clicking the arrow only folds or unfolds it.</summary>
    void FillSubList()
    {
        _updatingUi = true;
        SubList.Items.Clear();
        foreach (var s in _subs)
        {
            var parts = s.Split('/', StringSplitOptions.RemoveEmptyEntries);
            var hidden = false;
            for (var n = 1; n < parts.Length && !hidden; n++) hidden = _collapsed.Contains(string.Join('/', parts[..n]));
            if (hidden) continue;
            var kids = s.Length > 0 && _subs.Any(x => x.StartsWith(s + "/", StringComparison.OrdinalIgnoreCase));
            var folded = _collapsed.Contains(s);
            var arrow = new TextBlock
            {
                Width = 14, FontSize = 9, Opacity = 0.7, VerticalAlignment = VerticalAlignment.Center,
                FontFamily = new FontFamily("Segoe Fluent Icons, Segoe MDL2 Assets"),
                Background = Brushes.Transparent,
                Text = kids ? (folded ? "\uE76C" : "\uE70D") : "",
            };
            if (kids)
            {
                arrow.ToolTip = folded ? "Show subfolders" : "Hide subfolders";
                arrow.MouseLeftButtonDown += (_, e) =>
                {
                    e.Handled = true;   // fold only, don't open the folder
                    if (!_collapsed.Remove(s)) _collapsed.Add(s);
                    FillSubList();
                };
            }
            var row = new StackPanel { Orientation = Orientation.Horizontal, Margin = new Thickness(Math.Max(parts.Length - 1, 0) * 14, 0, 0, 0) };
            row.Children.Add(arrow);
            row.Children.Add(new TextBlock { Text = s.Length == 0 ? LabelFor("") : parts[^1], TextTrimming = TextTrimming.CharacterEllipsis });
            var item = new ListBoxItem { Content = row, Tag = s, ToolTip = LabelFor(s) };
            SubList.Items.Add(item);
            if (s == _sub) SubList.SelectedItem = item;
        }
        _updatingUi = false;
    }

    void Refresh()
    {
        if (_project is null || _setupTarget is not null) return;
        if (_project.DestinationMissing) { _missing = true; HandleMissing(); return; }
        if (_missing) { Recovered(); return; }
        RefreshSubfolders();
        Rescan(_currentId);
    }

    void SubList_SelectionChanged(object sender, SelectionChangedEventArgs e)
    {
        if (_updatingUi || SubList.SelectedItem is not ListBoxItem { Tag: string s } || s == _sub) return;
        _sub = s;
        OpenSubfolder();
    }

    void OpenSubfolder()
    {
        _all = new();
        _currentId = null;
        Photo.Show(null, null);
        Rescan(_lastPosition.GetValueOrDefault(Sub + "|" + _bucket));
    }

    void Rescan(string? keep)
    {
        if (_project is not { } p || _sub is not { } s) { _all = new(); _currentId = null; UpdateUi(); return; }
        var token = ++_scanToken;
        if (_all.Count == 0) { _loading = true; UpdateUi(); }
        Task.Run(() => p.Scan(s)).ContinueWith(t =>
        {
            if (token != _scanToken || s != _sub || p != _project) return;
            _loading = false;
            if (t.Exception is not null) { Flash(t.Exception.InnerException?.Message ?? "Couldn’t read photos."); return; }
            var oldIndex = CurrentIndex(Visible);
            _all = t.Result;
            var v = Visible;
            if (keep is not null && v.Any(x => x.Name == keep)) Select(keep, false, force: true);
            else if (v.Count > 0) Select(v[Math.Min(oldIndex ?? 0, v.Count - 1)].Name, false);
            else { _currentId = null; Photo.Show(null, null); UpdateUi(); }
        }, TaskScheduler.FromCurrentSynchronizationContext());
    }

    void SetBucket(string bucket)
    {
        if (bucket == _bucket) return;
        _bucket = bucket;
        var v = Visible;
        if (_currentId is not null && v.Any(p => p.Name == _currentId)) Select(_currentId, false);
        else if (_lastPosition.GetValueOrDefault(Sub + "|" + _bucket) is { } saved && v.Any(p => p.Name == saved)) Select(saved, false);
        else if (v.Count > 0) Select(v[0].Name, false);
        else { _currentId = null; Photo.Show(null, null); UpdateUi(); }
    }

    // ───────────── navigation

    void Step(int delta)
    {
        var v = Visible;
        if (v.Count == 0) return;
        var i = CurrentIndex(v) ?? 0;
        Select(v[Math.Clamp(i + delta, 0, v.Count - 1)].Name, true);
    }

    void Select(string id, bool showStrip, bool force = false)
    {
        var changed = id != _currentId;
        _currentId = id;
        _lastPosition[Sub + "|" + _bucket] = id;
        if (Current is { } p && (changed || force || Photo.Source is null)) LoadImage(p);
        UpdateUi();
        if (showStrip) PokeStrip();
    }

    void LoadImage(PhotoItem p)
    {
        var v = Visible;
        var i = Math.Max(0, v.FindIndex(x => x.Name == p.Name));
        var near = new[] { i, i + 1, i - 1, i + 2, i - 2, i + 3, i - 3 }.Where(n => n >= 0 && n < v.Count).Select(n => v[n]).ToList();
        Images.Display.SetWanted(near.Select(KeyOf));
        Images.Full.SetWanted([KeyOf(p)]);
        var key = KeyOf(p);

        var cached = Images.Full.Cached(key) ?? Images.Display.Cached(key) ?? Images.Thumb.Cached(key);
        Photo.Show(key, cached);
        if (PathOf(p) is not { } path) return;
        if (Images.Full.Cached(key) is null)
        {
            Images.Display.Load(key, path, img =>
            {
                if (img is null || Photo.Key != key) return;
                if (Photo.Source is null || Photo.Source.PixelWidth < img.PixelWidth) Photo.Show(key, img);
            });
        }
        foreach (var n in near.Skip(1)) if (PathOf(n) is { } np) Images.Display.Load(KeyOf(n), np);
    }

    /// <summary>When zooming starts, swap in the original-resolution photo so close-ups stay sharp.</summary>
    void LoadFullResolution()
    {
        if (Current is not { } p || PathOf(p) is not { } path) return;
        var key = KeyOf(p);
        Images.Full.SetWanted([key]);
        Images.Full.Load(key, path, img => { if (img is not null && Photo.Key == key) Photo.Show(key, img); });
    }

    // ───────────── sorting

    void ToggleFolder(string folderId)
    {
        if (Current is not { } p) return;
        if (Apply(folderId, p))
        {
            if (!_undo.TryGetValue(Sub, out var st)) _undo[Sub] = st = new();
            st.Push((p.Name, folderId));
        }
    }

    void Undo()
    {
        if (!_undo.TryGetValue(Sub, out var st) || st.Count == 0) { Flash("Nothing to undo"); return; }
        var (id, folder) = st.Pop();
        if (_all.FirstOrDefault(x => x.Name == id) is not { } p || _project?.Folder(folder) is not { } f) return;
        if (Apply(folder, p))
        {
            if (Visible.Any(x => x.Name == id)) Select(id, true);
            Flash($"Undid {f.Name} on {p.Name}");
        }
    }

    bool Apply(string folderId, PhotoItem p)
    {
        if (_project is null) return false;
        var indexBefore = CurrentIndex(Visible);
        try
        {
            var q = _project.Toggle(folderId, p, Sub);
            var i = _all.FindIndex(x => x.Name == p.Name);
            if (i >= 0) _all[i] = q;
        }
        catch (Exception ex)
        {
            Flash(ex.Message);
            Refresh();
            return false;
        }
        // In a sort-folder view an unmarked photo leaves the list: stay at the same spot.
        var v = Visible;
        if (_currentId is not null && v.All(x => x.Name != _currentId))
        {
            if (v.Count == 0) { _currentId = null; Photo.Show(null, null); }
            else Select(v[Math.Min(indexBefore ?? 0, v.Count - 1)].Name, false);
        }
        UpdateUi();
        return true;
    }

    // ───────────── UI

    void BuildBucketBar()
    {
        BucketBar.Children.Clear();
        _updatingUi = true;
        BucketCombo.Items.Clear();
        var compact = Folders.Count > 3;
        BucketBar.Visibility = compact ? Visibility.Collapsed : Visibility.Visible;
        BucketCombo.Visibility = compact ? Visibility.Visible : Visibility.Collapsed;
        foreach (var (id, name) in new[] { (MainBucket, "Main") }.Concat(Folders.Select(f => (f.Id, f.Name))))
        {
            if (compact) BucketCombo.Items.Add(new ComboBoxItem { Tag = id, Content = name });
            else
            {
                var rb = new RadioButton { Style = (Style)FindResource("Pill"), Tag = id, GroupName = "bucket" };
                rb.Checked += (_, _) => { if (!_updatingUi) SetBucket(id); };
                BucketBar.Children.Add(rb);
            }
        }
        _updatingUi = false;
    }

    void BucketCombo_SelectionChanged(object sender, SelectionChangedEventArgs e)
    {
        if (!_updatingUi && BucketCombo.SelectedItem is ComboBoxItem { Tag: string id }) SetBucket(id);
    }

    void UpdateUi()
    {
        if (_project is null) return;
        var v = Visible;
        var cur = Current;
        var idx = CurrentIndex(v);
        TitleText.Text = _sub is null ? "Keepers" : LabelFor(_sub);
        SubtitleText.Text = cur is not null && idx is not null ? $"{cur.Name}  ·  {idx + 1} of {v.Count}" : "";

        _updatingUi = true;
        var names = new[] { (MainBucket, "Main") }.Concat(Folders.Select(f => (f.Id, f.Name))).ToList();
        foreach (RadioButton rb in BucketBar.Children)
        {
            var id = (string)rb.Tag;
            rb.Content = $"{names.First(n => n.Item1 == id).Item2}  {Count(id)}";
            rb.IsChecked = id == _bucket;
        }
        foreach (ComboBoxItem ci in BucketCombo.Items)
        {
            var id = (string)ci.Tag;
            ci.Content = $"{names.First(n => n.Item1 == id).Item2}  ({Count(id)})";
            if (id == _bucket) BucketCombo.SelectedItem = ci;
        }
        _updatingUi = false;

        // Mark buttons
        MarkBar.Children.Clear();
        for (var i = 0; i < Folders.Count; i++)
        {
            var f = Folders[i];
            var on = cur?.IsIn(f.Id) == true;
            var keys = $"{i + 1}" + (f.Key is { } k ? $" / {k.ToUpperInvariant()}" : "");
            var color = Palette.Brush(i);
            object content;
            if (Folders.Count <= 2)
            {
                var sp = new StackPanel { Orientation = Orientation.Horizontal };
                sp.Children.Add(new TextBlock { Text = on ? "●" : "○", Foreground = on ? color : Brushes.White, Margin = new Thickness(0, 0, 6, 0) });
                sp.Children.Add(new TextBlock { Text = f.Name, Foreground = on ? color : Brushes.White });
                sp.Children.Add(new TextBlock { Text = "  " + keys, Foreground = (Brush)FindResource("SubText"), FontSize = 11, VerticalAlignment = VerticalAlignment.Center });
                content = sp;
            }
            else
            {
                content = new Border
                {
                    Width = 24, Height = 24, CornerRadius = new CornerRadius(6), BorderBrush = color, BorderThickness = new Thickness(1.5),
                    Background = on ? color : Brushes.Transparent,
                    Child = new TextBlock { Text = (i + 1).ToString(), FontWeight = FontWeights.Bold, Foreground = on ? Brushes.Black : color, HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Center },
                };
            }
            var id = f.Id;
            var b = new Button
            {
                Content = content, Style = (Style)FindResource("Plain"), IsEnabled = cur is not null, Margin = new Thickness(2, 0, 2, 0),
                ToolTip = on ? $"Move back out of {f.Name} ({keys})" : $"Move to {f.Name} ({keys})",
            };
            b.Click += (_, _) => ToggleFolder(id);
            MarkBar.Children.Add(b);
        }

        // Tags on the photo
        TagsPanel.Children.Clear();
        if (cur is not null)
            for (var i = 0; i < Folders.Count; i++)
                if (cur.IsIn(Folders[i].Id))
                    TagsPanel.Children.Add(new Border
                    {
                        Background = Palette.Brush(i), CornerRadius = new CornerRadius(10), Padding = new Thickness(9, 3, 9, 3), Margin = new Thickness(6, 0, 0, 0),
                        Child = new TextBlock { Text = Folders[i].Name.ToUpperInvariant(), Foreground = Brushes.Black, FontSize = 11, FontWeight = FontWeights.Bold },
                    });

        // Empty state
        EmptyText.Text = cur is not null ? "" :
            _loading ? "Reading photos…" :
            _bucket == MainBucket ? $"No photos here yet\nAdd photos to {_project.Main}" :
            $"Nothing moved to {_project.Folder(_bucket)?.Name ?? "this folder"} yet";

        BuildStrip(v, idx);
    }

    void BuildStrip(List<PhotoItem> v, int? idx)
    {
        StripPanel.Children.Clear();
        if (idx is not int i) return;
        var width = Math.Max(0, ActualWidth - 210);
        var radius = Math.Clamp((int)((width - 40 - 87) / 76 / 2), 1, 8);
        int lo = Math.Max(0, i - radius), hi = Math.Min(v.Count - 1, i + radius);
        var window = v.GetRange(lo, hi - lo + 1);
        Images.Thumb.SetWanted(window.Select(KeyOf));
        foreach (var p in window)
        {
            var isCur = p.Name == _currentId;
            double h = isCur ? 62 : 50;
            var img = new Image { Stretch = Stretch.UniformToFill };
            RenderOptions.SetBitmapScalingMode(img, BitmapScalingMode.HighQuality);
            var grid = new Grid { Width = h * 1.4, Height = h };
            grid.Children.Add(new Border { Background = new SolidColorBrush(Color.FromArgb(0x14, 0xFF, 0xFF, 0xFF)) });
            grid.Children.Add(img);
            var dots = new StackPanel { Orientation = Orientation.Horizontal, HorizontalAlignment = HorizontalAlignment.Right, VerticalAlignment = VerticalAlignment.Bottom, Margin = new Thickness(4) };
            for (var k = 0; k < Folders.Count; k++)
                if (p.IsIn(Folders[k].Id)) dots.Children.Add(new Border { Width = 8, Height = 8, CornerRadius = new CornerRadius(4), Background = Palette.Brush(k), Margin = new Thickness(3, 0, 0, 0) });
            grid.Children.Add(dots);
            var cell = new Border
            {
                Child = grid, CornerRadius = new CornerRadius(5), Margin = new Thickness(3, 0, 3, 0), ClipToBounds = true,
                BorderBrush = Brushes.White, BorderThickness = new Thickness(isCur ? 2 : 0), Opacity = isCur ? 1 : 0.7,
                VerticalAlignment = VerticalAlignment.Center, Cursor = Cursors.Hand,
            };
            var id = p.Name;
            cell.MouseLeftButtonUp += (_, _) => Select(id, true);
            StripPanel.Children.Add(cell);

            var key = KeyOf(p);
            if (Images.Thumb.Cached(key) is { } c) img.Source = c;
            else if (PathOf(p) is { } path)
            {
                Images.Thumb.AddWanted(key);
                Images.Thumb.Load(key, path, t => { if (t is not null) img.Source = t; });
            }
        }
    }

    void PokeStrip()
    {
        StripBorder.BeginAnimation(OpacityProperty, null);
        StripBorder.Opacity = 1;
        StripBorder.IsHitTestVisible = true;
        _stripTimer.Stop();
        _stripTimer.Start();
    }

    void FadeStrip()
    {
        _stripTimer.Stop();
        var anim = new DoubleAnimation(0, TimeSpan.FromSeconds(1.4)) { EasingFunction = new SineEase { EasingMode = EasingMode.EaseInOut } };
        anim.Completed += (_, _) => { if (StripBorder.Opacity < 0.01) StripBorder.IsHitTestVisible = false; };
        StripBorder.BeginAnimation(OpacityProperty, anim);
    }

    void Flash(string text)
    {
        ToastText.Text = text;
        Toast.Visibility = Visibility.Visible;
        _toastTimer.Stop();
        _toastTimer.Start();
    }

    void Undo_Click(object sender, RoutedEventArgs e) => Undo();

    void Settings_Click(object sender, RoutedEventArgs e) => OpenSettings();

    void OpenSettings()
    {
        if (_project is not { } p) return;
        _dialogOpen = true;
        var saved = SettingsDialog.Show(this, p, folders => p.UpdateFolders(folders));
        _dialogOpen = false;
        if (!saved) return;
        if (_bucket != MainBucket && p.Folder(_bucket) is null) _bucket = MainBucket;
        BuildBucketBar();
        Refresh();
    }

    // ───────────── keyboard and horizontal scrolling

    void OnKey(object sender, KeyEventArgs e)
    {
        var key = e.Key == Key.System ? e.SystemKey : e.Key;
        if (Keyboard.FocusedElement is TextBox && !(key == Key.O && Keyboard.Modifiers == ModifierKeys.Control)) return;
        e.Handled = HandleKey(key, Keyboard.Modifiers, e.IsRepeat);
    }

    /// <summary>All shortcuts. Returns true if the key was used.</summary>
    bool HandleKey(Key key, ModifierKeys mods, bool isRepeat)
    {
        var ctrl = mods == ModifierKeys.Control;
        if (ctrl && key == Key.O) { ChooseFolder(); return true; }
        if (MainPanel.Visibility != Visibility.Visible || _missing) return false;
        if (ctrl)
        {
            switch (key)
            {
                case Key.Z: Undo(); return true;
                case Key.R: Refresh(); return true;
                case Key.OemComma: OpenSettings(); return true;
            }
            return false;
        }
        if (mods != ModifierKeys.None) return false;
        switch (key)
        {
            case Key.Left: Step(-1); return true;
            case Key.Right: Step(1); return true;
            case Key.Up or Key.Down: return true;     // do nothing
        }
        var isLetter = key is >= Key.A and <= Key.Z;
        int? number = key is >= Key.D1 and <= Key.D9 ? key - Key.D1 : key is >= Key.NumPad1 and <= Key.NumPad9 ? key - Key.NumPad1 : null;
        if (isRepeat) return isLetter || number is not null;
        if (key == Key.Z) { Undo(); return true; }
        if (number is int n) { if (n < Folders.Count) ToggleFolder(Folders[n].Id); return true; }
        if (isLetter)
        {
            var letter = ((char)('a' + (key - Key.A))).ToString();
            if (Folders.FirstOrDefault(f => f.Key == letter) is { } f) { ToggleFolder(f.Id); return true; }
        }
        return false;
    }

    // ───────────── self-test snapshot (development only)
    // KEEPERS_SNAPSHOT=out.png KEEPERS_SNAPSHOT_KEYS="open:Wedding,Right,D1,F" renders the window to a PNG after pressing
    // the keys, then exits. Lets the UI be checked on a machine without a visible desktop.

    async void RunSnapshot(string png)
    {
        await Task.Delay(2500);
        foreach (var k in (Environment.GetEnvironmentVariable("KEEPERS_SNAPSHOT_KEYS") ?? "").Split(',', StringSplitOptions.RemoveEmptyEntries))
        {
            if (k == "wait") { await Task.Delay(3500); continue; }
            // "open:Wedding/Ceremony" opens a sidebar folder, "fold:Wedding" folds or unfolds one.
            if (k.StartsWith("open:")) { _sub = k[5..]; FillSubList(); OpenSubfolder(); await Task.Delay(1500); continue; }
            if (k == "settings") { _ = Dispatcher.BeginInvoke(OpenSettings); await Task.Delay(1500); continue; }
            if (k.StartsWith("fold:")) { var f = k[5..]; if (!_collapsed.Remove(f)) _collapsed.Add(f); FillSubList(); await Task.Delay(300); continue; }
            if (Enum.TryParse<Key>(k.Trim(), out var key)) HandleKey(key, ModifierKeys.None, false);
            await Task.Delay(700);
        }
        await Task.Delay(1500);
        // The main window goes to <png>; any open dialog to <png>-1.png, -2.png, …
        var n = 0;
        foreach (Window win in Application.Current.Windows)
        {
            if (win.Content is not FrameworkElement root || !win.IsVisible) continue;
            var dpi = VisualTreeHelper.GetDpi(root);
            var rtb = new RenderTargetBitmap((int)(root.ActualWidth * dpi.DpiScaleX), (int)(root.ActualHeight * dpi.DpiScaleY),
                                             dpi.PixelsPerInchX, dpi.PixelsPerInchY, PixelFormats.Pbgra32);
            // Drawn through a brush so the element's margin doesn't shift it, on the window's own background.
            var area = new Rect(0, 0, root.ActualWidth, root.ActualHeight);
            var dv = new DrawingVisual();
            using (var dc = dv.RenderOpen())
            {
                dc.DrawRectangle(win.Background, null, area);
                dc.DrawRectangle(new VisualBrush(root), null, area);
            }
            rtb.Render(dv);
            var enc = new PngBitmapEncoder();
            enc.Frames.Add(BitmapFrame.Create(rtb));
            var path = win == this ? png : Path.ChangeExtension(png, null) + "-" + ++n + ".png";
            using (var f = File.Create(path)) enc.Save(f);
        }
        Application.Current.Shutdown();
    }

    // ───────────── "Hide from screen capture" in the window menu (click the icon or Alt+Space)

    const int CaptureMenuId = 0x4B50;
    [System.Runtime.InteropServices.DllImport("user32.dll")] static extern IntPtr GetSystemMenu(IntPtr hwnd, bool revert);
    [System.Runtime.InteropServices.DllImport("user32.dll", CharSet = System.Runtime.InteropServices.CharSet.Unicode)]
    static extern bool AppendMenuW(IntPtr menu, uint flags, nuint id, string? text);
    [System.Runtime.InteropServices.DllImport("user32.dll")] static extern uint CheckMenuItem(IntPtr menu, uint id, uint check);

    void AddCaptureMenuItem()
    {
        var menu = GetSystemMenu(new WindowInteropHelper(this).Handle, false);
        if (menu == IntPtr.Zero) return;
        const uint MF_SEPARATOR = 0x800, MF_STRING = 0;
        AppendMenuW(menu, MF_SEPARATOR, 0, null);
        AppendMenuW(menu, MF_STRING, CaptureMenuId, "Hide Keepers from screen capture");
        UpdateCaptureMenuItem();
    }

    void UpdateCaptureMenuItem()
    {
        const uint MF_CHECKED = 0x8, MF_UNCHECKED = 0;
        var menu = GetSystemMenu(new WindowInteropHelper(this).Handle, false);
        if (menu != IntPtr.Zero) CheckMenuItem(menu, CaptureMenuId, ProcessShield.HideFromCapture ? MF_CHECKED : MF_UNCHECKED);
    }

    IntPtr WndProc(IntPtr hwnd, int msg, IntPtr wParam, IntPtr lParam, ref bool handled)
    {
        const int WM_SYSCOMMAND = 0x0112;
        if (msg == WM_SYSCOMMAND && (wParam.ToInt64() & 0xFFF0) == CaptureMenuId)
        {
            ProcessShield.HideFromCapture = !ProcessShield.HideFromCapture;
            UpdateCaptureMenuItem();
            Flash(ProcessShield.HideFromCapture
                ? "Keepers is hidden from screenshots and screen recording by other apps."
                : "Other apps can now capture Keepers’ window.");
            handled = true;
            return IntPtr.Zero;
        }
        const int WM_MOUSEHWHEEL = 0x020E;
        if (msg == WM_MOUSEHWHEEL && Photo.IsMouseOver)
        {
            var delta = (short)((wParam.ToInt64() >> 16) & 0xFFFF);
            Photo.PanBy(-delta, 0);
            handled = true;
        }
        return IntPtr.Zero;
    }
}
