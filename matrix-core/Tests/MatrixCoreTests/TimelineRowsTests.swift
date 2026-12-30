@testable import MatrixCore
import MatrixRustSDK
import XCTest

/// A chat window has the messages that converting the whole timeline gives. On a fake SDK: no server.
private let me = "@me:example.org", bot = "@whatsappbot:example.org"

private final class Item: TimelineItem, @unchecked Sendable {
    let name: String, event: EventTimelineItem?
    /// How often its event was read: what a chat pays for.
    static let lock = NSLock()
    nonisolated(unsafe) static var reads = 0
    init(_ name: String, _ event: EventTimelineItem?) {
        self.name = name
        self.event = event
        super.init(noHandle: .init())
    }
    required init(unsafeFromHandle handle: UInt64) { fatalError() }
    override func uniqueId() -> TimelineUniqueId { .init(id: name) }
    override func asEvent() -> EventTimelineItem? { Self.lock.withLock { Self.reads += 1 }; return event }
}

private final class Quote: InReplyToDetails, @unchecked Sendable {
    let id: String, details: EmbeddedEventDetails
    init(_ id: String, _ details: EmbeddedEventDetails) {
        self.id = id
        self.details = details
        super.init(noHandle: .init())
    }
    required init(unsafeFromHandle handle: UInt64) { fatalError() }
    override func event() -> EmbeddedEventDetails { details }
    override func eventId() -> String { id }
}

private final class SentHandle: SendHandle, @unchecked Sendable {
    init() { super.init(noHandle: .init()) }
    required init(unsafeFromHandle handle: UInt64) { fatalError() }
}

private final class FakeTimeline: Timeline, @unchecked Sendable {
    /// What the listener hears when it is added.
    var opening: [TimelineDiff] = []
    var sending: () -> Void = {}
    var listener: TimelineListener?
    init() { super.init(noHandle: .init()) }
    required init(unsafeFromHandle handle: UInt64) { fatalError() }
    override func addListener(listener: TimelineListener) async -> TaskHandle {
        self.listener = listener
        listener.onUpdate(diff: opening)
        return FakeTaskHandle()
    }
    override func send(msg: RoomMessageEventContentWithoutRelation) async throws -> SendHandle { sending(); return SentHandle() }
    /// The events the server has, by id.
    var events: [String: EventTimelineItem] = [:]
    override func getEventTimelineItemByEventId(eventId: String) async throws -> EventTimelineItem {
        guard let event = events[eventId] else { throw URLError(.notConnectedToInternet) }
        return event
    }
    override func fetchDetailsForEvent(eventId: String) async throws {}
    override func fetchMembers() async {}
    override func paginateBackwards(numEvents: UInt16) async throws -> Bool { true }
}

/// Its timeline looks at the send queues as it opens, as the sdk's does.
private final class StartingRoom: FakeRoom, @unchecked Sendable {
    weak var client: FakeClient?
    override func timeline() async throws -> Timeline {
        client?.sendUnsent()
        return try await super.timeline()
    }
}

private func source(_ url: String) -> MediaSource { try! MediaSource.fromUrl(url: url) }

private func ready(_ name: String?, _ avatar: String?) -> ProfileDetails {
    .ready(displayName: name, displayNameAmbiguous: false, avatarUrl: avatar, status: nil, call: nil)
}

private func event(_ id: EventOrTransactionId, sender: String = "", profile: ProfileDetails = .pending, isOwn: Bool = false,
                   isRemote: Bool = true, isEditable: Bool = false,
                   content: TimelineItemContent = .roomMembership(userId: "", userDisplayName: nil, change: nil, reason: nil),
                   reactions: [Reaction] = [], timestamp: UInt64 = 0, localSendState: EventSendState? = nil,
                   readReceipts: [String: Receipt] = [:]) -> EventTimelineItem {
    EventTimelineItem(isRemote: isRemote, eventOrTransactionId: id, sender: sender, senderProfile: profile, forwarder: nil,
                      forwarderProfile: nil, isOwn: isOwn, isEditable: isEditable, content: content, reactions: reactions,
                      eventTypeRaw: nil, timestamp: timestamp, localSendState: localSendState, editSendState: nil,
                      redactionSendState: nil, localCreatedAt: nil, readReceipts: readReceipts, origin: nil, canBeRepliedTo: true,
                      lazyProvider: LazyTimelineItemProvider(noHandle: .init()))
}

private let hidden = event(.eventId(eventId: ""))

private func like(_ kind: MsgLikeKind, replying: InReplyToDetails? = nil) -> TimelineItemContent {
    .msgLike(content: MsgLikeContent(kind: kind, inReplyTo: replying, threadRoot: nil, threadSummary: nil))
}

private func content(_ type: MessageType, body: String, edited: Bool = false) -> MessageContent {
    MessageContent(msgType: type, body: body, isEdited: edited, mentions: nil)
}

private func text(_ body: String, _ html: FormattedBody? = nil) -> MessageType {
    .text(content: TextMessageContent(body: body, formatted: html))
}

/// a window holds its place by the timeline's row, as a message's own id changes once it is sent.
private struct ReferenceRow: WindowRow {
    var message: Message, windowId: String
    var windowBytes: Int { message.windowBytes }
}

