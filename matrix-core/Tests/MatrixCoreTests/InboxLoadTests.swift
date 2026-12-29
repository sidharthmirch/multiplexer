@testable import MatrixCore
import MatrixRustSDK
import XCTest

/// What the inbox asks the server while its chats arrive. On a fake SDK.
final class InboxLoadTests: XCTestCase {
    override class func setUp() { URLProtocol.registerClass(FakeHomeserver.self) }
    override class func tearDown() { URLProtocol.unregisterClass(FakeHomeserver.self) }

    /// The sdk works out each chat's latest event after the chat is in the list.
    func testAChatWhoseLatestEventIsOnItsWayIsLookedUpOnceByItsTime() async throws {
        let (account, room) = try inbox()
        for _ in 0..<3 { _ = try await account.storedRooms() }
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertEqual(room.loads, 0, "a chat whose latest event was on its way was looked up")
        room.latest = .remote(timestamp: 50, sender: "@s:x", isOwn: false, profile: .pending, content: textContent("hello"))
        for _ in 0..<3 {
            let row = try await account.storedRooms().first
            XCTAssertEqual(row?.lastMessage, "hello")
            try await Task.sleep(for: .milliseconds(200))
        }
        XCTAssertEqual(room.loads, 1)
        XCTAssertEqual(account.newestMessages.newest(room.roomId)?.seen, 50)
    }

    func testAChatThatStaysWithoutALatestEventIsLookedUpAfterAWhile() async throws {
        for settled in [true, false] {
            let (account, room) = try inbox()
            if settled { account.listHasSettled() }
            account.newestMessages.patience = settled ? (0.5, 60) : (0, 0.5)
            let told = FakeLocked(wrappedValue: 0)
            account.onChange { if $0 == .rooms { told.wrappedValue += 1 } }
            let first = try await account.storedRooms().first
            XCTAssertEqual(first?.lastMessage, "")
            XCTAssertEqual(room.loads, 0)
            // nothing else reads the list: the wait itself asks for the read.
            try await waitFor(4, "the wait's end") { told.wrappedValue == 1 }
            _ = try await account.storedRooms()
            try await waitFor(4, "the found message") { told.wrappedValue == 2 }
            let row = try await account.storedRooms().first
            XCTAssertEqual(row?.lastMessage, "Sticker")
            XCTAssertEqual(room.loads, 1)
        }
    }

    /// The newest message of a chat that showed one was deleted: that is no wait for a first latest event.
    func testADeletedPreviewIsLookedUpAtOnce() async throws {
        let (account, room) = try inbox()
        room.latest = .remote(timestamp: 50, sender: "@s:x", isOwn: false, profile: .pending, content: textContent("hello"))
        _ = try await account.storedRooms()
        try await waitFor(2, "the first lookup") { account.newestMessages.newest(room.roomId)?.seen == 50 }
        room.latest = .none
        _ = try await account.storedRooms()
        try await waitFor(2, "the lookup of the message before") { account.newestMessages.newest(room.roomId)?.seen == 0 }
        let row = try await account.storedRooms().first
        XCTAssertEqual(row?.lastMessage, "Sticker")
        XCTAssertEqual(room.loads, 2)
    }

    func testSignOutEndsTheWaitForALatestEvent() async throws {
        let (account, room) = try inbox()
        account.newestMessages.patience = (0, 0.5)
        let told = FakeLocked(wrappedValue: 0)
        account.newestMessages.settled = { told.wrappedValue += 1; return false }
        _ = try await account.storedRooms()
        await account.newestMessages.stop()
        let looks = told.wrappedValue
        try await Task.sleep(for: .milliseconds(800))
        XCTAssertEqual(told.wrappedValue, looks, "the wait went on")
        XCTAssertFalse(account.newestMessages.isBlank(room.roomId, showed: true) {}, "a wait began after the sign-out")
        XCTAssertEqual(room.loads, 0)
    }

    private func inbox() throws -> (MatrixAccount, InboxRoom) {
        FakeHomeserverState.shared.reset()
        FakeHomeserverState.shared.events["messages"] = newestMessagesAnswer(["sticker"])
        let client = FakeClient(), room = InboxRoom("!a:x")
        client.knownRooms = [room]
        return (try fakeAccount(client, in: self), room)
    }
}

/// A chat whose latest event the test sets, and which counts what it asks the server.
final class InboxRoom: NewestRoom, @unchecked Sendable {
    @FakeLocked var latest: LatestEventValue = .none
    @FakeLocked private(set) var loads = 0
    override func latestEvent() async -> LatestEventValue { latest }
    override func loadOrFetchEvent(eventId: String) async throws -> TimelineEvent {
        loads += 1
        return try await super.loadOrFetchEvent(eventId: eventId)
    }
}
