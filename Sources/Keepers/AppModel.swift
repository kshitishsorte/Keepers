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

    @Published var subfolders: [String] = []
    @Published var selectedSub: String? { didSet { if oldValue != selectedSub { openSubfolder() } } }
    @Published var bucket: String = AppModel.mainBucket { didSet { if oldValue != bucket { bucketChanged() } } }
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
    private var keyMonitor: Any?

    init() {
        installKeys()
        NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification,
                                               object: nil, queue: .main) { [weak self] _ in self?.refresh() }
        let env = ProcessInfo.processInfo.environment["KEEPERS_FOLDER"]
        if let path = env ?? UserDefaults.standard.string(forKey: "lastFolder") {
            open(URL(fileURLWithPath: path, isDirectory: true), remember: env == nil)
        }
    }

    // MARK: Project

    var folders: [SortFolder] { project?.folders ?? [] }
    var isBusyWithDialog: Bool { setupTarget != nil || showSettings || askMirror || project == nil }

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

    func finishSetup(main: URL, mirror: Bool?, folders: [SortFolder]) throws {
        let p = try Project.create(main: main, mirror: mirror, folders: folders)
        setupTarget = nil
        activate(p, remember: true)
    }

    func cancelSetup() { setupTarget = nil }

    private func activate(_ p: Project, remember: Bool) {
        if remember { UserDefaults.standard.set(p.main.path, forKey: "lastFolder") }
        project = p
        undo = [:]
        lastPosition = [:]
        all = []
        currentID = nil
        image = nil
        selectedSub = nil
        bucket = Self.mainBucket
        refreshSubfolders()
        openSubfolder()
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

    func label(forSub s: String) -> String { s.isEmpty ? (project?.name ?? "Photos") : s }

    // MARK: Loading

    func refreshSubfolders() {
        guard let p = project else { subfolders = []; return }
        let list = p.subfolders()
        subfolders = list
        if selectedSub == nil || !list.contains(selectedSub!) { selectedSub = list.first }
        if p.config.mirror == nil, list.contains(where: { !$0.isEmpty }), !showSettings { askMirror = true }
    }

    func refresh() {
        guard project != nil else { return }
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
                    self.select(v[min(oldIndex ?? 0, v.count - 1)].id, showStrip: false)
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