/// the reference: every loaded item converted, in order. The windowed rows must stay equal to it.
private struct Reference {
    let deliveries: Deliveries, services: Set<String>, channel: Set<String>
    let names = MemberNames()
    var items: [Item] = [], cut: UInt64 = 0
    /// the transaction of each row that was here before the server had its message.
    var transactions: [String: String] = [:]

    /// its event, else its transaction, which is also what its row keeps.
    func name(_ item: Item) -> String {
        if case .eventId(let id)? = item.event?.eventOrTransactionId { return id }
        return transactions[item.name] ?? ""
    }

    func messages() -> [Message] { rows().map(\.message) }

    func rows() -> [ReferenceRow] {
        let isReading = { (user: String, receipt: Receipt) in !services.contains(user) && !deliveries.isReport(user, receipt.timestamp) }
        var carried: [String: String] = [:]
        for item in items { if let event = item.event, case .ready(let name?, _, _, _, _) = event.senderProfile { carried[event.sender] = name } }
        _ = names.learn(carried, asking: [])
        var messages: [Message] = [], ids: [String] = [], receipts: [[String: Receipt]] = []
        var sendFailed = false
        for item in items {
            guard let event = item.event else { continue }
            if var message = Message(event, id: name(item), me: me, name: names.name) {
                if !message.isOwn, channel.contains(event.sender) { message.senderName = ""; message.senderPicture = "" }
                message.isDelivered = message.isOwn && !message.eventId.isEmpty && deliveries.contains(message.eventId)
                message.presentationId = transactions[item.name] ?? ""
                message.transactionId = transactions[item.name] ?? ""
                if message.isOwn {
                    if message.sendState == .failed { sendFailed = true }
                    if message.sendState == .sending, sendFailed { message.isWaitingToSend = true }
                }
                messages.append(message)
                ids.append(item.name)
                receipts.append(event.readReceipts.filter { $0.key != me && $0.key != event.sender && isReading($0.key, $0.value) })
            } else if let last = messages.last {
                receipts[receipts.count - 1].merge(event.readReceipts.filter { $0.key != me && $0.key != last.sender && isReading($0.key, $0.value) }) { kept, _ in kept }
            }
        }
        for i in messages.indices {
            messages[i].readBy = receipts[i].map { MessageReader(userId: $0.key, name: names.name($0.key) ?? "", timestamp: $0.value.timestamp) }
                .sorted { ($0.timestamp ?? 0, $0.userId) < ($1.timestamp ?? 0, $1.userId) }
        }
        return zip(messages, ids).map { ReferenceRow(message: $0, windowId: $1) }.filter { $0.message.timestamp > cut }
    }

    func firstUnread(_ receipt: UserReceipt) -> String? {
        func eventId(_ item: Item) -> String? { if case .eventId(let id)? = item.event?.eventOrTransactionId { return id }; return nil }
        func counts(_ event: EventTimelineItem) -> Bool {
            guard case .msgLike(let like) = event.content else { return false }
            switch like.kind { case .message, .sticker, .unableToDecrypt: return true; default: return false }
        }
        let read = items.firstIndex { eventId($0) == receipt.eventId }
        let own = items.lastIndex { $0.event.map { $0.sender == me && counts($0) } ?? false }
        let ownTime = own.flatMap { items[$0].event?.timestamp } ?? 0
        return items.enumerated().first { index, item in
            guard let event = item.event, event.sender != me, counts(event) else { return false }
            if let read { return index > max(read, own ?? read) }
            return event.timestamp > max(receipt.receipt.timestamp ?? .max, ownTime) && index > own ?? -1
        }.map { name($0.element) }
    }

    func missingQuotes() -> [String] {
        items.compactMap { item in
            guard let event = item.event, case .msgLike(let like) = event.content, let reply = like.inReplyTo as? Quote,
                  case .eventId(let id) = event.eventOrTransactionId else { return nil }
            if case .ready = reply.details { return nil }
            return id
        }
    }

    mutating func apply(_ d: TimelineDiff) {
        for case let item as Item in d.values {
            if case .transactionId(let id)? = item.event?.eventOrTransactionId { transactions[item.name] = id }
        }
        switch d {
        case .append(let values): items += values.map { $0 as! Item }
        case .clear: items = []
        case .pushFront(let value): items.insert(value as! Item, at: 0)
        case .pushBack(let value): items.append(value as! Item)
        case .popFront: if !items.isEmpty { items.removeFirst() }
        case .popBack: if !items.isEmpty { items.removeLast() }
        case .insert(let index, let value): items.insert(value as! Item, at: Int(index))
        case .set(let index, let value): items[Int(index)] = value as! Item
        case .remove(let index): items.remove(at: Int(index))
        case .truncate(let length): items = Array(items.prefix(Int(length)))
        case .reset(let values): items = values.map { $0 as! Item }
        }
    }
}

private struct Random {
    var state: UInt64
    mutating func int(_ n: Int) -> Int {
        state &+= 0x9E3779B97F4A7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
        z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
        return Int((z ^ (z >> 31)) % UInt64(n))
    }
    mutating func chance(_ percent: Int) -> Bool { int(100) < percent }
}

