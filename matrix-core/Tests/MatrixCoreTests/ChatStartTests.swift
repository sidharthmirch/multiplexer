@testable import MatrixCore
import MatrixRustSDK
import XCTest

/// A chat that reached its first message asks the server for older ones again only after the sdk cleared it.
final class ChatStartTests: XCTestCase {
    func testAChatClearedAroundAnUnsentMessagePagesBackAgain() async throws {
        let (chat, pages) = try await chatAtItsStart()
        chat.items.onUpdate(diff: [.pushBack(value: Row("unsent", isRemote: false))])
        // the sdk removes the rows one by one, to keep the unsent message, then adds the newest.
        chat.items.onUpdate(diff: (0..<3).map { _ in .remove(index: 0) } + [.insert(index: 0, value: Row("4"))])
        try await chat.showOlder(20)
        XCTAssertEqual(pages.asked, 2)
    }

    func testARowRemovedFromAChatAtItsStartAsksForNothing() async throws {
        let (chat, pages) = try await chatAtItsStart()
        // a send becomes its event, and one message goes.
        chat.items.onUpdate(diff: [.pushBack(value: Row("echo", isRemote: false))])
        chat.items.onUpdate(diff: [.remove(index: 3), .pushBack(value: Row("4")), .remove(index: 1)])
        try await chat.showOlder(20)
        XCTAssertEqual(pages.asked, 1)
        XCTAssertTrue(chat.atStart)
    }

    private func chatAtItsStart() async throws -> (LiveTimeline, Pages) {
        let items = TimelineItems(me: "@me:example.org"), pages = Pages(noHandle: .init())
        items.onUpdate(diff: [.append(values: ["1", "2", "3"].map { Row($0) })])
        let chat = LiveTimeline(timeline: pages, items: items, handle: NoWatch(noHandle: .init()))
        try await chat.showOlder(20)
        XCTAssertEqual(pages.asked, 1)
        XCTAssertTrue(chat.atStart)
        return (chat, pages)
    }
}

/// A timeline with nothing older: each page back reaches the room's start.
private final class Pages: Timeline, @unchecked Sendable {
    private(set) var asked = 0

    override func paginateBackwards(numEvents: UInt16) async throws -> Bool {
        asked += 1
        return true
    }
}

private final class NoWatch: TaskHandle, @unchecked Sendable {
    override func cancel() {}
}

/// A timeline row made here, not by the sdk.
private final class Row: TimelineItem, @unchecked Sendable {
    private let id: String, isRemote: Bool

    init(_ id: String, isRemote: Bool = true) {
        self.id = id
        self.isRemote = isRemote
        super.init(noHandle: .init())
    }

    required init(unsafeFromHandle handle: UInt64) { fatalError("not from the sdk") }

    override func uniqueId() -> TimelineUniqueId { .init(id: id) }

    override func asEvent() -> EventTimelineItem? {
        let text = MessageContent(msgType: .text(content: .init(body: id, formatted: nil)), body: id, isEdited: false, mentions: nil)
        return EventTimelineItem(
            isRemote: isRemote, eventOrTransactionId: isRemote ? .eventId(eventId: "$\(id)") : .transactionId(transactionId: id),
            sender: "@me:example.org", senderProfile: .unavailable, forwarder: nil, forwarderProfile: nil, isOwn: true, isEditable: true,
            content: .msgLike(content: .init(kind: .message(content: text), inReplyTo: nil, threadRoot: nil, threadSummary: nil)),
            reactions: [], eventTypeRaw: "m.room.message", timestamp: 1, localSendState: isRemote ? nil : .notSentYet(progress: nil),
            editSendState: nil, redactionSendState: nil, localCreatedAt: nil, readReceipts: [:], origin: nil, canBeRepliedTo: isRemote,
            lazyProvider: LazyTimelineItemProvider(noHandle: .init()))
    }
}
