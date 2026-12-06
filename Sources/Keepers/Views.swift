import KeepersCore
import SwiftUI

struct RootView: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        Group {
            if let target = model.setupTarget {
                SetupView(main: target).id(target)
            } else if model.project != nil {
                ContentView()
            } else {
                WelcomeView()
            }
        }
        .sheet(isPresented: $model.showSettings) {
            if let p = model.project { SettingsSheet(project: p).environmentObject(model) }
        }
        .sheet(isPresented: $model.askMirror) {
            MirrorSheet().environmentObject(model).interactiveDismissDisabled()
        }
        .sheet(isPresented: $model.missingDestination) {
            MissingDestinationSheet().environmentObject(model).interactiveDismissDisabled()
        }
    }
}

struct ContentView: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        NavigationSplitView {
            List(selection: $model.selectedSub) {
                Section("Folders") {
                    ForEach(model.sidebarRows) { SubRowView(row: $0) }
                }
            }
            .navigationSplitViewColumnWidth(min: 160, ideal: 200, max: 300)
        } detail: {
            Viewer()
        }
        .navigationTitle(model.selectedSub.map(model.label(forSub:)) ?? "Keepers")
        .navigationSubtitle(subtitle)
        .toolbar {
            ToolbarItem(placement: .principal) { BucketPicker() }
            ToolbarItemGroup(placement: .primaryAction) {
                ForEach(Array(model.folders.enumerated()), id: \.element.id) { i, f in
                    MarkButton(folder: f, index: i)
                }
                Button { model.undoLast() } label: { Label("Undo (Z)", systemImage: "arrow.uturn.backward") }
                    .help("Undo last move (Z)")
                Button { model.showSettings = true } label: { Label("Sorting folders", systemImage: "slider.horizontal.3") }
                    .help("Add or rename sorting folders (⌘,)")
            }
        }
    }

    private var subtitle: String {
        guard let p = model.current, let i = model.currentIndex else { return "" }
        return "\(p.name)  ·  \(i + 1) of \(model.visible.count)"
    }
}

/// A sidebar row: indented by depth; folders with subfolders get an arrow that folds them.
/// Clicking the name opens the folder, clicking the arrow only folds or unfolds it.
struct SubRowView: View {
    @EnvironmentObject var model: AppModel
    let row: SubRow

    var body: some View {
        HStack(spacing: 2) {
            if row.hasChildren {
                Button { model.toggleCollapsed(row.path) } label: {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 9, weight: .bold))
                        .rotationEffect(.degrees(model.collapsed.contains(row.path) ? 0 : 90))
                        .frame(width: 14, height: 18)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .help(model.collapsed.contains(row.path) ? "Show subfolders" : "Hide subfolders")
                .accessibilityLabel(model.collapsed.contains(row.path) ? "Show subfolders" : "Hide subfolders")
            } else {
                Color.clear.frame(width: 14, height: 18)
            }
            Label(row.path.isEmpty ? model.label(forSub: "") : row.name,
                  systemImage: row.path.isEmpty ? "photo.stack" : "folder")
        }
        .padding(.leading, CGFloat(row.depth) * 14)
        .help(model.label(forSub: row.path))
        .tag(Optional(row.path))
    }
}

struct BucketPicker: View {
    @EnvironmentObject var model: AppModel
    var body: some View {
        let picker = Picker("View", selection: $model.bucket) {
            Text("Main  \(model.count(AppModel.mainBucket))").tag(AppModel.mainBucket)
            ForEach(model.folders) { f in
                Text("\(f.name)  \(model.count(f.id))").tag(f.id)
            }
        }
        if model.folders.count <= 3 {
            picker.pickerStyle(.segmented).fixedSize()
        } else {
            picker.pickerStyle(.menu).fixedSize()
        }
    }
}

struct MarkButton: View {
    @EnvironmentObject var model: AppModel
    let folder: SortFolder
    let index: Int

    var body: some View {
        let on = model.current?.isIn(folder.id) ?? false
        let keys = "\(index + 1)" + (folder.key.map { " / \($0.uppercased())" } ?? "")
        Button { model.toggle(folder.id) } label: {
            if model.folders.count <= 2 {
                HStack(spacing: 5) {
                    Image(systemName: on ? "checkmark.circle.fill" : "circle")
                    Text(folder.name)
                    Text(keys).foregroundStyle(.secondary).font(.caption)
                }
                .foregroundStyle(on ? Palette.color(index) : .primary)
            } else {
                // Compact: coloured number badge, filled when the photo is in this folder.
                Text("\(index + 1)")
                    .font(.system(size: 12, weight: .bold, design: .rounded))
                    .foregroundStyle(on ? .black : Palette.color(index))
                    .frame(width: 22, height: 22)
                    .background(on ? Palette.color(index) : .clear, in: RoundedRectangle(cornerRadius: 6))
                    .overlay(RoundedRectangle(cornerRadius: 6).stroke(Palette.color(index), lineWidth: 1.5))
            }
        }
        .disabled(model.current == nil)
        .help(on ? "Move back out of \(folder.name) (\(keys))" : "Move to \(folder.name) (\(keys))")
    }
}

