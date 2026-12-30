@testable import MatrixCore
import MatrixRustSDK
import XCTest

/// Where a chat stands in the list while this account's message goes out. On a fake SDK. All its messages say the same.
final class OwnSendOrderTests: XCTestCase {
    override class func setUp() { URLProtocol.registerClass(FakeHomeserver.self) }
    override class func tearDown() { URLProtocol.unregisterClass(FakeHomeserver.self) }
    /// When the message is written.
    private var now: UInt64 = 0

    /// `mine` had a message 100 s ago, and `other` 50 s ago. `hidden`: `mine` was deleted while its new message was queued.
    private func chats(settled: Bool, merged: Bool = false, hidden: Bool = false) async throws -> Chats {
        FakeHomeserverState.shared.reset()
        FakeHomeserverState.shared.events["messages"] = newestMessagesAnswer(["old"])
        now = UInt64(Date().timeIntervalSince1970 * 1000)
        let client = FakeClient(), mine = InboxRoom("!a"), other = InboxRoom("!b"), timeline = LiveFake()
        mine.timelineFake = timeline
        client.knownRooms = [mine, other]
        let service = FakeSyncService(.ready)
        service.listed = 2
        client.services = [service]
        if merged { client.store[MergeStore.type] = MergeStore.json([ChatMerge(id: "m", name: "", rooms: ["!a", "!b"], defaultRoom: "!a")]) }
        if hidden { client.store[ChatMarks.type] = #"{"hidden":{"!a":{"ts":\#(now)}}}"# }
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
        XCTAssertEqual(NewestMessages(file: file).pending(.init(id: "!a", raw: 90_010), ownSender: "@me")?.timestamp, 90_000)
    }

    /// An ask from before the send can answer with the message before: that is no news, and it can be asked again.
    func testALateAnswerFromBeforeASendDoesNotReplaceIt() async throws {
        let cache = NewestMessages(file: nil), gate = AsyncStream<Void>.makeStream(), before = NewestMessages.Request(id: "!a", raw: 50_000)
        await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
            cache.ask([before], fetch: { _ in
                for await _ in gate.stream {}
                return found("$old", at: 50_000)
            }, done: { done.resume() })
            cache.sent("$new", at: 90_000, by: "@me", in: "!a")
            gate.continuation.finish()
        }
        XCTAssertEqual(cache.newest("!a")?.eventId, "$new")
        try await cache.answer(before, found("$new", at: 80_000))
        XCTAssertEqual(cache.newest("!a")?.timestamp, 80_000)
    }

    func testAnOvertakenLookupDoesNotReplaceAConfirmedSend() async throws {
        for raw: UInt64 in [0, 90_000] {
            let cache = NewestMessages(file: nil), gate = AsyncStream<Void>.makeStream()
            let before = NewestMessages.Request(id: "!a", raw: raw)
            let finished = FakeLocked(wrappedValue: false)
            cache.ask([before], fetch: { _ in
                for await _ in gate.stream {}
                return found("$old", at: 50_000)
            }, done: { finished.wrappedValue = true })
            cache.sent("$new", at: 90_000, by: "@me", in: "!a")
            try await cache.answer(.init(id: "!a", raw: 80_000), found("$new", at: 80_000, own: true))
            gate.continuation.finish()
            try await waitFor(2, "the overtaken lookup") { finished.wrappedValue }
            XCTAssertEqual(cache.newest("!a")?.eventId, "$new", "raw \(raw)")
            XCTAssertEqual(cache.newest("!a")?.seen, 80_000, "raw \(raw)")
        }
    }

    /// The device's clock can be ahead of the server's: its guess turns no answer away.
    func testTheServersAnswerReplacesTheGuessWhateverTheClocksSay() async throws {
        for behind: UInt64 in [0, 999, 1_000, 1_001, 2_500, 3_600_000] {
            let sentAt: UInt64 = 10_000_000, time = sentAt - behind
            for (id, own) in [("$new", true), ("$reply", false)] {
                let cache = NewestMessages(file: nil), what = "\(behind) ms, \(id)"
                cache.sent("$new", at: sentAt, by: "@me", in: "!a")
                XCTAssertEqual(cache.newest("!a")?.isProvisional, true)
                try await cache.answer(.init(id: "!a", raw: time), found(id, at: time, own: own))
                XCTAssertEqual(cache.newest("!a")?.eventId, id, what)
                XCTAssertEqual(cache.newest("!a")?.timestamp, time, what)
                XCTAssertEqual(cache.newest("!a")?.seen, time, what)
                XCTAssertEqual(cache.newest("!a")?.isProvisional, false, what)
            }
            // the sdk's early copy of the event had this device's time too: the synced one is looked up after it.
            let cache = NewestMessages(file: nil)
            cache.sent("$new", at: sentAt, by: "@me", in: "!a")
            try await cache.answer(.init(id: "!a", raw: sentAt + 40), found("$new", at: time, own: true))
            try await cache.answer(.init(id: "!a", raw: time), found("$new", at: time, own: true))
            XCTAssertEqual(cache.newest("!a")?.seen, time, "\(behind) ms")
        }
    }