private struct Chat {
    var r: Random, n = 0, time: UInt64 = 1000

    mutating func person() -> String { r.chance(20) ? me : r.chance(8) ? bot : "@p\(r.int(8)):example.org" }
    mutating func profile() -> ProfileDetails {
        switch r.int(6) {
        case 0: return .pending
        case 1: return .unavailable
        case 2: return ready(nil, "mxc://a")
        default: return ready(["Ann", "Bob", ""][r.int(3)], r.chance(50) ? "mxc://b" : nil)
        }
    }
    mutating func message() -> MessageContent {
        var body = ["hi", "a / \"b\"\n", "👋🏽 שלום"][r.int(3)] + String(r.int(99))
        // a few long ones, so the byte limit ends some windows.
        if r.chance(3) { body += String(repeating: "x/", count: 60_000) }
        let html = r.chance(20) ? FormattedBody(format: .html, body: "<b>\(body.prefix(20))</b>") : nil
        let media = source("mxc://s/m\(r.int(50))")
        let type: MessageType
        switch r.int(9) {
        case 0: type = .image(content: .init(filename: "", caption: body, formattedCaption: html, source: media, info: .init(
            height: 2, width: 1, mimetype: r.chance(50) ? "image/gif" : nil, size: nil, thumbnailInfo: nil, thumbnailSource: nil, blurhash: nil, isAnimated: nil)))
        case 1: type = .video(content: .init(filename: "", caption: nil, formattedCaption: nil, source: media, info: .init(
            duration: 2, height: nil, width: nil, mimetype: nil, size: nil, thumbnailInfo: nil, thumbnailSource: r.chance(50) ? media : nil, blurhash: nil)))
        case 2: type = .file(content: .init(filename: "n.pdf", caption: nil, formattedCaption: nil, source: media, info: nil))
        case 3: type = .audio(content: .init(filename: "a.ogg", caption: nil, formattedCaption: nil, source: media, info: nil,
                                             audio: .init(duration: 1, waveform: [1, 2, 3]), voice: r.chance(50) ? UnstableVoiceContent() : nil))
        default: type = text(body, html)
        }
        return content(type, body: body, edited: r.chance(10))
    }
    mutating func quote() -> InReplyToDetails? {
        guard r.chance(25) else { return nil }
        let id = "$e\(r.int(n + 1))"
        switch r.int(5) {
        case 0: return Quote(id, .pending)
        case 1: return Quote(id, r.chance(50) ? .unavailable : .error(message: ""))
        default:
            let quoted = like(r.chance(20) ? .redacted : .message(content: message()))
            return Quote(id, .ready(content: quoted, sender: person(), senderProfile: r.chance(70) ? .unavailable : profile(),
                                    timestamp: 1, eventOrTransactionId: .eventId(eventId: id)))
        }
    }
    /// A new item; with `as`, a new state of the item that has this number.
    mutating func item(as number: Int? = nil) -> Item {
        n += 1
        time += UInt64(r.int(4))
        let id = number ?? n
        if r.chance(5) { return Item("i\(id)", nil) }
        let kind: MsgLikeKind
        switch r.int(16) {
        case 0: kind = .redacted
        case 1: kind = .unableToDecrypt(msg: .unknown)
        case 2: kind = .sticker(body: "", info: .init(height: nil, width: nil, mimetype: nil, size: nil, thumbnailInfo: nil,
                                                      thumbnailSource: nil, blurhash: nil, isAnimated: nil), source: source("mxc://s/s"))
        case 3: kind = .poll(question: "q", kind: .disclosed, maxSelections: 0, answers: [], votes: [:], endTime: nil, hasBeenEdited: false)
        default: kind = .message(content: message())
        }
        let sender = person(), local = sender == me && r.chance(15)
        var receipts: [String: Receipt] = [:]
        if r.chance(20) { for _ in 0...r.int(4) { receipts[person()] = .init(timestamp: r.chance(80) ? UInt64(r.int(30)) : nil) } }
        let states: [EventSendState] = [.notSentYet(progress: nil),
                                        .notSentYet(progress: .init(index: 0, progress: .init(current: 1, total: 4))),
                                        .sendingFailed(error: .genericApiError(msg: ""), isRecoverable: true),
                                        .sent(eventId: "")]
        return Item("i\(id)", event(
            local ? .transactionId(transactionId: "t\(id)") : .eventId(eventId: "$e\(id)"),
            sender: sender, profile: profile(), isOwn: sender == me, isRemote: !local, isEditable: r.chance(50),
            content: r.chance(15) ? .roomMembership(userId: "", userDisplayName: nil, change: nil, reason: nil) : like(kind, replying: quote()),
            reactions: r.chance(20) ? [.init(key: "👍", senders: [.init(senderId: person(), timestamp: 0, sendState: nil),
                                                                 .init(senderId: person(), timestamp: 0, sendState: nil)])] : [],
            timestamp: time, localSendState: local ? states[r.int(4)] : nil, readReceipts: receipts))
    }
}

