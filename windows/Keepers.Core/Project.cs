using System.Collections.Concurrent;
using System.Globalization;
using System.Runtime.InteropServices;
using System.Text.Json;
using System.Text.Json.Serialization;
using MetadataExtractor;
using MetadataExtractor.Formats.Exif;
using Directory = System.IO.Directory;

namespace Keepers.Core;

// The JSON shapes match the Mac app's .keepers.json exactly, so one folder can be sorted on either OS.

/// <summary>A folder photos get sorted into. It lives next to the main folder.</summary>
public sealed class SortFolder
{
    [JsonPropertyName("id")] public string Id { get; set; } = Guid.NewGuid().ToString().ToUpperInvariant();
    [JsonPropertyName("name")] public string Name { get; set; } = "";
    /// <summary>Optional single-letter shortcut (number keys 1–9 always work too).</summary>
    [JsonPropertyName("key")] public string? Key { get; set; }

    public SortFolder Clone() => new() { Id = Id, Name = Name, Key = Key };
}

/// <summary>Where a photo in a flat sorting folder originally came from.</summary>
public sealed class Origin
{
    [JsonPropertyName("sub")] public string Sub { get; set; } = "";
    [JsonPropertyName("name")] public string Name { get; set; } = "";
}

public sealed class ProjectConfig
{
    [JsonPropertyName("version")] public int Version { get; set; } = 1;
    /// <summary>true: same subfolders in sorting folders. false: flat. null: not asked yet.</summary>
    [JsonPropertyName("mirror")] public bool? Mirror { get; set; }
    [JsonPropertyName("folders")] public List<SortFolder> Folders { get; set; } = new();
    /// <summary>Flat mode only: folder id -> stored file name -> origin.</summary>
    [JsonPropertyName("origins")] public Dictionary<string, Dictionary<string, Origin>> Origins { get; set; } = new();
    /// <summary>Where the sorting folders live. null: next to the main folder. Otherwise a path relative to the
    /// main folder with "/" between folders ("../Sorted"), or a full path when it's on another drive.</summary>
    [JsonPropertyName("destination")] public string? Destination { get; set; }
}

/// <summary>One photo, identified by its original file name inside a subfolder of the main folder.</summary>
public sealed record PhotoItem(string Name, DateTime Date, bool InMain, IReadOnlyDictionary<string, string> Stored)
{
    public bool IsIn(string folderId) => Stored.ContainsKey(folderId);
}

public sealed class KeepersException(string message) : Exception(message);

public sealed class Project
{
    public const string ConfigName = ".keepers.json";
    public const int MaxFolders = 9;
    static readonly HashSet<string> Extensions = new(StringComparer.OrdinalIgnoreCase)
        { ".jpg", ".jpeg", ".heic", ".heif", ".png", ".tif", ".tiff" };
    static readonly StringComparer Names = StringComparer.OrdinalIgnoreCase;   // Windows file names ignore case

    static readonly JsonSerializerOptions Json = new()
    {
        WriteIndented = true,
        DefaultIgnoreCondition = JsonIgnoreCondition.WhenWritingNull,
        PropertyNameCaseInsensitive = true,
    };

    /// <summary>How files are trashed. Defaults to the Recycle Bin on Windows.</summary>
    public static Action<string> Trash { get; set; } = RecycleBin.Send;

    public string Main { get; }
    ProjectConfig _config;
    readonly object _lock = new();
    readonly ConcurrentDictionary<string, DateTime> _dates = new(Names);

    Project(string main, ProjectConfig config)
    {
        Main = Path.TrimEndingDirectorySeparator(Path.GetFullPath(main));
        _config = Normalise(config);
    }

    public ProjectConfig Config { get { lock (_lock) return _config; } }
    public IReadOnlyList<SortFolder> Folders => Config.Folders;
    public bool Mirror => Config.Mirror ?? true;
    public string Parent => Path.GetDirectoryName(Main) ?? Main;
    /// <summary>The folder the sorting folders are in (next to the main folder unless another one was chosen).</summary>
    public string Destination => ResolveDestination(Config.Destination, Main) ?? Path.Combine(Parent, ".keepers-missing-destination");
    /// <summary>How the destination is written in the settings file (for showing when it can't be found).</summary>
    public string DestinationText => Config.Destination ?? Parent;
    /// <summary>True when the chosen destination isn't there (drive unplugged, or a path from the other OS).</summary>
    public bool DestinationMissing => !Directory.Exists(Destination);
    public string Name => Path.GetFileName(Main);

