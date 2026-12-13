import Foundation
import ImageIO

/// A folder photos get sorted into. It lives next to the main folder.
public struct SortFolder: Codable, Identifiable, Hashable {
    public var id: String
    public var name: String
    /// Optional single-letter shortcut (number keys 1–9 always work too).
    public var key: String?

    public init(id: String = UUID().uuidString, name: String, key: String? = nil) {
        self.id = id; self.name = name; self.key = key
    }
}

/// Where a photo in a flat sorting folder originally came from.
public struct Origin: Codable, Hashable {
    public var sub: String
    public var name: String
    public init(sub: String, name: String) { self.sub = sub; self.name = name }
}

/// Saved as ".keepers.json" inside the main folder.
public struct ProjectConfig: Codable {
    public var version = 1
    /// true: sorting folders get the same subfolders as the main folder.
    /// false: all sorted photos go straight into each sorting folder.
    /// nil: not asked yet (the main folder had no subfolders at setup).
    public var mirror: Bool?
    public var folders: [SortFolder]
    /// Flat mode only: folder id -> stored file name -> origin.
    public var origins: [String: [String: Origin]] = [:]
    /// Where the sorting folders live. nil: next to the main folder. Otherwise a path relative to the
    /// main folder with "/" between folders ("../Sorted"), or a full path when it's on another drive.
    public var destination: String?

    public init(mirror: Bool?, folders: [SortFolder]) {
        self.mirror = mirror; self.folders = folders
    }
}

/// One photo, identified by its original file name inside a subfolder of the main folder.
public struct PhotoItem: Identifiable, Hashable {
    public let name: String
    public var date: Date
    public var inMain: Bool
    /// Sort folder id -> path of the file relative to that sort folder.
    public var stored: [String: String]

    public var id: String { name }
    public func isIn(_ folderID: String) -> Bool { stored[folderID] != nil }

    public init(name: String, date: Date = .distantPast, inMain: Bool = false, stored: [String: String] = [:]) {
        self.name = name; self.date = date; self.inMain = inMain; self.stored = stored
    }
}

public enum KeepersError: LocalizedError {
    case alreadyExists(String)
    case missing(String)
    case invalid(String)
    case notEmpty(String)
    case destinationMissing(String)

    public var errorDescription: String? {
        switch self {
        case .alreadyExists(let p): "A file or folder already exists at \(p). Nothing was changed."
        case .missing(let n): "Could not find \(n) on disk. Try refreshing (⌘R)."
        case .invalid(let m): m
        case .notEmpty(let n): "“\(n)” still has photos in it. Move them out before removing it."
        case .destinationMissing(let p): "Can’t find the folder where sorted photos are kept (\(p)). Nothing was changed."
        }
    }
}

public final class Project {
    public static let configName = ".keepers.json"
    public static let maxFolders = 9
    static let extensions: Set<String> = ["jpg", "jpeg", "heic", "heif", "png", "tif", "tiff"]

    public let main: URL
    private var _config: ProjectConfig
    private let lock = NSLock()
    private var dateCache: [String: Date] = [:]
    private let fm = FileManager.default

    public var config: ProjectConfig { lock.lock(); defer { lock.unlock() }; return _config }
    public var folders: [SortFolder] { config.folders }
    public var mirror: Bool { config.mirror ?? true }
    public var parent: URL { main.deletingLastPathComponent() }
    /// The folder the sorting folders are in (next to the main folder unless another one was chosen).
    public var destination: URL {
        Self.resolveDestination(config.destination, main: main)
            ?? parent.appendingPathComponent(".keepers-missing-destination", isDirectory: true)
    }
    /// How the destination is written in the settings file (for showing when it can't be found).
    public var destinationText: String { config.destination ?? parent.path }
    /// True when the chosen destination isn't there (drive unplugged, or a path from the other OS).
    public var destinationMissing: Bool {
        var isDir: ObjCBool = false
        return !(fm.fileExists(atPath: destination.path, isDirectory: &isDir) && isDir.boolValue)
    }
    public var name: String { main.lastPathComponent }

