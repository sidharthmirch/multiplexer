@testable import MatrixCore
import MatrixRustSDK
import XCTest

/// Scrolling up in an open chat, on a timeline whose pages the test hands out: no account, no network.
final class OlderMessagesTests: XCTestCase {
    func testFullOpeningReadsNoRowAgainOnRefresh() async {
        let (live, _) = open(loaded: 1...21, showing: 20)
        let row = Row(21)
        live.items.onUpdate(diff: [.reset(values: (1...20).map(Row.init) + [row])])
        live.startFill(to: 20) {}
        let before = row.idReads
        live.startFill(to: 20) {}
        let page = live.page(limit: 20)
        // a row is read as it arrives; only its message is made again.
        XCTAssertEqual(row.idReads - before, 0)
        XCTAssertEqual(page.messages.count, 20)
        XCTAssertFalse(page.atStart)

        live.items.since = 1
        XCTAssertTrue(live.page(limit: 20).atStart)
        live.items.since = 0
        live.items.onUpdate(diff: [.reset(values: [row])])
        live.startFill(to: 20) {}
        await live.waitForFill()
        XCTAssertTrue(live.page(limit: 20).atStart)
    }

    func testLoadedMessagesShowWithoutAPageBack() async throws {
        let (live, pages) = open(loaded: 21...120, showing: 20)
        let began = ContinuousClock.now
        try await live.showOlder(20)
        // the wait for a page's diffs alone takes half a second.
        XCTAssertLessThan(ContinuousClock.now - began, .milliseconds(250))
        XCTAssertEqual(shown(live), Array(81...120))

        // two at once show two pages, with no message skipped or shown twice.
        async let one: Void = live.showOlder(20)
        async let two: Void = live.showOlder(20)
        _ = try await (one, two)
        XCTAssertEqual(shown(live), Array(41...120))
        XCTAssertEqual(pages.asked, 0)
        XCTAssertFalse(live.atStart, "the server has older messages")
    }

    func testTheOpeningsFillNeitherHoldsNorUndoesAScrollUp() async throws {
        let (live, pages) = open(loaded: 1...70, showing: 20)
        live.startFill(to: 30) {}
        try await live.showOlder(20)
        XCTAssertTrue(live.isFilling)
        await live.waitForFill()
        XCTAssertEqual(shown(live), Array(31...70))
        XCTAssertEqual(pages.asked, 0)
    }

    func testFillReportsTheStartEvenWithoutAnotherMessage() async {
        let (live, pages) = open(loaded: 1...5, showing: 20)
        XCTAssertFalse(live.atStart)
        let finished = expectation(description: "the opening asks for a fresh screen")
        live.startFill(to: 20) {
            XCTAssertFalse(live.isFilling)
            finished.fulfill()
        }
        await fulfillment(of: [finished], timeout: 3)
        XCTAssertEqual(pages.asked, 1)
        XCTAssertEqual(shown(live), Array(1...5))
        XCTAssertTrue(live.atStart)
    }

    func testFailedFillClearsSettlingWithoutLoopingThenRetries() async {
        let (live, pages) = open(loaded: 21...25, showing: 20, older: 1...20, failCount: 1)
        let first = expectation(description: "a failed fill still notifies so settling clears")
        live.startFill(to: 20) {
            XCTAssertFalse(live.isFilling)
            first.fulfill()
        }
        await fulfillment(of: [first], timeout: 3)
        XCTAssertEqual(pages.asked, 1)
        XCTAssertFalse(live.atStart)

        // the refresh triggered by the failure's notification does not immediately refill.
        live.startFill(to: 20) { XCTFail("the settling-clear refresh should not refill") }
        XCTAssertFalse(live.isFilling)
        XCTAssertEqual(pages.asked, 1)

        // the next opening or reconnect retries and succeeds without a timeline reset.
        let retry = expectation(description: "the next opening retries and finishes")
        live.startFill(to: 20) {
            XCTAssertFalse(live.isFilling)
            retry.fulfill()
        }
        await fulfillment(of: [retry], timeout: 3)
        XCTAssertEqual(pages.asked, 2)
        XCTAssertEqual(shown(live), Array(6...25))

        live.startFill(to: 20) { XCTFail("a completed fill should not repeat on the same reset") }
        XCTAssertFalse(live.isFilling)
        XCTAssertEqual(pages.asked, 2)
    }

    func testFillNotifiesWhenPageBackAddsNothingWithoutStart() async {
        let (live, pages) = open(loaded: 1...5, showing: 20, reachesStart: false)
        let finished = expectation(description: "a fill that finds no messages or start still notifies")
        live.startFill(to: 20) {
            XCTAssertFalse(live.isFilling)
            finished.fulfill()
        }
        await fulfillment(of: [finished], timeout: 10)
        XCTAssertEqual(pages.asked, 20)
        XCTAssertFalse(live.atStart)

        live.startFill(to: 20) { XCTFail("a fill should not repeat on the same reset after finding nothing") }
        XCTAssertFalse(live.isFilling)
        XCTAssertEqual(pages.asked, 20)
    }

    func testTooFewLoadedPagesBackAndWaitsForItsMessages() async throws {
        let (live, pages) = open(loaded: 46...70, showing: 20, older: 1...45)
        try await live.showOlder(20)
        XCTAssertEqual(shown(live), Array(31...70))
        XCTAssertEqual(pages.asked, 1)
        XCTAssertFalse(live.atStart, "30 loaded messages do not show yet")
        try await live.showOlder(20)
        XCTAssertFalse(live.atStart)
        try await live.showOlder(20)
        XCTAssertEqual(shown(live), Array(1...70))
        XCTAssertEqual(pages.asked, 1)
        XCTAssertTrue(live.atStart)
    }

