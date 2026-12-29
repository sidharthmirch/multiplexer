@testable import MatrixCore
import MatrixRustSDK
import XCTest

/// A failed send stops a chat's send queue: what starts it again, and what must not. On a fake SDK.
/// A message's content is the sdk's opaque object, so these say nothing about the text or formatting
/// sent: the fake names each send by its place in its chat ("send 1").
final class SendQueueTests: XCTestCase {
    func testAStalledWatchDoesNotBlockOpeningOrSendingAndCanStillArrive() async throws {
        let client = FakeClient(), room = QueueRoom(), gate = AsyncStream<Void>.makeStream()
        defer { gate.continuation.finish() }
        room.timelineFake = QueueTimeline(room, [FakeItem("m", eventId: "$m")])
        client.knownRooms = [room]
        client.unsent = ["old": "$old"]
        client.whileSubscribing = { for await _ in gate.stream {} }
        let account = try fakeAccount(client, in: self)
        let send = Task {
            _ = try await account.messages(roomId: "!a", limit: 1)
            _ = try await account.send(roomId: "!a", text: "new")
        }
        try await waitFor(7, "a send before the watch returns") { room.server == ["send 1"] }
        XCTAssertTrue(client.unsent.isEmpty)
        XCTAssertNotNil(account.readyTimeline("!a"))
        XCTAssertNil(client.queueListener)
        gate.continuation.finish()
        try await send.value
        try await waitFor(2, "the late watch") { client.queueListener != nil }
        client.queueListener?.onUpdate(roomId: "!a", update: .sentEvent(transactionId: "late", eventId: "$late"))
        XCTAssertEqual(account.sentEvent("late"), "$late")
        try await account.signOut()
    }

    // Nothing hears a send fail while the watch is late, so nothing would start the chat's queue again.
    func testASendThatFailedBeforeALateWatchGoesOnceTheWatchArrives() async throws {
        let (client, room, gate) = stalledWatch()
        defer { gate.finish() }
        let account = try fakeAccount(client, in: self)
        account.sendQueuePatience = .milliseconds(300)
        account.setForeground(true)
        try await waitFor(5, "the failed send") { room.refusals > 0 }
        room.busy = false
        gate.finish()
        try await waitFor(2, "the message's next try") { room.server == ["old"] }
        XCTAssertNotNil(client.queueListener)
        try await account.signOut()
    }

    // The timeline of a chat opened later calls such a message "sending": with no watch, opening the chat tries it again.
    func testOpeningAChatTriesASendThatFailedWithNoWatchAgain() async throws {
        let (client, room, gate) = stalledWatch()
        defer { gate.finish() }
        room.timelineFake = QueueTimeline(room, [FakeItem("old", own: true)])
        let account = try fakeAccount(client, in: self)
        account.sendQueuePatience = .milliseconds(300)
        account.setForeground(true)
        try await waitFor(5, "the failed send") { room.refusals > 0 }
        room.busy = false
        _ = try await account.messages(roomId: "!a", limit: 1)
        XCTAssertEqual(room.server, ["old"], "the message waits with no sign that it failed")
        XCTAssertNil(client.queueListener)
        try await account.signOut()
    }

    // The sdk's switch of the queues can hang too: a chat opens and sends anyway, and a hold that ends late leaves no queue off.
    func testAHoldThatHangsDelaysNoChatAndLeavesNoQueueOffWhenItEnds() async throws {
        let (account, client, room, gate) = try stalledSwitch(of: false)
        defer { gate.wrappedValue = true }
        let sent = FakeLocked(wrappedValue: 0)
        for text in ["one", "two"] {
            Task { _ = try await account.send(roomId: "!a", text: text); sent.wrappedValue += 1 }
        }
        try await waitFor(4, "sends during the hold") { sent.wrappedValue == 2 }
        XCTAssertEqual(room.server.count, 2)
        try await waitFor(2, "the watch") { client.queueListener != nil }
        gate.wrappedValue = true
        try await waitFor(2, "the late hold") { client.switches.contains(false) }
        try await waitFor(2, "the queues' start after it") { client.sendQueuesEnabled && room.running }
        try await Task.sleep(nanoseconds: 100_000_000)
        XCTAssertTrue(client.sendQueuesEnabled && room.running)
        XCTAssertEqual(client.switches.last, true)
        try await account.signOut()
    }

