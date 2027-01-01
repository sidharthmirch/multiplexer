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

    func testOwnEchoDoesNotFallBackToThePreviousPreviewTime() async throws {
        let (account, room) = try inbox()
        room.time = 50
        room.latest = .remote(timestamp: 50, sender: "@s:x", isOwn: false, profile: .pending, content: textContent("previous"))
        _ = try await account.storedRooms()
        try await waitFor(2, "the previous preview") { account.newestMessages.newest(room.roomId)?.seen == 50 }

        room.timelineFake = FakeChatTimeline([FakeItem("old", eventId: "$old", timestamp: 50)])
        let live = try await account.liveTimeline(room.roomId, limit: 20, timeout: 2)
        live.items.onUpdate(diff: [.append(values: [FakeItem("local", own: true, timestamp: 98)])])
        live.items.onUpdate(diff: [.set(index: 1, value: FakeItem("local", eventId: "$sent", own: true, timestamp: 100))])
        room.latest = .remote(timestamp: 100, sender: "@a:home.test", isOwn: true, profile: .pending, content: textContent("hi"))
        let sent = try await account.storedRooms().first
        XCTAssertEqual(sent?.lastTimestamp, 100, "a stale lookup must not move the confirmed send back")
        XCTAssertEqual(sent?.lastMessage, "hi")

        live.items.onUpdate(diff: [.append(values: [FakeItem("other-device", eventId: "$different", own: true, timestamp: 101)])])
        XCTAssertFalse(live.items.hasNewestSendEcho(at: 101), "same sender and text do not establish a local echo")
        XCTAssertFalse(live.items.hasNewestSendEcho(at: 100), "an older echo must not override a newer event")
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

    /// A member the store knows is named at once; the others when the list has settled, and never by a wait of the list.
    func testPreviewNamesComeFromTheDeviceUntilTheListHasSettled() async throws {
        for found in [false, true] {
            let (account, room) = try inbox()
            room.isGroup = true
            if found {
                account.newestMessages.settled = { true }
                account.newestMessages.patience = (0, 0)
                _ = try await account.storedRooms()
                try await waitFor(3, "the wait's end") { account.newestMessages.isBlank(room.roomId, showed: false) {} }
                _ = try await account.storedRooms()
                try await waitFor(3, "the found message") { account.newestMessages.newest(room.roomId) != nil }
            } else {
                room.latest = .remote(timestamp: 50, sender: "@s:x", isOwn: false, profile: .pending, content: textContent("hello"))
            }
            let told = FakeLocked(wrappedValue: 0)
            account.onChange { if $0 == .rooms { told.wrappedValue += 1 } }
            var row = try await account.storedRooms().first
            XCTAssertEqual(row?.lastSenderName, "@s:x")
            try await Task.sleep(for: .milliseconds(300))
            XCTAssertEqual(room.memberReads, 0, "the first lists read the members from the server")

            // the first read fails: the id stays, and a later list asks again.
            account.previewNames.retry = .zero
            room.serverName = .failure(URLError(.timedOut))
            account.listHasSettled()
            try await waitFor(2, "the settled list's read") { told.wrappedValue >= 1 }
            _ = try await account.storedRooms()
            try await waitFor(2, "the read of the members") { room.memberReads == 1 }
            try await Task.sleep(for: .milliseconds(200))
            room.serverName = .success("Sam")
            let before = told.wrappedValue
            row = try await account.storedRooms().first
            XCTAssertEqual(row?.lastSenderName, "@s:x")
            try await waitFor(2, "the found name") { told.wrappedValue > before }
            row = try await account.storedRooms().first
            XCTAssertEqual(row?.lastSenderName, "Sam", "the row kept the id")
            XCTAssertEqual(room.memberReads, 2)
            await account.previewNames.stop()
        }
    }

    func testANameOnTheDeviceIsShownAtOnce() async throws {
        let (account, room) = try inbox()
        room.isGroup = true
        room.latest = .remote(timestamp: 50, sender: "@s:x", isOwn: false,
                              profile: .ready(displayName: "Sam", displayNameAmbiguous: false, avatarUrl: nil, status: nil, call: nil),
                              content: textContent("hello"))
        let row = try await account.storedRooms().first
        XCTAssertEqual(row?.lastSenderName, "Sam")
        // and for a message that was looked up.
        room.stored = [member("@o:x", "Olga"), member("@s:x", "Sam")]
        let found = await account.newestMessage(roomId: room.roomId)
        XCTAssertEqual(found?.senderName, "Sam")
        XCTAssertEqual(room.memberReads, 0)
    }

    /// The members whose receipts count come from the device too, until the list has settled.
    func testReceiptsReadNoMembersFromTheServerWhileTheListComesIn() async throws {
        let (account, room) = try inbox()
        room.latest = .remote(timestamp: 50, sender: "@a:home.test", isOwn: true, profile: .pending, content: textContent("mine"))
        room.time = 1_000
        room.onServer = [member("@s:x", "Sam")]
        var row = try await account.storedRooms().first
        XCTAssertEqual(row?.lastStatus, "sent")
        XCTAssertEqual(room.memberReads, 0, "the first lists read the members from the server")
        account.listHasSettled()
        row = try await account.storedRooms().first
        XCTAssertEqual(row?.lastStatus, "seen", "the empty answer from before was kept")
        XCTAssertEqual(room.memberReads, 1)

        let (known, local) = try inbox()
        local.latest = room.latest
        local.time = 1_000
        local.stored = [member("@s:x", "Sam")]
        row = try await known.storedRooms().first
        XCTAssertEqual(row?.lastStatus, "seen")
        XCTAssertEqual(local.memberReads, 0)
    }

    private func member(_ id: String, _ name: String) -> RoomMember {
        RoomMember(userId: id, displayName: name, avatarUrl: nil, status: nil, call: nil, membership: .join, isNameAmbiguous: false,
                   powerLevel: .value(value: 0), isIgnored: false, suggestedRoleForPowerLevel: .user, membershipChangeReason: nil,
                   isServiceMember: false)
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
    @FakeLocked var isGroup = false
    /// The members the store has, and those only the server has.
    @FakeLocked var stored: [RoomMember] = []
    @FakeLocked var onServer: [RoomMember] = []
    @FakeLocked var serverName: Result<String?, Error> = .success(nil)
    /// How many times the sdk had to read the members from the server.
    @FakeLocked private(set) var memberReads = 0
    override func isDirect() async -> Bool { !isGroup }
    override func latestEvent() async -> LatestEventValue { latest }
    override func membersNoSync() async throws -> RoomMembersIterator { FakeMembers(stored) }
    override func members() async throws -> RoomMembersIterator {
        memberReads += 1
        return FakeMembers(onServer)
    }
    override func memberDisplayName(userId: String) async throws -> String? {
        memberReads += 1
        return try serverName.get()
    }
    override func loadOrFetchEvent(eventId: String) async throws -> TimelineEvent {
        loads += 1
        return try await super.loadOrFetchEvent(eventId: eventId)
    }
}

final class FakeMembers: RoomMembersIterator, @unchecked Sendable {
    @FakeLocked private var left: [RoomMember] = []
    init(_ members: [RoomMember]) {
        super.init(noHandle: .init())
        left = members
    }
    required init(unsafeFromHandle handle: UInt64) { fatalError() }
    // one at a time: a caller must read on.
    override func nextChunk(chunkSize: UInt32) -> [RoomMember]? { left.isEmpty ? nil : [left.removeFirst()] }
}
