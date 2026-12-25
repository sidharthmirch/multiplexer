@testable import MatrixCore
import XCTest

/// Changes of the kept session from two threads at once (`SessionKeychain.update`). The test process
/// has no Keychain entitlement, so the item is kept in memory.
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
            try SessionKeychain.update(read: read, write: write, change)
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
}