    // ───────────── create / load

    public static string ConfigPath(string main) => Path.Combine(main, ConfigName);

    /// <summary>Returns null if the folder has not been set up yet.</summary>
    public static Project? Load(string main)
    {
        var path = ConfigPath(main);
        if (!File.Exists(path)) return null;
        var cfg = JsonSerializer.Deserialize<ProjectConfig>(File.ReadAllText(path), Json)
                  ?? throw new KeepersException("The Keepers settings file is empty.");
        if (CheckPaths(cfg, main) is { } err)
            throw new KeepersException($"The Keepers settings file in this folder can’t be used: {err} Nothing was changed.");
        return new Project(main, cfg);
    }

    /// <summary>One file or folder name: not empty, not only dots and spaces (".", "..", "..."), and no characters
    /// that would reach another folder.</summary>
    static bool IsPlainName(string? s) =>
        !string.IsNullOrEmpty(s) && s.Trim(' ', '.').Length > 0 && s.IndexOfAny(['/', '\\', ':', '\0']) < 0;

    /// <summary>The settings file may come from someone else (a shared folder or drive), so every name in it that becomes
    /// part of a path is checked before anything is moved: sorting folder names and the photo names and subfolders
    /// remembered for flat folders must each stay inside the main folder or their sorting folder.
    /// Returns an error message, or null if the settings are safe to use.</summary>
    static string? CheckPaths(ProjectConfig cfg, string main)
    {
        var m = Full(main);
        foreach (var f in cfg.Folders ?? [])
        {
            var n = (f.Name ?? "").Trim();
            if (!IsPlainName(f.Name) || !IsPlainName(n) || n.StartsWith('.'))
                return $"the sorting folder name “{f.Name}” isn’t allowed.";
        }
        foreach (var (_, map) in cfg.Origins ?? new())
        {
            foreach (var (stored, o) in map ?? new())
            {
                if (!IsPlainName(stored) || !IsPhoto(stored)) return $"the sorted photo name “{stored}” isn’t allowed.";
                if (o is null || !IsPlainName(o.Name) || !IsPhoto(o.Name)) return $"the photo name “{o?.Name}” isn’t allowed.";
                var sub = o.Sub ?? "";
                if (sub.Length > 0 && !sub.Split('/').All(IsPlainName)) return $"the subfolder “{sub}” isn’t allowed.";
                var dir = sub.Length == 0 ? m : Path.Combine(m, Os(sub));
                if (!Full(Path.Combine(dir, o.Name)).StartsWith(Path.EndsInDirectorySeparator(m) ? m : m + Path.DirectorySeparatorChar,
                                                               StringComparison.OrdinalIgnoreCase))
                    return $"the photo “{o.Name}” would leave the main folder.";
            }
        }
        return null;
    }

    /// <summary><paramref name="destination"/> null means next to the main folder.</summary>
    public static Project Create(string main, bool? mirror, IEnumerable<SortFolder> folders, string? destination = null)
    {
        var clean = folders.Select(Cleaned).ToList();
        if (Validate(clean, main) is { } err) throw new KeepersException(err);
        var cfg = new ProjectConfig { Mirror = mirror, Folders = clean };
        if (destination is not null)
        {
            if (ValidateDestination(destination, main, clean) is { } derr) throw new KeepersException(derr);
            cfg.Destination = EncodeDestination(destination, main);
        }
        var p = new Project(main, cfg);
        foreach (var f in clean) p.MakeFolder(f);
        p.Save();
        return p;
    }

    static ProjectConfig Normalise(ProjectConfig c)
    {
        c.Folders ??= new();
        var origins = new Dictionary<string, Dictionary<string, Origin>>();
        foreach (var (id, map) in c.Origins ?? new()) origins[id] = new Dictionary<string, Origin>(map, Names);
        c.Origins = origins;
        return c;
    }

    static SortFolder Cleaned(SortFolder f)
    {
        var k = (f.Key ?? "").Trim().ToLowerInvariant();
        return new SortFolder { Id = f.Id, Name = (f.Name ?? "").Trim(), Key = k.Length == 0 ? null : k };
    }

