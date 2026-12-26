@testable import MatrixCore
import XCTest

/// A first sync that outlasts its caller's wait: the next ask waits for it again, and the list then
/// hears of changes. FRESH DEVICE: only a new `MatrixAccount` has a first sync.
final class SyncStartTests: XCTestCase {
    func testTheListIsLiveAfterAFirstSyncThatTimedOut() async throws {
        let env = ProcessInfo.processInfo.environment
        guard let user = env["MATRIX_TEST_USER"], let password = env["MATRIX_TEST_PASSWORD"], !password.isEmpty else {
            throw XCTSkip("MATRIX_TEST_USER and MATRIX_TEST_PASSWORD are not set")
        }
        let account = try await MatrixAccount.signIn(
            homeserver: env["MATRIX_TEST_HOMESERVER"] ?? "matrix.org", user: user, password: password, deviceName: "Multiplexer test",
            storeDirectory: FileManager.default.temporaryDirectory.appendingPathComponent("matrix-core-\(UUID().uuidString)"))
        let saved = try account.savedSession()
        addTeardownBlock { await Self.signOutTestDevice(account, saved: saved) }

        do {
            _ = try await account.rooms(timeout: -1)
            XCTFail("the first sync was over before it began")
        } catch MatrixCoreError.timedOut {}

        // only the room list's listener gives this order.
        _ = try await account.rooms(timeout: 120)
        let deadline = Date().addingTimeInterval(20)
        while account.rankedRoomIds().isEmpty, Date() < deadline { try await Task.sleep(nanoseconds: 200_000_000) }
        XCTAssertFalse(account.rankedRoomIds().isEmpty, "the list was given with nothing listening to it")
    }

    func testSignOutEndsAStartStillWaiting() async throws {
        let env = ProcessInfo.processInfo.environment
        guard let user = env["MATRIX_TEST_USER"], let password = env["MATRIX_TEST_PASSWORD"], !password.isEmpty else {
            throw XCTSkip("MATRIX_TEST_USER and MATRIX_TEST_PASSWORD are not set")
        }
        let account = try await MatrixAccount.signIn(
            homeserver: env["MATRIX_TEST_HOMESERVER"] ?? "matrix.org", user: user, password: password, deviceName: "Multiplexer test",
            storeDirectory: FileManager.default.temporaryDirectory.appendingPathComponent("matrix-core-\(UUID().uuidString)"))
        let saved = try account.savedSession()
        addTeardownBlock { await Self.signOutTestDevice(account, saved: saved) }

        let waiting = Task { try await account.startSync(timeout: 120) }
        while !account.isStartingSync { try await Task.sleep(nanoseconds: 1_000_000) }
        try await account.signOut()
        XCTAssertFalse(account.isStartingSync)
        do {
            try await waiting.value
            XCTFail("the start outlived the sign-out")
        } catch is CancellationError {}
    }

    func testSignOutRefusesAStartWhileTheSyncStops() async throws {
        let env = ProcessInfo.processInfo.environment
        guard let user = env["MATRIX_TEST_USER"], let password = env["MATRIX_TEST_PASSWORD"], !password.isEmpty else {
            throw XCTSkip("MATRIX_TEST_USER and MATRIX_TEST_PASSWORD are not set")
        }
        let account = try await MatrixAccount.signIn(
            homeserver: env["MATRIX_TEST_HOMESERVER"] ?? "matrix.org", user: user, password: password, deviceName: "Multiplexer test",
            storeDirectory: FileManager.default.temporaryDirectory.appendingPathComponent("matrix-core-\(UUID().uuidString)"))
        let saved = try account.savedSession()
        addTeardownBlock { await Self.signOutTestDevice(account, saved: saved) }

        try await account.startSync(timeout: 120)
        let asked = expectation(description: "asked for a start during sign-out")
        account.afterSyncStop = { [unowned account] in
            do {
                try await account.startSync(timeout: 120)
                XCTFail("sign-out let a new sync start")
            } catch is CancellationError {} catch { XCTFail("\(error)") }
            asked.fulfill()
        }
        try await account.signOut()
        account.afterSyncStop = nil
        await fulfillment(of: [asked], timeout: 1)
        XCTAssertFalse(account.isStartingSync)
        XCTAssertTrue(account.rankedRoomIds().isEmpty, "the signed-out account kept a room list")
    }
}
