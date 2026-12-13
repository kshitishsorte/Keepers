import SwiftUI

@main
struct KeepersApp: App {
    @StateObject private var model = AppModel()
    @StateObject private var shield = CaptureShield()

    var body: some Scene {
        Window("Keepers", id: "main") {
            RootView()
                .environmentObject(model)
                .preferredColorScheme(.dark)
                .frame(minWidth: 820, minHeight: 540)
        }
        .windowToolbarStyle(.unified)
        .commands {
            CommandGroup(replacing: .undoRedo) {}
            CommandGroup(replacing: .newItem) {
                Button("Open Photo Folder…") { model.chooseFolder() }.keyboardShortcut("o")
                Button("Refresh") { model.refresh() }.keyboardShortcut("r")
            }
            CommandGroup(replacing: .appSettings) {
                Button("Sorting Folders…") { model.showSettings = true }
                    .keyboardShortcut(",")
                    .disabled(model.project == nil)
                Divider()
                Toggle("Hide Keepers from Screen Capture", isOn: $shield.hidden)
            }
        }
    }
}
