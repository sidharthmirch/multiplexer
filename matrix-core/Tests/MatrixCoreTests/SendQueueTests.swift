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

    func testAWaitingDeleteHoldsTheRoomWhileASecondSendQueues() async throws {
        let room = QueueRoom()
        let timeline = QueueTimeline(room, [FakeItem("unwanted", own: true)])
        let account = try account(room, timeline)
        _ = try await account.messages(roomId: "!a", limit: 20)
        room.waiting = ["unwanted"]
        let entered = FakeLocked(wrappedValue: false), release = AsyncStream<Void>.makeStream()
        timeline.whileRedacting = {
            entered.wrappedValue = true
            for await _ in release.stream {}
        }
        let deleting = Task { try await account.delete(roomId: "!a", messageId: "unwanted") }
        defer { release.continuation.finish() }
        try await waitFor(2, "delete entered") { entered.wrappedValue }
        try await account.send(roomId: "!a", text: "keep waiting")
        XCTAssertTrue(room.server.isEmpty)
        release.continuation.finish()
        try await deleting.value
        XCTAssertEqual(room.server, ["send 1"])
    }

    private func removesAWaitingMessage(_ remove: (MatrixAccount) async throws -> Void) async throws {
        let room = QueueRoom()
        room.waiting = ["unwanted", "later"]
        let account = try account(room, QueueTimeline(room, [FakeItem("unwanted", own: true)]))
        try await remove(account)
        XCTAssertFalse(room.server.contains("unwanted"), "the removed message was sent")
        XCTAssertEqual(room.server, ["later"], "the messages behind it still wait")
    }

    func testARefusedRemoteDeleteStillStartsTheQueue() async throws {
        let room = QueueRoom()
        room.waiting = ["later"]
        let timeline = QueueTimeline(room, [FakeItem("m", eventId: "$m", own: true)])
        timeline.refuses = true
        let account = try account(room, timeline)
        do {
            try await account.delete(roomId: "!a", messageId: "$m")
            XCTFail("the refusal was lost")
        } catch is Refused {}
        XCTAssertEqual(room.server, ["later"])
    }

    func testALocalDeleteRecoversWhenTheChatTimelineThrows() async throws {
        let room = QueueRoom()
        room.waiting = ["unwanted", "later"]
        room.timelineFailures = 1
        let account = try account(room, QueueTimeline(room))
        try await account.delete(roomId: "!a", messageId: "unwanted")
        XCTAssertEqual(room.server, ["later"])
        XCTAssertTrue(room.waiting.isEmpty)
    }

    func testALocalDeleteRecoversAfterRedactionThrowsAndAnotherSendsTimerExpires() async throws {
        let client = FakeClient(), room = QueueRoom(), release = AsyncStream<Void>.makeStream()
        defer { release.continuation.finish() }
        let timeline = QueueTimeline(room, [FakeItem("unwanted", own: true)])
        room.timelineFake = timeline
        client.knownRooms = [room]
        let account = try fakeAccount(client, in: self)
        _ = try await account.messages(roomId: "!a", limit: 20)
        room.waiting = ["earlier", "unwanted", "later"]
        let entered = FakeLocked(wrappedValue: false)
        timeline.refuses = true
        timeline.whileRedacting = {
            entered.wrappedValue = true
            for await _ in release.stream {}
        }
        let deleting = Task { try await account.delete(roomId: "!a", messageId: "unwanted") }
        try await waitFor(2, "delete entered") { entered.wrappedValue }
        let listener = try XCTUnwrap(client.queueListener)
        listener.onUpdate(roomId: "!a", update: .sendError(transactionId: "earlier", error: .genericApiError(msg: "busy"), isRecoverable: true))
        try await Task.sleep(for: .milliseconds(5200))
        XCTAssertTrue(room.server.isEmpty)
        release.continuation.finish()
        try await deleting.value
        XCTAssertEqual(room.server, ["earlier", "later"])
        timeline.refuses = false
        _ = try await account.send(roomId: "!a", text: "next")
        XCTAssertEqual(room.server, ["earlier", "later", "send 1"])
    }

    func testAStillQueuedDeleteStaysPausedAcrossRelaunchUntilItCanBeCancelled() async throws {
        let store = FileManager.default.temporaryDirectory.appendingPathComponent("mux-fake-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: store, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: store) }
        let room = QueueRoom(), otherRoom = QueueRoom("!b")
        let timeline = QueueTimeline(room, [FakeItem("unwanted", own: true), FakeItem("also-unwanted", own: true)])
        room.timelineFake = timeline
        room.waiting = ["unwanted", "also-unwanted", "later"]
        otherRoom.waiting = ["other"]
        timeline.refuses = true
        timeline.refusesAbort = true
        let client = FakeClient()
        client.knownRooms = [room, otherRoom]
        do {
            let account = try MatrixAccount(client: client, storeDirectory: store)
            do {
                try await account.delete(roomId: "!a", messageId: "unwanted")
                XCTFail("the refusal was lost")
            } catch is Refused {}
            XCTAssertTrue(room.server.isEmpty)
            await account.stopSync()
        }

        let resumedClient = FakeClient()
        resumedClient.knownRooms = [room, otherRoom]
        let account = try MatrixAccount(client: resumedClient, storeDirectory: store)
        timeline.refuses = false
        try await account.discard(roomId: "!a", messageId: "also-unwanted")
        _ = try await account.send(roomId: "!a", text: "next")
        XCTAssertEqual(room.waiting, ["unwanted", "later", "send 1"])
        XCTAssertTrue(room.server.isEmpty)
        XCTAssertEqual(otherRoom.server, ["other"])
        try await resumedClient.assertSendQueueStarts(0)
        timeline.refusesAbort = false
        try await waitFor(8, "recovery drains only the remaining sends") { room.server == ["later", "send 1"] }
        XCTAssertTrue(room.waiting.isEmpty)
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
    @FakeLocked var timelineFailures = 0
    init(_ id: String = "!a", running: Bool = false) {
        super.init(id)
        self.running = running
    }
    required init(unsafeFromHandle handle: UInt64) { fatalError() }
    override func enableSendQueue(enable: Bool) { running = enable; flush() }
    override func isSendQueueEnabled() -> Bool { running }
    override func timeline() async throws -> Timeline {
        if timelineFailures > 0 { timelineFailures -= 1; throw Refused() }
        return try await super.timeline()
    }
    override func subscribeToSendQueueUpdates(listener: SendQueueListener) async throws -> TaskHandle {
        for id in waiting { listener.onUpdate(update: .newLocalEvent(transactionId: id)) }
        return FakeTaskHandle()
    }
    override func clearComposerDraft(threadRoot: String?) async throws {}
    func put() {
        sends += 1
        waiting.append("send \(sends)")
        flush()
    }
    private func flush() {
        while running, let next = waiting.first {
            if busy { running = false; return }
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
    @FakeLocked var refusesAbort = false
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
    override func abortSend(itemId: EventOrTransactionId, target: SendTarget) async throws -> Bool {
        if refusesAbort { throw Refused() }
        guard case .transactionId(let id) = itemId, room.waiting.contains(id) else { return false }
        room.waiting.removeAll { $0 == id }
        return true
    }
    override func retrySend(itemId: EventOrTransactionId, target: SendTarget) async throws -> Bool { true }
}
