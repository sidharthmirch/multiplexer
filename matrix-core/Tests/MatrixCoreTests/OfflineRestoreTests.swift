@testable import MatrixCore
import XCTest

final class OfflineRestoreTests: XCTestCase {
    /// Nothing listens on the session's server, so any request made to restore it fails.
    func testASavedSessionOpensWithoutTheNetworkAndKeepsItsSync() async throws {
        let store = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: store) }
        let saved = SavedSession(userId: "@test:example.org", deviceId: "TEST", homeserverUrl: "http://127.0.0.1:1",
                                 accessToken: "token", refreshToken: nil, oauthData: nil, nativeSlidingSync: true)
        let account = try await MatrixAccount.restore(saved, storeDirectory: store)
        XCTAssertTrue(try account.savedSession().nativeSlidingSync)
    }
}
