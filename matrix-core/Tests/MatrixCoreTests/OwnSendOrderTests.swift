@testable import MatrixCore
import MatrixRustSDK
import XCTest

/// Where a chat stands in the list while this account's message goes out. On a fake SDK. All its messages say the same.
final class OwnSendOrderTests: XCTestCase {
    override class func setUp() { URLProtocol.registerClass(FakeHomeserver.self) }
    override class func tearDown() { URLProtocol.unregisterClass(FakeHomeserver.self) }
    /// When the message is written.
    private var now: UInt64 = 0

    /// `mine` had a message 100 s ago, and `other` 50 s ago.
    private func chats(settled: Bool, merged: Bool = false, hidden: Bool = false) async throws -> Chats {
        FakeHomeserverState.shared.reset()
        FakeHomeserverState.shared.events["messages"] = newestMessagesAnswer(["old"])
        now = UInt64(Date().timeIntervalSince1970 * 1000)
        let client = FakeClient(), mine = InboxRoom("!a"), other = InboxRoom("!b"), timeline = LiveFake()
        mine.timelineFake = timeline
        client.knownRooms = [mine, other]
        if merged { client.store[MergeStore.type] = MergeStore.json([ChatMerge(id: "m", name: "", rooms: ["!a", "!b"], defaultRoom: "!a")]) }
        if hidden { client.store[ChatMarks.type] = #"{"hidden":{"!a":{"ts":\#(now + 3_600_000)}}}"# }
        let chats = Chats(account: try fakeAccount(client, in: self), client: client, mine: mine, other: other, timeline: timeline, merged: merged)
        for (room, age) in [(mine, 100_000), (other, 50_000)] {
            room.time = now - UInt64(age)
            room.latest = message(at: room.time)
        }
        _ = try await chats.account.messages(roomId: "!a", limit: 1)
        try await waitFor(2, "the send queue's watch") { client.queueListener != nil }
        if settled {
            chats.account.listHasSettled()
            _ = try await chats.account.storedRooms()
            try await waitFor(2, "the first lookups") {
                chats.account.newestMessages.newest("!a")?.seen == mine.time && chats.account.newestMessages.newest("!b")?.seen == other.time
            }
        }
        mine.holds = true
        FakeHomeserverState.shared.events["messages"] = newestMessagesAnswer(["new"])
        return chats
    }

    private func message(at time: UInt64, own: Bool = false) -> LatestEventValue {
        .remote(timestamp: time, sender: own ? "@a:home.test" : "@s:x", isOwn: own, profile: .pending, content: textContent("hi"))
    }
    private func local(at time: UInt64, _ state: LatestEventValueLocalState) -> LatestEventValue {
        .local(timestamp: time, sender: "@a:home.test", profile: .pending, content: textContent("hi"), state: state)
    }

    func testAnOwnMessageStaysNewestFromTheQueueToTheSync() async throws {
        for (settled, merged) in [(true, false), (true, true), (false, false), (false, true)] {
            let what = "settled \(settled), merged \(merged)", chats = try await chats(settled: settled, merged: merged)
            // queued.
            chats.timeline.append(FakeItem("t1", own: true, timestamp: now))
            chats.mine.latest = local(at: now, .isSending)
            try await chats.expect("!a", "queued, \(what)")
            // accepted, first as the sdk's local value and then as its own early copy of the event.
            chats.client.queueListener?.onUpdate(roomId: "!a", update: .sentEvent(transactionId: "t1", eventId: "new"))
            chats.mine.latest = local(at: now, .hasBeenSent)
            try await chats.expect("!a", "sent, \(what)")
            chats.mine.latest = message(at: now + 40, own: true)
            for _ in 0..<2 { try await chats.expect("!a", "accepted, \(what)") }
            // the server's answer, a little earlier by its own clock.
            chats.mine.time = now - 500
            chats.mine.holds = false
            try await waitFor(2, "the lookup") { chats.account.newestMessages.newest("!a")?.seen == self.now + 40 }
            try await chats.expect("!a", "synced, \(what)")
            let row = try await chats.row()
            XCTAssertEqual(row.lastTimestamp, now - 500, "the server's time, \(what)")
            // and a newer message in the other chat goes over it.
            chats.other.time = now + 5_000
            chats.other.latest = message(at: now + 5_000)
            _ = try await chats.account.storedRooms()
            try await waitFor(2, "the other lookup") { chats.account.newestMessages.newest("!b")?.timestamp == self.now + 5_000 }
            try await chats.expect("!b", "a newer message elsewhere, \(what)")
        }
    }

    /// The first list after a quit reads the same latest event, and has not looked it up yet.
    func testAnAcceptedMessageStaysNewestAfterARelaunch() async throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        let cache = NewestMessages(file: file)
        cache.sent("$new", at: 90_000, by: "@me", in: "!a")
        cache.save()
        XCTAssertEqual(NewestMessages(file: file).pendingTime(.init(id: "!a", raw: 90_010)), 90_000)
        // an answer to an earlier ask comes late.
        await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
            cache.ask([.init(id: "!a", raw: 50_000)], fetch: { _ in
                .init(eventId: "$old", timestamp: 50_000, sender: "s", senderName: "s", isOwn: false, preview: "")
            }, done: { done.resume() })
        }
        XCTAssertEqual(cache.newest("!a")?.eventId, "$new")
    }

    func testAMessageThatWasNotSentGivesItsPlaceBack() async throws {
        for (settled, merged) in [(true, false), (true, true), (false, false), (false, true)] {
            let what = "settled \(settled), merged \(merged)"
            let failed = try await chats(settled: settled, merged: merged)
            _ = try await failed.account.storedRooms()
            failed.timeline.append(FakeItem("t1", own: true, timestamp: now))
            failed.mine.latest = local(at: now, .isSending)
            try await failed.expect("!a", "queued, \(what)")
            failed.client.queueListener?.onUpdate(roomId: "!a", update: .sendError(transactionId: "t1", error: .genericApiError(msg: ""), isRecoverable: false))
            failed.mine.latest = local(at: now, .cannotBeSent)
            try await failed.expect("!b", "failed, \(what)")
            // sent again.
            failed.mine.latest = local(at: now, .isSending)
            try await failed.expect("!a", "tried again, \(what)")
            // and cancelled: the sdk goes back to the message before.
            failed.client.queueListener?.onUpdate(roomId: "!a", update: .cancelledLocalEvent(transactionId: "t1"))
            failed.mine.latest = message(at: now - 100_000)
            try await failed.expect("!b", "cancelled, \(what)")
        }
    }

    /// An edit's latest event has the edit's time, and the server takes it as a send too. Its text is another message's.
    func testAnEditKeepsItsMessagesTime() async throws {
        for merged in [false, true] {
            let chats = try await chats(settled: true, merged: merged)
            chats.client.queueListener?.onUpdate(roomId: "!a", update: .sentEvent(transactionId: "edit", eventId: "$edit"))
            chats.mine.latest = message(at: now, own: true)
            try await chats.expect("!b", "edited, merged \(merged)")
            chats.mine.holds = false
            try await waitFor(2, "the lookup") { chats.account.newestMessages.newest("!a")?.seen == self.now }
            try await chats.expect("!b", "looked up, merged \(merged)")
        }
    }

    func testADeletedMessageGivesItsPlaceBack() async throws {
        let chats = try await chats(settled: true)
        chats.timeline.append(FakeItem("t1", own: true, timestamp: now))
        chats.client.queueListener?.onUpdate(roomId: "!a", update: .sentEvent(transactionId: "t1", eventId: "new"))
        chats.mine.latest = message(at: now + 40, own: true)
        try await chats.expect("!a", "accepted")
        chats.mine.latest = message(at: now - 100_000)
        try await chats.expect("!b", "deleted")
        let row = try await chats.account.storedRooms().first { $0.id == "!a" }
        XCTAssertEqual(row?.lastMessage, "Message deleted")
        XCTAssertEqual(row?.lastTimestamp, now - 100_000)
    }

    func testAHiddenMemberIsNeverTheMergedRow() async throws {
        let chats = try await chats(settled: true, merged: true, hidden: true)
        chats.timeline.append(FakeItem("t1", own: true, timestamp: now))
        for state in [LatestEventValueLocalState.isSending, .hasBeenSent] {
            chats.mine.latest = local(at: now, state)
            try await chats.expect("!b", "\(state)")
        }
        chats.client.queueListener?.onUpdate(roomId: "!a", update: .sentEvent(transactionId: "t1", eventId: "new"))
        chats.mine.latest = message(at: now + 40, own: true)
        try await chats.expect("!b", "accepted")
    }
}