    private init(main: URL, config: ProjectConfig) {
        self.main = main.standardizedFileURL
        self._config = config
    }

    // MARK: Create / load

    public static func configURL(_ main: URL) -> URL { main.appendingPathComponent(configName) }

    /// Returns nil if the folder has not been set up yet.
    public static func load(main: URL) throws -> Project? {
        let u = configURL(main)
        guard FileManager.default.fileExists(atPath: u.path) else { return nil }
        let cfg = try JSONDecoder().decode(ProjectConfig.self, from: Data(contentsOf: u))
        if let err = checkPaths(cfg, main: main) {
            throw KeepersError.invalid("The Keepers settings file in this folder can’t be used: \(err) Nothing was changed.")
        }
        return Project(main: main, config: cfg)
    }

    /// One file or folder name: not empty, not only dots and spaces (".", "..", "..."), and no characters that would
    /// reach another folder.
    static func isPlainName(_ s: String) -> Bool {
        !s.trimmingCharacters(in: CharacterSet(charactersIn: " .")).isEmpty && !s.contains(where: { "/\\:\0".contains($0) })
    }

    /// The settings file may come from someone else (a shared folder or drive), so every name in it that becomes
    /// part of a path is checked before anything is moved: sorting folder names and the photo names and subfolders
    /// remembered for flat folders must each stay inside the main folder or their sorting folder.
    /// Returns an error message, or nil if the settings are safe to use.
    static func checkPaths(_ cfg: ProjectConfig, main: URL) -> String? {
        let m = main.standardizedFileURL
        func inside(_ u: URL, _ dir: URL) -> Bool {
            let a = u.standardizedFileURL.pathComponents, d = dir.standardizedFileURL.pathComponents
            return a.count > d.count && Array(a.prefix(d.count)) == d
        }
        for f in cfg.folders {
            let n = f.name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard isPlainName(f.name), isPlainName(n), !n.hasPrefix(".") else { return "the sorting folder name “\(f.name)” isn’t allowed." }
        }
        for (_, map) in cfg.origins {
            for (stored, o) in map {
                guard isPlainName(stored), isPhoto(URL(fileURLWithPath: stored)) else {
                    return "the sorted photo name “\(stored)” isn’t allowed."
                }
                guard isPlainName(o.name), isPhoto(URL(fileURLWithPath: o.name)) else {
                    return "the photo name “\(o.name)” isn’t allowed."
                }
                if !o.sub.isEmpty {
                    guard o.sub.split(separator: "/", omittingEmptySubsequences: false).allSatisfy({ isPlainName(String($0)) })
                    else { return "the subfolder “\(o.sub)” isn’t allowed." }
                }
                let dir = o.sub.isEmpty ? m : m.appendingPathComponent(o.sub, isDirectory: true)
                guard inside(dir.appendingPathComponent(o.name), m) else { return "the photo “\(o.name)” would leave the main folder." }
            }
        }
        return nil
    }

    /// `destination` nil means next to the main folder.
    public static func create(main: URL, mirror: Bool?, folders: [SortFolder], destination: URL? = nil) throws -> Project {
        let clean = folders.map(Self.cleaned)
        if let err = validate(clean, main: main) { throw KeepersError.invalid(err) }
        var cfg = ProjectConfig(mirror: mirror, folders: clean)
        if let d = destination {
            if let err = validateDestination(d, main: main, folders: clean) { throw KeepersError.invalid(err) }
            cfg.destination = encodeDestination(d, main: main)
        }
        let p = Project(main: main, config: cfg)
        for f in clean { try p.makeFolder(f) }
        try p.save()
        return p
    }

    static func cleaned(_ f: SortFolder) -> SortFolder {
        var c = f
        c.name = f.name.trimmingCharacters(in: .whitespacesAndNewlines)
        let k = (f.key ?? "").trimmingCharacters(in: .whitespaces).lowercased()
        c.key = k.isEmpty ? nil : k
        return c
    }

