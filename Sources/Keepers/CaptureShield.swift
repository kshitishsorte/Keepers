import AppKit

/// Keeps other apps from recording or screenshotting Keepers' windows.
///
/// Every window Keepers shows (the main window, sheets, the folder picker) gets `sharingType = .none`,
/// which tells macOS to leave it out of screenshots, screen recordings and screen sharing made by other apps.
/// On by default; the user can turn it off (Keepers menu) to take their own screenshots.
///
/// Limit: on macOS 15.4 and later, apps that record with ScreenCaptureKit can still see windows marked this way,
/// so this is best effort on a Mac.
final class CaptureShield: ObservableObject {
    static let defaultsKey = "allowScreenCapture"

    /// True when Keepers' windows are hidden from other apps' screen capture.
    @Published var hidden: Bool {
        didSet {
            UserDefaults.standard.set(!hidden, forKey: Self.defaultsKey)
            applyToAll()
        }
    }

    private var observers: [NSObjectProtocol] = []

    init(defaults: UserDefaults = .standard) {
        hidden = !defaults.bool(forKey: Self.defaultsKey)   // missing key = protected
        // New windows (sheets, open panels) are covered as soon as they show up.
        for name in [NSWindow.didBecomeKeyNotification, NSWindow.didBecomeMainNotification, NSWindow.didUpdateNotification] {
            observers.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] note in
                if let w = note.object as? NSWindow { self?.apply(to: w) }
            })
        }
        DispatchQueue.main.async { [weak self] in self?.applyToAll() }
    }

    deinit { observers.forEach { NotificationCenter.default.removeObserver($0) } }

    func applyToAll() { NSApp?.windows.forEach(apply) }

    private func apply(to window: NSWindow) {
        let wanted: NSWindow.SharingType = hidden ? .none : .readOnly
        if window.sharingType != wanted { window.sharingType = wanted }
    }
}
