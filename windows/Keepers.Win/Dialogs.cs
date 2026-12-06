using System.IO;
using System.Runtime.InteropServices;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Interop;
using System.Windows.Media;
using Keepers.Core;

namespace Keepers.Win;

public static class Palette
{
    static readonly Color[] Colors =
    [
        Color.FromRgb(0xF5, 0xC2, 0x5C), Color.FromRgb(0x75, 0xBA, 0xFF), Color.FromRgb(0x8C, 0xDB, 0x8C),
        Color.FromRgb(0xFA, 0x8C, 0x9E), Color.FromRgb(0xBD, 0x99, 0xFA), Color.FromRgb(0x66, 0xDB, 0xD6),
        Color.FromRgb(0xFC, 0x9E, 0x61), Color.FromRgb(0xE0, 0xE0, 0x80), Color.FromRgb(0xCC, 0xCC, 0xD6),
    ];
    public static Color At(int i) => Colors[i % Colors.Length];
    public static SolidColorBrush Brush(int i) => new(At(i));
}

public static class DarkTitleBar
{
    [DllImport("dwmapi.dll")]
    static extern int DwmSetWindowAttribute(IntPtr hwnd, int attr, ref int value, int size);

    public static void Apply(Window w)
    {
        try
        {
            var on = 1;
            DwmSetWindowAttribute(new WindowInteropHelper(w).Handle, 20, ref on, sizeof(int));   // DWMWA_USE_IMMERSIVE_DARK_MODE
        }
        catch { /* older Windows: keep the default title bar */ }
    }
}

/// <summary>Rows of sorting folders: number key, name, optional letter key. Used by setup and settings.</summary>
public sealed class FolderEditor : StackPanel
{
    public List<SortFolder> Folders { get; private set; } = [new SortFolder()];
    Project? _project;
    string _parent = "";
    TextBlock? _cap;
    static readonly string[] Examples = ["Album", "Frame", "Share", "Edit", "Print", "Favourites", "Family", "Friends", "Maybe"];

    string Caption => $"Made inside {_parent}. Press a folder’s number (or its letter) to move the photo there; press it again to move it back.";

    /// <summary>Changes the folder named in the caption (the destination) without touching what was typed.</summary>
    public void SetParent(string parent)
    {
        _parent = parent;
        if (_cap is not null) _cap.Text = Caption;
    }

    public void Bind(IEnumerable<SortFolder> folders, string parent, Project? project)
    {
        Folders = folders.Select(f => f.Clone()).ToList();
        if (Folders.Count == 0) Folders.Add(new SortFolder());
        _parent = parent;
        _project = project;
        Rebuild();
    }

    static TextBlock Label(string text, double size = 12, bool sub = true, FontWeight? weight = null) => new()
    {
        Text = text, FontSize = size, TextWrapping = TextWrapping.Wrap, FontWeight = weight ?? FontWeights.Normal,
        Foreground = sub ? (Brush)Application.Current.Resources["SubText"] : (Brush)Application.Current.Resources["Text"],
    };

    void Rebuild()
    {
        Children.Clear();
        Children.Add(Label("Sorting folders", 14, false, FontWeights.SemiBold));
        _cap = Label(Caption);
        _cap.Margin = new Thickness(0, 2, 0, 10);
        Children.Add(_cap);

        var header = Row(Label("Key"), Label("Folder name"), Label("Letter"), new FrameworkElement());
        header.Margin = new Thickness(0, 0, 0, 4);
        Children.Add(header);

        for (var i = 0; i < Folders.Count; i++)
        {
            var f = Folders[i];
            var badge = new Border
            {
                Width = 26, Height = 26, CornerRadius = new CornerRadius(6), Background = Palette.Brush(i),
                Child = new TextBlock
                {
                    Text = (i + 1).ToString(), Foreground = Brushes.Black, FontWeight = FontWeights.Bold,
                    HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Center,
                },
            };
            var name = new TextBox { Text = f.Name, ToolTip = "e.g. " + Examples[i % Examples.Length] };
            name.TextChanged += (_, _) => f.Name = name.Text;
            var key = new TextBox { Text = (f.Key ?? "").ToUpperInvariant(), MaxLength = 1, TextAlignment = TextAlignment.Center };
            key.TextChanged += (_, _) =>
            {
                var letter = key.Text.Where(char.IsAsciiLetter).LastOrDefault();
                f.Key = letter == default ? null : char.ToLowerInvariant(letter).ToString();
                var shown = (f.Key ?? "").ToUpperInvariant();
                if (key.Text != shown) { key.Text = shown; key.CaretIndex = shown.Length; }
            };
            var remove = new Button
            {
                Content = "−", Padding = new Thickness(8, 2, 8, 2), IsEnabled = CanRemove(f),
                ToolTip = CanRemove(f) ? "Remove" : "Has photos in it, or it’s the only folder",
            };
            remove.Click += (_, _) => { Folders.Remove(f); Rebuild(); };
            var row = Row(badge, name, key, remove);
            row.Margin = new Thickness(0, 3, 0, 3);
            Children.Add(row);
        }

        var add = new Button
        {
            Content = "+  Add folder", HorizontalAlignment = HorizontalAlignment.Left, Margin = new Thickness(0, 8, 0, 0),
            IsEnabled = Folders.Count < Project.MaxFolders,
        };
        add.Click += (_, _) => { Folders.Add(new SortFolder()); Rebuild(); };
        Children.Add(add);
    }

