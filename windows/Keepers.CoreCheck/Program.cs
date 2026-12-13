// Checks Keepers' file-moving rules on throwaway sample photos (same checks as the Mac CoreCheck).
// Usage: Keepers.CoreCheck <empty-dir>                    run all checks
//        Keepers.CoreCheck <dir> --make-samples N         create N tiny sample photos in 5 (nested) subfolders of <dir>\Photos
//        Keepers.CoreCheck <dir> --leave-flat             leave a sorted flat project behind (Mac compatibility check)
using System.Text;
using Keepers.Core;
using Keepers.CoreCheck;

var root = Path.GetFullPath(args[0]);
Directory.CreateDirectory(root);

if (args.Length > 2 && args[1] == "--make-samples")
{
    var n = int.Parse(args[2]);
    var subs = new[] { "Haldi", "Wedding", "Wedding/Ceremony", "Wedding/Ceremony/Rings", "Reception" };
    for (var si = 0; si < subs.Length; si++)
    {
        var d = Path.Combine(root, "Photos", subs[si]);
        Directory.CreateDirectory(d);
        for (var i = 0; i < n; i++)
        {
            var mins = i * 7 % n;
            Jpeg.Write(Path.Combine(d, $"DSC_{mins:0000}.jpg"), $"2026:11:2{si} {10 + mins / 60:00}:{mins % 60:00}:00");
        }
    }
    Console.WriteLine("made samples in " + root);
    return 0;
}

if (args.Length > 1 && args[1] == "--leave-flat")
{
    // Leaves a flat project with clashing sorted photos, to check the Mac app reads what Windows writes.
    var m = MakeTree(root);
    var keepF = new SortFolder { Name = "Keep", Key = "k" };
    var proj = Project.Create(m, false, [keepF]);
    foreach (var s in new[] { "A", "B" }) proj.Toggle(keepF.Id, proj.Scan(s).First(p => p.Name == "x.jpg"), s);
    Console.WriteLine(Path.Combine(m, Project.ConfigName));
    return 0;
}

var failures = 0;
void Check(bool ok, string what)
{
    Console.WriteLine((ok ? "  ok    " : "  FAIL  ") + what);
    if (!ok) failures++;
}
bool Exists(string baseDir, string rel) => File.Exists(Path.Combine(baseDir, rel)) || Directory.Exists(Path.Combine(baseDir, rel));
bool Throws(Action a) { try { a(); return false; } catch { return true; } }

string MakeTree(string r)
{
    var main = Path.Combine(r, "Photos");
    Directory.CreateDirectory(Path.Combine(main, "A"));
    Directory.CreateDirectory(Path.Combine(main, "B"));
    Jpeg.Write(Path.Combine(main, "A", "x.jpg"), "2026:11:20 12:00:00");
    Jpeg.Write(Path.Combine(main, "A", "y.jpg"), "2026:11:20 11:00:00");
    Jpeg.Write(Path.Combine(main, "B", "x.jpg"), "2026:11:20 13:00:00");
    Jpeg.Write(Path.Combine(main, "loose.jpg"), "2026:11:20 10:00:00");
    return main;
}

// ───────────── validation
Console.WriteLine("Validation");
var dummy = Path.Combine(root, "Photos");
SortFolder F(string name, string? key = null) => new() { Name = name, Key = key };
Check(Project.Validate([], dummy) is not null, "needs at least one folder");
Check(Project.Validate([F(" ")], dummy) is not null, "blank name refused");
Check(Project.Validate([F("a/b")], dummy) is not null, "slash refused");
Check(Project.Validate([F("a?b")], dummy) is not null, "Windows-invalid character refused");
Check(Project.Validate([F("Album"), F("album")], dummy) is not null, "duplicate names refused");
Check(Project.Validate([F("photos")], dummy) is not null, "same name as main folder refused");
Check(Project.Validate([F("A", "z")], dummy) is not null, "Z key refused (undo)");
Check(Project.Validate([F("A", "q"), F("B", "Q")], dummy) is not null, "duplicate keys refused");
Check(Project.Validate(Enumerable.Range(1, 10).Select(i => F("F" + i)), dummy) is not null, "max 9 folders");
Check(Project.Validate([F("Album", "a"), F("Frame", "f")], dummy) is null, "good list accepted");