private func echo(_ id: String, _ message: MessageContent) -> TimelineDiff {
    .pushBack(value: Item(id, event(.transactionId(transactionId: id), isOwn: true, isRemote: false, content: like(.message(content: message)))))
}

final class TimelineRowsTests: XCTestCase {
    private func compare(seed: UInt64) {
        var chat = Chat(r: Random(state: seed))
        let deliveries = Deliveries(file: nil), services: Set<String> = seed % 3 == 0 ? [bot] : []
        let items = TimelineItems(me: me)
        items.deliveries = deliveries
        items.serviceMembers = services
        items.channelSenders = { services }
        var reference = Reference(deliveries: deliveries, services: services, channel: services)
        // the reference window, over messages that are all made.
        var window = MessageWindow.Cursor()
        let live = LiveTimeline(timeline: FakeTimeline(), items: items, handle: FakeTaskHandle())
        func update(_ diffs: [TimelineDiff]) { items.onUpdate(diff: diffs); diffs.forEach { reference.apply($0) } }
        update([.reset(values: (0..<[0, 30, 500, 900][Int(seed % 4)]).map { _ in chat.item() })])
        for _ in 0..<30 {
            let count = reference.items.count
            switch chat.r.int(12) {
            case 0, 1: update([.pushBack(value: chat.item())])
            case 2: update([.append(values: (0..<30).map { _ in chat.item() })])
            case 3: update((0..<30).map { _ in .pushFront(value: chat.item()) })
            // an edit, a reaction, a receipt, a send state, a key, a name or a quote: a new item in its place.
            case 4...7 where count > 0:
                let index = chat.r.int(count)
                update([.set(index: UInt32(index), value: chat.item(as: Int(reference.items[index].name.dropFirst())))])
            case 8 where count > 0: update([.remove(index: UInt32(chat.r.int(count))), .insert(index: 0, value: chat.item())])
            case 9 where chat.r.chance(30): update(chat.r.chance(50) ? [.truncate(length: UInt32(chat.r.int(count + 1)))] : [.popBack, .popFront])
            case 10 where chat.r.chance(30):
                items.since = chat.time - UInt64(chat.r.int(300))
                reference.cut = items.since
            default: break
            }
            if chat.r.chance(20) {
                let user = chat.person(), name = chat.r.chance(60) ? "Found" : nil
                items.names.found(user, name); reference.names.found(user, name)
            }
            if chat.r.chance(5) { items.names.membersLoaded(); reference.names.membersLoaded() }
            if chat.r.chance(20) {
                _ = deliveries.record(contentJson: "{\"status\":\"SUCCESS\",\"m.relates_to\":{\"rel_type\":\"m.reference\",\"event_id\":\"$e\(chat.r.int(chat.n + 1))\"},\"delivered_to_users\":[\"x\"]}",
                                      sender: chat.person(), timestamp: UInt64(chat.r.int(30)), me: me)
            }
            // with no first message shown yet, the last ones up to the limit are the chat.
            let limit = [20, 100_000][chat.r.int(2)]
            let rows = reference.rows(), all = rows.map(\.message), old = window.page(Array(rows.suffix(limit)), atStart: false)
            let new = live.page(limit: limit, windowed: true)
            XCTAssert(new.messages == old.messages.map(\.message) && new.atEnd == old.atEnd, "seed \(seed): the window's messages differ")
            // the names of every loaded message are asked for, not only the window's.
            XCTAssertEqual(items.names.take().sorted(), reference.names.take().sorted(), "seed \(seed): the names asked for differ")
            XCTAssert(live.page(limit: limit).messages == Array(all.suffix(limit)) && items.messages() == all, "seed \(seed): the messages differ")
            XCTAssertEqual(items.newestTime(), all.map(\.timestamp).max() ?? 0, "seed \(seed): the newest message's time differs")
            XCTAssertEqual(items.unsent(), all.filter { $0.isOwn && $0.sendState != .sent }.map(\.id), "seed \(seed): the unsent messages differ")
            XCTAssertEqual(items.missingQuotes(), reference.missingQuotes(), "seed \(seed): the quotes asked for differ")
            let receipt = UserReceipt(eventId: "$e\(chat.r.int(chat.n + 3))", receipt: .init(timestamp: chat.r.chance(80) ? UInt64(chat.r.int(Int(chat.time))) : nil))
            let unread = items.firstUnread(after: receipt)
            XCTAssertEqual(unread, reference.firstUnread(receipt), "seed \(seed): the first unread message differs")
            if let unread { XCTAssertEqual(live.shows(unread, limit: limit), all.suffix(limit).contains { $0.id == unread }) }
            if testRun?.failureCount != 0 { return }
        }
    }

    func testAWindowHasTheMessagesThatConvertingTheWholeTimelineGives() {
        DispatchQueue.concurrentPerform(iterations: 40) { compare(seed: UInt64($0)) }
    }

