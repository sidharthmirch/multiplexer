@testable import MatrixCore
import MatrixRustSDK
import XCTest

/// A full chat reads its rows once per settled opening and makes only the messages it shows, and its
/// pages stay where the reader is. On a fake SDK: no server.
final class ChatOpeningWindowTests: XCTestCase {
    private let room = OpeningRoom("!room")
    private let timeline = HeldTimeline()
    private var account: MatrixAccount!

    override func setUpWithError() throws {
        let client = FakeClient()
        client.knownRooms = [room]
        room.timelineFake = timeline
        account = try fakeAccount(client, in: self)
    }

    private func message(_ id: String, at: Int) -> FakeItem { FakeItem(id, eventId: id, timestamp: UInt64(at + 1)) }
    private func messages(_ count: Int) -> [FakeItem] { (0..<count).map { message(String($0), at: $0) } }

    func testASettledOpeningReadsItsRowsOnceAndMakesOnlyWhatItShows() async throws {
        var loaded = (1...21).map { message(String($0), at: $0) }
        let counting = CountingTimeline(loaded)
        room.timelineFake = counting
        for pass in 0...2 {
            if pass == 2 {
                room.unread = 1
                room.receipt = loaded[19].id
            }
            let latest = message("latest-\(pass)", at: 21)
            loaded[20] = latest
            if let items = counting.items {
                items.onUpdate(diff: [.set(index: 20, value: latest)])
            } else {
                counting.opening = loaded
            }
            counting.rowReads = 0
            for item in loaded { item.reads = 0 }
            counting.loaded = { for item in loaded { item.reads = 0 } }

            let result = try await account.opening(roomId: "!room", limit: 20)

            XCTAssertFalse(result.settling)
            XCTAssertFalse(result.atStart)
            XCTAssertEqual(result.messages.count, 20)
            XCTAssertEqual(result.messages.last?.id, latest.id)
            XCTAssertEqual(result.firstUnread, pass == 2 ? latest.id : nil)
            // reads of the rows, and the messages made of the 21 loaded, for first, settled and unread opens.
            XCTAssertEqual(counting.rowReads, [3, 1, 2][pass], "pass \(pass)")
            XCTAssertEqual(loaded.filter { $0.reads > 0 }.map(\.id), result.messages.map(\.id), "pass \(pass)")
        }
    }

    // An unread lookup can move firstShown. The final page must include that change.
    func testTheFinalPageHoldsWhatTheUnreadLookupRevealed() async throws {
        timeline.opening = messages(22)
        let shown = try await account.opening(roomId: "!room", limit: 20)
        XCTAssertEqual(shown.messages.first?.id, "2", "\"0\" and \"1\" are loaded, not shown")
        room.unread = 1
        room.receipt = "0"
        let older = try await account.opening(roomId: "!room", limit: 20)
        XCTAssertEqual(older.firstUnread, "1")
        XCTAssertEqual(older.messages.first?.id, "0", "the page starts at what the lookup revealed")
    }