// ───────────── mirror mode
Console.WriteLine("Mirror mode (same subfolders)");
var r1 = Path.Combine(root, "mirror");
var m1 = MakeTree(r1);
Check(Project.Load(m1) is null, "folder without settings is not set up yet");
var album = F("Album", "a");
var frame = F("Frame", "f");
var p1 = Project.Create(m1, true, [album, frame]);
Check(Exists(r1, "Album") && Exists(r1, "Frame") && Exists(m1, ".keepers.json"), "folders created next to main + settings saved");
Check(string.Join(",", Project.Load(m1)!.Folders.Select(f => f.Name)) == "Album,Frame", "settings reload");
Check(string.Join("|", p1.Subfolders()) == "|A|B", "groups: " + string.Join("|", p1.Subfolders()));
Check(string.Join(",", p1.Scan("A").Select(p => p.Name)) == "y.jpg,x.jpg", "sorted by time taken");
PhotoItem I1(string s, string n) => p1.Scan(s).First(p => p.Name == n);

p1.Toggle(album.Id, I1("A", "x.jpg"), "A");
Check(Exists(r1, @"Album/A/x.jpg") && !Exists(m1, @"A/x.jpg"), "move into Album/A (no copy)");
p1.Toggle(frame.Id, I1("A", "x.jpg"), "A");
Check(Exists(r1, @"Album/A/x.jpg") && Exists(r1, @"Frame/A/x.jpg"), "second folder = copy");
p1.Toggle(album.Id, I1("A", "x.jpg"), "A");
Check(!Exists(r1, @"Album/A/x.jpg") && Exists(r1, @"Frame/A/x.jpg") && !Exists(m1, @"A/x.jpg"), "unmark one copy → Recycle Bin, other stays");
p1.Toggle(frame.Id, I1("A", "x.jpg"), "A");
Check(Exists(m1, @"A/x.jpg") && !Exists(r1, @"Frame/A/x.jpg"), "last unmark → back to main");
p1.Toggle(album.Id, I1("", "loose.jpg"), "");
Check(Exists(r1, "Album/loose.jpg"), "loose photo → Album root");

// ───────────── flat mode
Console.WriteLine("Flat mode (all together) with name clashes");
var r2 = Path.Combine(root, "flat");
var m2 = MakeTree(r2);
var keep = F("Keep");
var share = F("Share");
var p2 = Project.Create(m2, false, [keep, share]);
PhotoItem I2(string s, string n) => p2.Scan(s).First(p => p.Name == n);

p2.Toggle(keep.Id, I2("A", "x.jpg"), "A");
Check(Exists(r2, "Keep/x.jpg"), "first x.jpg keeps its name");
p2.Toggle(keep.Id, I2("B", "x.jpg"), "B");
Check(Exists(r2, "Keep/B - x.jpg"), "clashing x.jpg gets subfolder prefix");
Check(I2("A", "x.jpg").IsIn(keep.Id) && I2("B", "x.jpg").IsIn(keep.Id), "both still shown under their own subfolder");
Check(string.Join("|", p2.Subfolders()) == "|A|B", "groups still listed: " + string.Join("|", p2.Subfolders()));
Check(Project.Load(m2)!.Scan("B").First(p => p.Name == "x.jpg").IsIn(keep.Id), "origin remembered after reopening");
p2.Toggle(share.Id, I2("B", "x.jpg"), "B");
Check(Exists(r2, "Share/x.jpg"), "copy into Share uses plain name (no clash there)");
p2.Toggle(share.Id, I2("B", "x.jpg"), "B");
p2.Toggle(keep.Id, I2("B", "x.jpg"), "B");
Check(Exists(m2, "B/x.jpg") && !Exists(r2, "Keep/B - x.jpg"), "unmark → back to B with ORIGINAL name");
p2.Toggle(keep.Id, I2("A", "x.jpg"), "A");
Check(Exists(m2, "A/x.jpg") && !Exists(r2, "Keep/x.jpg"), "A/x.jpg back too");