struct Viewer: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if let p = model.current {
                ZoomView(key: model.key(p), image: model.image, onZoomStart: { model.zoomStarted() })
                Tags(photo: p)
            } else {
                EmptyState()
            }
            GeometryReader { g in
                VStack {
                    Spacer()
                    Strip(width: g.size.width).opacity(model.stripVisible ? 1 : 0).allowsHitTesting(model.stripVisible)
                }
                .frame(width: g.size.width, height: g.size.height)
            }
            if let msg = model.message {
                VStack {
                    Text(msg)
                        .font(.callout)
                        .padding(.horizontal, 14).padding(.vertical, 8)
                        .background(.ultraThinMaterial, in: Capsule())
                        .padding(.top, 14)
                    Spacer()
                }
                .transition(.opacity)
            }
        }
    }
}

struct Tags: View {
    @EnvironmentObject var model: AppModel
    let photo: PhotoItem
    var body: some View {
        VStack {
            HStack(spacing: 6) {
                Spacer()
                ForEach(Array(model.folders.enumerated()), id: \.element.id) { i, f in
                    if photo.isIn(f.id) {
                        Text(f.name.uppercased())
                            .font(.system(size: 11, weight: .bold))
                            .kerning(0.8)
                            .foregroundStyle(.black)
                            .padding(.horizontal, 9).padding(.vertical, 4)
                            .background(Palette.color(i), in: Capsule())
                    }
                }
            }
            .padding(14)
            Spacer()
        }
        .allowsHitTesting(false)
    }
}

struct Strip: View {
    @EnvironmentObject var model: AppModel
    let width: CGFloat

    var body: some View {
        let v = model.visible
        // As many thumbnails as fit (each ~76pt), up to 8 on each side.
        let radius = min(8, max(1, Int((width - 40 - 87) / 76 / 2)))
        if let i = model.currentIndex {
            let lo = max(0, i - radius), hi = min(v.count - 1, i + radius)
            let window = Array(v[lo...hi])
            HStack(spacing: 6) {
                ForEach(window) { p in
                    Thumb(photo: p, isCurrent: p.id == model.currentID)
                        .onTapGesture { model.select(p.id, showStrip: true) }
                }
            }
            .padding(8)
            .background(.black.opacity(0.55), in: RoundedRectangle(cornerRadius: 12))
            .padding(.bottom, 16)
            .onAppear { Images.thumb.setWanted(Set(window.map(model.key))) }
            .onChange(of: window.map(\.id)) { Images.thumb.setWanted(Set(window.map(model.key))) }
        }
    }
}

final class ThumbLoader: ObservableObject {
    @Published var img: CGImage?
}

struct Thumb: View {
    @EnvironmentObject var model: AppModel
    let photo: PhotoItem
    let isCurrent: Bool
    @StateObject private var loader = ThumbLoader()

    var body: some View {
        let k = model.key(photo)
        let h: CGFloat = isCurrent ? 62 : 50
        ZStack(alignment: .bottomTrailing) {
            Group {
                if let img = loader.img {
                    Image(decorative: img, scale: 1).resizable().aspectRatio(contentMode: .fill)
                } else {
                    Color.white.opacity(0.08)
                }
            }
            .frame(width: h * 1.4, height: h)
            .clipShape(RoundedRectangle(cornerRadius: 5))
            .overlay(RoundedRectangle(cornerRadius: 5).stroke(.white, lineWidth: isCurrent ? 2 : 0))
            .opacity(isCurrent ? 1 : 0.7)

            HStack(spacing: 3) {
                ForEach(Array(model.folders.enumerated()), id: \.element.id) { i, f in
                    if photo.isIn(f.id) { Circle().fill(Palette.color(i)).frame(width: 8, height: 8) }
                }
            }
            .padding(4)
        }
        .task(id: k) {
            if let c = Images.thumb.cached(k) { loader.img = c; return }
            loader.img = nil
            guard let u = model.url(photo) else { return }
            Images.thumb.addWanted([k])
            let got = await Images.thumb.image(key: k, url: u)
            if !Task.isCancelled { loader.img = got }
        }
    }
}

struct EmptyState: View {
    @EnvironmentObject var model: AppModel
    var body: some View {
        VStack(spacing: 10) {
            if model.loading {
                ProgressView().controlSize(.large)
                Text("Reading photos…").foregroundStyle(.secondary)
            } else if model.bucket == AppModel.mainBucket {
                Image(systemName: "photo.on.rectangle.angled").font(.system(size: 40)).foregroundStyle(.secondary)
                Text("No photos here yet").foregroundStyle(.secondary)
                if let p = model.project {
                    Text("Add photos to \(p.main.path)").font(.callout).foregroundStyle(.tertiary)
                }
            } else {
                let name = model.project?.folder(model.bucket)?.name ?? "this folder"
                Text("Nothing moved to \(name) yet").foregroundStyle(.secondary)
            }
        }
    }
}