    /// <summary>Returns an error message, or null if the folder list is fine.</summary>
    public static string? Validate(IEnumerable<SortFolder> folders, string main)
    {
        var fs = folders.Select(Cleaned).ToList();
        if (fs.Count == 0) return "Add at least one sorting folder.";
        if (fs.Count > MaxFolders) return $"You can have up to {MaxFolders} sorting folders.";
        var names = new HashSet<string>(Names);
        var keys = new HashSet<string>();
        var mainName = Path.GetFileName(Path.TrimEndingDirectorySeparator(Path.GetFullPath(main)));
        var bad = Path.GetInvalidFileNameChars().Concat(new[] { '/', '\\', ':', '*', '?', '"', '<', '>', '|' }).ToHashSet();
        foreach (var f in fs)
        {
            if (f.Name.Length == 0) return "Every sorting folder needs a name.";
            if (f.Name.Any(bad.Contains) || f.Name.StartsWith('.') || f.Name.EndsWith('.'))
                return "Folder names can’t contain \\ / : * ? \" < > | or start or end with a dot.";
            if (Names.Equals(f.Name, mainName)) return "A sorting folder can’t have the same name as the main folder.";
            if (!names.Add(f.Name)) return $"Two sorting folders are both called “{f.Name}”.";
            if (f.Key is { } k)
            {
                if (k.Length != 1 || k[0] < 'a' || k[0] > 'z') return "Shortcut keys must be a single letter (a–z).";
                if (k == "z") return "Z is used for Undo. Pick another letter.";
                if (!keys.Add(k)) return $"Two folders use the key “{k.ToUpperInvariant()}”.";
            }
        }
        return null;
    }

    void Save()
    {
        string text;
        lock (_lock) text = JsonSerializer.Serialize(_config, Json);
        var path = ConfigPath(Main);
        var tmp = path + ".tmp";
        File.WriteAllText(tmp, text);
        File.Move(tmp, path, overwrite: true);
        try { File.SetAttributes(path, File.GetAttributes(path) | FileAttributes.Hidden); } catch { /* not important */ }
    }

    // ───────────── destination

    static string Full(string p) => Path.TrimEndingDirectorySeparator(Path.GetFullPath(p));
    static bool SameOrInside(string inner, string outer)
    {
        var i = Full(inner); var o = Full(outer);
        return Names.Equals(i, o) || i.StartsWith(o + Path.DirectorySeparatorChar, StringComparison.OrdinalIgnoreCase);
    }

    /// <summary>Returns an error message, or null if sorting folders with these names can go in <paramref name="dir"/>.</summary>
    public static string? ValidateDestination(string dir, string main, IEnumerable<SortFolder>? folders = null)
    {
        if (!Directory.Exists(dir)) return "That folder doesn’t exist.";
        if (SameOrInside(dir, main)) return "Sorted photos can’t go inside the main folder. Pick a folder outside it.";
        foreach (var f in (folders ?? []).Select(Cleaned))
            if (SameOrInside(main, Path.Combine(dir, f.Name)))
                return $"The main folder is inside “{f.Name}” there, so that sorting folder can’t go in this folder.";
        return null;
    }

    /// <summary>null when <paramref name="dir"/> is the main folder's parent (the default). A relative path ("../Sorted")
    /// when it's on the same drive, so the settings keep working if the drive is opened on the other OS; otherwise the full path.</summary>
    public static string? EncodeDestination(string dir, string main)
    {
        var d = Full(dir); var m = Full(main);
        if (Names.Equals(d, Path.GetDirectoryName(m) ?? m)) return null;
        if (!Names.Equals(Path.GetPathRoot(d), Path.GetPathRoot(m))) return d;
        return Path.GetRelativePath(m, d).Replace(Path.DirectorySeparatorChar, '/');
    }

    /// <summary>The folder a saved destination points to, or null if it can't be used here (e.g. a Mac path).</summary>
    public static string? ResolveDestination(string? text, string main)
    {
        if (string.IsNullOrEmpty(text)) return Path.GetDirectoryName(Full(main)) ?? main;
        if (text.StartsWith('/')) return OperatingSystem.IsWindows() ? null : text;   // a Mac path
        if (Path.IsPathFullyQualified(text)) return text;
        return Full(Path.Combine(main, Os(text)));
    }

    void RequireDestination()
    {
        if (DestinationMissing)
            throw new KeepersException($"Can’t find the folder where sorted photos are kept ({DestinationText}). Nothing was changed.");
    }