// ───────────── nested subfolders
// <root>/Photos with W/{x,y}.jpg, W/C/x.jpg, W/C/D/x.jpg, an empty Empty/Deeper and "W 2"/z.jpg.
string MakeNested(string r)
{
    var main = Path.Combine(r, "Photos");
    foreach (var d in new[] { "W/C/D", "Empty/Deeper", "W 2" }) Directory.CreateDirectory(Path.Combine(main, d));
    Jpeg.Write(Path.Combine(main, "W", "x.jpg"), "2026:11:20 10:00:00");
    Jpeg.Write(Path.Combine(main, "W", "y.jpg"), "2026:11:20 11:00:00");
    Jpeg.Write(Path.Combine(main, "W", "C", "x.jpg"), "2026:11:20 12:00:00");
    Jpeg.Write(Path.Combine(main, "W", "C", "D", "x.jpg"), "2026:11:20 13:00:00");
    Jpeg.Write(Path.Combine(main, "W 2", "z.jpg"), "2026:11:20 14:00:00");
    return main;
}
const string NestedGroups = "Empty|Empty/Deeper|W|W/C|W/C/D|W 2";

Console.WriteLine("Nested subfolders, mirror mode");
var r5 = Path.Combine(root, "nested-mirror");
var m5 = MakeNested(r5);
var p5 = Project.Create(m5, true, [album, frame]);
PhotoItem I5(string s, string n) => p5.Scan(s).First(p => p.Name == n);
Check(string.Join("|", p5.Subfolders()) == NestedGroups, "tree in order, parents first: " + string.Join("|", p5.Subfolders()));
Check(string.Join(",", p5.Scan("W").Select(p => p.Name)) == "x.jpg,y.jpg", "a folder shows only its own photos");
Check(string.Join(",", p5.Scan("W/C").Select(p => p.Name)) == "x.jpg" && p5.Scan("Empty").Count == 0, "child folder shows only its own");
p5.Toggle(album.Id, I5("W/C/D", "x.jpg"), "W/C/D");
Check(Exists(r5, "Album/W/C/D/x.jpg") && !Exists(m5, "W/C/D/x.jpg"), "moved into Album/W/C/D (full path mirrored)");
Check(I5("W/C/D", "x.jpg").IsIn(album.Id) && string.Join("|", p5.Subfolders()) == NestedGroups, "still listed after moving its only photo");
p5.Toggle(frame.Id, I5("W/C/D", "x.jpg"), "W/C/D");
Check(Exists(r5, "Frame/W/C/D/x.jpg") && Exists(r5, "Album/W/C/D/x.jpg"), "copy into Frame/W/C/D");
p5.Toggle(album.Id, I5("W/C/D", "x.jpg"), "W/C/D");
p5.Toggle(frame.Id, I5("W/C/D", "x.jpg"), "W/C/D");
Check(Exists(m5, "W/C/D/x.jpg") && !Exists(r5, "Frame/W/C/D/x.jpg") && !Exists(r5, "Album/W/C/D/x.jpg"), "back to W/C/D in main");
p5.Toggle(album.Id, I5("W/C", "x.jpg"), "W/C");
Check(Exists(r5, "Album/W/C/x.jpg") && Exists(m5, "W/x.jpg") && Exists(m5, "W/C/D/x.jpg"), "same name in parent/child untouched");