    static Grid Row(UIElement a, UIElement b, UIElement c, UIElement d)
    {
        var g = new Grid();
        foreach (var w in new[] { new GridLength(40), new GridLength(1, GridUnitType.Star), new GridLength(64), new GridLength(44) })
            g.ColumnDefinitions.Add(new ColumnDefinition { Width = w });
        var items = new[] { a, b, c, d };
        for (var i = 0; i < 4; i++)
        {
            if (items[i] is FrameworkElement fe)
            {
                fe.VerticalAlignment = VerticalAlignment.Center;
                if (i > 0) fe.Margin = new Thickness(i == 1 ? 0 : 8, 0, 0, 0);
            }
            Grid.SetColumn(items[i], i);
            g.Children.Add(items[i]);
        }
        return g;
    }

    bool CanRemove(SortFolder f)
    {
        if (Folders.Count <= 1) return false;
        if (_project?.Folder(f.Id) is not { } existing) return true;   // new, not on disk yet
        return _project.IsEmpty(existing);
    }
}

static class DialogStyle
{
    public static Window Make(Window owner, string title, double width)
    {
        var w = new Window
        {
            Title = title, Owner = owner, Width = width, SizeToContent = SizeToContent.Height,
            WindowStartupLocation = WindowStartupLocation.CenterOwner, ResizeMode = ResizeMode.NoResize,
            Background = new SolidColorBrush(Color.FromRgb(0x1C, 0x1C, 0x1E)),
            Foreground = (Brush)Application.Current.Resources["Text"], ShowInTaskbar = false,
            FontFamily = owner.FontFamily, FontSize = 13,
        };
        w.SourceInitialized += (_, _) => DarkTitleBar.Apply(w);
        return w;
    }
}