    func testAStartThatHangsDelaysNoChatAndStillTakesEffect() async throws {
        let (account, client, room, gate) = try stalledSwitch(of: true)
        defer { gate.wrappedValue = true }
        let sent = FakeLocked(wrappedValue: false)
        Task { _ = try await account.send(roomId: "!a", text: "one"); sent.wrappedValue = true }
        try await waitFor(4, "a send during the start") { sent.wrappedValue }
        XCTAssertEqual(room.server, ["send 1"])
        XCTAssertFalse(client.sendQueuesEnabled)
        // back to the front meanwhile: another start, and the late ones do no harm.
        account.setForeground(true)
        gate.wrappedValue = true
        try await waitFor(2, "the late start") { client.sendQueuesEnabled }
        try await Task.sleep(nanoseconds: 100_000_000)
        XCTAssertEqual(client.switches.first, false)
        XCTAssertFalse(client.switches.dropFirst().contains(false))
        try await account.signOut()
    }

    func testSignOutDoesNotWaitForAHoldAndItsLateEndStartsNothing() async throws {
        let (account, client, _, gate) = try stalledSwitch(of: false)
        defer { gate.wrappedValue = true }
        client.services = [FakeSyncService(.ready)]
        let asked = FakeLocked(wrappedValue: false), ended = FakeLocked(wrappedValue: false)
        account.sendQueuePatience = .seconds(5)
        client.whileBuilding = { asked.wrappedValue = true }
        let start = Task { try await account.startSync(timeout: 10) }
        try await waitFor(2, "the sync's start") { asked.wrappedValue }
        try await Task.sleep(nanoseconds: 100_000_000)
        let logout = Task { try await account.signOut(); ended.wrappedValue = true }
        try await waitFor(1, "sign-out during the hold") { ended.wrappedValue }
        gate.wrappedValue = true
        try await logout.value
        _ = await start.result
        try await waitFor(2, "the late hold") { client.switches == [false] }
        try await Task.sleep(nanoseconds: 100_000_000)
        XCTAssertEqual(client.switches, [false], "a signed-out account's queues started")
    }

    /// An account whose queues switch on, or off, only once the gate opens.
    private func stalledSwitch(of stalled: Bool) throws -> (MatrixAccount, FakeClient, QueueRoom, FakeLocked<Bool>) {
        let client = FakeClient(), room = QueueRoom(), gate = FakeLocked(wrappedValue: false)
        room.timelineFake = QueueTimeline(room, [FakeItem("m", eventId: "$m")])
        client.knownRooms = [room]
        client.whileSwitching = { on in
            while on == stalled, !gate.wrappedValue { try? await Task.sleep(nanoseconds: 5_000_000) }
            client.switches.append(on)
            room.enableSendQueue(enable: on)
        }
        let account = try fakeAccount(client, in: self)
        account.sendQueuePatience = .milliseconds(300)
        return (account, client, room, gate)
    }

    // a removal opens a closed chat first: with no watch, that must not try the stopped queue before the message is out.
    func testADeleteOnAClosedChatNeverSendsTheMessageThatFailed() async throws {
        try await removesAFailedMessage { try await $0.delete(roomId: "!a", messageId: "old") }
    }

    func testADiscardOnAClosedChatNeverSendsTheMessageThatFailed() async throws {
        try await removesAFailedMessage { try await $0.discard(roomId: "!a", messageId: "old") }
    }

    private func removesAFailedMessage(_ remove: (MatrixAccount) async throws -> Void) async throws {
        let (account, _, room, _, gate) = try await failedWithNoWatch()
        defer { gate.finish() }
        try await remove(account)
        XCTAssertFalse(room.server.contains("old"), "the removed message was sent")
        XCTAssertEqual(room.server, ["later"], "the message behind it still waits")
        try await account.signOut()
    }