    /// <summary>Moves every sorting folder into <paramref name="dir"/> and remembers it. Checks everything first;
    /// if a move fails part-way, the folders already moved are put back.</summary>
    public void MoveDestination(string dir)
    {
        RequireDestination();
        if (ValidateDestination(dir, Main, Folders) is { } err) throw new KeepersException(err);
        if (Names.Equals(Full(dir), Full(Destination))) return;
        var moves = Folders.Select(f => (from: FolderPath(f), to: Path.Combine(dir, f.Name))).ToList();
        foreach (var (_, to) in moves)
            if (Directory.Exists(to) || File.Exists(to)) throw new KeepersException($"A file or folder already exists at {to}. Nothing was changed.");
        var done = new List<(string from, string to)>();
        try
        {
            foreach (var (from, to) in moves.Where(m => Directory.Exists(m.from)))
            {
                MoveDir(from, to);
                done.Add((from, to));
            }
        }
        catch
        {
            for (var i = done.Count - 1; i >= 0; i--) try { MoveDir(done[i].to, done[i].from); } catch { /* best effort */ }
            throw;
        }
        lock (_lock) _config.Destination = EncodeDestination(dir, Main);
        Save();
    }

    /// <summary>Moves a folder, also to another drive: there it copies everything, checks the copy, then removes the original.</summary>
    static void MoveDir(string from, string to)
    {
        if (Names.Equals(Path.GetPathRoot(Full(from)), Path.GetPathRoot(Full(to)))) { Directory.Move(from, to); return; }
        try
        {
            CopyDir(from, to);
            long Size(string d) => new DirectoryInfo(d).EnumerateFiles("*", SearchOption.AllDirectories).Sum(f => f.Length);
            int Count(string d) => Directory.EnumerateFiles(d, "*", SearchOption.AllDirectories).Count();
            if (Count(from) != Count(to) || Size(from) != Size(to)) throw new KeepersException("The copy didn’t match the original. Nothing was removed.");
        }
        catch
        {
            try { if (Directory.Exists(to)) Directory.Delete(to, true); } catch { /* leave it */ }
            throw;
        }
        Directory.Delete(from, true);
    }

    static void CopyDir(string from, string to)
    {
        Directory.CreateDirectory(to);
        foreach (var f in Directory.EnumerateFiles(from)) File.Copy(f, Path.Combine(to, Path.GetFileName(f)), overwrite: false);
        foreach (var d in Directory.EnumerateDirectories(from)) CopyDir(d, Path.Combine(to, Path.GetFileName(d)));
    }

    /// <summary>Points the project at a folder that already holds its sorting folders (after a drive letter changed,
    /// or when opening on the other OS). Nothing is moved.</summary>
    public void RelocateDestination(string dir)
    {
        if (ValidateDestination(dir, Main, Folders) is { } err) throw new KeepersException(err);
        lock (_lock) _config.Destination = EncodeDestination(dir, Main);
        Save();
    }

    /// <summary>How many of the sorting folders exist inside <paramref name="dir"/>.</summary>
    public int FoldersFoundIn(string dir) => Folders.Count(f => Directory.Exists(Path.Combine(dir, f.Name)));

    // ───────────── paths

    public string FolderPath(SortFolder f) => Path.Combine(Destination, f.Name);
    public SortFolder? Folder(string id) => Folders.FirstOrDefault(f => f.Id == id);
    public string MainDir(string sub) => sub.Length == 0 ? Main : Path.Combine(Main, Os(sub));

    /// <summary>Subfolder paths are kept with "/" between folders ("Wedding/Ceremony"), the same as on the Mac,
    /// so settings files work on both. This turns one into a Windows path.</summary>
    static string Os(string sub) => sub.Replace('/', Path.DirectorySeparatorChar);
    public string MainPath(string sub, string name) => Path.Combine(MainDir(sub), name);

    /// <summary>Where the photo can be read from right now.</summary>
    public string? ReadPath(PhotoItem p, string sub)
    {
        if (p.InMain) return MainPath(sub, p.Name);
        foreach (var f in Folders)
            if (p.Stored.TryGetValue(f.Id, out var rel)) return Path.Combine(FolderPath(f), rel);
        return null;
    }

    void MakeFolder(SortFolder f)
    {
        var path = FolderPath(f);
        if (File.Exists(path)) throw new KeepersException($"A file already exists at {path}. Nothing was changed.");
        Directory.CreateDirectory(path);
    }

