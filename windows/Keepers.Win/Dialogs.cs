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
    static readonly string[] Examples = ["Album", "Frame", "Share", "Edit", "Print", "Favourites", "Family", "Friends", "Maybe"];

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
        var cap = Label($"Created next to your main folder, in {_parent}. Press a folder’s number (or its letter) to move the photo there; press it again to move it back.");
        cap.Margin = new Thickness(0, 2, 0, 10);
        Children.Add(cap);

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
    /// <summary>Returns true if folders were saved.</summary>
    public static bool Show(Window owner, Project project, Action<List<SortFolder>> save)
    {
        var w = DialogStyle.Make(owner, "Sorting folders", 580);
        var editor = new FolderEditor();
        editor.Bind(project.Folders, project.Parent, project);
        var error = new TextBlock { Foreground = new SolidColorBrush(Color.FromRgb(0xFF, 0x6B, 0x6B)), TextWrapping = TextWrapping.Wrap, Margin = new Thickness(0, 10, 0, 0) };
        var cancel = new Button { Content = "Cancel", IsCancel = true };
        var ok = new Button { Content = "Save", Style = (Style)Application.Current.Resources["Primary"], IsDefault = true, HorizontalAlignment = HorizontalAlignment.Right };
        var saved = false;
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
        if (mirrorText.Length > 0) panel.Children.Add(new TextBlock { Text = mirrorText, FontSize = 12, Foreground = (Brush)Application.Current.Resources["SubText"], Margin = new Thickness(0, 4, 0, 16) });
        panel.Children.Add(editor);
        panel.Children.Add(new TextBlock { Text = "Renaming a folder here renames it on disk. A folder can only be removed once it’s empty.", FontSize = 12, TextWrapping = TextWrapping.Wrap, Foreground = (Brush)Application.Current.Resources["SubText"], Margin = new Thickness(0, 14, 0, 0) });
        panel.Children.Add(error);
        panel.Children.Add(buttons);
        w.Content = panel;
        w.ShowDialog();
        return saved;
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