    func testTheRecoverableHeadAndTheLaterQueuedMessageBothDisplayAsWaiting() {
        let items = TimelineItems(me: me)
        func queued(_ id: String, state: EventSendState) -> Item {
            Item(id, event(.transactionId(transactionId: id), sender: me, isOwn: true, isRemote: false,
                           content: like(.message(content: content(text(id), body: id))), timestamp: 1, localSendState: state))
        }
        let sending = EventSendState.notSentYet(progress: nil)
        let busy = EventSendState.sendingFailed(error: .genericApiError(msg: "busy"), isRecoverable: true)
        items.onUpdate(diff: [.reset(values: [queued("head", state: busy), queued("later", state: sending)])])
        XCTAssertEqual(items.messages().map(\.isWaitingToSend), [true, true])
        XCTAssertEqual(items.messages().map(\.sendState), [.failed, .sending])
        let live = LiveTimeline(timeline: FakeTimeline(), items: items, handle: FakeTaskHandle())
        XCTAssertEqual(live.page(limit: 1).messages.first?.isWaitingToSend, true)

        items.onUpdate(diff: [.set(index: 0, value: queued("head", state: .sent(eventId: "$head")))])
        XCTAssertEqual(items.messages().map(\.isWaitingToSend), [false, false])
    }

    /// A change of a long chat reads only the events of the messages it answers with.
    func testAChangeReadsOnlyTheEventsItAnswersWith() {
        var chat = Chat(r: Random(state: 1))
        let items = TimelineItems(me: me), live = LiveTimeline(timeline: FakeTimeline(), items: items, handle: FakeTaskHandle())
        items.onUpdate(diff: [.reset(values: (0..<5000).map { _ in chat.item() })])
        // Sizing and rendering the same snapshot share one conversion per row.
        let snapshot = items.rows()
        let pair = snapshot.all.suffix(2)
        Item.reads = 0
        for row in pair { XCTAssertGreaterThan(row.windowBytes, 0) }
        let rendered = snapshot.all.suffix(2).compactMap(\.message)
        XCTAssertEqual(rendered.map(\.eventId), pair.map(\.eventId))
        XCTAssertEqual(Item.reads, 2, "sizing and rendering converted a row twice")

        live.show(last: 5000)
        Item.reads = 0
        let shown = live.page(limit: 20, windowed: true).messages.count
        XCTAssert(shown > 20 && shown <= MessageWindow.rowLimit, "\(shown) messages shown")
        // sizing can look at one row past the limit.
        XCTAssertLessThanOrEqual(Item.reads, MessageWindow.rowLimit + 1, "events read for \(shown) messages")
        // the time an archive or a delete keeps reads none, nor does the search for a sent photo's echo.
        Item.reads = 0
        XCTAssertEqual(items.newestTime(), items.readLoaded { $0.compactMap(\.event).last { $0.isMessage } }?.timestamp)
        XCTAssertFalse(items.unsent().isEmpty)
        XCTAssertEqual(Item.reads, 0, "events read for the newest time and the unsent messages")
    }

    /// Diffs, names and reads from several threads at once: the last page is the last state's.
    func testDiffsNamesAndReadsFromSeveralThreads() {
        let items = TimelineItems(me: me), live = LiveTimeline(timeline: FakeTimeline(), items: items, handle: FakeTaskHandle())
        items.deliveries = Deliveries(file: nil)
        DispatchQueue.concurrentPerform(iterations: 8) { worker in
            var chat = Chat(r: Random(state: UInt64(worker)), n: worker * 100_000)
            for step in 0..<120 {
                switch worker {
                case 0..<3: items.onUpdate(diff: [.pushBack(value: chat.item())])
                case 3: items.names.found(chat.person(), "Found \(step)")
                case 4: _ = items.newestForPreview()
                case 5: _ = live.showLatest(); live.showNewer(5)
                default:
                    let page = live.page(limit: 50, windowed: true).messages
                    XCTAssert(page.count <= 50 && Set(page.map(\.id)).count == page.count)
                }
            }
        }
        let ids = items.read { all, _ in
            all.compactMap { $0 as? Item }.filter { Message($0.event ?? hidden, id: "", me: me, name: { _ in nil }) != nil }.map { $0.name.dropFirst() }
        }
        XCTAssertEqual(live.page(limit: 1000, windowed: false).messages.map { $0.id.drop { !$0.isNumber } }, ids)
        XCTAssertEqual(items.read { all, _ in all.count }, 360)
    }

    /// A change the server refused for good is withdrawn once, or it holds the chat's later messages; one that waits
    /// for the network stays.
    func testARefusedChangeIsWithdrawnOnce() {
        let items = TimelineItems(me: me)
        nonisolated(unsafe) var withdrawn: [SendTarget] = []
        items.onRefused = { _, change in withdrawn.append(change) }
        let refused = EventSendState.sendingFailed(error: .genericApiError(msg: ""), isRecoverable: false)
        let offline = EventSendState.sendingFailed(error: .genericApiError(msg: ""), isRecoverable: true)
        func message(_ state: EventSendState) -> Item {
            var event = hidden
            event.reactions = [Reaction(key: "👍", senders: [ReactionSenderData(senderId: "@x", timestamp: 0, sendState: nil),
                                                             ReactionSenderData(senderId: me, timestamp: 0, sendState: state)]),
                               Reaction(key: "👎", senders: [ReactionSenderData(senderId: "@x", timestamp: 0, sendState: nil)])]
            event.editSendState = state
            event.redactionSendState = state
            return Item("1", event)
        }
        items.onUpdate(diff: [.pushBack(value: message(offline))])
        items.onUpdate(diff: [.set(index: 0, value: message(.notSentYet(progress: nil)))])
        XCTAssert(withdrawn.isEmpty, "a change that waits was withdrawn")
        items.onUpdate(diff: [.set(index: 0, value: message(refused))])
        items.onUpdate(diff: [.pushBack(value: message(.sent(eventId: "")))])
        XCTAssertEqual(withdrawn, [.edit, .redaction, .reaction(key: "👍")])
    }