    static string Rel(string sub, string name) => sub.Length == 0 ? name : Path.Combine(Os(sub), name);

    // ───────────── listing

    public static bool IsPhoto(string path) => Extensions.Contains(Path.GetExtension(path));

    static bool Hidden(FileSystemInfo i) =>
        i.Name.StartsWith('.') || (i.Attributes & (FileAttributes.Hidden | FileAttributes.System)) != 0;

    static (List<string> dirs, List<string> photos) Entries(string dir)
    {
        var d = new List<string>();
        var p = new List<string>();
        if (!Directory.Exists(dir)) return (d, p);
        foreach (var i in new DirectoryInfo(dir).EnumerateFileSystemInfos())
        {
            if (Hidden(i)) continue;
            if (i is DirectoryInfo)
            {
                // Links and junctions are skipped so a folder can't contain itself.
                if ((i.Attributes & FileAttributes.ReparsePoint) == 0) d.Add(i.Name);
            }
            else if (IsPhoto(i.Name)) p.Add(i.Name);
        }
        return (d, p);
    }

    /// <summary>Subfolders directly inside a folder (used by setup to ask about mirroring).</summary>
    public static List<string> SubfolderNames(string dir)
    {
        var list = Entries(dir).dirs;
        list.Sort(NaturalComparer.Instance);
        return list;
    }

    /// <summary>Every folder below <paramref name="dir"/>, as paths relative to it ("Wedding", "Wedding/Ceremony", …).</summary>
    static void NestedDirs(string dir, string prefix, HashSet<string> into, ref bool rootHasPhotos)
    {
        var e = Entries(dir);
        if (prefix.Length == 0 && e.photos.Count > 0) rootHasPhotos = true;
        foreach (var d in e.dirs)
        {
            var rel = prefix.Length == 0 ? d : prefix + "/" + d;
            into.Add(rel);
            NestedDirs(Path.Combine(dir, d), rel, into, ref rootHasPhotos);
        }
    }

    /// <summary>Groups for the sidebar: nested subfolder paths joined with "/" ("Wedding", "Wedding/Ceremony"),
    /// plus "" for photos directly in the main folder. Parents always come before their children.</summary>
    public List<string> Subfolders()
    {
        var cfg = Config;
        var names = new HashSet<string>(Names);
        var loose = false;
        NestedDirs(Main, "", names, ref loose);
        foreach (var f in cfg.Folders)
        {
            if (cfg.Mirror ?? true)
            {
                NestedDirs(FolderPath(f), "", names, ref loose);
            }
            else
            {
                var e = Entries(FolderPath(f));
                var map = cfg.Origins.GetValueOrDefault(f.Id) ?? new Dictionary<string, Origin>(Names);
                var files = new HashSet<string>(e.photos, Names);
                foreach (var (stored, o) in map)
                    if (files.Contains(stored)) { if (o.Sub.Length == 0) loose = true; else names.UnionWith(WithParents(o.Sub)); }
                if (e.photos.Any(n => !map.ContainsKey(n))) loose = true;
            }
        }
        var list = names.ToList();
        list.Sort(PathOrder);
        if (loose || list.Count == 0) list.Insert(0, "");
        return list;
    }

    /// <summary>"a/b/c" -> ["a", "a/b", "a/b/c"].</summary>
    public static IEnumerable<string> WithParents(string sub)
    {
        var parts = sub.Split('/', StringSplitOptions.RemoveEmptyEntries);
        for (var i = 0; i < parts.Length; i++) yield return string.Join('/', parts[..(i + 1)]);
    }

    /// <summary>Orders paths folder by folder, so "Wedding/Ceremony" sorts right after "Wedding" (not after "Wedding 2").</summary>
    public static int PathOrder(string a, string b)
    {
        var x = a.Split('/'); var y = b.Split('/');
        for (var i = 0; i < Math.Min(x.Length, y.Length); i++)
        {
            var r = NaturalComparer.Instance.Compare(x[i], y[i]);
            if (r != 0) return r;
        }
        return x.Length.CompareTo(y.Length);
    }