    func testAChatStaysWhereTheReaderIsAsItPagesAndMessagesCome() async throws {
        _ = try await account.opening(roomId: "!room", limit: 20)
        let live = try await account.liveTimeline("!room", limit: 20, timeout: 1)
        let items = live.items
        func load(_ values: [FakeItem]) { items.onUpdate(diff: [.truncate(length: 0), .append(values: values)]) }
        func opening() async throws -> ChatOpening { try await account.opening(roomId: "!room", limit: 20) }

        load(messages(1800))
        live.show(last: 400)
        try await live.showOlder(20)
        let detached = try await opening()
        XCTAssertFalse(detached.atEnd)
        XCTAssertEqual(detached.messages.first?.id, "1380")
        items.onUpdate(diff: [.pushBack(value: message("1800", at: 1800))])
        let stable = try await opening()
        XCTAssertEqual(stable.messages.last?.id, detached.messages.last?.id)
        let found = try await live.show(event: "800", context: 5, limit: 1000)
        let jump = try await opening()
        XCTAssertFalse(jump.atEnd)
        XCTAssertEqual(found, "800")
        XCTAssertEqual(jump.messages[200].id, "800")
        for _ in 0..<30 { try await live.showOlder(20) }
        // the reader taps Latest while the page back is on its way. A reset makes the start unknown again.
        items.onUpdate(diff: [.reset(values: messages(1801))])
        let older = timeline.hold(self)
        async let paging: Void = live.showOlder(20)
        await fulfillment(of: [older.asked], timeout: 5)
        items.onUpdate(diff: (0..<30).map { .pushFront(value: message("earlier-\($0)", at: 0)) })
        XCTAssertTrue(live.showLatest())
        older.answer(false)
        try await paging
        let latest = try await opening()
        XCTAssertTrue(latest.atEnd)
        XCTAssertFalse(latest.atStart)
        XCTAssertEqual(latest.messages.last?.id, "1800")

        // A pending event jump must not pull the user back after tapping Latest.
        try await live.showOlder(200)
        let further = timeline.hold(self)
        async let jumping = live.show(event: "target", context: 5, limit: 50)
        await fulfillment(of: [further.asked], timeout: 5)
        items.onUpdate(diff: [.pushFront(value: message("target", at: 0))])
        XCTAssertTrue(live.showLatest())
        further.answer(false)
        let stale = try await jumping
        XCTAssertNil(stale)
        let restored = try await opening()
        XCTAssertTrue(restored.atEnd)
        XCTAssertEqual(restored.messages.map(\.id), latest.messages.map(\.id))

        // back to the first message, then down again: the newer step reaches the newest and follows it.
        load(messages(450))
        live.show(last: 450)
        let newest = try await opening()
        XCTAssertTrue(newest.atEnd)
        XCTAssertEqual(newest.messages.last?.id, "449")
        for _ in 0..<30 { try await live.showOlder(20) }
        let top = try await opening()
        XCTAssertFalse(top.atEnd)
        XCTAssertEqual(top.messages.first?.id, "0")
        XCTAssertEqual(top.messages.last?.id, "399")
        live.showNewer(50)
        let back = try await opening()
        XCTAssertTrue(back.atEnd)
        XCTAssertEqual(back.messages.first?.id, "50")
        XCTAssertEqual(back.messages.count, 400)
        XCTAssertEqual(back.messages.last?.id, "449")
        items.onUpdate(diff: [.pushBack(value: message("450", at: 450))])
        let followed = try await opening()
        XCTAssertTrue(followed.atEnd)
        XCTAssertEqual(followed.messages.last?.id, "450")
    }
}

/// A page back that stays on its way until the test answers it. Others find the room's first event at once.
private final class HeldTimeline: FakeChatTimeline, @unchecked Sendable {
    struct Page {
        let asked: XCTestExpectation
        let answers = AsyncStream<Bool>.makeStream()
        /// Ends the page back; true when it reached the room's first event.
        func answer(_ atStart: Bool) { answers.continuation.yield(atStart) }
    }
    @FakeLocked private var held: Page?
    func hold(_ test: XCTestCase) -> Page {
        let page = Page(asked: test.expectation(description: "a page back was asked for"))
        held = page
        return page
    }
    override func paginateBackwards(numEvents: UInt16) async throws -> Bool {
        var taken: Page?
        swap(&taken, &held)
        guard let taken else { return true }
        taken.asked.fulfill()
        for await atStart in taken.answers.stream { return atStart }
        return true
    }
}

/// Unread and read up to `receipt` as the test says; too many members to ask a bridge about.
private final class OpeningRoom: FakeRoom, @unchecked Sendable {
    @FakeLocked var unread: UInt64 = 0
    @FakeLocked var receipt = ""
    override func roomInfo() async throws -> RoomInfo {
        var info = fakeRoomInfo(roomId)
        info.activeMembersCount = 3
        info.numUnreadMessages = unread
        return info
    }
    override func loadUserReceipt(receiptType: ReceiptType, thread: ReceiptThread, userId: String) async throws -> UserReceipt? {
        UserReceipt(eventId: receipt, receipt: Receipt(timestamp: 0))
    }
}

/// Counts the reads of the chat's rows: each asks for the channel senders.
private final class CountingTimeline: FakeChatTimeline, @unchecked Sendable {
    @FakeLocked var items: TimelineItems?
    @FakeLocked var rowReads = 0
    /// Run once the listener has read the opening's events.
    @FakeLocked var loaded: () -> Void = {}
    override func addListener(listener: TimelineListener) async -> TaskHandle {
        let items = listener as! TimelineItems
        self.items = items
        items.channelSenders = { [weak self] in self?.rowReads += 1; return [] }
        let handle = await super.addListener(listener: listener)
        loaded()
        return handle
    }
}