Console.WriteLine("Nested subfolders, flat mode");
var r6 = Path.Combine(root, "nested-flat");
var m6 = MakeNested(r6);
var p6 = Project.Create(m6, false, [keep, share]);
PhotoItem I6(string s, string n) => p6.Scan(s).First(p => p.Name == n);
p6.Toggle(keep.Id, I6("W", "x.jpg"), "W");
p6.Toggle(keep.Id, I6("W/C", "x.jpg"), "W/C");
p6.Toggle(keep.Id, I6("W/C/D", "x.jpg"), "W/C/D");
Check(Exists(r6, "Keep/x.jpg") && Exists(r6, "Keep/W - C - x.jpg") && Exists(r6, "Keep/W - C - D - x.jpg"), "clash prefix uses the full path");
var nestedJson = File.ReadAllText(Path.Combine(m6, ".keepers.json"));
Check(nestedJson.Contains("\"W/C/D\"") && !nestedJson.Contains("\\\\"), "origin saved as W/C/D (same as the Mac)");
Directory.Delete(Path.Combine(m6, "W", "C", "D"));
Check(string.Join("|", p6.Subfolders()) == NestedGroups, "folder gone from main still listed (from origins): " + string.Join("|", p6.Subfolders()));
Check(p6.Scan("W/C/D").First().IsIn(keep.Id) && p6.Scan("W/C").Count == 1, "each photo under its own folder");
p6.Toggle(keep.Id, I6("W/C/D", "x.jpg"), "W/C/D");
Check(Exists(m6, "W/C/D/x.jpg") && !Exists(r6, "Keep/W - C - D - x.jpg"), "unmark → back to W/C/D (folder recreated)");

// ───────────── destination
Console.WriteLine("Chosen destination for sorting folders");
var r7 = Path.Combine(root, "dest");
var m7 = MakeTree(r7);
var sorted7 = Path.Combine(r7, "Elsewhere", "Sorted");
var other7 = Path.Combine(r7, "Other");
Directory.CreateDirectory(sorted7); Directory.CreateDirectory(other7);
Check(Project.ValidateDestination(m7, m7) is not null, "main folder itself refused");
Check(Project.ValidateDestination(Path.Combine(m7, "A"), m7) is not null, "inside main refused");
Check(Project.ValidateDestination(Path.Combine(r7, "nope"), m7) is not null, "missing folder refused");
var a7 = F("Album", "a");
var p7 = Project.Create(m7, true, [a7], sorted7);
Check(p7.Config.Destination == "../Elsewhere/Sorted", "saved relative to main: " + p7.Config.Destination);
Check(Exists(sorted7, "Album") && !Exists(r7, "Album"), "sorting folder created in the chosen place");
p7.Toggle(a7.Id, p7.Scan("A").First(p => p.Name == "x.jpg"), "A");
Check(Exists(sorted7, "Album/A/x.jpg") && !Exists(m7, "A/x.jpg"), "photo moved into the chosen place");
Check(Project.Load(m7)!.Scan("A").First(p => p.Name == "x.jpg").IsIn(a7.Id), "found again after reopening");
Directory.CreateDirectory(Path.Combine(other7, "Album"));
Check(Throws(() => p7.MoveDestination(other7)) && Exists(sorted7, "Album/A/x.jpg"), "won't move onto an existing folder");
Directory.Delete(Path.Combine(other7, "Album"));
p7.MoveDestination(other7);
Check(Exists(other7, "Album/A/x.jpg") && !Exists(sorted7, "Album") && p7.Config.Destination == "../Other", "moved to a new place");
Check(p7.Scan("A").First(p => p.Name == "x.jpg").IsIn(a7.Id), "still found after moving");
p7.MoveDestination(r7);
Check(Exists(r7, "Album/A/x.jpg") && p7.Config.Destination is null, "moving next to main again clears the setting");
if (Environment.GetEnvironmentVariable("KEEPERS_OTHER_DRIVE") is { Length: > 0 } od)
{
    // Optional: a folder on another drive letter (e.g. made with subst) to check copy-then-remove moves.
    var x = Path.Combine(od, "keepers-xdrive-" + Guid.NewGuid().ToString("N")[..8]);
    Directory.CreateDirectory(x);
    p7.MoveDestination(x);
    Check(Exists(x, "Album/A/x.jpg") && !Exists(r7, "Album") && Path.IsPathFullyQualified(p7.Config.Destination!),
          "moved to another drive (saved as a full path: " + p7.Config.Destination + ")");
    p7.MoveDestination(r7);
    Check(Exists(r7, "Album/A/x.jpg") && !Exists(x, "Album") && p7.Config.Destination is null, "and back again");
    Directory.Delete(x);
}
var r8 = Path.Combine(root, "dest2", "Album");
var m8 = MakeTree(r8);
Check(Throws(() => Project.Create(m8, true, [a7], Path.GetDirectoryName(r8))), "refused when a sorting folder would contain the main folder");
// A Mac path in the settings file can't be used here.
var raw7 = File.ReadAllText(Path.Combine(m7, ".keepers.json")).Replace("\"folders\"", "\"destination\": \"/Volumes/Photos/Sorted\", \"folders\"");
File.SetAttributes(Path.Combine(m7, ".keepers.json"), FileAttributes.Normal);   // the app keeps it hidden
File.WriteAllText(Path.Combine(m7, ".keepers.json"), raw7);
var p7b = Project.Load(m7)!;
Check(p7b.DestinationMissing && p7b.DestinationText == "/Volumes/Photos/Sorted", "Mac path → missing: " + p7b.DestinationText);
Check(Throws(() => p7b.Toggle(a7.Id, p7b.Scan("A").First(p => p.Name == "y.jpg"), "A")) && Exists(m7, "A/y.jpg"), "nothing moves while it's missing");
Check(p7b.FoldersFoundIn(r7) == 1, "locate: sorting folders found in the picked place");
p7b.RelocateDestination(r7);
Check(!p7b.DestinationMissing && p7b.Config.Destination is null && p7b.Scan("A").First(p => p.Name == "x.jpg").IsIn(a7.Id),
      "after locating, sorted photos are found again");