public static class SettingsDialog
{
    /// <summary>Returns true if folders were saved or moved.</summary>
    public static bool Show(Window owner, Project project, Action<List<SortFolder>> save)
    {
        var w = DialogStyle.Make(owner, "Sorting folders", 580);
        var editor = new FolderEditor();
        editor.Bind(project.Folders, project.Destination, project);
        var error = new TextBlock { Foreground = new SolidColorBrush(Color.FromRgb(0xFF, 0x6B, 0x6B)), TextWrapping = TextWrapping.Wrap, Margin = new Thickness(0, 10, 0, 0) };
        var cancel = new Button { Content = "Cancel", IsCancel = true };
        var ok = new Button { Content = "Save", Style = (Style)Application.Current.Resources["Primary"], IsDefault = true, HorizontalAlignment = HorizontalAlignment.Right };
        var saved = false;
        var moved = false;
        var moving = false;

        var destPath = new TextBlock { Text = project.Destination, FontFamily = new FontFamily("Cascadia Mono, Consolas"), Foreground = (Brush)Application.Current.Resources["SubText"], VerticalAlignment = VerticalAlignment.Center, TextTrimming = TextTrimming.CharacterEllipsis, Margin = new Thickness(0, 0, 10, 0) };
        var destNote = new TextBlock { FontSize = 12, Foreground = (Brush)Application.Current.Resources["SubText"], Margin = new Thickness(0, 4, 0, 0), Visibility = Visibility.Collapsed, Text = "Moving photos… Please don’t quit Keepers." };
        var move = new Button { Content = "Move…", Padding = new Thickness(10, 3, 10, 3) };
        move.Click += async (_, _) =>
        {
            var dlg = new Microsoft.Win32.OpenFolderDialog { Title = "Choose where the sorting folders should move to", InitialDirectory = project.Destination };
            if (dlg.ShowDialog(w) != true) return;
            var dir = dlg.FolderName;
            if (Project.ValidateDestination(dir, project.Main, project.Folders) is { } err) { error.Text = err; return; }
            var names = string.Join(", ", project.Folders.Select(f => f.Name));
            if (!ConfirmDialog.Ask(w, $"Move sorting folders to “{Path.GetFileName(Path.TrimEndingDirectorySeparator(dir))}”?",
                    $"{names} and every photo in them will move to {dir}. Moving to another drive copies the photos first, which can take a while.", "Move"))
                return;
            error.Text = "";
            moving = true;
            move.IsEnabled = ok.IsEnabled = cancel.IsEnabled = false;
            destNote.Visibility = Visibility.Visible;
            try { await Task.Run(() => project.MoveDestination(dir)); moved = true; }
            catch (Exception ex) { error.Text = ex.Message; }
            moving = false;
            move.IsEnabled = ok.IsEnabled = cancel.IsEnabled = true;
            destNote.Visibility = Visibility.Collapsed;
            destPath.Text = project.Destination;
            editor.SetParent(project.Destination);
        };
        w.Closing += (_, e) => { if (moving) e.Cancel = true; };
        var destRow = new DockPanel { Margin = new Thickness(0, 6, 0, 0) };
        DockPanel.SetDock(move, Dock.Right);
        destRow.Children.Add(move);
        destRow.Children.Add(destPath);

        cancel.Click += (_, _) => w.Close();
        ok.Click += (_, _) =>
        {
            try { save(editor.Folders); saved = true; w.Close(); }
            catch (Exception ex) { error.Text = ex.Message; }
        };
        var buttons = new DockPanel { Margin = new Thickness(0, 18, 0, 0) };
        buttons.Children.Add(cancel);
        DockPanel.SetDock(ok, Dock.Right);
        buttons.Children.Add(ok);

        var mirrorText = project.Config.Mirror switch
        {
            true => "Sorting folders keep the same subfolders as the main folder.",
            false => "Sorted photos go straight into each sorting folder (no subfolders).",
            null => "",
        };
        var panel = new StackPanel { Margin = new Thickness(26) };
        panel.Children.Add(new TextBlock { Text = project.Main, FontFamily = new FontFamily("Cascadia Mono, Consolas"), Foreground = (Brush)Application.Current.Resources["SubText"], TextTrimming = TextTrimming.CharacterEllipsis });
        if (mirrorText.Length > 0) panel.Children.Add(new TextBlock { Text = mirrorText, FontSize = 12, Foreground = (Brush)Application.Current.Resources["SubText"], Margin = new Thickness(0, 4, 0, 0) });
        panel.Children.Add(new TextBlock { Text = "Where sorted photos are", FontSize = 14, FontWeight = FontWeights.SemiBold, Margin = new Thickness(0, 16, 0, 0) });
        panel.Children.Add(destRow);
        panel.Children.Add(destNote);
        editor.Margin = new Thickness(0, 16, 0, 0);
        panel.Children.Add(editor);
        panel.Children.Add(new TextBlock { Text = "Renaming a folder here renames it on disk. A folder can only be removed once it’s empty.", FontSize = 12, TextWrapping = TextWrapping.Wrap, Foreground = (Brush)Application.Current.Resources["SubText"], Margin = new Thickness(0, 14, 0, 0) });
        panel.Children.Add(error);
        panel.Children.Add(buttons);
        w.Content = panel;
        w.ShowDialog();
        return saved || moved;
    }
}

public static class ConfirmDialog
{
    /// <summary>A yes/no question in the app's dark style. Returns true for the yes button.</summary>
    public static bool Ask(Window owner, string title, string text, string yes, string no = "Cancel")
    {
        var w = DialogStyle.Make(owner, "Keepers", 460);
        var answer = false;
        var panel = new StackPanel { Margin = new Thickness(24) };
        panel.Children.Add(new TextBlock { Text = title, FontSize = 16, FontWeight = FontWeights.SemiBold, TextWrapping = TextWrapping.Wrap });
        panel.Children.Add(new TextBlock { Text = text, Foreground = (Brush)Application.Current.Resources["SubText"], TextWrapping = TextWrapping.Wrap, Margin = new Thickness(0, 6, 0, 0) });
        var noB = new Button { Content = no, IsCancel = true };
        var yesB = new Button { Content = yes, Style = (Style)Application.Current.Resources["Primary"], IsDefault = true, HorizontalAlignment = HorizontalAlignment.Right };
        noB.Click += (_, _) => w.Close();
        yesB.Click += (_, _) => { answer = true; w.Close(); };
        var buttons = new DockPanel { Margin = new Thickness(0, 18, 0, 0) };
        buttons.Children.Add(noB);
        DockPanel.SetDock(yesB, Dock.Right);
        buttons.Children.Add(yesB);
        panel.Children.Add(buttons);
        w.Content = panel;
        w.ShowDialog();
        return answer;
    }
}

public enum MissingChoice { Locate, TryAgain, OpenOther }