    /// The same in the list, 5 s apart.
    func testASentMessageGetsTheServersTimeWhenTheDevicesClockIsAhead() async throws {
        let chats = try await chats(settled: true)
        chats.timeline.append(FakeItem("t1", own: true, timestamp: now))
        chats.client.queueListener?.onUpdate(roomId: "!a", update: .sentEvent(transactionId: "t1", eventId: "new"))
        (chats.mine.latest, chats.mine.time) = (message(at: now - 5_000, own: true), now - 5_000)
        try await chats.expect("!a", "accepted")
        chats.mine.holds = false
        try await waitFor(2, "the lookup") { chats.account.newestMessages.newest("!a")?.seen == self.now - 5_000 }
        let row = try await chats.row()
        XCTAssertEqual([row.id, "\(row.lastTimestamp)", "\(row.isTimeUnresolved)"], ["!a", "\(now - 5_000)", "false"])
    }

    /// The guess is later than the message: an archive or delete of it holds, before and after the answer.
    func testAnArchiveOrDeleteRightAfterASendHolds() async throws {
        for (merged, delete) in [(false, false), (false, true), (true, false), (true, true)] {
            for early in [false, true] {
                let what = "merged \(merged), delete \(delete), early copy \(early)", chats = try await chats(settled: true, merged: merged)
                chats.timeline.append(FakeItem("t1", own: true, timestamp: now - 500))
                // the synced event, or the sdk's early copy after a cut at the queued one.
                chats.mine.latest = early ? local(at: now - 500, .hasBeenSent) : message(at: now - 500, own: true)
                chats.client.queueListener?.onUpdate(roomId: "!a", update: .sentEvent(transactionId: "t1", eventId: "new"))
                try await chats.expect("!a", "accepted, \(what)")
                if delete { try await chats.account.hide(roomId: "!a") } else { try await chats.account.archive(roomId: "!a") }
                if early { chats.mine.latest = message(at: now - 460, own: true) }
                func holds(_ when: String) async throws {
                    let rooms = try await chats.account.storedRooms(), mine = try XCTUnwrap(rooms.first { $0.id == "!a" })
                    XCTAssertEqual([mine.isArchived, mine.isHidden], [!delete, delete], "\(when), \(what)")
                    if merged, delete { XCTAssertEqual(rooms.first { $0.mergeId == "m" }?.lastTimestamp, now - 50_000, "\(when), \(what)") }
                    let marks = await chats.account.chatMarks()
                    var after = marks
                    after.dropReturned(rooms)
                    XCTAssertEqual(after, marks, "the mark was dropped \(when), \(what)")
                    XCTAssertEqual([marks.archived["!a"], marks.hidden["!a"]], delete ? [nil, now - 500] : [now - 500, nil], "\(when), \(what)")
                }
                try await holds("on the guess")
                chats.mine.time = now - 500
                chats.mine.holds = false
                try await waitFor(2, "the lookup, \(what)") { chats.account.newestMessages.newest("!a")?.isProvisional == false }
                try await holds("on the server's time")
            }
        }
    }

    func testAnArchiveOrDeleteRightAfterASendHoldsWhenTheLookupFails() async throws {
        for delete in [false, true] {
            let chats = try await chats(settled: true)
            let queued = now - 500
            chats.timeline.append(FakeItem("t1", own: true, timestamp: queued))
            chats.mine.latest = local(at: queued, .hasBeenSent)
            chats.client.queueListener?.onUpdate(roomId: "!a", update: .sentEvent(transactionId: "t1", eventId: "new"))
            _ = try await chats.account.storedRooms()
            if delete { try await chats.account.hide(roomId: "!a") } else { try await chats.account.archive(roomId: "!a") }

            // The SDK's early remote copy has a slightly later time, and the lookup fails.
            let raw = queued + 40
            chats.mine.latest = message(at: raw, own: true)
            let finished = FakeLocked(wrappedValue: false)
            chats.account.newestMessages.ask([.init(id: "!a", raw: raw)], fetch: { _ in nil },
                                            done: { finished.wrappedValue = true })
            try await waitFor(2, "the failed lookup") { finished.wrappedValue }
            let rooms = try await chats.account.storedRooms()
            let row = try XCTUnwrap(rooms.first { $0.id == "!a" })
            XCTAssertEqual([row.isArchived, row.isHidden, row.isTimeUnresolved], [!delete, delete, true], "delete \(delete)")
            var marks = await chats.account.chatMarks()
            marks.dropReturned(rooms)
            XCTAssertEqual([marks.archived["!a"], marks.hidden["!a"]], delete ? [nil, queued] : [queued, nil])
        }
    }

