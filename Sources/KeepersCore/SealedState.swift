import CryptoKit
import Foundation

/// Where the user was in the sorting: the folder, the bucket, the photo (and its place in the list) in each, and the
/// sidebar folders that were collapsed. Everything needed to reopen on the same photo.
public struct SavedState: Codable, Equatable {
    public var sub: String
    public var bucket: String
    /// "<sub>|<bucket>" -> the photo that was open there.
    public var positions: [String: String]
    /// "<sub>|<bucket>" -> that photo's place in the list, used when the photo itself has moved or been deleted.
    public var indices: [String: Int]
    public var collapsed: [String]

    public init(sub: String, bucket: String, positions: [String: String], indices: [String: Int], collapsed: [String]) {
        self.sub = sub; self.bucket = bucket; self.positions = positions; self.indices = indices; self.collapsed = collapsed
    }
}

/// Encrypts and signs saved state so another program can't read it or change it without Keepers noticing.
/// The blob is bound to one photo folder (its path is authenticated), so a copy can't be used for another folder.
public enum SealedState {
    static let magic = Data("KPS1".utf8)

    public static func newKey() -> SymmetricKey { SymmetricKey(size: .bits256) }

    public static func seal(_ state: SavedState, key: SymmetricKey, folder: String) throws -> Data {
        let plain = try JSONEncoder().encode(state)
        let box = try AES.GCM.seal(plain, using: key, authenticating: Data(folder.utf8))
        return magic + box.combined!
    }

    /// nil if the blob is damaged, was changed, was made with another key, or belongs to another folder.
    public static func open(_ blob: Data, key: SymmetricKey, folder: String) -> SavedState? {
        guard blob.starts(with: magic) else { return nil }
        guard let box = try? AES.GCM.SealedBox(combined: blob.dropFirst(magic.count)),
              let plain = try? AES.GCM.open(box, using: key, authenticating: Data(folder.utf8)) else { return nil }
        return try? JSONDecoder().decode(SavedState.self, from: plain)
    }
}
