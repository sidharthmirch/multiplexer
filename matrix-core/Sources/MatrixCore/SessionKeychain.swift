import Darwin
import Foundation
import Security

public struct StoredWebPusher: Codable, Equatable, Sendable {
    public let pushkey: String
    public var registered: Bool

    public init(pushkey: String, registered: Bool) {
        self.pushkey = pushkey
        self.registered = registered
    }
}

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
    public var webPusher: StoredWebPusher?
    /// nil is a session saved before shared stores, whose store was in the app's data.
    public var storeLocation: SessionStoreLocation?
    public var fallbackHomeserver: String?
    /// Changes on every published move, including a move back to an earlier address.
    public var homeserverRevision: UUID?

    public init(session: SavedSession, store: String, searchKey: String? = nil, pusherAppId: String? = nil, pushkey: String? = nil,
                storeLocation: SessionStoreLocation? = nil) {
        self.session = session
        self.store = store
        self.searchKey = searchKey
        self.pusherAppId = pusherAppId
        self.pushkey = pushkey
        self.storeLocation = storeLocation
    }

    public func usesSameRoute(as other: StoredSession) -> Bool {
        store == other.store && homeserverRevision == other.homeserverRevision
            && session.userId == other.session.userId && session.deviceId == other.session.deviceId
            && session.homeserverUrl == other.session.homeserverUrl
    }

    func moving(to change: HomeserverDiscovery.Change) -> StoredSession {
        var next = self
        next.session.homeserverUrl = change.address
        next.fallbackHomeserver = change.fallback
        next.homeserverRevision = UUID()
        return next
    }

    /// An intervening token refresh invalidates the whoami proof. Preserve other updates,
    /// such as an APNs token registered while discovery was in progress.
    mutating func publishHomeserver(_ next: StoredSession, replacing expected: StoredSession) -> Bool {
        guard usesSameRoute(as: expected), session == expected.session else { return false }
        session.homeserverUrl = next.session.homeserverUrl
        fallbackHomeserver = next.fallbackHomeserver
        homeserverRevision = next.homeserverRevision
        return true
    }
}

/// Keeps one `StoredSession` in the Keychain, readable on this device only and after
/// the first unlock, so a notification extension can read it while the phone is locked.
/// `slot` names the item, so one service can keep more than one (the signed-in session,
/// and each one that still has to be signed out on the server).
public struct SessionKeychain: Sendable {
    public var service: String
    public var slot: String
    /// The Keychain group the item is in: nil for the app's own default (its first
    /// `keychain-access-groups` entry, else its application identifier). The notification
    /// extension names the app's (`<team>.<app id>`), which its entitlements list too.
    public var accessGroup: String?
    private let writeLock: URL?

