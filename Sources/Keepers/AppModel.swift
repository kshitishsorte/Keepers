import AppKit
import KeepersCore
import SwiftUI

final class AppModel: ObservableObject {
    static let mainBucket = "__main__"

    @Published private(set) var project: Project?
    /// A chosen folder that has not been set up yet: shows the setup screen.
    @Published var setupTarget: URL?
    @Published var showSettings = false
    @Published var askMirror = false
    /// The folder the sorting folders are in can't be found; nothing is shown or moved until it's located.
    @Published var missingDestination = false
    /// Sorting folders are being moved to a new destination.
    @Published private(set) var movingDestination = false

    @Published var subfolders: [String] = []
    /// Folders the user collapsed in the sidebar. Everything starts expanded.
    @Published var collapsed: Set<String> = [] { didSet { saveState() } }
    @Published var selectedSub: String? { didSet { if oldValue != selectedSub { openSubfolder(); saveState() } } }
    @Published var bucket: String = AppModel.mainBucket { didSet { if oldValue != bucket { bucketChanged(); saveState() } } }
    @Published private(set) var all: [PhotoItem] = []
    @Published private(set) var currentID: String?
    @Published private(set) var image: CGImage?
    @Published private(set) var loading = false
    @Published var stripVisible = false
    @Published var message: String?

    private var undo: [String: [(id: String, folder: String)]] = [:]   // per subfolder
    private var lastPosition: [String: String] = [:]
    private var hideStrip: DispatchWorkItem?
    private var hideMessage: DispatchWorkItem?
    private var scanToken = 0
    private var restoring = false
    private var lastIndex: [String: Int] = [:]
    private var restoredSub: String?
    private var keyMonitor: Any?