// ───────────── Mac compatibility
Console.WriteLine("Mac compatibility");
var r3 = Path.Combine(root, "macfile");
var m3 = MakeTree(r3);
Directory.CreateDirectory(Path.Combine(r3, "Album"));
File.Move(Path.Combine(m3, "B", "x.jpg"), Path.Combine(r3, "Album", "B - x.jpg"));
// Exactly what the Mac app's JSONEncoder writes.
File.WriteAllText(Path.Combine(m3, ".keepers.json"), """
{
  "folders" : [
    {
      "id" : "06571BAE-F4D9-4A17-8F3E-F5729F035B3F",
      "key" : "a",
      "name" : "Album"
    }
  ],
  "mirror" : false,
  "origins" : {
    "06571BAE-F4D9-4A17-8F3E-F5729F035B3F" : {
      "B - x.jpg" : {
        "name" : "x.jpg",
        "sub" : "B"
      }
    }
  },
  "version" : 1
}
""");
var p3 = Project.Load(m3)!;
Check(p3.Folders.Count == 1 && p3.Folders[0].Key == "a" && !p3.Mirror, "reads a Mac settings file");
Check(p3.Scan("B").First(p => p.Name == "x.jpg").IsIn("06571BAE-F4D9-4A17-8F3E-F5729F035B3F"), "finds a photo the Mac sorted");
p3.Toggle("06571BAE-F4D9-4A17-8F3E-F5729F035B3F", p3.Scan("B").First(p => p.Name == "x.jpg"), "B");
Check(Exists(m3, "B/x.jpg"), "moves it back to where the Mac took it from");
var written = File.ReadAllText(Path.Combine(m3, ".keepers.json"));
Check(written.Contains("\"version\"") && written.Contains("\"origins\"") && written.Contains("\"folders\"") && !written.Contains("null"),
      "writes the fields the Mac needs (no nulls)");

