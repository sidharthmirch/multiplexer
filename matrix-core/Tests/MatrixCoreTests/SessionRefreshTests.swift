@testable import MatrixCore
import XCTest

/// The saves of a refreshed token, against the Keychain itself.
final class SessionRefreshTests: XCTestCase {
    private let keychain = SessionKeychain(service: "mux-test-\(UUID().uuidString)")

    override func setUpWithError() throws {
        do { try keychain.write(stored("first")) } catch MatrixCoreError.keychain(errSecMissingEntitlement) {
            throw XCTSkip("this test process has no Keychain")
        }
    }

    override func tearDownWithError() throws { try? keychain.delete() }

    func testARefreshedTokenReplacesTheSameDevicesSession() throws {
        keychain.sessionStorage.save(stored("refreshed").session)
        XCTAssertEqual(try keychain.read(), stored("refreshed"))
    }

    func testALateSaveLeavesAnotherSessionAlone() throws {
        for next in [stored("next", user: "@b"), stored("next", device: "B")] {
            try keychain.write(next)
            keychain.sessionStorage.save(stored("late").session)
            XCTAssertEqual(try keychain.read(), next)
        }
    }

    /// The other process (the app, or the notification extension) signs out between the read and the write.
    func testASaveUnderWayWhenTheItemGoesDoesNotBringItBack() throws {
        try keychain.update { _ in
            SecItemDelete([kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: keychain.service] as CFDictionary)
            return true
        }
        XCTAssertNil(try keychain.read())
    }

    func testASignOutAndSignInWaitForASaveUnderWay() throws {
        let done = DispatchSemaphore(value: 0), next = stored("next", user: "@b")
        try keychain.update { _ in
            DispatchQueue.global().async { [keychain] in
                try? keychain.delete()
                try? keychain.write(next)
                done.signal()
            }
            XCTAssertEqual(done.wait(timeout: .now() + 0.2), .timedOut)
            return true
        }
        XCTAssertEqual(done.wait(timeout: .now() + 10), .success)
        XCTAssertEqual(try keychain.read(), next)
    }

    private func stored(_ token: String, user: String = "@a", device: String = "A") -> StoredSession {
        StoredSession(session: SavedSession(userId: user, deviceId: device, homeserverUrl: "https://example.org",
                                            accessToken: token, refreshToken: nil, oauthData: nil, nativeSlidingSync: true),
                      store: "store")
    }
}
