@testable import MatrixCore
import MatrixRustSDK
import XCTest

/// Which refused changes a timeline's diffs ask to withdraw, which refused edit they give back, and which edit
/// it aborts. On a fake SDK.
final class RefusedChangeBatchTests: XCTestCase {
    private let refused = EventSendState.sendingFailed(error: .crossVerificationRequired, isRecoverable: false)
    private let retrying = EventSendState.sendingFailed(error: .crossVerificationRequired, isRecoverable: true)

    func testARefusalThatTheSameBatchReplacesAsksForNothing() async throws {
        let (items, asked) = timeline()
        items.onUpdate(diff: [.append(values: [item(edit: refused, redaction: refused, reaction: refused)]),
                              .set(index: 0, value: item(edit: retrying, redaction: retrying, reaction: retrying))])
        XCTAssertNil(items.refusedEdit)
        try await assertAsked(asked, [])
    }

    func testARefusalReplayedWhileItsWithdrawalRunsAsksOnce() async throws {
        let (items, asked) = timeline()
        asked.held = true
        items.onUpdate(diff: [.append(values: [item(redaction: refused, reaction: refused)]),
                              .set(index: 0, value: item(redaction: refused, reaction: refused))])
        items.onUpdate(diff: [.reset(values: [item(redaction: refused, reaction: refused)])])
        try await assertAsked(asked, [.redaction, .reaction(key: "👍")])
        asked.held = false
    }

    func testARefusalAfterTheLastOneWentAsksAgain() async throws {
        let (items, asked) = timeline()
        items.onUpdate(diff: [.append(values: [item(redaction: refused)])])
        try await assertAsked(asked, [.redaction])
        items.onUpdate(diff: [.set(index: 0, value: item())])
        items.onUpdate(diff: [.set(index: 0, value: item(redaction: refused))])
        try await assertAsked(asked, [.redaction, .redaction])
    }

    func testAWithdrawalThatFailedIsAskedForAgain() async throws {
        let (items, asked) = timeline(failing: true)
        items.retryCooldown = .zero
        items.onUpdate(diff: [.append(values: [item(redaction: refused)])])
        try await assertAsked(asked, [.redaction])
        items.onUpdate(diff: [.set(index: 0, value: item(redaction: refused))])
        try await assertAsked(asked, [.redaction, .redaction])
    }

    func testARefusedItemThatTheSameBatchTakesOutAsksForNothing() async throws {
        for removal in removals {
            let (items, asked) = timeline()
            items.onUpdate(diff: [.append(values: [item(edit: refused, redaction: refused)]), removal])
            XCTAssertNil(items.refusedEdit, "\(removal)")
            try await assertAsked(asked, [])
        }
    }

    func testARefusedItemThatComesBackAfterEvictionAsksAgain() async throws {
        for removal in removals {
            let (items, asked) = timeline()
            items.onUpdate(diff: [.append(values: [item(redaction: refused)])])
            try await assertAsked(asked, [.redaction])
            items.onUpdate(diff: [removal])
            items.onUpdate(diff: [.append(values: [item(redaction: refused)])])
            try await assertAsked(asked, [.redaction, .redaction])
        }
    }

    func testAWithdrawalThatKeepsFailingStopsAtTheCap() async throws {
        let (items, asked) = timeline(failing: true)
        items.retryCooldown = .zero
        items.onUpdate(diff: [.append(values: [item(redaction: refused)])])
        for _ in 0..<5 {
            try await Task.sleep(nanoseconds: 20_000_000)
            items.onUpdate(diff: [.set(index: 0, value: item(redaction: refused))])
        }
        try await assertAsked(asked, [.redaction, .redaction, .redaction])
        // a later refusal, after this one went, starts afresh.
        items.onUpdate(diff: [.set(index: 0, value: item())])
        items.onUpdate(diff: [.set(index: 0, value: item(redaction: refused))])
        try await assertAsked(asked, [.redaction, .redaction, .redaction, .redaction])
    }

    func testAFailedWithdrawalWaitsOutItsCooldown() async throws {
        let (items, asked) = timeline(failing: true)
        items.retryCooldown = .seconds(60)
        items.onUpdate(diff: [.append(values: [item(redaction: refused)])])
        try await assertAsked(asked, [.redaction])
        items.onUpdate(diff: [.set(index: 0, value: item(redaction: refused))])
        try await assertAsked(asked, [.redaction])
        items.retryCooldown = .zero
        items.onUpdate(diff: [.set(index: 0, value: item(redaction: refused))])
        try await assertAsked(asked, [.redaction, .redaction])
    }

    func testATimelineThatWithdrawsNothingKeepsNoRecord() {
        let items = TimelineItems(me: "@me:example.org")
        items.onUpdate(diff: [.append(values: [item(redaction: refused, reaction: refused)])])
        XCTAssertEqual(items.withdrawalCount, 0)
    }

    func testARefusalGoneBeforeItsWithdrawalStartsAbortsNothing() async throws {
        let (items, asked) = timeline()
        let held = Held()
        items.startWithdrawal = { held.add($0) }
        items.onUpdate(diff: [.append(values: [item(reaction: refused)])])
        // the same reaction again, on its way: the old refusal's withdrawal must leave it alone.
        items.onUpdate(diff: [.set(index: 0, value: item(reaction: .notSentYet(progress: nil)))])
        await held.run()
        try await assertAsked(asked, [])
        XCTAssertEqual(items.withdrawalCount, 0)
    }