// ───────────── safety
Console.WriteLine("Safety");
p1.Toggle(album.Id, I1("A", "y.jpg"), "A");
Jpeg.Write(Path.Combine(m1, "A", "y.jpg"), "2026:11:20 11:00:00");
Check(Throws(() => p1.Toggle(album.Id, I1("A", "y.jpg"), "A")) && Exists(r1, "Album/A/y.jpg"), "never overwrites when moving back");

// A settings file from someone else must not be able to send files outside the main and sorting folders.
var r9 = Path.Combine(root, "unsafe");
var m9 = MakeTree(r9);
const string fid = "06571BAE-F4D9-4A17-8F3E-F5729F035B3F";
string Settings(string folderName, string stored, string sub, string name) =>
    "{ \"version\": 1, \"mirror\": false, \"folders\": [ { \"id\": \"" + fid + "\", \"name\": " +
    System.Text.Json.JsonSerializer.Serialize(folderName) + " } ], \"origins\": { \"" + fid + "\": { " +
    System.Text.Json.JsonSerializer.Serialize(stored) + ": { \"sub\": " + System.Text.Json.JsonSerializer.Serialize(sub) +
    ", \"name\": " + System.Text.Json.JsonSerializer.Serialize(name) + " } } } }";
bool Refused(string json) { File.WriteAllText(Path.Combine(m9, ".keepers.json"), json); return Throws(() => Project.Load(m9)); }
Check(!Refused(Settings("Keep", "B - x.jpg", "W/C", "x.jpg")), "normal settings file still loads");
Check(Refused(Settings("../../Library/LaunchAgents", "x.jpg", "", "x.jpg")), "folder name with .. refused");
Check(Refused(Settings("..", "x.jpg", "", "x.jpg")), "folder name .. refused");
Check(Refused(Settings("/etc", "x.jpg", "", "x.jpg")), "folder name as full path refused");
Check(Refused(Settings("C:\\Windows", "x.jpg", "", "x.jpg")), "folder name with drive refused");
Check(Refused(Settings("Keep", "../x.jpg", "", "x.jpg")), "sorted name with .. refused");
Check(Refused(Settings("Keep", "x.jpg", "../../Startup", "x.jpg")), "origin subfolder with .. refused");
Check(Refused(Settings("Keep", "x.jpg", "A/../..", "x.jpg")), "origin subfolder climbing out refused");
Check(Refused(Settings("Keep", "x.jpg", "/Users/me", "x.jpg")), "origin subfolder as full path refused");
Check(Refused(Settings("Keep", "x.jpg", "A", "..\\..\\evil.jpg")), "origin name with backslashes refused");
Check(Refused(Settings("Keep", "x.jpg", "A", "run.bat")), "origin name that isn't a photo refused");

// ───────────── settings edits
Console.WriteLine("Editing folders");
var edited = p1.Folders.Select(f => f.Clone()).ToList();
edited[1].Name = "Print";
edited.Add(F("Share", "s"));
p1.UpdateFolders(edited);
Check(Exists(r1, "Print") && !Exists(r1, "Frame") && Exists(r1, "Share"), "rename on disk + add new");
Check(Throws(() => p1.UpdateFolders(p1.Folders.Where(f => f.Name != "Album").Select(f => f.Clone()))), "can't remove a folder with photos");
p1.UpdateFolders(p1.Folders.Where(f => f.Name != "Share").Select(f => f.Clone()));
Check(!Exists(r1, "Share"), "empty folder removed (to Recycle Bin)");
Check(string.Join(",", Project.Load(m1)!.Folders.Select(f => f.Name)) == "Album,Print", "edits saved");
Check(p1.Scan("A").First(p => p.Name == "y.jpg").IsIn(album.Id), "photos still found after edits");

// ───────────── launch environment (other programs can't hook into the runtime)
Console.WriteLine("Launch environment");
Dictionary<string, string> Env(params (string k, string v)[] kv) =>
    kv.ToDictionary(x => x.k, x => x.v, StringComparer.OrdinalIgnoreCase);
