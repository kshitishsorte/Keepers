import CryptoKit
import Foundation
import KeepersCore
import Security

/// Keeps the saved sorting position where other apps can't casually read or change it.
///
/// - The state is encrypted and signed (AES-GCM) with a random key that lives in the login Keychain, not next to the file.
/// - The file is in Keepers' own Application Support folder, readable only by this user (0700 folder, 0600 file).
/// - A file that was edited, copied from another folder, or encrypted with another key is ignored: Keepers starts fresh.
///
/// Limits: this stops other programs reading or forging the position. It can't stop a program running as the same
/// user from deleting the file (you'd lose your place, never your photos), and macOS can't make a file truly
/// un-overwritable by its own user. If the Keychain says no, the position just isn't saved.
final class StateVault {
    static let shared = StateVault()
    private let queue = DispatchQueue(label: "keepers.state")
    private var cachedKey: SymmetricKey?
    private let service = "Keepers saved sorting position"
    private let account = "state-key"

    private var dir: URL? {
        guard let base = try? FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                                     appropriateFor: nil, create: true) else { return nil }
        let d = base.appendingPathComponent("Keepers", isDirectory: true)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true,
                                                 attributes: [.posixPermissions: 0o700])
        try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: d.path)
        return d
    }

    private func file(for folder: String) -> URL? {
        let name = SHA256.hash(data: Data(folder.utf8)).map { String(format: "%02x", $0) }.joined()
        return dir?.appendingPathComponent("state-\(name.prefix(32)).bin")
    }

    /// The key from the Keychain, made the first time. nil if the Keychain refuses.
    private func key() -> SymmetricKey? {
        if let k = cachedKey { return k }
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
                                kSecAttrAccount as String: account, kSecReturnData as String: true,
                                kSecMatchLimit as String: kSecMatchLimitOne]
        var out: CFTypeRef?
        let status = SecItemCopyMatching(q as CFDictionary, &out)
        if status == errSecSuccess, let d = out as? Data, d.count == 32 {
            cachedKey = SymmetricKey(data: d)
        } else if status == errSecItemNotFound || status == errSecSuccess {
            // First run (or an unusable key): make a new one. Old files then fail to open and are ignored.
            let k = SealedState.newKey()
            let data = k.withUnsafeBytes { Data($0) }
            SecItemDelete([kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
                           kSecAttrAccount as String: account] as CFDictionary)
            let add: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
                                      kSecAttrAccount as String: account, kSecValueData as String: data,
                                      kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly]
            if SecItemAdd(add as CFDictionary, nil) == errSecSuccess { cachedKey = k }
        }
        return cachedKey
    }

    func load(folder: String) -> SavedState? {
        queue.sync {
            guard let url = file(for: folder), let blob = try? Data(contentsOf: url), let k = key() else { return nil }
            return SealedState.open(blob, key: k, folder: folder)
        }
    }

    /// Writes in the background. `flush()` waits for pending writes (used when the app quits).
    func save(_ state: SavedState, folder: String) {
        queue.async {
            guard let url = self.file(for: folder), let k = self.key(),
                  let blob = try? SealedState.seal(state, key: k, folder: folder) else { return }
            try? blob.write(to: url, options: .atomic)
            try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        }
    }

    func flush() { queue.sync {} }
}
