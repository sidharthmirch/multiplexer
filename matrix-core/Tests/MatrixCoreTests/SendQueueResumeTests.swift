@testable import MatrixCore
import MatrixRustSDK
import XCTest

/// A send that failed for now stops the chat's send queue; the next thing done in the chat starts it again.
final class SendQueueResumeTests: XCTestCase {
    func testANewMessageStartsTheStoppedQueue() async throws {
        let (account, chat) = try chat(waiting: "m")
        _ = try await account.send(roomId: "!a", text: "next")
        XCTAssertEqual(chat.server, ["m", "sent"])
    }

    func testAnEditChangesTheWaitingMessageBeforeTheQueueStarts() async throws {
        let (account, chat) = try chat(waiting: "m", "later")
        try await account.edit(roomId: "!a", messageId: "m", text: "changed")
        XCTAssertEqual(chat.server, ["edited m", "later"])
    }

    func testADeleteTakesTheWaitingMessageOutBeforeTheQueueStarts() async throws {
        let (account, chat) = try chat(waiting: "m", "later")
        try await account.delete(roomId: "!a", messageId: "m")
        XCTAssertEqual(chat.server, ["later"])
    }

    func testADiscardTakesTheWaitingMessageOutBeforeTheQueueStarts() async throws {
        let (account, chat) = try chat(waiting: "m", "later")
        try await account.discard(roomId: "!a", messageId: "m")
        XCTAssertEqual(chat.server, ["later"])
    }

    func testARefusedDeleteOfAWaitingMessageLeavesTheQueueStopped() async throws {
        let (account, chat) = try chat(waiting: "m")
        chat.refusesDelete = true
        do {
            try await account.delete(roomId: "!a", messageId: "m")
            XCTFail("the refusal was lost")
        } catch is Refused {}
        XCTAssertEqual(chat.server, [])
    }

    func testADeleteThatHeldDoesNotFailWithTheRoomLookupAfterIt() async throws {
        let (account, chat) = try chat(waiting: "m")
        chat.losesRoomAfterDelete = true
        try await account.delete(roomId: "!a", messageId: "m")
        XCTAssertEqual(chat.waiting, [])
    }

    /// An account with one open chat, whose queue is stopped with these messages in it. The row is the first one.
    private func chat(waiting: String...) throws -> (MatrixAccount, Chat) {
        let chat = Chat(waiting: waiting)
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        let account = MatrixAccount(client: FakeClient(chat), storeDirectory: directory)
        let items = TimelineItems(me: "@me:example.org")
        items.onUpdate(diff: [.append(values: [Waiting(waiting[0])])])
        let live = LiveTimeline(timeline: FakeTimeline(chat), items: items, handle: NoWatch(noHandle: .init()))
        account.setTimelineForTesting(live, roomId: "!a")
        return (account, chat)
    }
}

private struct Refused: Error {}

/// The chat as the sdk keeps it: while its queue is stopped, messages wait in it.
private final class Chat: @unchecked Sendable {
    var waiting: [String], server: [String] = []
    var refusesDelete = false, losesRoomAfterDelete = false, deleted = false

    init(waiting: [String]) { self.waiting = waiting }

    /// The queue starts stopped. Once started, what waits goes, and what comes after.
    private(set) var running = false

    func start() {
        running = true
        put()
    }

    func put(_ message: String? = nil) {
        if let message { waiting.append(message) }
        guard running else { return }
        server += waiting
        waiting = []
    }
}

private final class FakeClient: Client, @unchecked Sendable {
    private let chat: Chat
    init(_ chat: Chat) { self.chat = chat; super.init(noHandle: .init()) }
    required init(unsafeFromHandle handle: UInt64) { fatalError("not from the sdk") }
    override func enableSendQueueUploadProgress(enable: Bool) {}
    override func getRoom(roomId: String) throws -> Room? {
        if chat.losesRoomAfterDelete && chat.deleted { throw Refused() }
        return FakeRoom(chat)
    }
}

private final class FakeRoom: Room, @unchecked Sendable {
    private let chat: Chat
    init(_ chat: Chat) { self.chat = chat; super.init(noHandle: .init()) }
    required init(unsafeFromHandle handle: UInt64) { fatalError("not from the sdk") }
    override func enableSendQueue(enable: Bool) { chat.start() }
    override func clearComposerDraft(threadRoot: String?) async throws {}
}

private final class FakeTimeline: Timeline, @unchecked Sendable {
    private let chat: Chat
    init(_ chat: Chat) { self.chat = chat; super.init(noHandle: .init()) }
    required init(unsafeFromHandle handle: UInt64) { fatalError("not from the sdk") }

    override func send(msg: RoomMessageEventContentWithoutRelation) async throws -> SendHandle {
        chat.put("sent")
        return SendHandle(noHandle: .init())
    }

    override func edit(eventOrTransactionId: EventOrTransactionId, newContent: EditedContent) async throws {
        guard case .transactionId(let id) = eventOrTransactionId, let index = chat.waiting.firstIndex(of: id) else { return }
        chat.waiting[index] = "edited \(id)"
    }

    override func redactEvent(eventOrTransactionId: EventOrTransactionId, reason: String?) async throws {
        if chat.refusesDelete { throw Refused() }
        if case .transactionId(let id) = eventOrTransactionId { chat.waiting.removeAll { $0 == id } }
        chat.deleted = true
    }
}

private final class NoWatch: TaskHandle, @unchecked Sendable {
    override func cancel() {}
}

/// Your own text message, still in the queue.
private final class Waiting: TimelineItem, @unchecked Sendable {
    private let id: String
    init(_ id: String) { self.id = id; super.init(noHandle: .init()) }
    required init(unsafeFromHandle handle: UInt64) { fatalError("not from the sdk") }
    override func uniqueId() -> TimelineUniqueId { .init(id: id) }

    override func asEvent() -> EventTimelineItem? {
        let text = MessageContent(msgType: .text(content: .init(body: id, formatted: nil)), body: id, isEdited: false, mentions: nil)
        return EventTimelineItem(
            isRemote: false, eventOrTransactionId: .transactionId(transactionId: id),
            sender: "@me:example.org", senderProfile: .unavailable, forwarder: nil, forwarderProfile: nil, isOwn: true, isEditable: true,
            content: .msgLike(content: .init(kind: .message(content: text), inReplyTo: nil, threadRoot: nil, threadSummary: nil)),
            reactions: [], eventTypeRaw: "m.room.message", timestamp: 1, localSendState: .notSentYet(progress: nil),
            editSendState: nil, redactionSendState: nil, localCreatedAt: nil, readReceipts: [:], origin: nil, canBeRepliedTo: false,
            lazyProvider: LazyTimelineItemProvider(noHandle: .init()))
    }
}