    /// Returns an error message, or nil if the folder list is fine.
    public static func validate(_ folders: [SortFolder], main: URL) -> String? {
        let fs = folders.map(cleaned)
        if fs.isEmpty { return "Add at least one sorting folder." }
        if fs.count > maxFolders { return "You can have up to \(maxFolders) sorting folders." }
        var names = Set<String>(), keys = Set<String>()
        for f in fs {
            if f.name.isEmpty { return "Every sorting folder needs a name." }
            if f.name.contains("/") || f.name.contains(":") || f.name.hasPrefix(".") {
                return "Folder names can’t contain / or : or start with a dot."
            }
            if f.name.lowercased() == main.lastPathComponent.lowercased() {
                return "A sorting folder can’t have the same name as the main folder."
            }
            if !names.insert(f.name.lowercased()).inserted { return "Two sorting folders are both called “\(f.name)”." }
            if let k = f.key {
                guard k.count == 1, let c = k.unicodeScalars.first, c.isASCII, CharacterSet.lowercaseLetters.contains(c)
                else { return "Shortcut keys must be a single letter (a–z)." }
                if k == "z" { return "Z is used for Undo. Pick another letter." }
                if !keys.insert(k).inserted { return "Two folders use the key “\(k.uppercased())”." }
            }
        }
        return nil
    }

    private func save() throws {
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        let data = try enc.encode(_config)
        try data.write(to: Self.configURL(main), options: .atomic)
    }

    // MARK: Destination

    private static func real(_ u: URL) -> URL { u.standardizedFileURL.resolvingSymlinksInPath() }