    // the message the person tried to take out stays in its stopped queue, whatever recovers the queues later.
    func testARemovalThatFailsNeverReleasesTheMessage() async throws {
        let removals: [(String, (MatrixAccount) async throws -> Void)] = [
            ("delete", { try await $0.delete(roomId: "!a", messageId: "old") }),
            ("discard", { try await $0.discard(roomId: "!a", messageId: "old") }),
        ]
        for (name, remove) in removals {
            let (account, client, room, timeline, gate) = try await failedWithNoWatch()
            defer { gate.finish() }
            let other = QueueRoom("!b")
            other.waiting = ["elsewhere"]
            client.knownRooms = [room, other]
            client.whileSwitching = { on in
                room.enableSendQueue(enable: on)
                other.enableSendQueue(enable: on)
            }
            timeline.refuses = true
            do {
                try await remove(account)
                XCTFail("\(name): the failure was lost")
            } catch is Refused {}
            timeline.refuses = false
            XCTAssertEqual(room.server, [], name)
            // the late watch, the app back at the front and a new message in the chat all start queues.
            gate.finish()
            try await waitFor(2, "the late watch") { client.queueListener != nil }
            account.setForeground(false)
            account.setForeground(true)
            _ = try await account.send(roomId: "!a", text: "new")
            try await waitFor(2, "\(name): the other chat's recovery") { other.server == ["elsewhere"] }
            try await Task.sleep(nanoseconds: 100_000_000)
            XCTAssertEqual(room.server, [], "\(name): the message was released")
            // asking for it to go is what releases it.
            try await account.retry(roomId: "!a", messageId: "old")
            XCTAssertEqual(room.server, ["old", "later", "send 1"], name)
            try await account.signOut()
        }
    }

    // the watch arrives while the removal is still on its way: starting every queue waits for it.
    func testALateWatchDuringARemovalHoldsTheQueuesUntilItEnds() async throws {
        let removals: [(MatrixAccount) async throws -> Void] = [
            { try await $0.delete(roomId: "!a", messageId: "old") },
            { try await $0.discard(roomId: "!a", messageId: "old") },
        ]
        for remove in removals {
            let (account, client, room, timeline, gate) = try await failedWithNoWatch()
            defer { gate.finish() }
            // the chat is open already, so only the watch can start its queue during the removal.
            room.busy = true
            _ = try await account.messages(roomId: "!a", limit: 1)
            room.busy = false
            let redacting = FakeLocked(wrappedValue: false), redacted = FakeLocked(wrappedValue: false)
            defer { redacted.wrappedValue = true }
            timeline.whileRedacting = {
                redacting.wrappedValue = true
                while !redacted.wrappedValue { try? await Task.sleep(nanoseconds: 5_000_000) }
            }
            let removal = Task { try await remove(account) }
            try await waitFor(2, "the removal") { redacting.wrappedValue }
            gate.finish()
            try await waitFor(2, "the late watch") { client.queueListener != nil }
            try await Task.sleep(nanoseconds: 200_000_000)
            XCTAssertEqual(room.server, [], "the queues started during the removal")
            redacted.wrappedValue = true
            try await removal.value
            XCTAssertEqual(room.server, ["later"])
            try await account.signOut()
        }
    }

    func testSignOutWaitsForAStartInFlightAndLeavesTheQueuesOff() async throws {
        try await endsDuringAStart { try await $0.signOut() }
    }

    func testAnEndedLoginWaitsForAStartInFlightAndLeavesTheQueuesOff() async throws {
        try await endsDuringAStart { await $0.stopSync() }
    }

    private func endsDuringAStart(_ end: @escaping @Sendable (MatrixAccount) async throws -> Void) async throws {
        let client = FakeClient(), entered = FakeLocked(wrappedValue: false)
        let gate = FakeLocked(wrappedValue: false), ended = FakeLocked(wrappedValue: false)
        defer { gate.wrappedValue = true }
        client.whileSwitching = { on in
            if on {
                entered.wrappedValue = true
                while !gate.wrappedValue { try? await Task.sleep(nanoseconds: 5_000_000) }
            }
            client.switches.append(on)
        }
        let account = try fakeAccount(client, in: self)
        account.setForeground(true)
        try await waitFor(2, "the queues' start") { entered.wrappedValue }
        let teardown = Task { try await end(account); ended.wrappedValue = true }
        try await Task.sleep(nanoseconds: 200_000_000)
        XCTAssertFalse(ended.wrappedValue, "the teardown did not wait for the start in flight")
        gate.wrappedValue = true
        try await teardown.value
        try await Task.sleep(nanoseconds: 100_000_000)
        XCTAssertFalse(client.sendQueuesEnabled, "the queues were left on")
        XCTAssertEqual(client.switches.last, false)
    }