    /// <summary>Every photo of one subfolder, wherever it currently lives, sorted by time taken.</summary>
    public List<PhotoItem> Scan(string sub)
    {
        var cfg = Config;
        var map = new Dictionary<string, (bool inMain, Dictionary<string, string> stored)>(Names);
        void Touch(string n, Action<Dictionary<string, string>>? store = null, bool main = false)
        {
            if (!map.TryGetValue(n, out var v)) v = (false, new Dictionary<string, string>());
            if (main) v.inMain = true;
            store?.Invoke(v.stored);
            map[n] = v;
        }

        foreach (var n in Entries(MainDir(sub)).photos) Touch(n, main: true);
        foreach (var f in cfg.Folders)
        {
            var root = FolderPath(f);
            if (cfg.Mirror ?? true)
            {
                var dir = sub.Length == 0 ? root : Path.Combine(root, Os(sub));
                foreach (var n in Entries(dir).photos) Touch(n, s => s[f.Id] = Rel(sub, n));
            }
            else
            {
                var files = new HashSet<string>(Entries(root).photos, Names);
                var origins = cfg.Origins.GetValueOrDefault(f.Id) ?? new Dictionary<string, Origin>(Names);
                foreach (var (stored, o) in origins)
                    if (Names.Equals(o.Sub, sub) && files.Contains(stored)) Touch(o.Name, s => s[f.Id] = stored);
                if (sub.Length == 0)
                    foreach (var n in files) if (!origins.ContainsKey(n)) Touch(n, s => s[f.Id] = n);
            }
        }

        var items = map.Select(kv => new PhotoItem(kv.Key, DateTime.MinValue, kv.Value.inMain, kv.Value.stored)).ToArray();
        Parallel.For(0, items.Length, i =>
        {
            var p = items[i];
            var key = sub + "/" + p.Name;
            if (!_dates.TryGetValue(key, out var d))
            {
                d = ReadPath(p, sub) is { } path ? DateTaken(path) : DateTime.MinValue;
                _dates[key] = d;
            }
            items[i] = p with { Date = d };
        });
        return items.OrderBy(p => p.Date).ThenBy(p => p.Name, NaturalComparer.Instance).ToList();
    }

    public static DateTime DateTaken(string path)
    {
        try
        {
            foreach (var dir in ImageMetadataReader.ReadMetadata(path).OfType<ExifSubIfdDirectory>())
            {
                foreach (var (dt, st) in new[] {
                    (ExifDirectoryBase.TagDateTimeOriginal, ExifDirectoryBase.TagSubsecondTimeOriginal),
                    (ExifDirectoryBase.TagDateTimeDigitized, ExifDirectoryBase.TagSubsecondTimeDigitized) })
                {
                    var s = dir.GetString(dt)?.Trim();
                    if (s is null || !DateTime.TryParseExact(s, "yyyy:MM:dd HH:mm:ss", CultureInfo.InvariantCulture,
                            DateTimeStyles.None, out var date)) continue;
                    var sub = dir.GetString(st)?.Trim();
                    if (!string.IsNullOrEmpty(sub) && double.TryParse("0." + sub, NumberStyles.Float,
                            CultureInfo.InvariantCulture, out var frac))
                        date = date.AddTicks((long)(frac * TimeSpan.TicksPerSecond));
                    return date;
                }
            }
        }
        catch { /* unreadable metadata: fall back to file dates */ }
        try
        {
            var created = File.GetCreationTime(path);
            var modified = File.GetLastWriteTime(path);
            return created < modified ? created : modified;
        }
        catch { return DateTime.MinValue; }
    }

    // ───────────── sorting