    public init(service: String, slot: String = "session", accessGroup: String? = nil, sharedContainer: URL? = nil) {
        self.service = service
        self.slot = slot
        self.accessGroup = accessGroup
        writeLock = sharedContainer?.appendingPathComponent("matrix-session.lock")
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

    /// This service's items whose slot begins with `prefix`, each to read or delete by itself.
    public func items(prefix: String) throws -> [SessionKeychain] {
        var query = item
        query[kSecAttrAccount as String] = nil
        query[kSecReturnAttributes as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitAll
        var found: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &found)
        if status == errSecItemNotFound { return [] }
        guard status == errSecSuccess, let found = found as? [[String: Any]] else { throw MatrixCoreError.keychain(status) }
        return found.compactMap { $0[kSecAttrAccount as String] as? String }.filter { $0.hasPrefix(prefix) }
            .map { SessionKeychain(service: service, slot: $0, accessGroup: accessGroup) }
    }

    public func write(_ stored: StoredSession) throws {
        try Self.withWriteLock(writeLock) { try put(stored) }
    }

    /// Serialize changes to the item with the notification extension when sharing a container.
    /// An update never creates an item that disappeared since the read.
    /// `change` returns false to skip the write and must not use the Keychain itself.
    @discardableResult
    public func update(_ change: (inout StoredSession) throws -> Bool) throws -> Bool {
        try Self.update(read: read, write: replace, lockFile: writeLock, change)
    }

    /// Keeps a token the sdk refreshed, over the kept session of its own account and device only: the sdk
    /// of an account signed out since can save late. False when nothing was written.
    @discardableResult
    public func save(_ session: SavedSession) throws -> Bool {
        try update { stored in
            guard stored.session.userId == session.userId, stored.session.deviceId == session.deviceId else { return false }
            stored.session = session
            return true
        }
    }

    /// Bind SDK token callbacks to the store and route that created the client. An extension
    /// finishing an older request cannot write its address or credentials over a published move.
    func storage(store: String, revision: UUID?, preparing: (next: SavedSession, old: StoredSession)? = nil) -> SessionStorage {
        SessionStorage(load: {
            guard let stored = try? self.read(), stored.store == store else { return nil }
            if stored.homeserverRevision == revision { return stored.session }
            guard let preparing, stored.usesSameRoute(as: preparing.old), stored.session == preparing.old.session else { return nil }
            return preparing.next
        }, save: { session in
            _ = try? self.update { stored in
                guard stored.store == store, stored.homeserverRevision == revision,
                      stored.session.userId == session.userId, stored.session.deviceId == session.deviceId else { return false }
                stored.session.accessToken = session.accessToken
                stored.session.refreshToken = session.refreshToken
                stored.session.oauthData = session.oauthData
                return true
            }
        })
    }

    /// The one publication point. An intervening token refresh invalidates the whoami proof.
    func publishHomeserver(_ route: StoredSession, replacing expected: StoredSession) throws -> Bool {
        try update { $0.publishHomeserver(route, replacing: expected) }
    }

    /// Held for each change of an item.
    private static let changes = NSLock()

    private static func withWriteLock<T>(_ lockFile: URL?, _ change: () throws -> T) throws -> T {
        try changes.withLock {
            guard let lockFile else { return try change() }
            let fd = Darwin.open(lockFile.path, O_CREAT | O_RDWR | O_CLOEXEC | O_NOFOLLOW, mode_t(S_IRUSR | S_IWUSR))
            guard fd >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
            defer { _ = Darwin.close(fd) }
            while flock(fd, LOCK_EX) != 0 {
                if errno != EINTR { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
            }
            return try change()
        }
    }

    /// `update` on any storage, so that a test needs no Keychain. `write` returns false when nothing was there to replace.
    static func update(read: () throws -> StoredSession?, write: (StoredSession) throws -> Bool, lockFile: URL? = nil,
                       _ change: (inout StoredSession) throws -> Bool) throws -> Bool {
        try withWriteLock(lockFile) {
            guard var stored = try read(), try change(&stored) else { return false }
            return try write(stored)
        }
    }

    private func values(_ stored: StoredSession) throws -> [String: Any] {
        [kSecValueData as String: try JSONEncoder().encode(stored),
         kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly]
    }

    /// Changes the item in place, never adds it: false when there is none.
    private func replace(_ stored: StoredSession) throws -> Bool {
        // update in place: a failed write must leave the old session recoverable after a move.
        let status = SecItemUpdate(item as CFDictionary, try values(stored) as CFDictionary)
        if status == errSecItemNotFound { return false }
        guard status == errSecSuccess else { throw MatrixCoreError.keychain(status) }
        return true
    }

    private func put(_ stored: StoredSession) throws {
        if try replace(stored) { return }
        var add = item
        add.merge(try values(stored)) { _, new in new }
        let status = SecItemAdd(add as CFDictionary, nil)
        guard status == errSecSuccess else { throw MatrixCoreError.keychain(status) }
    }

    public func delete() throws {
        // a change under way ends first, so its write does not bring the item back.
        let status = try Self.withWriteLock(writeLock) { SecItemDelete(item as CFDictionary) }
        guard status == errSecSuccess || status == errSecItemNotFound else { throw MatrixCoreError.keychain(status) }
    }
}
