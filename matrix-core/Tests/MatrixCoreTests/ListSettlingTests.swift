@testable import MatrixCore
import MatrixRustSDK
import XCTest

/// What waits until the chat list has settled after a start. On a fake SDK.
final class ListSettlingTests: XCTestCase {
    override class func setUp() { URLProtocol.registerClass(FakeHomeserver.self) }
    override class func tearDown() { URLProtocol.unregisterClass(FakeHomeserver.self) }

    /// The sdk says `running` before the list's later pages are in, and its backfill takes only the chats it
    /// finds as it starts.
    func testTheSearchBackfillWaitsForTheListsLastPages() async throws {
        let (account, client, service) = try listing(2, known: 1)
        try await account.startSync(timeout: 2)
        try await Task.sleep(for: .milliseconds(700))
        XCTAssertEqual(client.backfills, 0, "the search backfill began while chats were on their way")
        client.knownRooms.append(FakeRoom("!b"))
        // the pages end, but the list still changes.
        for _ in 0..<5 {
            service.listener?.onUpdate(roomEntriesUpdate: [])
            try await Task.sleep(for: .milliseconds(300))
        }
        XCTAssertEqual(client.backfills, 0, "the search backfill began while the list still changed")
        try await waitFor(5, "the search backfill") { client.backfills == 1 }
        // back in front, and a sync that ends and returns: the one backfill goes on.
        account.setForeground(true)
        service.fail()
        try await waitFor(4, "the sync's return") { service.starts == 2 }
        try await Task.sleep(for: .milliseconds(500))
        XCTAssertEqual(client.backfills, 1)
        try await account.signOut()
    }

    func testSignOutBeforeTheListSettlesStartsNoSearchBackfill() async throws {
        let (account, client, _) = try listing(2, known: 1)
        try await account.startSync(timeout: 2)
        try await account.signOut()
        client.knownRooms.append(FakeRoom("!b"))
        try await Task.sleep(for: .milliseconds(500))
        XCTAssertEqual(client.backfills, 0)
    }

    func testAnEndedLoginCancelsTheRunningSearchBackfill() async throws {
        let (account, client, _) = try listing(1, known: 1)
        account.listQuiet = 0.1
        try await account.startSync(timeout: 2)
        try await waitFor(2, "the search backfill") { account.isListSettled && client.backfills == 1 }
        let handle = try XCTUnwrap(client.backfillHandle)
        XCTAssertFalse(handle.isFinished())
        await account.stopSync()
        XCTAssertTrue(handle.isFinished())
    }

    /// A login that ends before the list runs: nothing waits on for it, and nothing keeps its account.
    func testALoginThatEndsBeforeTheListRunsStartsNoSearchBackfillAndLetsItsAccountGo() async throws {
        let client: FakeClient, service: FakeSyncService
        var account: MatrixAccount?
        do {
            let made = try listing(1, known: 1)
            (account, client, service) = (made.0, made.1, made.2)
        }
        account!.listQuiet = 0.1
        service.outcome = .firstAnswer
        try await account!.startSync(timeout: 2)
        XCTAssertTrue(account!.waitsForBackfill)
        await account!.stopSync()
        XCTAssertFalse(account!.waitsForBackfill)
        service.answer(.running)
        try await Task.sleep(for: .milliseconds(700))
        XCTAssertEqual(client.backfills, 0)
        weak var gone = account
        account = nil
        try await waitFor(2, "the account to go") { gone == nil }
    }

    /// The same when the account goes and no one says that the login is over.
    func testTheWaitForTheListDoesNotKeepTheAccount() async throws {
        let client: FakeClient, service: FakeSyncService
        var account: MatrixAccount?
        do {
            let made = try listing(1, known: 1)
            (account, client, service) = (made.0, made.1, made.2)
        }
        service.outcome = .firstAnswer
        try await account!.startSync(timeout: 2)
        weak var gone = account
        account = nil
        try await waitFor(2, "the account to go") { gone == nil }
        XCTAssertEqual(client.backfills, 0)
    }

    /// The server can count a chat that never comes: search is not held back for ever.
    func testAChatThatNeverComesDoesNotHoldTheSearchBackfillBackForEver() async throws {
        let (account, client, service) = try listing(2, known: 1)
        account.listPatience = 1
        service.outcome = .firstAnswer
        try await account.startSync(timeout: 2)
        try await Task.sleep(for: .milliseconds(1500))
        XCTAssertEqual(client.backfills, 0, "the wait counted before the list ran")
        service.answer(.running)
        try await waitFor(4, "the search backfill") { client.backfills == 1 }
        try await account.signOut()
    }

    private func listing(_ listed: UInt32, known: Int) throws -> (MatrixAccount, FakeClient, FakeSyncService) {
        FakeHomeserverState.shared.reset()
        let client = FakeClient(), service = FakeSyncService(.ready)
        service.listed = listed
        client.services = [service]
        client.knownRooms = (0..<known).map { FakeRoom("!\($0)") }
        return (try fakeAccount(client, in: self), client, service)
    }
}