    /// <summary>
    /// Turns a sort folder on or off for a photo, moving files on disk:
    /// on + in main → move; on + already sorted elsewhere → copy (the only duplicate);
    /// off + also elsewhere → this copy to the Recycle Bin; off + last folder → move back under its original name.
    /// </summary>
    public PhotoItem Toggle(string folderId, PhotoItem p, string sub)
    {
        var f = Folder(folderId) ?? throw new KeepersException("That sorting folder no longer exists.");
        RequireDestination();
        var root = FolderPath(f);
        var back = MainPath(sub, p.Name);
        var stored = new Dictionary<string, string>(p.Stored);

        if (p.Stored.TryGetValue(folderId, out var rel))
        {
            var src = Path.Combine(root, rel);
            var inMain = p.InMain;
            if (p.Stored.Count > 1)
            {
                Trash(src);
            }
            else
            {
                if (File.Exists(back)) throw new KeepersException($"A file already exists at {back}. Nothing was changed.");
                Directory.CreateDirectory(MainDir(sub));
                File.Move(src, back);
                inMain = true;
            }
            stored.Remove(folderId);
            if (!Mirror) Record(folderId, rel, null);
            return p with { InMain = inMain, Stored = stored };
        }

        string newRel;
        if (Mirror)
        {
            newRel = Rel(sub, p.Name);
            if (File.Exists(Path.Combine(root, newRel)))
                throw new KeepersException($"A file already exists at {Path.Combine(root, newRel)}. Nothing was changed.");
        }
        else
        {
            newRel = FreeFlatName(folderId, root, sub, p.Name);
        }
        var dest = Path.Combine(root, newRel);
        Directory.CreateDirectory(Path.GetDirectoryName(dest)!);
        var nowInMain = p.InMain;
        if (p.InMain)
        {
            File.Move(back, dest);
            nowInMain = false;
        }
        else if (p.Stored.Count > 0 && Folder(p.Stored.First().Key) is { } other)
        {
            File.Copy(Path.Combine(FolderPath(other), p.Stored.First().Value), dest, overwrite: false);
        }
        else
        {
            throw new KeepersException($"Could not find {p.Name} on disk. Try refreshing (Ctrl+R).");
        }
        stored[folderId] = newRel;
        if (!Mirror) Record(folderId, newRel, new Origin { Sub = sub, Name = p.Name });
        return p with { InMain = nowInMain, Stored = stored };
    }

    /// <summary>Flat mode: keep the original name unless it clashes, then prefix the subfolder path
    /// ("Wedding - Ceremony - IMG_1.jpg").</summary>
    string FreeFlatName(string folderId, string root, string sub, string name)
    {
        var taken = Config.Origins.GetValueOrDefault(folderId)?.Keys.ToHashSet(Names) ?? new HashSet<string>(Names);
        bool Free(string n) => !taken.Contains(n) && !File.Exists(Path.Combine(root, n));
        if (Free(name)) return name;
        var first = sub.Length == 0 ? name : $"{sub.Replace("/", " - ")} - {name}";
        if (Free(first)) return first;
        var stem = Path.GetFileNameWithoutExtension(first);
        var ext = Path.GetExtension(first);
        for (var i = 2; ; i++) if (Free($"{stem} ({i}){ext}")) return $"{stem} ({i}){ext}";
    }

    void Record(string folderId, string stored, Origin? origin)
    {
        lock (_lock)
        {
            if (!_config.Origins.TryGetValue(folderId, out var map))
                _config.Origins[folderId] = map = new Dictionary<string, Origin>(Names);
            if (origin is null) map.Remove(stored); else map[stored] = origin;
            if (map.Count == 0) _config.Origins.Remove(folderId);
        }
        Save();
    }

    // ───────────── settings

    /// <summary>Answers the "same subfolders?" question once. It can't be changed afterwards.</summary>
    public void SetMirror(bool value)
    {
        lock (_lock)
        {
            if (_config.Mirror is not null) return;
            _config.Mirror = value;
        }
        Save();
    }

    /// <summary>True if the folder holds no photos (hidden files don't count).</summary>
    public bool IsEmpty(SortFolder f)
    {
        var path = FolderPath(f);
        if (!Directory.Exists(path)) return true;
        return !new DirectoryInfo(path).EnumerateFiles("*", SearchOption.AllDirectories)
            .Any(i => !Hidden(i) && IsPhoto(i.Name));
    }