    func testAnIncomingReplyBringsBackADeletedChatEvenWhenTheLookupFails() async throws {
        let chats = try await chats(settled: true)
        let queued = now - 500, reply = queued + 100
        chats.timeline.append(FakeItem("t1", own: true, timestamp: queued))
        chats.mine.latest = local(at: queued, .hasBeenSent)
        chats.client.queueListener?.onUpdate(roomId: "!a", update: .sentEvent(transactionId: "t1", eventId: "new"))
        _ = try await chats.account.storedRooms()
        try await chats.account.hide(roomId: "!a")

        // The reply can have the same text as the send. Its sender shows it is a different event.
        chats.mine.latest = message(at: reply)
        let finished = FakeLocked(wrappedValue: false)
        chats.account.newestMessages.ask([.init(id: "!a", raw: reply)], fetch: { _ in nil },
                                        done: { finished.wrappedValue = true })
        try await waitFor(2, "the failed lookup") { finished.wrappedValue }
        let rooms = try await chats.account.storedRooms()
        let row = try XCTUnwrap(rooms.first { $0.id == "!a" })
        XCTAssertFalse(row.isHidden)
        XCTAssertEqual(row.lastTimestamp, reply)
    }

    func testTheSameSendAtALaterServerTimeKeepsItsArchiveOrDelete() async throws {
        for delete in [false, true] {
            let chats = try await chats(settled: true)
            let queued = now - 500, resolved = queued + 40
            chats.timeline.append(FakeItem("t1", own: true, timestamp: queued))
            chats.mine.latest = local(at: queued, .hasBeenSent)
            chats.client.queueListener?.onUpdate(roomId: "!a", update: .sentEvent(transactionId: "t1", eventId: "new"))
            _ = try await chats.account.storedRooms()
            if delete { try await chats.account.hide(roomId: "!a") } else { try await chats.account.archive(roomId: "!a") }

            chats.mine.latest = message(at: resolved, own: true)
            chats.mine.time = resolved
            _ = try await chats.account.storedRooms()
            chats.mine.holds = false
            try await waitFor(2, "the resolved send") { chats.account.newestMessages.newest("!a")?.seen == resolved }
            let rooms = try await chats.account.storedRooms()
            let row = try XCTUnwrap(rooms.first { $0.id == "!a" })
            XCTAssertEqual(row.lastTimestamp, resolved)
            XCTAssertEqual([row.isArchived, row.isHidden], [!delete, delete])
            let expected: [UInt64?] = delete ? [nil, resolved, resolved] : [resolved, nil, nil]
            try await waitFor(2, "the reconciled mark on the server") {
                let marks = ChatMarks(json: FakeHomeserverState.shared.events[ChatMarks.type])
                return [marks.archived["!a"], marks.hidden["!a"], marks.cleared["!a"]] == expected
            }
            try await chats.account.changeMarks { _ in }
            let marks = ChatMarks(json: FakeHomeserverState.shared.events[ChatMarks.type])
            XCTAssertEqual([marks.archived["!a"], marks.hidden["!a"], marks.cleared["!a"]], expected)
        }
    }

    /// A message sent to an archived or deleted chat still brings it back at once; its mark goes once the time is known.
    func testAMessageSentToAnArchivedOrDeletedChatBringsItBack() async throws {
        for delete in [false, true] {
            let chats = try await chats(settled: true)
            if delete { try await chats.account.hide(roomId: "!a") } else { try await chats.account.archive(roomId: "!a") }
            var marks = await chats.account.chatMarks()
            chats.timeline.append(FakeItem("t1", own: true, timestamp: now))
            chats.client.queueListener?.onUpdate(roomId: "!a", update: .sentEvent(transactionId: "t1", eventId: "new"))
            chats.mine.latest = message(at: now + 40, own: true)
            var row = try await chats.account.storedRooms().first { $0.id == "!a" }
            XCTAssertEqual([row?.isArchived, row?.isHidden, row?.isTimeUnresolved], [false, false, true], "delete \(delete)")
            marks.dropReturned([row!])
            XCTAssertEqual(marks.archived.count + marks.hidden.count, 1, "a guess dropped the mark, delete \(delete)")
            chats.mine.time = now + 10
            chats.mine.holds = false
            try await waitFor(2, "the lookup") { chats.account.newestMessages.newest("!a")?.isProvisional == false }
            row = try await chats.account.storedRooms().first { $0.id == "!a" }
            XCTAssertEqual([row?.isArchived, row?.isHidden, row?.isTimeUnresolved], [false, false, false], "delete \(delete)")
            marks.dropReturned([row!])
            XCTAssertEqual(marks.archived.count + marks.hidden.count, 0, "delete \(delete)")
        }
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
        chats.mine.time = now - 500
        chats.mine.holds = false
        try await waitFor(2, "the lookup") { chats.account.newestMessages.newest("!a")?.isProvisional == false }
        try await chats.expect("!b", "looked up")
    }
}

private func found(_ id: String, at time: UInt64, own: Bool = false) -> NewestMessages.Found {
    .init(eventId: id, timestamp: time, sender: "s", senderName: "s", isOwn: own, preview: "")
}

private extension NewestMessages {
    func answer(_ request: Request, _ found: Found) async throws {
        let done = FakeLocked(wrappedValue: false)
        ask([request], fetch: { _ in found }, done: { done.wrappedValue = true })
        try await waitFor(2, "the answer") { done.wrappedValue }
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
