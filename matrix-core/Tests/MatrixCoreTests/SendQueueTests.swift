@testable import MatrixCore
import MatrixRustSDK
import XCTest

/// A failed send stops a chat's send queue: what starts it again, and what must not. On a fake SDK.
final class SendQueueTests: XCTestCase {
    func testANewMessageGoesAfterOneThatFailedForNowStoppedTheQueue() async throws {
        let room = QueueRoom(running: true)
        let account = try account(room, QueueTimeline(room))
        room.busy = true
        _ = try await account.send(roomId: "!a", text: "first")
        XCTAssertEqual(room.server, [])
        room.busy = false
        _ = try await account.send(roomId: "!a", text: "second")
        XCTAssertEqual(room.server, ["message 1", "message 2"], "the second message waits for ever")
    }

    func testAForwardReachesEveryOtherChatWhenOneRefusesItAndSaysWhich() async throws {
        let client = FakeClient()
        let source = QueueRoom(), targets = ["!b", "!gone", "!c"].map { QueueRoom($0, running: true) }
        source.timelineFake = QueueTimeline(source, [FakeItem("m", eventId: "$m")])
        for target in targets { target.timelineFake = QueueTimeline(target) }
        (targets[1].timelineFake as! QueueTimeline).refuses = true
        client.knownRooms = [source] + targets
        let account = try fakeAccount(client, in: self)
        let failed = try await account.forward(roomId: "!a", messageId: "$m", to: ["!b", "!gone", "!c"])
        XCTAssertEqual(targets.map(\.server.count), [1, 0, 1])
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
    @FakeLocked var puts = 0
    init(_ id: String = "!a", running: Bool = false) {
        super.init(id)
        self.running = running
    }
    required init(unsafeFromHandle handle: UInt64) { fatalError() }
    override func enableSendQueue(enable: Bool) { running = enable; flush() }
    override func clearComposerDraft(threadRoot: String?) async throws {}
    /// The content is the sdk's own object, which tells no text: the messages are numbered.
    func put() {
        puts += 1
        waiting.append("message \(puts)")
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

private final class QueueTimeline: FakeChatTimeline, @unchecked Sendable {
    unowned let room: QueueRoom
    @FakeLocked var refuses = false
    init(_ room: QueueRoom, _ opening: [TimelineItem] = []) {
        self.room = room
        super.init(opening)
    }
    required init(unsafeFromHandle handle: UInt64) { fatalError() }
    private func put() throws -> SendHandle {
        if refuses { throw Refused() }
        room.put()
        return Sent()
    }
    override func send(msg: RoomMessageEventContentWithoutRelation) async throws -> SendHandle { try put() }
    override func sendReply(msg: RoomMessageEventContentWithoutRelation, eventId: String) async throws -> SendHandle { try put() }
    override func redactEvent(eventOrTransactionId: EventOrTransactionId, reason: String?) async throws {
        if refuses { throw Refused() }
        if case .transactionId(let id) = eventOrTransactionId { room.waiting.removeAll { $0 == id } }
    }
    override func retrySend(itemId: EventOrTransactionId, target: SendTarget) async throws -> Bool { true }
}
