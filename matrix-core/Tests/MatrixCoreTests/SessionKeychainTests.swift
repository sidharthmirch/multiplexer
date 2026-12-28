@testable import MatrixCore
import Security
import XCTest

/// Changes of the kept session (`SessionKeychain.update`). The Simulator's test process has no Keychain
/// entitlement, so the two-thread tests keep the item in memory; the Mac's uses the real Keychain.
final class SessionKeychainTests: XCTestCase {
    private final class Item: @unchecked Sendable {
        private let lock = NSLock()
        private var stored: StoredSession? = StoredSession(
            session: SavedSession(userId: "@test:example.invalid", deviceId: "test-device", homeserverUrl: "https://example.invalid",
                                  accessToken: "old-access", refreshToken: "old-refresh", oauthData: nil, nativeSlidingSync: true),
            store: "store")
        func read() -> StoredSession? { lock.withLock { stored } }
        func write(_ value: StoredSession) { lock.withLock { stored = value } }
        func update(_ change: (inout StoredSession) -> Bool) throws -> Bool {
            try SessionKeychain.update(read: read, write: { write($0); return true }, change)
        }
    }

    /// The sdk saves a refreshed token between the read and the write of a push registration.
    func testARefreshedTokenSurvivesAPushRegistration() throws {
        let item = Item(), saved = DispatchSemaphore(value: 0)
        XCTAssertTrue(try item.update { stored in
            DispatchQueue.global().async {
                _ = try? item.update { refreshed in
                    refreshed.session.accessToken = "new-access"
                    refreshed.session.refreshToken = "new-refresh"
                    return true
                }
                saved.signal()
            }
            // without the lock the save ends here, and the write below puts the old token back.
            XCTAssertEqual(saved.wait(timeout: .now() + 0.5), .timedOut)
            stored.pushkey = "key"
            stored.pusherAppId = "app"
            return true
        })
        XCTAssertEqual(saved.wait(timeout: .now() + 10), .success)
        XCTAssertEqual(item.read()?.session.accessToken, "new-access")
        XCTAssertEqual(item.read()?.session.refreshToken, "new-refresh")
        XCTAssertEqual(item.read()?.pushkey, "key")
        XCTAssertEqual(item.read()?.pusherAppId, "app")
    }

    func testARefusedChangeWritesNothing() throws {
        let item = Item(), before = item.read()
        XCTAssertFalse(try item.update { stored in
            stored.store = "other"
            return false
        })
        XCTAssertEqual(item.read(), before)
    }

    #if os(macOS)
    /// Another process (the app, under its notification extension) signs out: before an update, or
    /// between its read and its write. Neither may bring the item back.
    func testAnUpdateAfterADeleteDoesNotRecreateTheItem() throws {
        let service = "mux.test.session.\(UUID().uuidString)"
        let keychain = SessionKeychain(service: service)
        defer { try? keychain.delete() }
        let stored = StoredSession(
            session: SavedSession(userId: "@test:example.invalid", deviceId: "test-device", homeserverUrl: "https://example.invalid",
                                  accessToken: "access", refreshToken: nil, oauthData: nil, nativeSlidingSync: true),
            store: "store")
        try keychain.write(stored)
        XCTAssertTrue(try keychain.update { $0.pushkey = "key"; return true })
        XCTAssertEqual(try keychain.read()?.pushkey, "key")

        try keychain.delete()
        XCTAssertFalse(try keychain.update { _ in true })
        XCTAssertNil(try keychain.read())

        try keychain.write(stored)
        XCTAssertFalse(try keychain.update { _ in
            // not `keychain.delete()`, which waits for this update: another process holds no lock of ours.
            XCTAssertEqual(SecItemDelete([kSecClass: kSecClassGenericPassword, kSecAttrService: service] as CFDictionary),
                           errSecSuccess)
            return true
        })
        XCTAssertNil(try keychain.read(), "the update brought a signed-out session back")
    }
    #endif
}