    func testAResetTimelinePagesBackAgain() async throws {
        let (live, pages) = open(loaded: 1...70, showing: 20, older: 1...60)
        // a sync with a gap leaves only the newest messages.
        live.items.onUpdate(diff: [.reset(values: (61...70).map(Row.init))])
        try await live.showOlder(20)
        XCTAssertGreaterThan(pages.asked, 0)
        XCTAssertEqual(shown(live).last, 70)
        XCTAssertEqual(shown(live), Array(shown(live)[0]...70))
    }

    func testATimelineClearedAroundAFailedSendPagesBackAgain() async throws {
        let (live, pages) = open(loaded: 1...5, showing: 20, older: 1...35)
        // the chat reached its first message, and a send failed.
        live.items.onUpdate(diff: [.pushBack(value: Row(unsent: 99))])
        pages.hold = true
        try await live.showOlder(20)
        XCTAssertTrue(live.atStart)
        pages.hold = false
        // the sdk clears a timeline that holds an unsent message row by row, then adds the newest one.
        live.items.onUpdate(diff: (0..<5).map { _ in .remove(index: 0) } + [.insert(index: 0, value: Row(36))])
        XCTAssertFalse(live.atStart)
        try await live.showOlder(20)
        XCTAssertEqual(pages.asked, 2)
        XCTAssertGreaterThan(shown(live).count, 20)
    }

    func testAResetToAFullScreenStillShowsOlder() async throws {
        let (live, _) = open(loaded: 1...20, showing: 20, older: 21...80)
        // a sync with a gap leaves a full screen, and none of the messages shown before it.
        live.items.onUpdate(diff: [.reset(values: (81...100).map(Row.init))])
        live.startFill(to: 20) {}
        try await live.showOlder(20)
        XCTAssertEqual(shown(live), Array(61...100))
    }

    func testMessagesUpToTheDeleteStayHidden() async throws {
        let (live, pages) = open(loaded: 1...70, showing: 20)
        live.items.since = 40
        try await live.showOlder(20)
        XCTAssertEqual(shown(live), Array(41...70))
        XCTAssertEqual(pages.asked, 0)
        XCTAssertTrue(live.atStart)
    }

    private func open(loaded: ClosedRange<Int>, showing: Int, older: ClosedRange<Int>? = nil,
                      reachesStart: Bool = true, failCount: Int = 0) -> (LiveTimeline, Pages) {
        let items = TimelineItems(me: "@me:example.org"), pages = Pages(items, older, reachesStart: reachesStart, failCount: failCount)
        items.onUpdate(diff: [.reset(values: loaded.map(Row.init))])
        let live = LiveTimeline(timeline: pages, items: items, handle: Handle(noHandle: .init()))
        live.show(last: showing)
        return (live, pages)
    }

    private func shown(_ live: LiveTimeline) -> [Int] { live.shown(limit: 20).compactMap { Int($0.body) } }
}

private enum PageError: Error { case offline }

/// A timeline whose one older page reaches the room's start (unless configured otherwise); its diffs come after the call returns.
private final class Pages: Timeline, @unchecked Sendable {
    private let items: TimelineItems
    private var older: ClosedRange<Int>?
    private let reachesStart: Bool
    private var failLeft: Int
    private(set) var asked = 0
    /// Answers without the older page, which stays for a later ask.
    var hold = false

    init(_ items: TimelineItems, _ older: ClosedRange<Int>?, reachesStart: Bool = true, failCount: Int = 0) {
        self.items = items
        self.older = older
        self.reachesStart = reachesStart
        self.failLeft = failCount
        super.init(noHandle: .init())
    }

    required init(unsafeFromHandle handle: UInt64) { fatalError("not a real timeline") }

    override func paginateBackwards(numEvents: UInt16) async throws -> Bool {
        asked += 1
        if failLeft > 0 { failLeft -= 1; throw PageError.offline }
        guard !hold, let page = older else { return reachesStart }
        older = nil
        Task { [items] in
            try? await Task.sleep(nanoseconds: 100_000_000)
            items.onUpdate(diff: page.reversed().map { .pushFront(value: Row($0)) })
        }
        return reachesStart
    }
}

private final class Handle: TaskHandle, @unchecked Sendable {
    override func cancel() {}
}

/// Message `number`, sent at that time.
private final class Row: TimelineItem, @unchecked Sendable {
    private let number: Int
    private var isRemote = true

    init(_ number: Int) {
        self.number = number
        super.init(noHandle: .init())
    }

    convenience init(unsent number: Int) {
        self.init(number)
        isRemote = false
    }

    required init(unsafeFromHandle handle: UInt64) { fatalError("not a real item") }

    private(set) var idReads = 0

    override func uniqueId() -> TimelineUniqueId {
        idReads += 1
        return .init(id: "\(number)")
    }

    override func asEvent() -> EventTimelineItem? {
        let text = MessageContent(msgType: .text(content: .init(body: "\(number)", formatted: nil)), body: "\(number)", isEdited: false, mentions: nil)
        return EventTimelineItem(
            isRemote: isRemote, eventOrTransactionId: isRemote ? .eventId(eventId: "$\(number)") : .transactionId(transactionId: "\(number)"), sender: "@them:example.org", senderProfile: .pending,
            forwarder: nil, forwarderProfile: nil, isOwn: false, isEditable: false,
            content: .msgLike(content: .init(kind: .message(content: text), inReplyTo: nil, threadRoot: nil, threadSummary: nil)),
            reactions: [], eventTypeRaw: "m.room.message", timestamp: UInt64(number), localSendState: nil, editSendState: nil,
            redactionSendState: nil, localCreatedAt: nil, readReceipts: [:], origin: nil, canBeRepliedTo: true,
            lazyProvider: LazyTimelineItemProvider(noHandle: .init()))
    }
}