private struct Chats {
    let account: MatrixAccount, client: FakeClient, mine: InboxRoom, other: InboxRoom, timeline: LiveFake, merged: Bool

    /// The list's first row.
    func row() async throws -> RoomSummary {
        let rooms = try await account.storedRooms()
        return try XCTUnwrap(rooms.first { $0.foldedInto == nil && !$0.isHidden })
    }

    /// The chat at the top of the list, or whose message the merged row shows.
    func expect(_ id: String, _ what: String, line: UInt = #line) async throws {
        let first = try await row(), rooms = try await account.storedRooms()
        guard merged else { return XCTAssertEqual(first.id, id, what, line: line) }
        XCTAssertEqual(first.mergeId, "m", what, line: line)
        XCTAssertEqual(first.lastTimestamp, rooms.first { $0.id == id }?.lastTimestamp, what, line: line)
        let shown = rooms.filter { $0.foldedInto != nil && !$0.isHidden }
        XCTAssertEqual(shown.max { $0.lastTimestamp < $1.lastTimestamp }?.id, id, what, line: line)
    }
}

/// An open chat's timeline that gets rows later.
private final class LiveFake: FakeChatTimeline, @unchecked Sendable {
    @FakeLocked private var listener: TimelineListener?
    override func addListener(listener: TimelineListener) async -> TaskHandle {
        self.listener = listener
        return await super.addListener(listener: listener)
    }
    func append(_ item: TimelineItem) { listener?.onUpdate(diff: [.append(values: [item])]) }
}