var plain = Env(("PATH", "C:\\Windows"), ("KEEPERS_FOLDER", "D:\\Photos"));
Check(LaunchGuard.NeedsRelaunch(plain), "plain launch restarts once (diagnostics still on)");
var cleaned = LaunchGuard.Clean(plain);
Check(cleaned["DOTNET_EnableDiagnostics"] == "0" && cleaned["PATH"] == "C:\\Windows" && cleaned["KEEPERS_FOLDER"] == "D:\\Photos",
      "clean environment turns diagnostics off and keeps everything else");
Check(!LaunchGuard.NeedsRelaunch(cleaned), "restarted copy doesn't restart again");
var hostile = Env(("DOTNET_EnableDiagnostics", "0"), ("DOTNET_STARTUP_HOOKS", "C:\\evil.dll"),
                  ("CORECLR_ENABLE_PROFILING", "1"), ("cor_profiler_path", "x"), ("COMPlus_DbgEnableMiniDump", "1"),
                  ("dotnet_profiler_path_64", "C:\\evil.dll"), ("DOTNET_ROOT", "C:\\dotnet"));
Check(LaunchGuard.NeedsRelaunch(hostile), "injected runtime settings force a restart");
var h = LaunchGuard.Clean(hostile);
Check(!h.ContainsKey("DOTNET_STARTUP_HOOKS") && !h.ContainsKey("CORECLR_ENABLE_PROFILING") && !h.ContainsKey("COMPlus_DbgEnableMiniDump")
      && !h.ContainsKey("DOTNET_PROFILER_PATH_64") && h["DOTNET_ROOT"] == "C:\\dotnet",
      "injected runtime settings removed, DOTNET_ROOT kept");
Check(!LaunchGuard.NeedsRelaunch(Env(("dotnet_enablediagnostics", "0"))), "setting name case doesn't matter");
Check(LaunchGuard.NeedsRelaunch(Env(("DOTNET_EnableDiagnostics", "1"))), "diagnostics turned back on forces a restart");

Console.WriteLine(failures == 0 ? "\nALL PASSED" : $"\n{failures} FAILED");
return failures == 0 ? 0 : 1;

/// <summary>Writes a tiny JPEG carrying an EXIF DateTimeOriginal.</summary>
static class Jpeg
{
    public static void Write(string path, string date)
    {
        var src = Convert.FromBase64String(Fixture.TinyJpeg);
        using var o = new MemoryStream();
        o.Write(src, 0, 2);                      // SOI
        o.Write(ExifSegment(date));
        var i = 2;
        while (i + 4 <= src.Length && src[i] == 0xFF)
        {
            var marker = src[i + 1];
            var len = (src[i + 2] << 8) | src[i + 3];
            if (marker == 0xDA) break;           // start of scan: copy the rest as is
            if (marker != 0xE1) o.Write(src, i, len + 2);   // drop the original EXIF block
            i += len + 2;
        }
        o.Write(src, i, src.Length - i);
        File.WriteAllBytes(path, o.ToArray());
    }

    static byte[] ExifSegment(string date)
    {
        // Little-endian TIFF: IFD0 → ExifIFD pointer → DateTimeOriginal (ASCII, 20 bytes).
        var t = new List<byte>();
        void U16(int v) { t.Add((byte)v); t.Add((byte)(v >> 8)); }
        void U32(int v) { U16(v & 0xFFFF); U16(v >> 16); }
        t.AddRange("II"u8.ToArray()); U16(42); U32(8);
        U16(1); U16(0x8769); U16(4); U32(1); U32(26); U32(0);          // IFD0 at 8, Exif IFD at 26
        U16(1); U16(0x9003); U16(2); U32(20); U32(44); U32(0);          // Exif IFD at 26, string at 44
        t.AddRange(Encoding.ASCII.GetBytes(date)); t.Add(0);
        var body = "Exif\0\0"u8.ToArray().Concat(t).ToArray();
        var len = body.Length + 2;
        return new byte[] { 0xFF, 0xE1, (byte)(len >> 8), (byte)len }.Concat(body).ToArray();
    }
}