    /// <summary>
    /// Applies an edited folder list: new ids are created, changed names are renamed on disk,
    /// missing ids are removed (only when empty). Keys can change freely.
    /// </summary>
    public void UpdateFolders(IEnumerable<SortFolder> edited)
    {
        RequireDestination();
        var updated = edited.Select(Cleaned).ToList();
        if (Validate(updated, Main) is { } err) throw new KeepersException(err);
        if (ValidateDestination(Destination, Main, updated) is { } derr) throw new KeepersException(derr);
        var old = Folders.ToList();
        var removed = old.Where(o => updated.All(n => n.Id != o.Id)).ToList();
        var renamed = updated.Select(n => (o: old.FirstOrDefault(o => o.Id == n.Id), n))
            .Where(x => x.o is not null && x.o.Name != x.n.Name).Select(x => (o: x.o!, x.n)).ToList();
        var added = updated.Where(n => old.All(o => o.Id != n.Id)).ToList();

        foreach (var r in removed)
            if (!IsEmpty(r)) throw new KeepersException($"“{r.Name}” still has photos in it. Move them out before removing it.");
        foreach (var (o, n) in renamed)
            if (!Names.Equals(o.Name, n.Name) && (Directory.Exists(FolderPath(n)) || File.Exists(FolderPath(n))))
                throw new KeepersException($"A file or folder already exists at {FolderPath(n)}. Nothing was changed.");

        foreach (var r in removed) if (Directory.Exists(FolderPath(r))) Trash(FolderPath(r));
        foreach (var (o, n) in renamed)
        {
            if (!Directory.Exists(FolderPath(o))) { MakeFolder(n); continue; }
            if (Names.Equals(o.Name, n.Name))   // only the letter case changed
            {
                var tmp = Path.Combine(Destination, ".keepers-rename-" + Guid.NewGuid().ToString("N"));
                Directory.Move(FolderPath(o), tmp);
                Directory.Move(tmp, FolderPath(n));
            }
            else Directory.Move(FolderPath(o), FolderPath(n));
        }
        foreach (var a in added) MakeFolder(a);

        lock (_lock)
        {
            _config.Folders = updated;
            foreach (var r in removed) _config.Origins.Remove(r.Id);
        }
        Save();
    }
}

/// <summary>Sorts "IMG_2" before "IMG_10", ignoring case, like Finder and Explorer.</summary>
public sealed class NaturalComparer : IComparer<string>
{
    public static readonly NaturalComparer Instance = new();

    public int Compare(string? a, string? b)
    {
        a ??= ""; b ??= "";
        int i = 0, j = 0;
        while (i < a.Length && j < b.Length)
        {
            if (char.IsDigit(a[i]) && char.IsDigit(b[j]))
            {
                int si = i, sj = j;
                while (i < a.Length && char.IsDigit(a[i])) i++;
                while (j < b.Length && char.IsDigit(b[j])) j++;
                var na = a[si..i].TrimStart('0');
                var nb = b[sj..j].TrimStart('0');
                if (na.Length != nb.Length) return na.Length.CompareTo(nb.Length);
                var c = string.CompareOrdinal(na, nb);
                if (c != 0) return c;
            }
            else
            {
                var c = char.ToLowerInvariant(a[i]).CompareTo(char.ToLowerInvariant(b[j]));
                if (c != 0) return c;
                i++; j++;
            }
        }
        return (a.Length - i).CompareTo(b.Length - j);
    }
}

/// <summary>Sends files and folders to the Windows Recycle Bin without any dialogs.</summary>
static class RecycleBin
{
    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
    struct SHFILEOPSTRUCT
    {
        public IntPtr hwnd;
        public uint wFunc;
        public string pFrom;
        public string? pTo;
        public ushort fFlags;
        [MarshalAs(UnmanagedType.Bool)] public bool fAnyOperationsAborted;
        public IntPtr hNameMappings;
        public string? lpszProgressTitle;
    }

    [DllImport("shell32.dll", CharSet = CharSet.Unicode)]
    static extern int SHFileOperation(ref SHFILEOPSTRUCT op);

    const uint FO_DELETE = 3;
    const ushort FOF_SILENT = 0x4, FOF_NOCONFIRMATION = 0x10, FOF_ALLOWUNDO = 0x40, FOF_NOERRORUI = 0x400;

    public static void Send(string path)
    {
        if (!OperatingSystem.IsWindows())
        {
            // Only used when running the self-tests on a non-Windows machine.
            var dest = Path.Combine(Path.GetTempPath(), "keepers-trash", Guid.NewGuid().ToString("N"));
            Directory.CreateDirectory(dest);
            if (Directory.Exists(path)) Directory.Move(path, Path.Combine(dest, Path.GetFileName(path)));
            else File.Move(path, Path.Combine(dest, Path.GetFileName(path)));
            return;
        }
        var op = new SHFILEOPSTRUCT
        {
            wFunc = FO_DELETE,
            pFrom = Path.GetFullPath(path) + "\0\0",
            fFlags = FOF_ALLOWUNDO | FOF_NOCONFIRMATION | FOF_SILENT | FOF_NOERRORUI,
        };
        var rc = SHFileOperation(ref op);
        if (rc != 0 || op.fAnyOperationsAborted || File.Exists(path) || Directory.Exists(path))
            throw new KeepersException($"Couldn’t move {Path.GetFileName(path)} to the Recycle Bin (error {rc}).");
    }
}
