// Checks Keepers' file-moving rules on throwaway sample photos (same checks as the Mac CoreCheck).
// Usage: Keepers.CoreCheck <empty-dir>                    run all checks
//        Keepers.CoreCheck <dir> --make-samples N         create N tiny sample photos in <dir>\Photos\{Haldi,Wedding,Reception}
//        Keepers.CoreCheck <dir> --leave-flat             leave a sorted flat project behind (Mac compatibility check)
using System.Text;
using Keepers.Core;
using Keepers.CoreCheck;

var root = Path.GetFullPath(args[0]);
Directory.CreateDirectory(root);

if (args.Length > 2 && args[1] == "--make-samples")
{
    var n = int.Parse(args[2]);
    var subs = new[] { "Haldi", "Wedding", "Reception" };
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