    /// A chat not open yet, whose message "old" the busy server turned away before any watch listened, with another
    /// waiting behind it. The server is free again.
    private func failedWithNoWatch() async throws -> (MatrixAccount, FakeClient, QueueRoom, QueueTimeline, AsyncStream<Void>.Continuation) {
        let (client, room, gate) = stalledWatch()
        room.waiting = ["old", "later"]
        let timeline = QueueTimeline(room, [FakeItem("old", own: true)])
        room.timelineFake = timeline
        let account = try fakeAccount(client, in: self)
        account.sendQueuePatience = .milliseconds(300)
        account.setForeground(true)
        try await waitFor(5, "the failed send") { room.refusals > 0 }
        room.busy = false
        return (account, client, room, timeline, gate)
    }

    /// A subscription that waits for the gate, and a busy server for the message an earlier launch left.
    private func stalledWatch() -> (FakeClient, QueueRoom, AsyncStream<Void>.Continuation) {
        let client = FakeClient(), room = QueueRoom(), gate = AsyncStream<Void>.makeStream()
        (room.waiting, room.busy) = (["old"], true)
        client.knownRooms = [room]
        client.whileSwitching = { room.enableSendQueue(enable: $0) }
        client.whileSubscribing = { for await _ in gate.stream {} }
        return (client, room, gate.continuation)
    }

    func testSignOutDoesNotWaitForAStuckSubscription() async throws {
        let client = FakeClient(), gate = AsyncStream<Void>.makeStream()
        defer { gate.continuation.finish() }
        let entered = FakeLocked(wrappedValue: false), ended = FakeLocked(wrappedValue: false)
        client.services = [FakeSyncService(.ready)]
        client.whileSubscribing = {
            entered.wrappedValue = true
            for await _ in gate.stream {}
        }
        let account = try fakeAccount(client, in: self)
        let start = Task { try await account.startSync(timeout: 10) }
        try await waitFor(2, "subscription") { entered.wrappedValue }
        let logout = Task {
            try await account.signOut()
            ended.wrappedValue = true
        }
        try await waitFor(1, "sign-out before the watch returns") { ended.wrappedValue }
        gate.continuation.finish()
        try await logout.value
        _ = await start.result
        try await client.assertSendQueueStarts(0)
    }

    func testANewMessageGoesAfterOneThatFailedForNowStoppedTheQueue() async throws {
        let room = QueueRoom(running: true)
        let account = try account(room, QueueTimeline(room))
        room.busy = true
        _ = try await account.send(roomId: "!a", text: "first")
        XCTAssertEqual(room.server, [])
        room.busy = false
        _ = try await account.send(roomId: "!a", text: "second")
        XCTAssertEqual(room.server, ["send 1", "send 2"], "the second message waits for ever")
    }

    func testAForwardReachesEveryOtherChatWhenOneRefusesItAndSaysWhich() async throws {
        let client = FakeClient(), log = SendLog()
        let source = QueueRoom(), targets = ["!b", "!gone", "!c"].map { QueueRoom($0, running: true) }
        source.timelineFake = QueueTimeline(source, [FakeItem("m", eventId: "$m")])
        for target in targets { target.timelineFake = QueueTimeline(target, log: log) }
        (targets[1].timelineFake as! QueueTimeline).refuses = true
        client.knownRooms = [source] + targets
        let account = try fakeAccount(client, in: self)
        let failed = try await account.forward(roomId: "!a", messageId: "$m", to: ["!b", "!gone", "!c"])
        XCTAssertEqual(log.attempts, ["!b", "!gone", "!c"], "one send to each chat, in the order asked")
        XCTAssertEqual(targets.map(\.server), [["send 1"], [], ["send 1"]])
        XCTAssertEqual(failed, ["!gone"])
    }

    func testADeleteTakesAWaitingMessageOutBeforeTheQueueStartsAgain() async throws {
        try await removesAWaitingMessage { try await $0.delete(roomId: "!a", messageId: "unwanted") }
    }

    func testADiscardTakesAWaitingMessageOutBeforeTheQueueStartsAgain() async throws {
        try await removesAWaitingMessage { try await $0.discard(roomId: "!a", messageId: "unwanted") }
    }

    private func removesAWaitingMessage(_ remove: (MatrixAccount) async throws -> Void) async throws {
        let room = QueueRoom()
        room.waiting = ["unwanted", "later"]
        let account = try account(room, QueueTimeline(room, [FakeItem("unwanted", own: true)]))
        try await remove(account)
        XCTAssertFalse(room.server.contains("unwanted"), "the removed message was sent")
        XCTAssertEqual(room.server, ["later"], "the messages behind it still wait")
    }