    /// A refused edit of a message keeps its text until it is taken back, in its own item; a waiting one is not refused.
    func testARefusedEditKeepsItsText() {
        let items = TimelineItems(me: me)
        nonisolated(unsafe) var withdrawn: [SendTarget] = []
        items.onRefused = { _, change in withdrawn.append(change) }
        func message(_ id: String, _ body: String, _ state: EventSendState?) -> Item {
            var event = hidden
            event.eventOrTransactionId = .eventId(eventId: "$" + id)
            event.content = like(.message(content: content(text(body, FormattedBody(format: .html, body: "<b>new</b>")), body: body, edited: true)))
            event.editSendState = state
            return Item(id, event)
        }
        let refused = EventSendState.sendingFailed(error: .genericApiError(msg: ""), isRecoverable: false)
        items.onUpdate(diff: [.pushBack(value: message("1", "old", nil)),
                              .pushBack(value: message("2", "**new**", .sendingFailed(error: .genericApiError(msg: ""), isRecoverable: true)))])
        XCTAssertNil(items.refusedEdit, "an edit that waits for the network is told as refused")
        items.onUpdate(diff: [.set(index: 1, value: message("2", "**new**", refused))])
        XCTAssert(items.refusedEdit == RefusedEdit(messageId: "$2", text: "**new**") && withdrawn.isEmpty, "a refused edit lost its text")
        items.onUpdate(diff: [.set(index: 1, value: message("2", "old", nil))])
        XCTAssertNil(items.refusedEdit, "an edit taken back is told again")
    }

    // A kept edit of an unsent message is found by its transaction, however far back, and the shown page stays.
    func testAnUnsentEditTargetIsFoundBehindTheShownMessages() async throws {
        let client = FakeClient(), room = FakeRoom("!a"), timeline = FakeTimeline()
        func queued(_ n: Int) -> Item {
            Item("\(n)", event(.transactionId(transactionId: "t\(n)"), sender: me, isOwn: true, isRemote: false, isEditable: true,
                               content: like(.message(content: content(text("queued \(n)"), body: "queued \(n)"))),
                               timestamp: UInt64(n + 1), localSendState: .notSentYet(progress: nil)))
        }
        timeline.opening = [.reset(values: (0..<25).map(queued))]
        room.timelineFake = timeline
        room.queued = (0..<25).map { "t\($0)" } + ["late", "never"]
        client.knownRooms = [room]
        let account = try fakeAccount(client, in: self)
        let before = try await account.messages(roomId: "!a", limit: 20)
        XCTAssertEqual([before.count, before.last?.body == "queued 24" ? 1 : 0], [20, 1])
        let found = try await account.editTarget(roomId: "!a", eventId: "", transaction: "t0", timeout: 1)
        XCTAssertEqual(found.messages.map(\.body), ["queued 0"])
        XCTAssertEqual(found.messages.map(\.transactionId), ["t0"])
        // neither shown nor queued: gone. An edit with no transaction names none.
        for transaction in ["gone", ""] {
            let gone = try await account.editTarget(roomId: "!a", eventId: "", transaction: transaction, timeout: 1)
            XCTAssertEqual(gone.messages, [])
        }
        // queued and not shown is not gone.
        do {
            _ = try await account.editTarget(roomId: "!a", eventId: "", transaction: "never", timeout: 0.2)
            XCTFail("a queued message was told as gone")
        } catch { XCTAssertEqual(error as? MatrixCoreError, .timedOut("the unsent message")) }
        let after = try await account.messages(roomId: "!a", limit: 20)
        XCTAssertEqual(after.map(\.id), before.map(\.id))
        // the timeline shows it while it is looked for.
        async let late = account.editTarget(roomId: "!a", eventId: "", transaction: "late", timeout: 5)
        try await Task.sleep(nanoseconds: 150_000_000)
        timeline.listener?.onUpdate(diff: [.pushBack(value: Item("late", event(.transactionId(transactionId: "late"), sender: me, isOwn: true, isRemote: false,
            isEditable: true, content: like(.message(content: content(text("late"), body: "late"))), timestamp: 99, localSendState: .notSentYet(progress: nil))))])
        let shown = try await late
        XCTAssertEqual(shown.messages.map(\.body), ["late"])
    }