    func testOnlyARefusedEditIsAborted() async throws {
        let timeline = EditTimeline()
        for state in [nil, retrying] {
            try await timeline.abortRefusedEdit(of: XCTUnwrap(item(edit: state, redaction: refused).asEvent()))
        }
        XCTAssertEqual(timeline.aborted, [])
        try await timeline.abortRefusedEdit(of: XCTUnwrap(item(edit: refused).asEvent()))
        XCTAssertEqual(timeline.aborted, [.edit])
    }

    private var removals: [TimelineDiff] {
        [.remove(index: 0), .popFront, .popBack, .clear, .truncate(length: 0), .reset(values: [])]
    }

    func testRetryableChangesAndOrdinarySendsStay() async throws {
        let (items, asked) = timeline()
        items.onUpdate(diff: [.append(values: [item(edit: retrying, redaction: retrying, reaction: retrying),
                                               item("$2", local: refused), item("$3", local: retrying)])])
        XCTAssertNil(items.refusedEdit)
        try await assertAsked(asked, [])
    }

    func testARefusedEditKeepsItsTextAndIsNotWithdrawn() async throws {
        let (items, asked) = timeline()
        items.onUpdate(diff: [.append(values: [item(body: "**new** text", edit: refused)])])
        items.onUpdate(diff: [.set(index: 0, value: item(body: "**new** text", edit: refused))])
        XCTAssertEqual(items.refusedEdit, RefusedEdit(messageId: "row-$1", text: "**new** text"))
        try await assertAsked(asked, [])
    }

    private func timeline(failing: Bool = false) -> (TimelineItems, Asked) {
        let items = TimelineItems(me: "@me:example.org"), asked = Asked()
        items.onRefused = { _, change in
            asked.add(change)
            while asked.held { try await Task.sleep(nanoseconds: 10_000_000) }
            if failing { throw CancellationError() }
        }
        return (items, asked)
    }

    private func assertAsked(_ asked: Asked, _ expected: [SendTarget], line: UInt = #line) async throws {
        try await Task.sleep(nanoseconds: 100_000_000)
        // the withdrawals run as tasks of their own, in no set order.
        XCTAssertEqual(asked.all.map { "\($0)" }.sorted(), expected.map { "\($0)" }.sorted(), line: line)
    }

    private func item(_ id: String = "$1", body: String = "old", local: EventSendState? = nil, edit: EventSendState? = nil,
                      redaction: EventSendState? = nil, reaction: EventSendState? = nil) -> TimelineItem {
        let content = MessageContent(msgType: .text(content: .init(body: body, formatted: nil)), body: body, isEdited: false, mentions: nil)
        let reactions = reaction.map { [Reaction(key: "👍", senders: [.init(senderId: "@me:example.org", timestamp: 1, sendState: $0)])] } ?? []
        return Item("row-\(id)", EventTimelineItem(
            isRemote: true, eventOrTransactionId: .eventId(eventId: id), sender: "@me:example.org", senderProfile: .unavailable,
            forwarder: nil, forwarderProfile: nil, isOwn: true, isEditable: true,
            content: .msgLike(content: .init(kind: .message(content: content), inReplyTo: nil, threadRoot: nil, threadSummary: nil)),
            reactions: reactions, eventTypeRaw: "m.room.message", timestamp: 1, localSendState: local, editSendState: edit,
            redactionSendState: redaction, localCreatedAt: nil, readReceipts: [:], origin: nil, canBeRepliedTo: true,
            lazyProvider: .init(noHandle: .init())))
    }
}

private final class Asked: @unchecked Sendable {
    private let lock = NSLock()
    private var changes: [SendTarget] = []
    private var holding = false
    var held: Bool {
        get { lock.withLock { holding } }
        set { lock.withLock { holding = newValue } }
    }
    var all: [SendTarget] { lock.withLock { changes } }
    func add(_ change: SendTarget) { lock.withLock { changes.append(change) } }
}

private final class Held: @unchecked Sendable {
    private let lock = NSLock()
    private var work: [@Sendable () async -> Void] = []
    func add(_ next: @escaping @Sendable () async -> Void) { lock.withLock { work.append(next) } }
    func run() async { for next in lock.withLock({ work }) { await next() } }
}

private final class EditTimeline: Timeline, @unchecked Sendable {
    private let lock = NSLock()
    private var targets: [SendTarget] = []
    var aborted: [SendTarget] { lock.withLock { targets } }
    init() { super.init(noHandle: .init()) }
    required init(unsafeFromHandle handle: UInt64) { fatalError() }
    override func abortSend(itemId: EventOrTransactionId, target: SendTarget) async throws -> Bool {
        lock.withLock { targets.append(target) }
        return true
    }
}

private final class Item: TimelineItem, @unchecked Sendable {
    let name: String, event: EventTimelineItem
    init(_ name: String, _ event: EventTimelineItem) {
        self.name = name
        self.event = event
        super.init(noHandle: .init())
    }
    required init(unsafeFromHandle handle: UInt64) { fatalError() }
    override func uniqueId() -> TimelineUniqueId { .init(id: name) }
    override func asEvent() -> EventTimelineItem? { event }
}