    // a queue started while the message still waits in it would send what the person deleted.
    func testADeleteTheServerRefusesStartsTheQueueOnlyForASentMessage() async throws {
        for (item, id, sent) in [(FakeItem("m", eventId: "$m", own: true), "$m", ["later"]), (FakeItem("m", own: true), "m", [])] {
            let room = QueueRoom()
            room.waiting = ["later"]
            let timeline = QueueTimeline(room, [item])
            timeline.refuses = true
            let account = try account(room, timeline)
            do {
                try await account.delete(roomId: "!a", messageId: id)
                XCTFail("the refusal was lost")
            } catch is Refused {}
            XCTAssertEqual(room.server, sent, id)
        }
    }

    // the saved copy shows a failed message before the live rows have it.
    func testARetryAndADiscardSaySoWhenTheChatHasNotLoadedTheMessageAndStartNothing() async throws {
        for remove in [MatrixAccount.retry, MatrixAccount.discard] {
            let room = QueueRoom()
            let account = try account(room, QueueTimeline(room))
            do {
                try await remove(account)("!a", "m", 30)
                XCTFail("nothing was said")
            } catch MatrixCoreError.noMessage("m") {}
            XCTAssertFalse(room.running)
        }
    }

    private func account(_ room: QueueRoom, _ timeline: QueueTimeline) throws -> MatrixAccount {
        room.timelineFake = timeline
        let client = FakeClient()
        client.knownRooms = [room]
        return try fakeAccount(client, in: self)
    }
}

private struct Refused: Error {}

/// A chat as the sdk keeps it: while its queue is stopped, messages wait in it.
private final class QueueRoom: FakeRoom, @unchecked Sendable {
    @FakeLocked var running = false
    @FakeLocked var busy = false
    @FakeLocked var waiting: [String] = []
    @FakeLocked var server: [String] = []
    @FakeLocked var sends = 0
    /// How many sends a busy server turned away.
    @FakeLocked var refusals = 0
    init(_ id: String = "!a", running: Bool = false) {
        super.init(id)
        self.running = running
    }
    required init(unsafeFromHandle handle: UInt64) { fatalError() }
    override func enableSendQueue(enable: Bool) { running = enable; flush() }
    override func clearComposerDraft(threadRoot: String?) async throws {}
    func put() {
        sends += 1
        waiting.append("send \(sends)")
        flush()
    }
    private func flush() {
        while running, let next = waiting.first {
            if busy { running = false; refusals += 1; return }
            server.append(next)
            waiting.removeFirst()
        }
    }
}

private final class Sent: SendHandle, @unchecked Sendable {
    init() { super.init(noHandle: .init()) }
    required init(unsafeFromHandle handle: UInt64) { fatalError() }
}

/// The chats asked to send, over all that share it, in order.
private final class SendLog: @unchecked Sendable {
    @FakeLocked var attempts: [String] = []
}

private final class QueueTimeline: FakeChatTimeline, @unchecked Sendable {
    unowned let room: QueueRoom
    @FakeLocked var refuses = false
    /// Runs before a removal takes effect: a test holds it up here.
    @FakeLocked var whileRedacting: (() async -> Void)?
    private let log: SendLog?
    init(_ room: QueueRoom, _ opening: [TimelineItem] = [], log: SendLog? = nil) {
        self.room = room
        self.log = log
        super.init(opening)
    }
    required init(unsafeFromHandle handle: UInt64) { fatalError() }
    private func put() throws -> SendHandle {
        log?.attempts.append(room.roomId)
        if refuses { throw Refused() }
        room.put()
        return Sent()
    }
    override func send(msg: RoomMessageEventContentWithoutRelation) async throws -> SendHandle { try put() }
    override func sendReply(msg: RoomMessageEventContentWithoutRelation, eventId: String) async throws -> SendHandle { try put() }
    override func redactEvent(eventOrTransactionId: EventOrTransactionId, reason: String?) async throws {
        await whileRedacting?()
        if refuses { throw Refused() }
        if case .transactionId(let id) = eventOrTransactionId { room.waiting.removeAll { $0 == id } }
    }
    override func retrySend(itemId: EventOrTransactionId, target: SendTarget) async throws -> Bool { true }
}