    // The queue tells a message sent before the timeline shows it: sent is not gone, so its edit stays an edit.
    func testASentMessageTheTimelineLagsBehindIsFoundByItsEvent() async throws {
        let client = FakeClient(), room = FakeRoom("!a"), server = FakeTimeline(), service = FakeSyncService(.ready)
        (room.timelineFake, room.eventTimelineFake) = (FakeTimeline(), server)
        room.queued = ["t1", "t3"]
        (client.knownRooms, client.services) = ([room], [service])
        for n in 1...2 {
            server.events["$\(n)"] = event(.eventId(eventId: "$\(n)"), sender: me, isOwn: true, isEditable: true,
                                           content: like(.message(content: content(text("sent \(n)"), body: "sent \(n)"))))
        }
        let account = try fakeAccount(client, in: self)
        try await account.startSync(timeout: 5)
        // sent while it is looked for.
        async let found = account.editTarget(roomId: "!a", eventId: "", transaction: "t1", timeout: 5)
        try await waitFor(5, "the look at the queue") { room.queueLooks == 1 }
        room.queueListener?.onUpdate(update: .sentEvent(transactionId: "t1", eventId: "$1"))
        // sent before the chat was opened: only the account's own watch heard.
        client.queueListener?.onUpdate(roomId: "!a", update: .sentEvent(transactionId: "t2", eventId: "$2"))
        let messages = [try await found, try await account.editTarget(roomId: "!a", eventId: "", transaction: "t2", timeout: 1)].map(\.messages)
        XCTAssertEqual(messages.map { $0.map(\.body) }, [["sent 1"], ["sent 2"]])
        // the app finds the kept edit's message by its transaction, and edits it by its event.
        XCTAssertEqual(messages.map { $0.map(\.transactionId) }, [["t1"], ["t2"]])
        XCTAssertEqual(messages.map { $0.map(\.eventId) }, [["$1"], ["$2"]])
        // sent, but the server cannot be asked: not gone, so it is looked for again.
        client.queueListener?.onUpdate(roomId: "!a", update: .sentEvent(transactionId: "t4", eventId: "$4"))
        do {
            let gone = try await account.editTarget(roomId: "!a", eventId: "", transaction: "t4", timeout: 1)
            XCTFail("a sent message was told as gone: \(gone.messages)")
        } catch { XCTAssert(error is URLError, "\(error)") }
        // a cancelled one is gone.
        let looks = room.queueLooks
        async let cancelled = account.editTarget(roomId: "!a", eventId: "", transaction: "t3", timeout: 5)
        try await waitFor(5, "the look at the queue") { room.queueLooks > looks }
        room.queueListener?.onUpdate(update: .cancelledLocalEvent(transactionId: "t3"))
        let none = try await cancelled
        XCTAssertEqual(none.messages, [])
        await service.stop()
    }

    // An earlier launch's message goes as this one starts. The account hears of it whatever starts the queues first,
    // the return to the front or an opened chat, or its kept edit is told as gone.
    func testAMessageSentAsTheAppStartsIsFoundByItsEvent() async throws {
        for opensFirst in [false, true] {
            let client = FakeClient(), room = StartingRoom("!a"), server = FakeTimeline()
            (room.client, room.timelineFake, room.eventTimelineFake) = (client, FakeTimeline(), server)
            (client.knownRooms, client.unsent) = ([room], ["t1": "$1"])
            server.events["$1"] = event(.eventId(eventId: "$1"), sender: me, isOwn: true, isEditable: true,
                                        content: like(.message(content: content(text("sent"), body: "sent"))))
            let account = try fakeAccount(client, in: self)
            if opensFirst { _ = try await account.messages(roomId: "!a", limit: 20) }
            account.setForeground(true)
            try await waitFor(2, "the queues' sends") { client.unsent.isEmpty }
            let found = try await account.editTarget(roomId: "!a", eventId: "", transaction: "t1", timeout: 1)
            XCTAssertEqual(found.messages.map(\.eventId), ["$1"], "opens a chat first: \(opensFirst)")
        }
    }

    // The queues wait for a slow watch. One that fails holds no message back, and one that signs out meanwhile sends none.
    func testTheQueuesWaitForTheWatchAndSurviveItsFailure() async throws {
        for outcome in ["slow", "failed", "ended"] {
            let client = FakeClient(), gate = AsyncStream<Void>.makeStream(), watches = FakeLocked(wrappedValue: 0)
            client.unsent = ["t1": "$1"]
            client.whileSubscribing = {
                watches.wrappedValue += 1
                for await _ in gate.stream {}
                if outcome == "failed" { throw URLError(.cannotOpenFile) }
            }
            let account = try fakeAccount(client, in: self)
            account.setForeground(true)
            try await waitFor(2, "the watch") { watches.wrappedValue == 1 }
            // a second return to the front joins the watch.
            account.setForeground(false)
            account.setForeground(true)
            XCTAssertEqual(client.unsent, ["t1": "$1"], "sent before the account could hear")
            if outcome == "ended" { await account.stopSync() }
            gate.continuation.finish()
            if outcome == "ended" {
                try await Task.sleep(nanoseconds: 100_000_000)
                try await client.assertSendQueueStarts(0)
            } else { try await waitFor(2, "the \(outcome) watch's queues") { client.unsent.isEmpty } }
            if outcome != "failed" { XCTAssertEqual(watches.wrappedValue, 1, "the \(outcome) watch's subscriptions") }
            XCTAssertEqual(account.sentEvent("t1"), outcome == "slow" ? "$1" : nil)
        }
    }

