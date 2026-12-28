import Foundation
import Security

/// What the Keychain holds for the signed-in account: its session, the name of its store
/// folder (a session without its store has lost its encryption keys), the key of its
/// message search index (`SearchIndex.newKey`; nil for a session kept before the index), and
/// the pusher this device set (`MatrixAccount.setPusher`), to replace when the push token
/// changes and to delete at Sign Out (nil for none).
public struct StoredSession: Codable, Equatable, Sendable {
    public var session: SavedSession
    public var store: String
    public var searchKey: String?
    public var pusherAppId: String?
    public var pushkey: String?
    /// nil is a session saved before shared stores, whose store was in the app's data.
    public var storeLocation: SessionStoreLocation?

    public init(session: SavedSession, store: String, searchKey: String? = nil, pusherAppId: String? = nil, pushkey: String? = nil,
                storeLocation: SessionStoreLocation? = nil) {
        self.session = session
        self.store = store
        self.searchKey = searchKey
        self.pusherAppId = pusherAppId
        self.pushkey = pushkey
        self.storeLocation = storeLocation
    }
}

/// Keeps one `StoredSession` in the Keychain, readable on this device only and after
/// the first unlock, so a notification extension can read it while the phone is locked.
/// `slot` names the item, so one service can keep more than one (the signed-in session,
/// and one that still has to be signed out on the server).
public struct SessionKeychain: Sendable {
    public var service: String
    public var slot: String
    /// The Keychain group the item is in: nil for the app's own default (its first
    /// `keychain-access-groups` entry, else its application identifier). The notification
    /// extension names the app's (`<team>.<app id>`), which its entitlements list too.
    public var accessGroup: String?

    public init(service: String, slot: String = "session", accessGroup: String? = nil) {
        self.service = service
        self.slot = slot
        self.accessGroup = accessGroup
    }

    private var item: [String: Any] {
        var item: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                   kSecAttrService as String: service,
                                   kSecAttrAccount as String: slot]
        if let accessGroup { item[kSecAttrAccessGroup as String] = accessGroup }
        return item
    }

    public func read() throws -> StoredSession? {
        var query = item
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var data: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &data)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = data as? Data else { throw MatrixCoreError.keychain(status) }
        return try JSONDecoder().decode(StoredSession.self, from: data)
    }

    /// Held for each change of an item: the sdk saves tokens from its own threads.
    private static let changes = NSLock()

    /// The sdk's storage for the app and the notification extension: this item, whose session a
    /// refreshed token of the same account and device replaces.
    public var sessionStorage: SessionStorage {
        SessionStorage(load: { try? read()?.session }, save: { session in
            _ = try? update { stored in
                // the sdk of an account signed out since can save late.
                guard stored.session.userId == session.userId, stored.session.deviceId == session.deviceId else { return false }
                stored.session = session
                return true
            }
        })
    }

    /// Changes the item that is there, unless `change` returns false; true when it changed. It never adds
    /// one: a sign-out between the read and the write, here or in the app's other process, stays signed out.
    @discardableResult
    public func update(_ change: (inout StoredSession) -> Bool) throws -> Bool {
        try Self.changes.withLock {
            guard var stored = try read(), change(&stored) else { return false }
            let status = SecItemUpdate(item as CFDictionary, try values(stored) as CFDictionary)
            if status == errSecItemNotFound { return false }
            guard status == errSecSuccess else { throw MatrixCoreError.keychain(status) }
            return true
        }
    }

    private func values(_ stored: StoredSession) throws -> [String: Any] {
        [kSecValueData as String: try JSONEncoder().encode(stored),
         kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly]
    }

    public func write(_ stored: StoredSession) throws {
        try Self.changes.withLock { try put(stored) }
    }

    private func put(_ stored: StoredSession) throws {
        let values = try values(stored)
        // update in place: a failed write must leave the old session recoverable after a move.
        let updated = SecItemUpdate(item as CFDictionary, values as CFDictionary)
        if updated == errSecSuccess { return }
        guard updated == errSecItemNotFound else { throw MatrixCoreError.keychain(updated) }
        var add = item
        add.merge(values) { _, new in new }
        let status = SecItemAdd(add as CFDictionary, nil)
        guard status == errSecSuccess else { throw MatrixCoreError.keychain(status) }
    }

    public func delete() throws {
        let status = Self.changes.withLock { SecItemDelete(item as CFDictionary) }
        guard status == errSecSuccess || status == errSecItemNotFound else { throw MatrixCoreError.keychain(status) }
    }
}
