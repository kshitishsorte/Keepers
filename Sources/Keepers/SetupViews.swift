import AppKit
import KeepersCore
import SwiftUI

enum Palette {
    static let colors: [Color] = [
        Color(red: 0.96, green: 0.76, blue: 0.36),  // gold
        Color(red: 0.46, green: 0.73, blue: 1.00),  // blue
        Color(red: 0.55, green: 0.86, blue: 0.55),  // green
        Color(red: 0.98, green: 0.55, blue: 0.62),  // pink
        Color(red: 0.74, green: 0.60, blue: 0.98),  // violet
        Color(red: 0.40, green: 0.86, blue: 0.84),  // teal
        Color(red: 0.99, green: 0.62, blue: 0.38),  // orange
        Color(red: 0.88, green: 0.88, blue: 0.50),  // olive
        Color(red: 0.80, green: 0.80, blue: 0.84),  // silver
    ]
    static func color(_ index: Int) -> Color { colors[index % colors.count] }
}

/// Editable folder list shared by setup and settings.
final class FolderDraft: ObservableObject {
    @Published var folders: [SortFolder]
    @Published var mirror = true
    @Published var error: String?
    /// Setup only: where the sorting folders go. nil = next to the main folder.
    @Published var destination: URL?
    init(_ folders: [SortFolder]) { self.folders = folders }
}

struct WelcomeView: View {
    @EnvironmentObject var model: AppModel
    var body: some View {
        VStack(spacing: 18) {
            Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 112, height: 112)
            Text("Keepers").font(.system(size: 34, weight: .semibold))
            Text("Sort photos into folders with one key press.\nPhotos are moved, never copied, so nothing gets duplicated.")
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
            Button("Choose Photo Folder…") { model.chooseFolder() }
                .controlSize(.large)
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .padding(.top, 6)
            if let m = model.message { Text(m).font(.callout).foregroundStyle(.red) }
        }
        .padding(40)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct SetupView: View {
    @EnvironmentObject var model: AppModel
    let main: URL
    @StateObject private var draft = FolderDraft([SortFolder(name: "")])

    var body: some View {
        let subs = Project.subfolderNames(of: main)
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Set up sorting").font(.system(size: 26, weight: .semibold))
                    HStack(spacing: 6) {
                        Image(systemName: "folder.fill").foregroundStyle(.secondary)
                        Text(main.path).font(.callout.monospaced()).lineLimit(1).truncationMode(.middle)
                        Button("Change…") { model.chooseFolder() }.controlSize(.small)
                    }
                }

                if !subs.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("This folder has \(subs.count) subfolder\(subs.count == 1 ? "" : "s")")
                            .font(.headline)
                        Text(subs.prefix(6).joined(separator: ", ") + (subs.count > 6 ? ", …" : ""))
                            .font(.callout).foregroundStyle(.secondary)
                        Picker("", selection: $draft.mirror) {
                            Text("Keep the same subfolders inside each sorting folder").tag(true)
                            Text("Put all sorted photos together in each sorting folder").tag(false)
                        }
                        .pickerStyle(.radioGroup)
                        .labelsHidden()
                        Text(draft.mirror
                             ? "e.g. a photo from “\(subs[0])” goes to Album/\(subs[0])/."
                             : "e.g. a photo from “\(subs[0])” goes straight into Album/. If two photos share a name, the subfolder name is added in front.")
                            .font(.caption).foregroundStyle(.secondary)
                        Text("This can’t be changed later.").font(.caption).foregroundStyle(.secondary)
                    }
                }

                DestinationRow(title: "Where sorted photos go",
                               path: (draft.destination ?? main.deletingLastPathComponent()).path,
                               note: draft.destination == nil ? "Next to your main folder." : nil) {
                    Button("Change…") {
                        if let u = model.pickFolder(message: "Choose where the sorting folders should be made.",
                                                    start: draft.destination ?? main.deletingLastPathComponent()) {
                            if let err = Project.validateDestination(u, main: main, folders: draft.folders) {
                                draft.error = err
                            } else {
                                draft.error = nil
                                draft.destination = u.standardizedFileURL == main.deletingLastPathComponent().standardizedFileURL ? nil : u
                            }
                        }
                    }
                    if draft.destination != nil { Button("Use Default") { draft.destination = nil } }
                }

                FolderEditor(draft: draft, parent: draft.destination ?? main.deletingLastPathComponent(), project: nil)

                if let e = draft.error { Text(e).foregroundStyle(.red).font(.callout) }

                HStack {
                    Button("Cancel") { model.cancelSetup() }
                    Spacer()
                    Button("Start Sorting") { start(hasSubs: !subs.isEmpty) }
                        .buttonStyle(.borderedProminent)
                        .keyboardShortcut(.defaultAction)
                }
            }
            .padding(36)
            .frame(maxWidth: 580)
            .frame(maxWidth: .infinity)
        }
    }

    private func start(hasSubs: Bool) {
        do {
            try model.finishSetup(main: main, mirror: hasSubs ? draft.mirror : nil, folders: draft.folders,
                                  destination: draft.destination)
        } catch {
            draft.error = error.localizedDescription
        }
    }
}