    // The account keeps the last sends' events only, and each that an edit still looks for.
    func testTheEventsOfOldSendsGoButNotOneAnEditLooksFor() {
        var sent = SentEvents()
        func send(_ prefix: String) { for n in 0..<SentEvents.limit { sent.sent("\(prefix)\(n)", "$\(prefix)\(n)") } }
        sent.seek("later")
        for transaction in ["old", "kept", "later"] { sent.sent(transaction, "$" + transaction) }
        sent.seek("kept")
        send("a")
        XCTAssertEqual([sent["old"], sent["kept"], sent["later"], sent["a0"]], [nil, "$kept", "$later", "$a0"])
        // found: it stays for a while, then goes as any other.
        sent.stopSeeking("kept")
        XCTAssertEqual([sent["kept"], sent["a0"], sent["a1"]], ["$kept", nil, "$a1"])
        // one of two looks at once ends: the other still needs it.
        sent.seek("later")
        sent.stopSeeking("later")
        send("b")
        XCTAssertEqual([sent["kept"], sent["later"]], [nil, "$later"])
        sent.stopSeeking("later")
        send("c")
        XCTAssertNil(sent["later"])
    }

    // A look given up, for a message that failed to load or one not sent yet, keeps no event for good.
    func testAnEditLookGivenUpKeepsNoEvent() async throws {
        let client = FakeClient(), room = FakeRoom("!a"), service = FakeSyncService(.ready)
        (room.timelineFake, room.eventTimelineFake) = (FakeTimeline(), FakeTimeline())
        room.queued = ["waiting"]
        (client.knownRooms, client.services) = ([room], [service])
        let account = try fakeAccount(client, in: self)
        try await account.startSync(timeout: 5)
        func sent(_ transaction: String) {
            client.queueListener?.onUpdate(roomId: "!a", update: .sentEvent(transactionId: transaction, eventId: "$" + transaction))
        }
        sent("unreadable")
        for transaction in ["unreadable", "waiting"] {
            do {
                _ = try await account.editTarget(roomId: "!a", eventId: "", transaction: transaction, timeout: 0.2)
                XCTFail("found \(transaction)")
            } catch {}
        }
        sent("waiting")
        // still there for the edit's next look.
        XCTAssertEqual(["unreadable", "waiting"].map(account.sentEvent), ["$unreadable", "$waiting"])
        for n in 0..<SentEvents.limit { sent("later\(n)") }
        XCTAssertEqual(["unreadable", "waiting", "later0"].map(account.sentEvent), [nil, nil, "$later0"])
        await service.stop()
    }

    // Delay the forward's echo until the next send is waiting for its own.
    private func forwardedEcho(_ type: MessageType, kind: SendEchoes.Kind) async throws {
        let message = content(type, body: "copy")
        let client = FakeClient()
        let from = FakeRoom("!from"), to = FakeRoom("!to")
        let shown = FakeTimeline(), target = FakeTimeline()
        shown.opening = [.reset(values: [Item("m", event(.eventId(eventId: "$m"), sender: "@b:x", content: like(.message(content: message)), timestamp: 1))])]
        (from.timelineFake, to.timelineFake) = (shown, target)
        client.knownRooms = [from, to]
        let account = try fakeAccount(client, in: self)
        try await account.forward(roomId: "!from", messageId: "$m", to: "!to")
        let items = try await account.liveTimeline("!to", limit: 20, timeout: 1).items
        _ = try await items.enqueue(kind, body: "copy", presentationId: "draft") {
            for id in ["forward", "normal"] { items.onUpdate(diff: [echo(id, message)]) }
        }
        guard case .transactionId(let id)? = items.eventOrTransactionId(of: "draft") else { return XCTFail("missing draft") }
        XCTAssertEqual(id, "normal", "draft names the forward's echo")
    }

    func testAForwardedTextsLateEchoIsNotTheNextSends() async throws {
        try await forwardedEcho(text("copy"), kind: .text)
    }

    func testAForwardedVoiceMessagesLateEchoIsNotTheNextSends() async throws {
        try await forwardedEcho(.audio(content: .init(filename: "", caption: nil, formattedCaption: nil, source: source("mxc://s/v"),
                                                      info: nil, audio: nil, voice: UnstableVoiceContent())), kind: .voice)
    }

    // The sdk can drop an accepted send's echo when its listener falls behind: the next message keeps its own name.
    func testALostEchoLeavesTheNextMessageItsName() async throws {
        let items = TimelineItems(me: me)
        _ = try await items.enqueue(.text, body: "lost", presentationId: "lost") {}
        // a reply's echo comes without the quoted lines its text starts with.
        for (id, sent) in [("next", "next"), ("quote", "> a line\n\nanswer")] {
            let last = sent.components(separatedBy: "\n").last!
            let shown = content(text(""), body: last)
            let name = try await items.enqueue(.text, body: sent, presentationId: id) { items.onUpdate(diff: [echo(id, shown)]) }
            XCTAssertEqual(name, id)
        }
    }
}
