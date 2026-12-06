using System.Windows;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Media;
using System.Windows.Media.Imaging;

namespace Keepers.Win;

/// <summary>
/// Shows one photo fitted to the view. Touchpad pinch (which Windows sends as Ctrl + wheel) or Ctrl + mouse wheel
/// zooms around the pointer; two-finger scroll or dragging pans; touchscreens pinch and drag too.
/// </summary>
public sealed class PhotoView : Border
{
    const double MaxZoom = 12;
    readonly Image _image = new() { Stretch = Stretch.Uniform };
    readonly MatrixTransform _transform = new();
    Size _pixel;               // photo aspect (pixels)
    Point? _dragFrom;
    bool _zoomNotified;

    /// <summary>Raised the first time the user zooms in on a photo (load full resolution then).</summary>
    public event Action? ZoomStarted;

    public string? Key { get; private set; }
    public BitmapSource? Source => _image.Source as BitmapSource;
    double Scale => _transform.Matrix.M11;

    public PhotoView()
    {
        Background = Brushes.Transparent;   // receive mouse events everywhere
        ClipToBounds = true;
        Focusable = false;
        IsManipulationEnabled = true;
        RenderOptions.SetBitmapScalingMode(_image, BitmapScalingMode.HighQuality);
        _image.RenderTransform = _transform;
        Child = _image;
        SizeChanged += (_, _) => Clamp();
    }

    /// <summary>Shows a photo. A new key resets the zoom; the same key swaps in a sharper version and keeps it.</summary>
    public void Show(string? key, BitmapSource? source)
    {
        if (key != Key)
        {
            Key = key;
            _transform.Matrix = Matrix.Identity;
            _zoomNotified = false;
        }
        _image.Source = source;
        if (source is not null) _pixel = new Size(source.PixelWidth, source.PixelHeight);
        Clamp();
    }

    // Where the fitted photo sits at zoom 1.
    Rect Fitted()
    {
        double w = ActualWidth, h = ActualHeight;
        if (_pixel.Width <= 0 || _pixel.Height <= 0 || w <= 0 || h <= 0) return new Rect(0, 0, w, h);
        var s = Math.Min(w / _pixel.Width, h / _pixel.Height);
        double cw = _pixel.Width * s, ch = _pixel.Height * s;
        return new Rect((w - cw) / 2, (h - ch) / 2, cw, ch);
    }

    void ZoomAt(double factor, Point at)
    {
        var m = _transform.Matrix;
        var target = Math.Clamp(m.M11 * factor, 1, MaxZoom);
        factor = target / m.M11;
        if (Math.Abs(factor - 1) < 1e-6) return;
        // The image element is laid out centred at the fitted rect; its transform works in its own coordinates.
        var f = Fitted();
        m.ScaleAt(factor, factor, at.X - f.X, at.Y - f.Y);
        _transform.Matrix = m;
        Clamp();
        if (Scale > 1.01 && !_zoomNotified) { _zoomNotified = true; ZoomStarted?.Invoke(); }
    }

    public void PanBy(double dx, double dy)
    {
        if (Scale <= 1.0001) return;
        var m = _transform.Matrix;
        m.Translate(dx, dy);
        _transform.Matrix = m;
        Clamp();
    }

    /// <summary>Keeps the photo centred when smaller than the view and its edges inside when larger.</summary>
    void Clamp()
    {
        var m = _transform.Matrix;
        if (m.M11 <= 1.0001) { _transform.Matrix = Matrix.Identity; return; }
        var f = Fitted();
        double k = m.M11, w = ActualWidth, h = ActualHeight;
        double cw = f.Width * k, ch = f.Height * k;
        double tx = m.OffsetX, ty = m.OffsetY;
        // On screen the photo spans [f.X + tx, f.X + tx + cw].
        tx = cw <= w ? (w - cw) / 2 - f.X : Math.Clamp(tx, w - f.X - cw, -f.X);
        ty = ch <= h ? (h - ch) / 2 - f.Y : Math.Clamp(ty, h - f.Y - ch, -f.Y);
        _transform.Matrix = new Matrix(k, 0, 0, k, tx, ty);
    }

    protected override void OnPreviewMouseWheel(MouseWheelEventArgs e)
    {
        if (Keyboard.Modifiers.HasFlag(ModifierKeys.Control))
            ZoomAt(Math.Pow(1.0018, e.Delta), e.GetPosition(this));   // touchpad pinch arrives here
        else
            PanBy(0, e.Delta);                                         // two-finger scroll (vertical)
        e.Handled = true;
    }

    protected override void OnMouseLeftButtonDown(MouseButtonEventArgs e)
    {
        if (Scale > 1.0001) { _dragFrom = e.GetPosition(this); CaptureMouse(); Cursor = Cursors.SizeAll; }
        base.OnMouseLeftButtonDown(e);
    }

    protected override void OnMouseMove(MouseEventArgs e)
    {
        if (_dragFrom is { } from && e.LeftButton == MouseButtonState.Pressed)
        {
            var p = e.GetPosition(this);
            PanBy(p.X - from.X, p.Y - from.Y);
            _dragFrom = p;
        }
        base.OnMouseMove(e);
    }

    protected override void OnMouseLeftButtonUp(MouseButtonEventArgs e)
    {
        _dragFrom = null;
        ReleaseMouseCapture();
        Cursor = null;
        base.OnMouseLeftButtonUp(e);
    }

    protected override void OnManipulationStarting(ManipulationStartingEventArgs e)
    {
        e.ManipulationContainer = this;
        e.Mode = ManipulationModes.Scale | ManipulationModes.Translate;
        e.Handled = true;
    }

    protected override void OnManipulationDelta(ManipulationDeltaEventArgs e)
    {
        var d = e.DeltaManipulation;
        if (Math.Abs(d.Scale.X - 1) > 1e-4) ZoomAt(d.Scale.X, e.ManipulationOrigin);
        PanBy(d.Translation.X, d.Translation.Y);
        e.Handled = true;
    }
}