public static class MissingDestinationDialog
{
    /// <summary>Shown when the folder holding the sorting folders can't be found. The user must pick one of the buttons.</summary>
    public static MissingChoice Ask(Window owner, Project project)
    {
        var w = DialogStyle.Make(owner, "Can’t find your sorted photos", 500);
        MissingChoice? answer = null;
        var sub = (Brush)Application.Current.Resources["SubText"];
        var panel = new StackPanel { Margin = new Thickness(24) };
        panel.Children.Add(new TextBlock { Text = "Can’t find your sorted photos", FontSize = 16, FontWeight = FontWeights.SemiBold });
        panel.Children.Add(new TextBlock { Text = $"The sorting folders ({string.Join(", ", project.Folders.Select(f => f.Name))}) should be in:", Foreground = sub, TextWrapping = TextWrapping.Wrap, Margin = new Thickness(0, 6, 0, 4) });
        panel.Children.Add(new TextBox { Text = project.DestinationText, IsReadOnly = true, BorderThickness = new Thickness(0), Background = Brushes.Transparent, Foreground = (Brush)Application.Current.Resources["Text"], FontFamily = new FontFamily("Cascadia Mono, Consolas"), TextWrapping = TextWrapping.Wrap });
        panel.Children.Add(new TextBlock { Text = "Plug the drive back in, or show Keepers where the folder is now. Nothing is moved until then.", FontSize = 12, Foreground = sub, TextWrapping = TextWrapping.Wrap, Margin = new Thickness(0, 8, 0, 0) });
        Button B(string text, MissingChoice c, bool primary = false)
        {
            var b = new Button { Content = text, Margin = new Thickness(6, 0, 0, 0) };
            if (primary) { b.Style = (Style)Application.Current.Resources["Primary"]; b.IsDefault = true; }
            b.Click += (_, _) => { answer = c; w.Close(); };
            return b;
        }
        var other = B("Open Another Folder…", MissingChoice.OpenOther);
        other.Margin = new Thickness(0);
        var right = new StackPanel { Orientation = Orientation.Horizontal, HorizontalAlignment = HorizontalAlignment.Right };
        right.Children.Add(B("Try Again", MissingChoice.TryAgain));
        right.Children.Add(B("Locate…", MissingChoice.Locate, primary: true));
        var buttons = new DockPanel { Margin = new Thickness(0, 18, 0, 0) };
        buttons.Children.Add(other);
        DockPanel.SetDock(right, Dock.Right);
        buttons.Children.Add(right);
        panel.Children.Add(buttons);
        w.Content = panel;
        w.Closing += (_, e) => { if (answer is null) e.Cancel = true; };   // must pick one
        w.ShowDialog();
        return answer ?? MissingChoice.TryAgain;
    }
}

public static class MirrorDialog
{
    /// <summary>Asked once, when subfolders appear in a project that started without any.</summary>
    public static bool Ask(Window owner)
    {
        var w = DialogStyle.Make(owner, "Subfolders found", 460);
        var answer = true;
        Button Choice(string title, string example, bool value)
        {
            var b = new Button { HorizontalContentAlignment = HorizontalAlignment.Left, Padding = new Thickness(14, 10, 14, 10), Margin = new Thickness(0, 6, 0, 0) };
            var sp = new StackPanel();
            sp.Children.Add(new TextBlock { Text = title, FontWeight = FontWeights.SemiBold });
            sp.Children.Add(new TextBlock { Text = example, FontSize = 12, Foreground = (Brush)Application.Current.Resources["SubText"] });
            b.Content = sp;
            b.HorizontalAlignment = HorizontalAlignment.Stretch;
            b.Click += (_, _) => { answer = value; w.DialogResult = true; };
            return b;
        }
        var panel = new StackPanel { Margin = new Thickness(24) };
        panel.Children.Add(new TextBlock { Text = "Your main folder now has subfolders", FontSize = 16, FontWeight = FontWeights.SemiBold });
        panel.Children.Add(new TextBlock { Text = "How should sorted photos be organised? This can’t be changed later.", Foreground = (Brush)Application.Current.Resources["SubText"], TextWrapping = TextWrapping.Wrap, Margin = new Thickness(0, 4, 0, 8) });
        panel.Children.Add(Choice("Keep the same subfolders", @"e.g. Album\Reception\photo.jpg", true));
        panel.Children.Add(Choice("Put all sorted photos together", @"e.g. Album\photo.jpg (subfolder name added only if names clash)", false));
        w.Content = panel;
        w.Closing += (_, e) => { if (w.DialogResult != true) e.Cancel = true; };   // must pick one
        w.ShowDialog();
        return answer;
    }
}
