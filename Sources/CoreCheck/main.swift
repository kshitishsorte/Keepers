// Checks Keepers' file-moving rules on throwaway sample photos.
// Usage: CoreCheck <empty-dir>                      run all checks
//        CoreCheck <dir> --make-samples N           create N sample photos in each of 5 (nested) subfolders of <dir>/Photos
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
    for (si, sub) in ["Haldi", "Wedding", "Wedding/Ceremony", "Wedding/Ceremony/Rings", "Reception"].enumerated() {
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

// ───────────────────────── nested subfolders
/// <root>/Photos with W/{x,y}.jpg, W/C/x.jpg, W/C/D/x.jpg, an empty Empty/Deeper, "W 2"/z.jpg and an app bundle.
func makeNested(_ root: URL) -> URL {
    let main = root.appendingPathComponent("Photos")
    for s in ["W/C/D", "Empty/Deeper", "W 2", "Thing.app/Contents"] {
        try! fm.createDirectory(at: main.appendingPathComponent(s), withIntermediateDirectories: true)
    }
    makeJPEG(main.appendingPathComponent("W/x.jpg"), date: "2026:11:20 10:00:00", hue: 0.1, label: "Wx")
    makeJPEG(main.appendingPathComponent("W/y.jpg"), date: "2026:11:20 11:00:00", hue: 0.2, label: "Wy")
    makeJPEG(main.appendingPathComponent("W/C/x.jpg"), date: "2026:11:20 12:00:00", hue: 0.3, label: "WCx")
    makeJPEG(main.appendingPathComponent("W/C/D/x.jpg"), date: "2026:11:20 13:00:00", hue: 0.4, label: "WCDx")
    makeJPEG(main.appendingPathComponent("W 2/z.jpg"), date: "2026:11:20 14:00:00", hue: 0.5, label: "W2z")
    makeJPEG(main.appendingPathComponent("Thing.app/Contents/icon.jpg"), date: "2026:11:20 14:00:00", hue: 0.6, label: "app")
    return main
}
let nestedGroups = ["Empty", "Empty/Deeper", "W", "W/C", "W/C/D", "W 2"]

print("Nested subfolders, mirror mode")
let r3 = base.appendingPathComponent("nested-mirror")
let m3 = makeNested(r3)
let p3 = try Project.create(main: m3, mirror: true, folders: [album, frame])
func item3(_ s: String, _ n: String) -> PhotoItem { p3.scan(sub: s).first { $0.name == n }! }
check(p3.subfolders() == nestedGroups, "tree in order, parents first, bundles skipped: \(p3.subfolders())")
check(p3.scan(sub: "W").map(\.name) == ["x.jpg", "y.jpg"], "a folder shows only its own photos")
check(p3.scan(sub: "W/C").map(\.name) == ["x.jpg"] && p3.scan(sub: "Empty").isEmpty, "child folder shows only its own")
try p3.toggle(album.id, item3("W/C/D", "x.jpg"), sub: "W/C/D")
check(exists(r3, "Album/W/C/D/x.jpg") && !exists(m3, "W/C/D/x.jpg"), "moved into Album/W/C/D (full path mirrored)")
check(item3("W/C/D", "x.jpg").isIn(album.id) && p3.subfolders() == nestedGroups, "still listed after moving its only photo")
try p3.toggle(frame.id, item3("W/C/D", "x.jpg"), sub: "W/C/D")
check(exists(r3, "Frame/W/C/D/x.jpg") && exists(r3, "Album/W/C/D/x.jpg"), "copy into Frame/W/C/D")
try p3.toggle(album.id, item3("W/C/D", "x.jpg"), sub: "W/C/D")
try p3.toggle(frame.id, item3("W/C/D", "x.jpg"), sub: "W/C/D")
check(exists(m3, "W/C/D/x.jpg") && !exists(r3, "Frame/W/C/D/x.jpg") && !exists(r3, "Album/W/C/D/x.jpg"),
      "back to W/C/D in main")
try p3.toggle(album.id, item3("W/C", "x.jpg"), sub: "W/C")
check(exists(r3, "Album/W/C/x.jpg") && exists(m3, "W/x.jpg") && exists(m3, "W/C/D/x.jpg"), "same name in parent/child untouched")

print("Nested subfolders, flat mode")
let r4 = base.appendingPathComponent("nested-flat")
let m4 = makeNested(r4)
let p4 = try Project.create(main: m4, mirror: false, folders: [keep, share])
func item4(_ s: String, _ n: String) -> PhotoItem { p4.scan(sub: s).first { $0.name == n }! }
try p4.toggle(keep.id, item4("W", "x.jpg"), sub: "W")
try p4.toggle(keep.id, item4("W/C", "x.jpg"), sub: "W/C")
try p4.toggle(keep.id, item4("W/C/D", "x.jpg"), sub: "W/C/D")
check(exists(r4, "Keep/x.jpg") && exists(r4, "Keep/W - C - x.jpg") && exists(r4, "Keep/W - C - D - x.jpg"),
      "clash prefix uses the full path")
let json = (try? String(contentsOf: Project.configURL(m4), encoding: .utf8)) ?? ""
check(json.contains("\"sub\" : \"W/C/D\""), "origin saved as W/C/D")
try fm.removeItem(at: m4.appendingPathComponent("W/C/D"))
check(p4.subfolders() == nestedGroups, "folder gone from main still listed (from origins): \(p4.subfolders())")
check(p4.scan(sub: "W/C/D").first?.isIn(keep.id) == true && p4.scan(sub: "W/C").count == 1, "each photo under its own folder")
try p4.toggle(keep.id, item4("W/C/D", "x.jpg"), sub: "W/C/D")
check(exists(m4, "W/C/D/x.jpg") && !exists(r4, "Keep/W - C - D - x.jpg"), "unmark → back to W/C/D (folder recreated)")

// ───────────────────────── destination
print("Chosen destination for sorting folders")
let r7 = base.appendingPathComponent("dest")
let m7 = makeTree(r7)
let sorted7 = r7.appendingPathComponent("Elsewhere/Sorted"), other7 = r7.appendingPathComponent("Other")
for d in [sorted7, other7] { try fm.createDirectory(at: d, withIntermediateDirectories: true) }
check(Project.validateDestination(m7, main: m7) != nil, "main folder itself refused")
check(Project.validateDestination(m7.appendingPathComponent("A"), main: m7) != nil, "inside main refused")
check(Project.validateDestination(r7.appendingPathComponent("nope"), main: m7) != nil, "missing folder refused")
let a7 = SortFolder(name: "Album", key: "a")
let p7 = try Project.create(main: m7, mirror: true, folders: [a7], destination: sorted7)
check(p7.config.destination == "../Elsewhere/Sorted", "saved relative to main: \(p7.config.destination ?? "nil")")
check(exists(sorted7, "Album") && !exists(r7, "Album"), "sorting folder created in the chosen place")
try p7.toggle(a7.id, p7.scan(sub: "A").first { $0.name == "x.jpg" }!, sub: "A")
check(exists(sorted7, "Album/A/x.jpg") && !exists(m7, "A/x.jpg"), "photo moved into the chosen place")
check(try Project.load(main: m7)!.scan(sub: "A").first { $0.name == "x.jpg" }?.isIn(a7.id) == true, "found again after reopening")
try fm.createDirectory(at: other7.appendingPathComponent("Album"), withIntermediateDirectories: true)
check(throwsError { try p7.moveDestination(to: other7) } && exists(sorted7, "Album/A/x.jpg"), "won't move onto an existing folder")
try fm.removeItem(at: other7.appendingPathComponent("Album"))
try p7.moveDestination(to: other7)
check(exists(other7, "Album/A/x.jpg") && !exists(sorted7, "Album") && p7.config.destination == "../Other", "moved to a new place")
check(p7.scan(sub: "A").first { $0.name == "x.jpg" }?.isIn(a7.id) == true, "still found after moving")
try p7.moveDestination(to: r7)
check(exists(r7, "Album/A/x.jpg") && p7.config.destination == nil, "moving next to main again clears the setting")
if let od = ProcessInfo.processInfo.environment["KEEPERS_OTHER_DRIVE"], !od.isEmpty {
    // Optional: a folder on another volume (e.g. a mounted disk image) to check moves across drives.
    let x = URL(fileURLWithPath: od).appendingPathComponent("keepers-xdrive-\(UUID().uuidString.prefix(8))")
    try fm.createDirectory(at: x, withIntermediateDirectories: true)
    try p7.moveDestination(to: x)
    check(exists(x, "Album/A/x.jpg") && !exists(r7, "Album") && p7.config.destination?.hasPrefix("/") == true,
          "moved to another drive (saved as a full path: \(p7.config.destination ?? "nil"))")
    try p7.moveDestination(to: r7)
    check(exists(r7, "Album/A/x.jpg") && !exists(x, "Album") && p7.config.destination == nil, "and back again")
}
let r8 = base.appendingPathComponent("dest2/Album")
let m8 = makeTree(r8)
check(throwsError { _ = try Project.create(main: m8, mirror: true, folders: [a7], destination: r8.deletingLastPathComponent()) },
      "refused when a sorting folder would contain the main folder")
// A Windows path in the settings file can't be used here.
var raw = try String(contentsOf: Project.configURL(m7), encoding: .utf8)
raw = raw.replacingOccurrences(of: "\"folders\"", with: "\"destination\" : \"D:\\\\Sorted\",\n  \"folders\"")
try raw.write(to: Project.configURL(m7), atomically: true, encoding: .utf8)
let p7b = try Project.load(main: m7)!
check(p7b.destinationMissing && p7b.destinationText == "D:\\Sorted", "Windows path → missing: \(p7b.destinationText)")
check(throwsError { try p7b.toggle(a7.id, p7b.scan(sub: "A").first { $0.name == "y.jpg" }!, sub: "A") } && exists(m7, "A/y.jpg"),
      "nothing moves while it's missing")
check(p7b.foldersFound(in: r7) == 1, "locate: sorting folders found in the picked place")
try p7b.relocateDestination(to: r7)
check(!p7b.destinationMissing && p7b.config.destination == nil && p7b.scan(sub: "A").first { $0.name == "x.jpg" }?.isIn(a7.id) == true,
      "after locating, sorted photos are found again")

// ───────────────────────── safety
print("Safety")
try p1.toggle(album.id, item1("A", "y.jpg"), sub: "A")
makeJPEG(m1.appendingPathComponent("A/y.jpg"), date: "2026:11:20 11:00:00", hue: 0.9, label: "dup")
check(throwsError { try p1.toggle(album.id, item1("A", "y.jpg"), sub: "A") } && exists(r1, "Album/A/y.jpg"),
      "never overwrites when moving back")

// A settings file from someone else must not be able to send files outside the main and sorting folders.
let r9 = base.appendingPathComponent("unsafe")
let m9 = makeTree(r9)
func settings(_ folderName: String, _ stored: String, _ sub: String, _ name: String) -> Data {
    let fid = "06571BAE-F4D9-4A17-8F3E-F5729F035B3F"
    let obj: [String: Any] = ["version": 1, "mirror": false, "folders": [["id": fid, "name": folderName]],
                              "origins": [fid: [stored: ["sub": sub, "name": name]]]]
    return try! JSONSerialization.data(withJSONObject: obj)
}
func refused(_ d: Data) -> Bool {
    try! d.write(to: Project.configURL(m9))
    return throwsError { _ = try Project.load(main: m9) }
}
check(!refused(settings("Keep", "B - x.jpg", "W/C", "x.jpg")), "normal settings file still loads")
check(refused(settings("../../Library/LaunchAgents", "x.jpg", "", "x.jpg")), "folder name with .. refused")
check(refused(settings("..", "x.jpg", "", "x.jpg")), "folder name .. refused")
check(refused(settings("/etc", "x.jpg", "", "x.jpg")), "folder name as full path refused")
check(refused(settings("C:\\Windows", "x.jpg", "", "x.jpg")), "folder name with drive refused")
check(refused(settings("Keep", "../x.jpg", "", "x.jpg")), "sorted name with .. refused")
check(refused(settings("Keep", "x.jpg", "../../Library/LaunchAgents", "x.jpg")), "origin subfolder with .. refused")
check(refused(settings("Keep", "x.jpg", "A/../..", "x.jpg")), "origin subfolder climbing out refused")
check(refused(settings("Keep", "x.jpg", "/Users/me", "x.jpg")), "origin subfolder as full path refused")
check(refused(settings("Keep", "x.jpg", "A", "..\\..\\evil.jpg")), "origin name with backslashes refused")
check(refused(settings("Keep", "x.jpg", "A", "evil.plist")), "origin name that isn't a photo refused")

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

// ───────────────────────── saved sorting position
print("Saved position")
import CryptoKit
let st = SavedState(sub: "Wedding/Ceremony", bucket: "b1", positions: ["Wedding/Ceremony|b1": "DSC_0042.jpg"],
                    indices: ["Wedding/Ceremony|b1": 41], collapsed: ["Wedding"])
let sk = SealedState.newKey()
let blob = try SealedState.seal(st, key: sk, folder: "/Photos")
check(SealedState.open(blob, key: sk, folder: "/Photos") == st, "saved position round-trips")
check(!String(decoding: blob, as: UTF8.self).contains("DSC_0042"), "saved position isn't readable in the file")
var flipped = blob
flipped[flipped.count - 5] ^= 1
check(SealedState.open(flipped, key: sk, folder: "/Photos") == nil, "edited file is ignored")
check(SealedState.open(blob, key: SealedState.newKey(), folder: "/Photos") == nil, "file made with another key is ignored")
check(SealedState.open(blob, key: sk, folder: "/Other") == nil, "file copied to another folder is ignored")
check(SealedState.open(Data("junk".utf8), key: sk, folder: "/Photos") == nil, "junk file is ignored")

print(failures == 0 ? "\nALL PASSED" : "\n\(failures) FAILED")
exit(failures == 0 ? 0 : 1)