/// Rows of sorting folders: number key, name, optional letter key.
struct FolderEditor: View {
    @ObservedObject var draft: FolderDraft
    let parent: URL
    /// Set when editing an existing project: lets us block removing folders that still hold photos.
    let project: Project?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Sorting folders").font(.headline)
            Text("Made inside \(parent.path). Press a folder’s number (or its letter) to move the photo there; press it again to move it back.")
                .font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: 10) {
                Text("Key").frame(width: 34)
                Text("Folder name").frame(maxWidth: .infinity, alignment: .leading)
                Text("Letter").frame(width: 54)
                Spacer().frame(width: 24)
            }
            .font(.caption).foregroundStyle(.secondary)

            ForEach(Array(draft.folders.enumerated()), id: \.element.id) { i, f in
                HStack(spacing: 10) {
                    Text("\(i + 1)")
                        .font(.system(.body, design: .rounded).weight(.bold))
                        .foregroundStyle(.black)
                        .frame(width: 26, height: 26)
                        .background(Palette.color(i), in: RoundedRectangle(cornerRadius: 6))
                        .frame(width: 34)
                    TextField("e.g. \(Self.examples[i % Self.examples.count])", text: nameBinding(f.id))
                        .textFieldStyle(.roundedBorder)
                    TextField("–", text: keyBinding(f.id))
                        .textFieldStyle(.roundedBorder)
                        .multilineTextAlignment(.center)
                        .frame(width: 54)
                    Button { remove(f) } label: { Image(systemName: "minus.circle.fill") }
                        .buttonStyle(.borderless)
                        .foregroundStyle(.secondary)
                        .disabled(!canRemove(f))
                        .help(canRemove(f) ? "Remove" : "Has photos in it, or it’s the only folder")
                        .frame(width: 24)
                }
            }

            Button {
                draft.folders.append(SortFolder(name: ""))
            } label: { Label("Add folder", systemImage: "plus") }
                .disabled(draft.folders.count >= Project.maxFolders)
        }
    }

    static let examples = ["Album", "Frame", "Share", "Edit", "Print", "Favourites", "Family", "Friends", "Maybe"]

    private func canRemove(_ f: SortFolder) -> Bool {
        guard draft.folders.count > 1 else { return false }
        guard let p = project, p.folder(f.id) != nil else { return true }   // new, not on disk yet
        return p.isEmpty(p.folder(f.id)!)
    }

    private func remove(_ f: SortFolder) { draft.folders.removeAll { $0.id == f.id } }

    private func nameBinding(_ id: String) -> Binding<String> {
        Binding(get: { draft.folders.first { $0.id == id }?.name ?? "" },
                set: { v in if let i = draft.folders.firstIndex(where: { $0.id == id }) { draft.folders[i].name = v } })
    }

    private func keyBinding(_ id: String) -> Binding<String> {
        Binding(get: { (draft.folders.first { $0.id == id }?.key ?? "").uppercased() },
                set: { v in
                    guard let i = draft.folders.firstIndex(where: { $0.id == id }) else { return }
                    let letter = v.lowercased().filter { $0.isLetter && $0.isASCII }.suffix(1)
                    draft.folders[i].key = letter.isEmpty ? nil : String(letter)
                })
    }
}

struct SettingsSheet: View {
    @EnvironmentObject var model: AppModel
    @StateObject private var draft: FolderDraft
    let project: Project

