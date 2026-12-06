// Checks Keepers' file-moving rules on throwaway sample photos.
// Usage: CoreCheck <empty-dir>                      run all checks
//        CoreCheck <dir> --make-samples N           create N sample photos in each of 3 subfolders of <dir>/Photos
//        CoreCheck <main-folder> --load             print a folder's Keepers settings
import AppKit
import Foundation
import ImageIO
import KeepersCore
import UniformTypeIdentifiers

func makeJPEG(_ url: URL, date: String, hue: CGFloat, label: String, w: Int = 1800, h: Int = 1200) {
    let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                        space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.setFillColor(NSColor(hue: hue, saturation: 0.5, brightness: 0.75, alpha: 1).cgColor)
    ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
    NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
    (label as NSString).draw(at: CGPoint(x: 80, y: CGFloat(h) / 2 - 60),
                             withAttributes: [.font: NSFont.boldSystemFont(ofSize: 140), .foregroundColor: NSColor.white])
    NSGraphicsContext.current = nil
    let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.jpeg.identifier as CFString, 1, nil)!
    let props: [CFString: Any] = [kCGImagePropertyExifDictionary: [kCGImagePropertyExifDateTimeOriginal: date]]
    CGImageDestinationAddImage(dest, ctx.makeImage()!, props as CFDictionary)
    CGImageDestinationFinalize(dest)
}

let fm = FileManager.default
let args = CommandLine.arguments
let base = URL(fileURLWithPath: args[1], isDirectory: true)

if args.count > 3, args[2] == "--make-samples" {
    let n = Int(args[3])!
    for (si, sub) in ["Haldi", "Wedding", "Reception"].enumerated() {
        let d = base.appendingPathComponent("Photos/\(sub)")
        try! fm.createDirectory(at: d, withIntermediateDirectories: true)
        for i in 0..<n {
            let mins = (i * 7) % n
            // Same file names in every subfolder on purpose (like two cameras).
            makeJPEG(d.appendingPathComponent(String(format: "DSC_%04d.jpg", mins)),
                     date: String(format: "2026:11:2%d %02d:%02d:00", si, 10 + mins / 60, mins % 60),
                     hue: CGFloat(i) / CGFloat(n), label: "\(sub) #\(mins + 1)")
        }
    }
    print("made samples in", base.path)
    exit(0)
}

if args.count > 2, args[2] == "--load" {
    // Prints what a settings file says (used to check files written by the Windows app).
    let p = try Project.load(main: base)!
    print("mirror:", p.config.mirror.map(String.init) ?? "nil", "folders:", p.folders.map { "\($0.name)/\($0.key ?? "-")" },
          "origins:", p.config.origins.values.flatMap { $0.map { "\($0.key) <- \($0.value.sub)/\($0.value.name)" } })
    exit(0)
}

var failures = 0
func check(_ cond: Bool, _ what: String) {
    print(cond ? "  ok   " : "  FAIL ", what)
    if !cond { failures += 1 }
}
func exists(_ root: URL, _ rel: String) -> Bool { fm.fileExists(atPath: root.appendingPathComponent(rel).path) }
func throwsError(_ f: () throws -> Void) -> Bool { do { try f(); return false } catch { return true } }

/// Builds <root>/Photos with subfolders A and B that both contain x.jpg, plus A/y.jpg and a loose photo.
func makeTree(_ root: URL) -> URL {
    let main = root.appendingPathComponent("Photos")
    for s in ["A", "B"] { try! fm.createDirectory(at: main.appendingPathComponent(s), withIntermediateDirectories: true) }
    makeJPEG(main.appendingPathComponent("A/x.jpg"), date: "2026:11:20 12:00:00", hue: 0.1, label: "Ax")
    makeJPEG(main.appendingPathComponent("A/y.jpg"), date: "2026:11:20 11:00:00", hue: 0.2, label: "Ay")
    makeJPEG(main.appendingPathComponent("B/x.jpg"), date: "2026:11:20 13:00:00", hue: 0.3, label: "Bx")
    makeJPEG(main.appendingPathComponent("loose.jpg"), date: "2026:11:20 10:00:00", hue: 0.4, label: "L")
    return main
}

// ───────────────────────── validation
print("Validation")
let dummy = base.appendingPathComponent("Photos")
check(Project.validate([], main: dummy) != nil, "needs at least one folder")
check(Project.validate([SortFolder(name: " ")], main: dummy) != nil, "blank name refused")
check(Project.validate([SortFolder(name: "a/b")], main: dummy) != nil, "slash refused")
check(Project.validate([SortFolder(name: "Album"), SortFolder(name: "album")], main: dummy) != nil, "duplicate names refused")
check(Project.validate([SortFolder(name: "photos")], main: dummy) != nil, "same name as main folder refused")
check(Project.validate([SortFolder(name: "A", key: "z")], main: dummy) != nil, "Z key refused (undo)")
check(Project.validate([SortFolder(name: "A", key: "q"), SortFolder(name: "B", key: "Q")], main: dummy) != nil, "duplicate keys refused")
check(Project.validate((1...10).map { SortFolder(name: "F\($0)") }, main: dummy) != nil, "max 9 folders")
check(Project.validate([SortFolder(name: "Album", key: "a"), SortFolder(name: "Frame", key: "f")], main: dummy) == nil, "good list accepted")