    init() {
        installKeys()
        NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification,
                                               object: nil, queue: .main) { _ in StateVault.shared.flush() }
        NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification,
                                               object: nil, queue: .main) { [weak self] _ in self?.refresh() }
        let env = ProcessInfo.processInfo.environment["KEEPERS_FOLDER"]
        if let path = env ?? UserDefaults.standard.string(forKey: "lastFolder") {
            open(URL(fileURLWithPath: path, isDirectory: true), remember: env == nil)
        }
    }

    // MARK: Project

    var folders: [SortFolder] { project?.folders ?? [] }
    var isBusyWithDialog: Bool {
        setupTarget != nil || showSettings || askMirror || missingDestination || movingDestination || project == nil
    }

    func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.prompt = "Choose"
        panel.message = "Choose the folder that holds the photos you want to sort."
        if panel.runModal() == .OK, let u = panel.url { open(u, remember: true) }
    }

    func open(_ url: URL, remember: Bool) {
        guard FileManager.default.fileExists(atPath: url.path) else { return }
        do {
            if let p = try Project.load(main: url) {
                setupTarget = nil
                activate(p, remember: remember)
            } else {
                setupTarget = url
            }
        } catch {
            flash("Couldn’t read Keepers settings in this folder: \(error.localizedDescription)")
        }
    }

    func finishSetup(main: URL, mirror: Bool?, folders: [SortFolder], destination: URL?) throws {
        let p = try Project.create(main: main, mirror: mirror, folders: folders, destination: destination)
        setupTarget = nil
        activate(p, remember: true)
    }

    func cancelSetup() { setupTarget = nil }

    private func activate(_ p: Project, remember: Bool) {
        if remember { UserDefaults.standard.set(p.main.path, forKey: "lastFolder") }
        project = p
        undo = [:]
        lastPosition = [:]
        lastIndex = [:]
        all = []
        currentID = nil
        image = nil
        restoring = true
        selectedSub = nil
        collapsed = []
        bucket = Self.mainBucket
        subfolders = []
        restoredSub = nil
        loadState(for: p)
        restoring = false
        missingDestination = p.destinationMissing
        guard !missingDestination else { return }
        refreshSubfolders()
        openSubfolder()
    }

    // MARK: Saved sorting state

    /// Where the user was (folder, bucket, photo in each, collapsed sidebar folders), kept per photo folder
    /// so quitting and reopening picks up in the same place. Sorted photos themselves already live on disk.
    private func saveState() {
        guard !restoring, let p = project else { return }
        StateVault.shared.save(SavedState(sub: selectedSub ?? "", bucket: bucket, positions: lastPosition,
                                          indices: lastIndex, collapsed: Array(collapsed)), folder: p.main.path)
    }

    private func loadState(for p: Project) {
        guard let d = StateVault.shared.load(folder: p.main.path) else { return }
        lastPosition = d.positions
        lastIndex = d.indices
        collapsed = Set(d.collapsed)
        if d.bucket == Self.mainBucket || p.folders.contains(where: { $0.id == d.bucket }) { bucket = d.bucket }
        restoredSub = d.sub
    }

    // MARK: Destination

    /// Asks for a folder. Returns nil if cancelled.
    func pickFolder(message: String, prompt: String = "Choose", start: URL? = nil) -> URL? {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.prompt = prompt
        panel.message = message
        panel.directoryURL = start
        return panel.runModal() == .OK ? panel.url : nil
    }

    /// From the "can't find" sheet: open a different photo folder; if that's cancelled, ask again.
    func chooseFolderAfterMissing() {
        DispatchQueue.main.async {
            self.chooseFolder()
            if self.setupTarget == nil, self.project?.destinationMissing == true { self.missingDestination = true }
        }
    }

    /// The destination went missing: let the user point at where the sorting folders are now.
    func locateDestination() {
        guard let p = project else { return }
        let names = p.folders.map(\.name).joined(separator: ", ")
        guard let u = pickFolder(message: "Find the folder that holds \(names).", prompt: "Use This Folder") else { return }
        if p.foldersFound(in: u) == 0 {
            let alert = NSAlert()
            alert.messageText = "None of your sorting folders are in “\(u.lastPathComponent)”."
            alert.informativeText = "Looking for: \(names). Use this folder anyway? New, empty sorting folders will be made there when you sort."
            alert.addButton(withTitle: "Use Anyway")
            alert.addButton(withTitle: "Cancel")
            guard alert.runModal() == .alertFirstButtonReturn else { return }
        }
        do {
            try p.relocateDestination(to: u)
            missingDestination = false
            refreshSubfolders()
            openSubfolder()
        } catch {
            flash(error.localizedDescription)
        }
    }

    /// Moves the sorting folders (and every photo in them) to `dir`, off the main thread: across drives
    /// this copies the files, which can take a while.
    func moveDestination(to dir: URL, done: @escaping (Error?) -> Void) {
        guard let p = project else { return }
        movingDestination = true
        DispatchQueue.global(qos: .userInitiated).async {
            var failure: Error?
            do { try p.moveDestination(to: dir) } catch { failure = error }
            DispatchQueue.main.async {
                self.movingDestination = false
                self.objectWillChange.send()
                self.refresh()
                done(failure)
            }
        }
    }

    func saveFolders(_ edited: [SortFolder]) throws {
        guard let p = project else { return }
        try p.updateFolders(edited)
        if bucket != Self.mainBucket, p.folder(bucket) == nil { bucket = Self.mainBucket }
        objectWillChange.send()
        refresh()
    }

    func answerMirror(_ value: Bool) {
        do { try project?.setMirror(value) } catch { flash(error.localizedDescription) }
        askMirror = false
        refresh()
    }

    // MARK: Derived

    var visible: [PhotoItem] {
        bucket == Self.mainBucket ? all : all.filter { $0.isIn(bucket) }
    }
    var current: PhotoItem? { all.first { $0.id == currentID } }
    var currentIndex: Int? { visible.firstIndex { $0.id == currentID } }
    func count(_ b: String) -> Int { b == Self.mainBucket ? all.count : all.filter { $0.isIn(b) }.count }

    func sub() -> String { selectedSub ?? "" }
    func key(_ p: PhotoItem) -> String { (project?.main.path ?? "") + "|" + sub() + "/" + p.name }
    func url(_ p: PhotoItem) -> URL? { project?.readURL(p, sub: sub()) }

    /// Full name for titles: "Wedding / Ceremony".
    var sidebarRows: [SubRow] { SubRow.rows(subfolders, collapsed: collapsed) }

    func toggleCollapsed(_ path: String) {
        if collapsed.contains(path) { collapsed.remove(path) } else { collapsed.insert(path) }
    }

    func label(forSub s: String) -> String {
        s.isEmpty ? (project?.name ?? "Photos") : s.replacingOccurrences(of: "/", with: " / ")
    }

    // MARK: Loading

    func refreshSubfolders() {
        guard let p = project else { subfolders = []; return }
        let list = p.subfolders()
        subfolders = list
        if selectedSub == nil || !list.contains(selectedSub!) {
            if let r = restoredSub, list.contains(r) { selectedSub = r } else { selectedSub = list.first }
        }
        restoredSub = nil
        if p.config.mirror == nil, list.contains(where: { !$0.isEmpty }), !showSettings { askMirror = true }
    }

    func refresh() {
        guard let p = project, !movingDestination else { return }
        if p.destinationMissing {
            missingDestination = true
            return
        }
        missingDestination = false
        refreshSubfolders()
        rescan(keep: currentID)
    }

    private func openSubfolder() {
        all = []
        currentID = nil
        image = nil
        rescan(keep: lastPosition[sub() + "|" + bucket])
    }

    private func rescan(keep id: String?) {
        guard let p = project, let s = selectedSub else { all = []; currentID = nil; return }
        scanToken += 1
        let token = scanToken
        if all.isEmpty { loading = true }
        DispatchQueue.global(qos: .userInitiated).async {
            let items = p.scan(sub: s)
            DispatchQueue.main.async {
                guard token == self.scanToken, s == self.selectedSub, p === self.project else { return }
                let oldIndex = self.currentIndex
                self.all = items
                self.loading = false
                let v = self.visible
                if let id, v.contains(where: { $0.id == id }) {
                    self.select(id, showStrip: false, forceReload: true)
                } else if !v.isEmpty {
                    self.select(v[min(oldIndex ?? self.lastIndex[s + "|" + self.bucket] ?? 0, v.count - 1)].id, showStrip: false)
                } else {
                    self.currentID = nil
                    self.image = nil
                }
            }
        }
    }

    private func bucketChanged() {
        let v = visible
        if let id = currentID, v.contains(where: { $0.id == id }) {
            select(id, showStrip: false)
        } else if let saved = lastPosition[sub() + "|" + bucket], v.contains(where: { $0.id == saved }) {
            select(saved, showStrip: false)
        } else if let first = v.first {
            select(first.id, showStrip: false)
        } else {
            currentID = nil
            image = nil
        }
    }

    // MARK: Navigation

    func step(_ delta: Int) {
        let v = visible
        guard !v.isEmpty else { return }
        let i = currentIndex ?? 0
        select(v[min(max(i + delta, 0), v.count - 1)].id, showStrip: true)
    }

    func select(_ id: String, showStrip: Bool, forceReload: Bool = false) {
        let changed = id != currentID
        currentID = id
        lastPosition[sub() + "|" + bucket] = id
        if let i = visible.firstIndex(where: { $0.id == id }) { lastIndex[sub() + "|" + bucket] = i }
        saveState()
        if showStrip { pokeStrip() }
        guard let p = current else { return }
        if changed || image == nil || forceReload { loadImage(p) }
    }

    private func loadImage(_ p: PhotoItem) {
        let v = visible
        let i = v.firstIndex(of: p) ?? 0
        let neighbours = [i, i + 1, i - 1, i + 2, i - 2, i + 3, i - 3].filter { v.indices.contains($0) }.map { v[$0] }
        Images.display.setWanted(Set(neighbours.map(key)))
        Images.full.setWanted([key(p)])
        let k = key(p)

        if let cached = Images.full.cached(k) ?? Images.display.cached(k) ?? Images.thumb.cached(k) {
            image = cached
        } else if currentID != p.id || image == nil {
            image = nil
        }
        guard let u = url(p) else { return }
        if Images.full.cached(k) == nil {
            Images.display.load(key: k, url: u) { [weak self] img in
                guard let self, let img, self.currentID == p.id, self.key(p) == k else { return }
                if self.image == nil || self.image!.width < img.width { self.image = img }
            }
        }
        for n in neighbours.dropFirst() { if let nu = url(n) { Images.display.load(key: key(n), url: nu) } }
    }

    /// When a pinch begins, swap in the full-resolution photo so zooming stays sharp.
    func zoomStarted() {
        guard let p = current, let u = url(p) else { return }
        let k = key(p)
        Images.full.setWanted([k])
        Images.full.load(key: k, url: u) { [weak self] img in
            guard let self, let img, self.currentID == p.id else { return }
            self.image = img
        }
    }

    private func pokeStrip() {
        hideStrip?.cancel()
        var t = Transaction()
        t.disablesAnimations = true
        withTransaction(t) { stripVisible = true }
        let work = DispatchWorkItem { [weak self] in
            withAnimation(.easeInOut(duration: 1.4)) { self?.stripVisible = false }
        }
        hideStrip = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 2, execute: work)
    }

    // MARK: Sorting

    func toggle(_ folderID: String) {
        guard let p = current else { return }
        if apply(folderID, to: p) { undo[sub(), default: []].append((p.id, folderID)) }
    }

    func toggle(at index: Int) {
        guard folders.indices.contains(index) else { return }
        toggle(folders[index].id)
    }

    func undoLast() {
        guard var stack = undo[sub()], let last = stack.popLast() else { flash("Nothing to undo"); return }
        undo[sub()] = stack
        guard let p = all.first(where: { $0.id == last.id }), let f = project?.folder(last.folder) else { return }
        if apply(last.folder, to: p) {
            if visible.contains(where: { $0.id == p.id }) { select(p.id, showStrip: true) }
            flash("Undid \(f.name) on \(p.name)")
        }
    }

    @discardableResult
    private func apply(_ folderID: String, to p: PhotoItem) -> Bool {
        guard let proj = project else { return false }
        let indexBefore = currentIndex
        do {
            let q = try proj.toggle(folderID, p, sub: sub())
            if let i = all.firstIndex(where: { $0.id == p.id }) { all[i] = q }
        } catch {
            flash(error.localizedDescription)
            refresh()
            return false
        }
        // In a sort-folder view an unmarked photo leaves the list: stay at the same spot.
        let v = visible
        if let id = currentID, !v.contains(where: { $0.id == id }) {
            if v.isEmpty { currentID = nil; image = nil }
            else { select(v[min(indexBefore ?? 0, v.count - 1)].id, showStrip: false) }
        }
        return true
    }

    func flash(_ text: String) {
        hideMessage?.cancel()
        withAnimation(.easeOut(duration: 0.15)) { message = text }
        let work = DispatchWorkItem { [weak self] in withAnimation(.easeIn(duration: 0.4)) { self?.message = nil } }
        hideMessage = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 4, execute: work)
    }

    // MARK: Keyboard

    private func installKeys() {
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] e in
            guard let self, !self.isBusyWithDialog else { return e }
            // Let text fields have their keys.
            if NSApp.keyWindow?.firstResponder is NSText { return e }
            let mods = e.modifierFlags.intersection(.deviceIndependentFlagsMask).subtracting([.numericPad, .function, .capsLock])
            let ch = e.charactersIgnoringModifiers?.lowercased() ?? ""
            if mods == .command, ch == "z" { self.undoLast(); return nil }
            guard mods.isEmpty else { return e }
            switch e.keyCode {
            case 123: self.step(-1); return nil          // ←
            case 124: self.step(1); return nil           // →
            case 125, 126: return nil                    // ↑ ↓ do nothing
            default: break
            }
            if e.isARepeat, ch.count == 1 { return nil }
            if ch == "z" { self.undoLast(); return nil }
            if let n = Int(ch), (1...9).contains(n) { self.toggle(at: n - 1); return nil }
            if let f = self.folders.first(where: { $0.key == ch }) { self.toggle(f.id); return nil }
            return e
        }
    }
}

/// One row of the sidebar tree. `path` is the subfolder path ("" for the main folder's own photos).
struct SubRow: Identifiable, Hashable {
    let path: String
    let depth: Int
    let hasChildren: Bool
    var id: String { path }
    var name: String { path.split(separator: "/").last.map(String.init) ?? "" }

    /// Turns the parent-first list of paths into rows, leaving out anything inside a collapsed folder.
    static func rows(_ paths: [String], collapsed: Set<String>) -> [SubRow] {
        paths.compactMap { p in
            let parts = p.split(separator: "/")
            for n in parts.indices.dropLast() where collapsed.contains(parts[0...n].joined(separator: "/")) { return nil }
            let kids = !p.isEmpty && paths.contains { $0.hasPrefix(p + "/") }
            return SubRow(path: p, depth: max(parts.count - 1, 0), hasChildren: kids)
        }
    }
}