    init(project: Project) {
        self.project = project
        _draft = StateObject(wrappedValue: FolderDraft(project.folders))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("Sorting folders").font(.title2.weight(.semibold))
            HStack(spacing: 6) {
                Image(systemName: "folder.fill").foregroundStyle(.secondary)
                Text(project.main.path).font(.callout.monospaced()).lineLimit(1).truncationMode(.middle)
            }
            if let m = project.config.mirror {
                Text(m ? "Sorting folders keep the same subfolders as the main folder."
                       : "Sorted photos go straight into each sorting folder (no subfolders).")
                    .font(.caption).foregroundStyle(.secondary)
            }
            DestinationRow(title: "Where sorted photos are", path: project.destination.path,
                           note: model.movingDestination ? "Moving photos… Please don’t quit Keepers." : nil) {
                Button("Move…") { moveDestination() }.disabled(model.movingDestination)
            }
            FolderEditor(draft: draft, parent: project.destination, project: project)
            Text("Renaming a folder here renames it on disk. A folder can only be removed once it’s empty.")
                .font(.caption).foregroundStyle(.secondary)
            if let e = draft.error { Text(e).foregroundStyle(.red).font(.callout) }
            HStack {
                Button("Cancel") { model.showSettings = false }.keyboardShortcut(.cancelAction)
                    .disabled(model.movingDestination)
                Spacer()
                Button("Save") {
                    do {
                        try model.saveFolders(draft.folders)
                        model.showSettings = false
                    } catch {
                        draft.error = error.localizedDescription
                    }
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(model.movingDestination)
            }
        }
        .padding(28)
        .frame(width: 560)
    }

    private func moveDestination() {
        guard let u = model.pickFolder(message: "Choose where the sorting folders should move to.",
                                       prompt: "Move Here", start: project.destination) else { return }
        if let err = Project.validateDestination(u, main: project.main, folders: project.folders) {
            draft.error = err
            return
        }
        let names = project.folders.map(\.name).joined(separator: ", ")
        let alert = NSAlert()
        alert.messageText = "Move sorting folders to “\(u.lastPathComponent)”?"
        alert.informativeText = "\(names) and every photo in them will move to \(u.path). Moving to another drive copies the photos first, which can take a while."
        alert.addButton(withTitle: "Move")
        alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        draft.error = nil
        model.moveDestination(to: u) { error in draft.error = error?.localizedDescription }
    }
}

/// "Where sorted photos go: <path> [buttons]".
struct DestinationRow<Buttons: View>: View {
    let title: String
    let path: String
    let note: String?
    @ViewBuilder let buttons: () -> Buttons

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.headline)
            HStack(spacing: 6) {
                Image(systemName: "folder.fill").foregroundStyle(.secondary)
                Text(path).font(.callout.monospaced()).lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 8)
                buttons().controlSize(.small)
            }
            if let note { Text(note).font(.caption).foregroundStyle(.secondary) }
        }
    }
}

/// Shown when the folder holding the sorting folders can't be found.
struct MissingDestinationSheet: View {
    @EnvironmentObject var model: AppModel
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Can’t find your sorted photos").font(.title3.weight(.semibold))
            Text("The sorting folders (\(model.folders.map(\.name).joined(separator: ", "))) should be in:")
                .foregroundStyle(.secondary)
            Text(model.project?.destinationText ?? "").font(.callout.monospaced())
                .textSelection(.enabled)
            Text("Plug the drive back in, or show Keepers where the folder is now. Nothing is moved until then.")
                .font(.caption).foregroundStyle(.secondary)
            HStack {
                Button("Open Another Folder…") { model.missingDestination = false; model.chooseFolderAfterMissing() }
                Spacer()
                Button("Try Again") { model.refresh() }
                Button("Locate…") { model.locateDestination() }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(26)
        .frame(width: 480)
    }
}

/// Asked once, when subfolders appear in a project that started without any.
struct MirrorSheet: View {
    @EnvironmentObject var model: AppModel
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Your main folder now has subfolders").font(.title3.weight(.semibold))
            Text("How should sorted photos be organised? This can’t be changed later.")
                .foregroundStyle(.secondary)
            Button {
                model.answerMirror(true)
            } label: {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Keep the same subfolders").font(.headline)
                    Text("e.g. Album/Reception/photo.jpg").font(.caption).foregroundStyle(.secondary)
                }.frame(maxWidth: .infinity, alignment: .leading).padding(6)
            }
            Button {
                model.answerMirror(false)
            } label: {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Put all sorted photos together").font(.headline)
                    Text("e.g. Album/photo.jpg (subfolder name added only if names clash)")
                        .font(.caption).foregroundStyle(.secondary)
                }.frame(maxWidth: .infinity, alignment: .leading).padding(6)
            }
        }
        .padding(26)
        .frame(width: 440)
    }
}