// ───────────────────────── mirror mode
print("Mirror mode (same subfolders)")
let r1 = base.appendingPathComponent("mirror")
let m1 = makeTree(r1)
check(try Project.load(main: m1) == nil, "folder without settings is not set up yet")
let album = SortFolder(name: "Album", key: "a"), frame = SortFolder(name: "Frame", key: "f")
let p1 = try Project.create(main: m1, mirror: true, folders: [album, frame])
check(exists(r1, "Album") && exists(r1, "Frame") && exists(m1, ".keepers.json"), "folders created next to main + settings saved")
check(try Project.load(main: m1)?.folders.map(\.name) == ["Album", "Frame"], "settings reload")
check(p1.subfolders() == ["", "A", "B"], "groups: \(p1.subfolders())")
check(p1.scan(sub: "A").map(\.name) == ["y.jpg", "x.jpg"], "sorted by time taken")
func item1(_ s: String, _ n: String) -> PhotoItem { p1.scan(sub: s).first { $0.name == n }! }

try p1.toggle(album.id, item1("A", "x.jpg"), sub: "A")
check(exists(r1, "Album/A/x.jpg") && !exists(m1, "A/x.jpg"), "move into Album/A (no copy)")
try p1.toggle(frame.id, item1("A", "x.jpg"), sub: "A")
check(exists(r1, "Album/A/x.jpg") && exists(r1, "Frame/A/x.jpg"), "second folder = copy")
try p1.toggle(album.id, item1("A", "x.jpg"), sub: "A")
check(!exists(r1, "Album/A/x.jpg") && exists(r1, "Frame/A/x.jpg") && !exists(m1, "A/x.jpg"), "unmark one copy → Trash, other stays")
try p1.toggle(frame.id, item1("A", "x.jpg"), sub: "A")
check(exists(m1, "A/x.jpg") && !exists(r1, "Frame/A/x.jpg"), "last unmark → back to main")
try p1.toggle(album.id, item1("", "loose.jpg"), sub: "")
check(exists(r1, "Album/loose.jpg"), "loose photo → Album root")

// ───────────────────────── flat mode
print("Flat mode (all together) with name clashes")
let r2 = base.appendingPathComponent("flat")
let m2 = makeTree(r2)
let keep = SortFolder(name: "Keep"), share = SortFolder(name: "Share")
let p2 = try Project.create(main: m2, mirror: false, folders: [keep, share])
func item2(_ s: String, _ n: String) -> PhotoItem { p2.scan(sub: s).first { $0.name == n }! }

try p2.toggle(keep.id, item2("A", "x.jpg"), sub: "A")
check(exists(r2, "Keep/x.jpg"), "first x.jpg keeps its name")
try p2.toggle(keep.id, item2("B", "x.jpg"), sub: "B")
check(exists(r2, "Keep/B - x.jpg"), "clashing x.jpg gets subfolder prefix")
check(item2("A", "x.jpg").isIn(keep.id) && item2("B", "x.jpg").isIn(keep.id), "both still shown under their own subfolder")
check(p2.subfolders() == ["", "A", "B"], "groups still listed: \(p2.subfolders())")
let p2b = try Project.load(main: m2)!
check(p2b.scan(sub: "B").first { $0.name == "x.jpg" }?.isIn(keep.id) == true, "origin remembered after reopening")
try p2.toggle(share.id, item2("B", "x.jpg"), sub: "B")
check(exists(r2, "Share/x.jpg"), "copy into Share uses plain name (no clash there)")
try p2.toggle(share.id, item2("B", "x.jpg"), sub: "B")
try p2.toggle(keep.id, item2("B", "x.jpg"), sub: "B")
check(exists(m2, "B/x.jpg") && !exists(r2, "Keep/B - x.jpg"), "unmark → back to B/ with ORIGINAL name")
try p2.toggle(keep.id, item2("A", "x.jpg"), sub: "A")
check(exists(m2, "A/x.jpg") && !exists(r2, "Keep/x.jpg"), "A/x.jpg back too")

// ───────────────────────── safety
print("Safety")
try p1.toggle(album.id, item1("A", "y.jpg"), sub: "A")
makeJPEG(m1.appendingPathComponent("A/y.jpg"), date: "2026:11:20 11:00:00", hue: 0.9, label: "dup")
check(throwsError { try p1.toggle(album.id, item1("A", "y.jpg"), sub: "A") } && exists(r1, "Album/A/y.jpg"),
      "never overwrites when moving back")

// ───────────────────────── settings edits
print("Editing folders")
var edited = p1.folders
edited[1].name = "Print"
edited.append(SortFolder(name: "Share", key: "s"))
try p1.updateFolders(edited)
check(exists(r1, "Print") && !exists(r1, "Frame") && exists(r1, "Share"), "rename on disk + add new")
check(throwsError { try p1.updateFolders(p1.folders.filter { $0.name != "Album" }) }, "can't remove a folder with photos")
try p1.updateFolders(p1.folders.filter { $0.name != "Share" })
check(!exists(r1, "Share"), "empty folder removed (to Trash)")
check(try Project.load(main: m1)?.folders.map(\.name) == ["Album", "Print"], "edits saved")
check(p1.scan(sub: "A").first { $0.name == "y.jpg" }?.isIn(album.id) == true, "photos still found after edits")

print(failures == 0 ? "\nALL PASSED" : "\n\(failures) FAILED")
exit(failures == 0 ? 0 : 1)
