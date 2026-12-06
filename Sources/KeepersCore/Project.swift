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

    public var errorDescription: String? {
        switch self {
        case .alreadyExists(let p): "A file or folder already exists at \(p). Nothing was changed."
        case .missing(let n): "Could not find \(n) on disk. Try refreshing (⌘R)."
        case .invalid(let m): m
        case .notEmpty(let n): "“\(n)” still has photos in it. Move them out before removing it."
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
        return Project(main: main, config: cfg)
    }

    public static func create(main: URL, mirror: Bool?, folders: [SortFolder]) throws -> Project {
        let clean = folders.map(Self.cleaned)
        if let err = validate(clean, main: main) { throw KeepersError.invalid(err) }
        let p = Project(main: main, config: ProjectConfig(mirror: mirror, folders: clean))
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
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try enc.encode(_config)
        try data.write(to: Self.configURL(main), options: .atomic)
    }

    // MARK: Paths

    public func folderURL(_ f: SortFolder) -> URL { parent.appendingPathComponent(f.name, isDirectory: true) }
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
        let items = (try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.isDirectoryKey],
                                                 options: [.skipsHiddenFiles])) ?? []
        var d: [String] = [], p: [String] = []
        for u in items {
            if (try? u.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true { d.append(u.lastPathComponent) }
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

    /// Groups to show in the sidebar: subfolder names, plus "" for photos sitting directly in the main folder.
    public func subfolders() -> [String] {
        let cfg = config
        let top = entries(main)
        var names = Set(top.dirs)
        var loose = !top.photos.isEmpty
        for f in cfg.folders {
            let e = entries(folderURL(f))
            if cfg.mirror ?? true {
                names.formUnion(e.dirs)
                if !e.photos.isEmpty { loose = true }
            } else {
                let map = cfg.origins[f.id] ?? [:]
                for (stored, o) in map where e.photos.contains(stored) {
                    if o.sub.isEmpty { loose = true } else { names.insert(o.sub) }
                }
                if e.photos.contains(where: { map[$0] == nil }) { loose = true }
            }
        }
        var list = names.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
        if loose || list.isEmpty { list.insert("", at: 0) }
        return list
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

    /// Flat mode: keep the original name unless it clashes, then prefix the subfolder name.
    private func freeFlatName(_ folderID: String, base: URL, sub: String, name: String) -> String {
        let taken = Set(config.origins[folderID]?.keys.map { $0 } ?? [])
        func free(_ n: String) -> Bool { !taken.contains(n) && !fm.fileExists(atPath: base.appendingPathComponent(n).path) }
        if free(name) { return name }
        let first = sub.isEmpty ? name : "\(sub) - \(name)"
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
        let new = edited.map(Self.cleaned)
        if let err = Self.validate(new, main: main) { throw KeepersError.invalid(err) }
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
                let tmp = parent.appendingPathComponent(".keepers-rename-\(UUID().uuidString)")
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