    /// Returns an error message, or nil if sorting folders with these names can go in `dir`.
    public static func validateDestination(_ dir: URL, main: URL, folders: [SortFolder] = []) -> String? {
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: dir.path, isDirectory: &isDir), isDir.boolValue else {
            return "That folder doesn’t exist."
        }
        let d = real(dir).pathComponents, m = real(main).pathComponents
        if d.count >= m.count, Array(d.prefix(m.count)) == m {
            return "Sorted photos can’t go inside the main folder. Pick a folder outside it."
        }
        for f in folders.map(cleaned) {
            let fp = d + [f.name]
            if m.count >= fp.count, Array(m.prefix(fp.count)).map({ $0.lowercased() }) == fp.map({ $0.lowercased() }) {
                return "The main folder is inside “\(f.name)” there, so that sorting folder can’t go in this folder."
            }
        }
        return nil
    }

    /// nil when `dir` is the main folder's parent (the default). A relative path ("../Sorted") when it's on the
    /// same drive, so the settings keep working if the drive is opened on the other OS; otherwise the full path.
    public static func encodeDestination(_ dir: URL, main: URL) -> String? {
        let d = real(dir), m = real(main)
        if d.path == real(main.deletingLastPathComponent()).path { return nil }
        let vd = try? d.resourceValues(forKeys: [.volumeIdentifierKey]).volumeIdentifier as? NSObject
        let vm = try? m.resourceValues(forKeys: [.volumeIdentifierKey]).volumeIdentifier as? NSObject
        guard let vd, let vm, vd.isEqual(vm) else { return d.path }
        let a = m.pathComponents, b = d.pathComponents
        var i = 0
        while i < min(a.count, b.count), a[i] == b[i] { i += 1 }
        return (Array(repeating: "..", count: a.count - i) + b[i...]).joined(separator: "/")
    }

    /// The folder a saved destination points to, or nil if it can't be used on this Mac (e.g. a Windows path).
    public static func resolveDestination(_ text: String?, main: URL) -> URL? {
        guard let t = text, !t.isEmpty else { return main.deletingLastPathComponent() }
        if t.hasPrefix("/") { return URL(fileURLWithPath: t, isDirectory: true).standardizedFileURL }
        if t.contains("\\") || (t.count >= 2 && t.dropFirst().first == ":") { return nil }   // Windows path
        return main.appendingPathComponent(t, isDirectory: true).standardizedFileURL
    }

    private func requireDestination() throws {
        if destinationMissing { throw KeepersError.destinationMissing(destinationText) }
    }

    /// Moves every sorting folder into `dir` and remembers it. Checks everything first; if a move fails
    /// part-way, the folders already moved are put back.
    public func moveDestination(to dir: URL) throws {
        try requireDestination()
        if let err = Self.validateDestination(dir, main: main, folders: folders) { throw KeepersError.invalid(err) }
        if Self.real(dir).path == Self.real(destination).path { return }
        let moves = folders.map { (folderURL($0), dir.appendingPathComponent($0.name, isDirectory: true)) }
        for (_, to) in moves where fm.fileExists(atPath: to.path) { throw KeepersError.alreadyExists(to.path) }
        var done: [(URL, URL)] = []
        do {
            for (from, to) in moves where fm.fileExists(atPath: from.path) {
                try fm.moveItem(at: from, to: to)
                done.append((from, to))
            }
        } catch {
            for (from, to) in done.reversed() { try? fm.moveItem(at: to, to: from) }
            throw error
        }
        lock.lock(); _config.destination = Self.encodeDestination(dir, main: main); lock.unlock()
        try save()
    }

    /// Points the project at a folder that already holds its sorting folders (after a drive letter changed,
    /// or when opening on the other OS). Nothing is moved.
    public func relocateDestination(to dir: URL) throws {
        if let err = Self.validateDestination(dir, main: main, folders: folders) { throw KeepersError.invalid(err) }
        lock.lock(); _config.destination = Self.encodeDestination(dir, main: main); lock.unlock()
        try save()
    }

    /// How many of the sorting folders exist inside `dir`.
    public func foldersFound(in dir: URL) -> Int {
        folders.filter { fm.fileExists(atPath: dir.appendingPathComponent($0.name).path) }.count
    }

    // MARK: Paths

    public func folderURL(_ f: SortFolder) -> URL { destination.appendingPathComponent(f.name, isDirectory: true) }
    public func folder(_ id: String) -> SortFolder? { folders.first { $0.id == id } }

    public func mainDir(_ sub: String) -> URL {
        sub.isEmpty ? main : main.appendingPathComponent(sub, isDirectory: true)
    }

    public func mainURL(_ sub: String, _ name: String) -> URL { mainDir(sub).appendingPathComponent(name) }

    /// Where the photo can be read from right now.
    public func readURL(_ p: PhotoItem, sub: String) -> URL? {
        if p.inMain { return mainURL(sub, p.name) }
        for f in folders { if let rel = p.stored[f.id] { return folderURL(f).appendingPathComponent(rel) } }
        return nil
    }

    private func makeFolder(_ f: SortFolder) throws {
        let u = folderURL(f)
        var isDir: ObjCBool = false
        if fm.fileExists(atPath: u.path, isDirectory: &isDir), !isDir.boolValue {
            throw KeepersError.alreadyExists(u.path)
        }
        try fm.createDirectory(at: u, withIntermediateDirectories: true)
    }

    // MARK: Listing

    static func isPhoto(_ u: URL) -> Bool { extensions.contains(u.pathExtension.lowercased()) }

    private func entries(_ dir: URL) -> (dirs: [String], photos: [String]) {
        let items = (try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.isDirectoryKey, .isPackageKey],
                                                 options: [.skipsHiddenFiles, .skipsPackageDescendants])) ?? []
        var d: [String] = [], p: [String] = []
        for u in items {
            let rv = try? u.resourceValues(forKeys: [.isDirectoryKey, .isPackageKey])
            if rv?.isDirectory == true {
                // Packages such as a Photos library look like folders but aren't ones to sort.
                if rv?.isPackage != true { d.append(u.lastPathComponent) }
            }
            else if Self.isPhoto(u) { p.append(u.lastPathComponent) }
        }
        return (d, p)
    }

    /// Subfolders directly inside a folder (used by setup to ask about mirroring).
    public static func subfolderNames(of dir: URL) -> [String] {
        let items = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.isDirectoryKey],
                                                                  options: [.skipsHiddenFiles])) ?? []
        return items.filter { (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true }
            .map(\.lastPathComponent)
            .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    /// Every folder below `dir`, as paths relative to it ("Wedding", "Wedding/Ceremony", …).
    /// Hidden folders and symbolic links are skipped.
    private func nestedDirs(_ dir: URL, prefix: String = "", into out: inout Set<String>, rootHasPhotos: inout Bool) {
        let e = entries(dir)
        if prefix.isEmpty, !e.photos.isEmpty { rootHasPhotos = true }
        for d in e.dirs {
            let rel = prefix.isEmpty ? d : prefix + "/" + d
            out.insert(rel)
            nestedDirs(dir.appendingPathComponent(d, isDirectory: true), prefix: rel, into: &out, rootHasPhotos: &rootHasPhotos)
        }
    }

    /// Groups to show in the sidebar: nested subfolder paths joined with "/" ("Wedding", "Wedding/Ceremony"),
    /// plus "" for photos sitting directly in the main folder. Parents always come before their children.
    public func subfolders() -> [String] {
        let cfg = config
        var names = Set<String>()
        var loose = false
        nestedDirs(main, into: &names, rootHasPhotos: &loose)
        for f in cfg.folders {
            if cfg.mirror ?? true {
                nestedDirs(folderURL(f), into: &names, rootHasPhotos: &loose)
            } else {
                let e = entries(folderURL(f))
                let map = cfg.origins[f.id] ?? [:]
                for (stored, o) in map where e.photos.contains(stored) {
                    if o.sub.isEmpty { loose = true } else { names.formUnion(Self.withParents(o.sub)) }
                }
                if e.photos.contains(where: { map[$0] == nil }) { loose = true }
            }
        }
        var list = names.sorted(by: Self.pathOrder)
        if loose || list.isEmpty { list.insert("", at: 0) }
        return list
    }

    /// "a/b/c" -> ["a", "a/b", "a/b/c"].
    static func withParents(_ sub: String) -> [String] {
        let parts = sub.split(separator: "/").map(String.init)
        return parts.indices.map { parts[0...$0].joined(separator: "/") }
    }

    /// Orders paths folder by folder, so "Wedding/Ceremony" sorts right after "Wedding" (not after "Wedding 2").
    static func pathOrder(_ a: String, _ b: String) -> Bool {
        let x = a.split(separator: "/"), y = b.split(separator: "/")
        for (p, q) in zip(x, y) where p != q {
            let r = String(p).localizedStandardCompare(String(q))
            if r != .orderedSame { return r == .orderedAscending }
            return p < q
        }
        return x.count < y.count
    }

    /// Every photo of one subfolder, wherever it currently lives, sorted by time taken.
    public func scan(sub: String) -> [PhotoItem] {
        let cfg = config
        var map: [String: PhotoItem] = [:]
        func touch(_ n: String, _ change: (inout PhotoItem) -> Void) {
            var p = map[n] ?? PhotoItem(name: n)
            change(&p)
            map[n] = p
        }
        for n in entries(mainDir(sub)).photos { touch(n) { $0.inMain = true } }
        for f in cfg.folders {
            let base = folderURL(f)
            if cfg.mirror ?? true {
                let dir = sub.isEmpty ? base : base.appendingPathComponent(sub, isDirectory: true)
                for n in entries(dir).photos { touch(n) { $0.stored[f.id] = sub.isEmpty ? n : sub + "/" + n } }
            } else {
                let files = Set(entries(base).photos)
                let origins = cfg.origins[f.id] ?? [:]
                for (stored, o) in origins where o.sub == sub && files.contains(stored) {
                    touch(o.name) { $0.stored[f.id] = stored }
                }
                if sub.isEmpty {
                    for n in files where origins[n] == nil { touch(n) { $0.stored[f.id] = n } }
                }
            }
        }

        var items = Array(map.values)
        let urls = items.map { readURL($0, sub: sub) }
        items.withUnsafeMutableBufferPointer { buf in
            DispatchQueue.concurrentPerform(iterations: buf.count) { i in
                let key = sub + "/" + buf[i].name
                lock.lock(); let cached = dateCache[key]; lock.unlock()
                if let cached { buf[i].date = cached; return }
                let d = urls[i].map(Self.dateTaken) ?? .distantPast
                lock.lock(); dateCache[key] = d; lock.unlock()
                buf[i].date = d
            }
        }
        items.sort {
            $0.date != $1.date ? $0.date < $1.date
                : $0.name.localizedStandardCompare($1.name) == .orderedAscending
        }
        return items
    }

    private static let exifFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy:MM:dd HH:mm:ss"
        return f
    }()

    public static func dateTaken(_ url: URL) -> Date {
        if let src = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary),
           let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any],
           let exif = props[kCGImagePropertyExifDictionary] as? [CFString: Any] {
            let pairs: [(CFString, CFString)] = [
                (kCGImagePropertyExifDateTimeOriginal, kCGImagePropertyExifSubsecTimeOriginal),
                (kCGImagePropertyExifDateTimeDigitized, kCGImagePropertyExifSubsecTimeDigitized),
            ]
            for (dk, sk) in pairs {
                if let s = exif[dk] as? String, let d = exifFormatter.date(from: s) {
                    var date = d
                    if let sub = exif[sk] as? String, let frac = Double("0." + sub.trimmingCharacters(in: .whitespaces)) {
                        date += frac
                    }
                    return date
                }
            }
        }
        let rv = try? url.resourceValues(forKeys: [.creationDateKey, .contentModificationDateKey])
        return rv?.creationDate ?? rv?.contentModificationDate ?? .distantPast
    }

    // MARK: Sorting

    /// Turns a sort folder on or off for a photo, moving files on disk:
    /// - On, photo in main: move it into the sort folder.
    /// - On, photo already in another sort folder: copy it (the only time a duplicate exists).
    /// - Off, photo also in another sort folder: this copy goes to the Trash.
    /// - Off, last sort folder: move it back to the main folder under its original name.
    @discardableResult
    public func toggle(_ folderID: String, _ p: PhotoItem, sub: String) throws -> PhotoItem {
        guard let f = folder(folderID) else { throw KeepersError.invalid("That sorting folder no longer exists.") }
        try requireDestination()
        let base = folderURL(f)
        let back = mainURL(sub, p.name)
        var q = p

        if let rel = p.stored[folderID] {
            let src = base.appendingPathComponent(rel)
            if p.stored.count > 1 {
                try fm.trashItem(at: src, resultingItemURL: nil)
            } else {
                if fm.fileExists(atPath: back.path) { throw KeepersError.alreadyExists(back.path) }
                try fm.createDirectory(at: mainDir(sub), withIntermediateDirectories: true)
                try fm.moveItem(at: src, to: back)
                q.inMain = true
            }
            q.stored[folderID] = nil
            if !mirror { try record(folderID, rel, nil) }
            return q
        }

        let rel: String
        if mirror {
            rel = sub.isEmpty ? p.name : sub + "/" + p.name
            if fm.fileExists(atPath: base.appendingPathComponent(rel).path) {
                throw KeepersError.alreadyExists(base.appendingPathComponent(rel).path)
            }
        } else {
            rel = freeFlatName(folderID, base: base, sub: sub, name: p.name)
        }
        let dest = base.appendingPathComponent(rel)
        try fm.createDirectory(at: dest.deletingLastPathComponent(), withIntermediateDirectories: true)
        if p.inMain {
            try fm.moveItem(at: back, to: dest)
            q.inMain = false
        } else if let (otherID, otherRel) = p.stored.first, let other = folder(otherID) {
            try fm.copyItem(at: folderURL(other).appendingPathComponent(otherRel), to: dest)
        } else {
            throw KeepersError.missing(p.name)
        }
        q.stored[folderID] = rel
        if !mirror { try record(folderID, rel, Origin(sub: sub, name: p.name)) }
        return q
    }

    /// Flat mode: keep the original name unless it clashes, then prefix the subfolder path
    /// ("Wedding - Ceremony - IMG_1.jpg").
    private func freeFlatName(_ folderID: String, base: URL, sub: String, name: String) -> String {
        let taken = Set(config.origins[folderID]?.keys.map { $0 } ?? [])
        func free(_ n: String) -> Bool { !taken.contains(n) && !fm.fileExists(atPath: base.appendingPathComponent(n).path) }
        if free(name) { return name }
        let first = sub.isEmpty ? name : sub.replacingOccurrences(of: "/", with: " - ") + " - " + name
        if free(first) { return first }
        let ext = (first as NSString).pathExtension
        let stem = (first as NSString).deletingPathExtension
        var i = 2
        while !free("\(stem) (\(i)).\(ext)") { i += 1 }
        return "\(stem) (\(i)).\(ext)"
    }

    private func record(_ folderID: String, _ stored: String, _ origin: Origin?) throws {
        lock.lock()
        _config.origins[folderID, default: [:]][stored] = origin
        if _config.origins[folderID]?.isEmpty == true { _config.origins[folderID] = nil }
        lock.unlock()
        try save()
    }

    // MARK: Settings

    /// Answers the "same subfolders?" question once. It can't be changed afterwards.
    public func setMirror(_ value: Bool) throws {
        guard config.mirror == nil else { return }
        lock.lock(); _config.mirror = value; lock.unlock()
        try save()
    }

    /// True if the folder holds no photos (hidden files like .DS_Store don't count).
    public func isEmpty(_ f: SortFolder) -> Bool {
        guard let e = fm.enumerator(at: folderURL(f), includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])
        else { return true }
        for case let u as URL in e where Self.isPhoto(u) { return false }
        return true
    }

    /// Applies an edited folder list: new ids are created, changed names are renamed on disk,
    /// missing ids are removed (only allowed when empty). Keys can change freely.
    public func updateFolders(_ edited: [SortFolder]) throws {
        try requireDestination()
        let new = edited.map(Self.cleaned)
        if let err = Self.validate(new, main: main) { throw KeepersError.invalid(err) }
        if let err = Self.validateDestination(destination, main: main, folders: new) { throw KeepersError.invalid(err) }
        let old = folders
        let removed = old.filter { o in !new.contains { $0.id == o.id } }
        let renamed = new.compactMap { n -> (SortFolder, SortFolder)? in
            guard let o = old.first(where: { $0.id == n.id }), o.name != n.name else { return nil }
            return (o, n)
        }
        let added = new.filter { n in !old.contains { $0.id == n.id } }

        for r in removed where !isEmpty(r) { throw KeepersError.notEmpty(r.name) }
        for (o, n) in renamed {
            let dest = folderURL(n)
            // Allow changing only the letter case of the same folder.
            if fm.fileExists(atPath: dest.path), o.name.lowercased() != n.name.lowercased() {
                throw KeepersError.alreadyExists(dest.path)
            }
        }

        for r in removed where fm.fileExists(atPath: folderURL(r).path) {
            try fm.trashItem(at: folderURL(r), resultingItemURL: nil)
        }
        for (o, n) in renamed {
            if o.name.lowercased() == n.name.lowercased() {
                let tmp = destination.appendingPathComponent(".keepers-rename-\(UUID().uuidString)")
                try fm.moveItem(at: folderURL(o), to: tmp)
                try fm.moveItem(at: tmp, to: folderURL(n))
            } else if fm.fileExists(atPath: folderURL(o).path) {
                try fm.moveItem(at: folderURL(o), to: folderURL(n))
            } else {
                try makeFolder(n)
            }
        }
        for a in added { try makeFolder(a) }

        lock.lock()
        _config.folders = new
        for r in removed { _config.origins[r.id] = nil }
        lock.unlock()
        try save()
    }
}
