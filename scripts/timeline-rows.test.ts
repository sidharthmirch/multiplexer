import { expect, test } from 'bun:test';
import { mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';

const core = join(import.meta.dir, '../matrix-core/Sources/MatrixCore');
const read = (name: string) => readFileSync(join(core, `${name}.swift`), 'utf8');
function slice(name: string, from: string, to?: string) {
  const source = read(name);
  const start = source.indexOf(from);
  const end = to ? source.indexOf(to, start) : source.length;
  if (start < 0 || end < 0) throw new Error(`Missing Swift slice of ${name} from ${from} to ${to}`);
  return source.slice(start, end);
}

// the few sdk types the sources name, in place of the bindings.
const sdk = `
import CryptoKit
import Foundation
typealias Timestamp = UInt64
func sdkGitSha() -> String { "" }
struct TimelineUniqueId { var id: String }
class TimelineItem: @unchecked Sendable {
    let id: String, event: EventTimelineItem?
    /// How often its event was read: what a chat pays for.
    static let lock = NSLock()
    nonisolated(unsafe) static var reads = 0
    init(_ id: String, _ event: EventTimelineItem?) { self.id = id; self.event = event }
    func uniqueId() -> TimelineUniqueId { .init(id: id) }
    func asEvent() -> EventTimelineItem? { Self.lock.withLock { Self.reads += 1 }; return event }
}
enum EventOrTransactionId: Sendable { case eventId(eventId: String), transactionId(transactionId: String) }
enum ProfileDetails: Sendable { case unavailable, pending, ready(displayName: String?, displayNameAmbiguous: Bool, avatarUrl: String?, status: Int?, call: Int?) }
struct Receipt: Sendable { var timestamp: Timestamp? }
struct UserReceipt { var eventId: String, receipt: Receipt }
struct ReactionSenderData: Sendable { var senderId: String, sendState: EventSendState? = nil }
enum SendTarget: Equatable { case event, edit, redaction, reaction(key: String) }
struct Reaction: Sendable { var key: String, senders: [ReactionSenderData] }
struct AbstractProgress: Sendable { var current: UInt64, total: UInt64 }
struct MediaUploadProgress: Sendable { var progress: AbstractProgress }
enum EventSendState: Sendable { case notSentYet(progress: MediaUploadProgress?), sendingFailed(error: String, isRecoverable: Bool), sent }
struct MediaSource: Sendable { var address: String; func url() -> String { address } }
struct FormattedBody: Sendable { enum Format: Sendable { case html, unknown(format: String) }; var format: Format, body: String }
struct ImageInfo: Sendable { var width: UInt64?, height: UInt64?, mimetype: String?, isAnimated: Bool?, thumbnailSource: MediaSource? }
struct VideoInfo: Sendable { var width: UInt64?, height: UInt64?, duration: Double?, size: UInt64?, mimetype: String?, thumbnailSource: MediaSource? }
struct FileInfo: Sendable { var size: UInt64?, mimetype: String? }
struct AudioInfo: Sendable { var size: UInt64?, mimetype: String?, duration: Double? }
struct AudioDetails: Sendable { var duration: Double, waveform: [UInt16] }
struct TextMessageContent: Sendable { var body: String, formatted: FormattedBody? }
struct ImageMessageContent: Sendable { var source: MediaSource, caption: String?, formattedCaption: FormattedBody?, info: ImageInfo? }
struct VideoMessageContent: Sendable { var source: MediaSource, caption: String?, formattedCaption: FormattedBody?, info: VideoInfo? }
struct FileMessageContent: Sendable { var filename: String, caption: String?, formattedCaption: FormattedBody?, source: MediaSource, info: FileInfo? }
struct AudioMessageContent: Sendable { var filename: String, caption: String?, formattedCaption: FormattedBody?, source: MediaSource, info: AudioInfo?, audio: AudioDetails?, voice: Bool? }
enum MessageType: Sendable {
    case text(content: TextMessageContent), notice(content: TextMessageContent), emote(content: TextMessageContent)
    case image(content: ImageMessageContent), video(content: VideoMessageContent), file(content: FileMessageContent), audio(content: AudioMessageContent)
    case gallery, location, other(msgtype: String, body: String)
}
struct MessageContent: Sendable { var msgType: MessageType, body: String, isEdited: Bool }
enum MsgLikeKind: Sendable {
    case message(content: MessageContent), sticker(body: String, info: ImageInfo, source: MediaSource)
    case poll(question: String, a: Int, b: Int, c: Int, d: Int, e: Int, f: Int), redacted, unableToDecrypt, liveLocation, other
}
struct MsgLikeContent: Sendable { var kind: MsgLikeKind, inReplyTo: InReplyToDetails? }
enum TimelineItemContent: Sendable { case msgLike(content: MsgLikeContent), state }
indirect enum EmbeddedEventDetails: Sendable {
    case unavailable, pending, error(message: String)
    case ready(content: TimelineItemContent, sender: String, senderProfile: ProfileDetails, timestamp: Timestamp, eventOrTransactionId: EventOrTransactionId)
}
final class InReplyToDetails: Sendable {
    let id: String, details: EmbeddedEventDetails
    init(_ id: String, _ details: EmbeddedEventDetails) { self.id = id; self.details = details }
    func event() -> EmbeddedEventDetails { details }
    func eventId() -> String { id }
}
struct EventTimelineItem: Sendable {
    var isRemote: Bool, eventOrTransactionId: EventOrTransactionId, sender: String, senderProfile: ProfileDetails
    var isOwn: Bool, isEditable: Bool, content: TimelineItemContent, reactions: [Reaction], timestamp: Timestamp
    var localSendState: EventSendState?, readReceipts: [String: Receipt]
    var editSendState: EventSendState? = nil, redactionSendState: EventSendState? = nil
}
enum TimelineDiff {
    case append(values: [TimelineItem]), clear, pushFront(value: TimelineItem), pushBack(value: TimelineItem), popFront, popBack
    case insert(index: UInt32, value: TimelineItem), set(index: UInt32, value: TimelineItem), remove(index: UInt32)
    case truncate(length: UInt32), reset(values: [TimelineItem])
}
protocol TimelineListener { func onUpdate(diff: [TimelineDiff]) }
final class TaskHandle: Sendable { func cancel() {} }
final class Timeline: Sendable {
    func send(msg: MessageContent) async throws {}
    func fetchDetailsForEvent(eventId: String) async throws {}
    func paginateBackwards(numEvents: UInt16) async throws -> Bool { true }
}
`;

// what every change of an open chat did before only the window's messages were made: every loaded
// item converted, in order. The rows must stay equal to it.
const reference = `
/// the info page's own timeline, whose rows go by their ids (ChatInfo.swift).
enum MediaTimeline { static let prefix = "media-" }
/// a window holds its place by the timeline's row, as a message's own id changes once it is sent.
struct ReferenceRow: WindowRow {
    var message: Message, windowId: String
    var windowBytes: Int { message.windowBytes }
}
struct Reference {
    let deliveries: Deliveries, services: Set<String>, channel: Set<String>
    let names = MemberNames()
    var items: [TimelineItem] = [], cut: UInt64 = 0
    /// the transaction of each row that was here before the server had its message.
    var transactions: [String: String] = [:]

    /// its event, else its transaction, which is also what its row keeps.
    func name(_ item: TimelineItem) -> String {
        if case .eventId(let id)? = item.event?.eventOrTransactionId { return id }
        return transactions[item.id] ?? ""
    }

    func messages() -> [Message] { rows().map(\\.message) }

    func rows() -> [ReferenceRow] {
        let isReading = { (user: String, receipt: Receipt) in !services.contains(user) && !deliveries.isReport(user, receipt.timestamp) }
        var carried: [String: String] = [:]
        for item in items { if let event = item.event, case .ready(let name?, _, _, _, _) = event.senderProfile { carried[event.sender] = name } }
        _ = names.learn(carried, asking: [])
        var messages: [Message] = [], ids: [String] = [], receipts: [[String: Receipt]] = []
        for item in items {
            guard let event = item.event else { continue }
            if var message = Message(event, id: name(item), me: me, name: names.name) {
                if !message.isOwn, channel.contains(event.sender) { message.senderName = ""; message.senderPicture = "" }
                message.isDelivered = message.isOwn && !message.eventId.isEmpty && deliveries.contains(message.eventId)
                message.presentationId = transactions[item.id] ?? ""
                messages.append(message)
                ids.append(item.id)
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
        func eventId(_ item: TimelineItem) -> String? { if case .eventId(let id)? = item.event?.eventOrTransactionId { return id }; return nil }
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
            guard let event = item.event, case .msgLike(let like) = event.content, let reply = like.inReplyTo,
                  case .eventId(let id) = event.eventOrTransactionId else { return nil }
            if case .ready = reply.details { return nil }
            return id
        }
    }

    mutating func apply(_ d: TimelineDiff) {
        for item in d.values { if case .transactionId(let id)? = item.event?.eventOrTransactionId { transactions[item.id] = id } }
        switch d {
        case .append(let values): items += values
        case .clear: items = []
        case .pushFront(let value): items.insert(value, at: 0)
        case .pushBack(let value): items.append(value)
        case .popFront: if !items.isEmpty { items.removeFirst() }
        case .popBack: if !items.isEmpty { items.removeLast() }
        case .insert(let index, let value): items.insert(value, at: Int(index))
        case .set(let index, let value): items[Int(index)] = value
        case .remove(let index): items.remove(at: Int(index))
        case .truncate(let length): items = Array(items.prefix(Int(length)))
        case .reset(let values): items = values
        }
    }
}
`;

const checks = `
let me = "@me:example.org", bot = "@whatsappbot:example.org"
func check(_ ok: Bool, _ what: @autoclosure () -> String = "", line: Int = #line) {
    if !ok { FileHandle.standardError.write(Data("line \\(line): \\(what())\\n".utf8)); exit(1) }
}
struct Random {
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
struct Chat {
    var r: Random, n = 0, time: UInt64 = 1000

    mutating func person() -> String { r.chance(20) ? me : r.chance(8) ? bot : "@p\\(r.int(8)):example.org" }
    mutating func profile() -> ProfileDetails {
        switch r.int(6) {
        case 0: return .pending
        case 1: return .unavailable
        case 2: return .ready(displayName: nil, displayNameAmbiguous: false, avatarUrl: "mxc://a", status: nil, call: nil)
        default: return .ready(displayName: ["Ann", "Bob", ""][r.int(3)], displayNameAmbiguous: false, avatarUrl: r.chance(50) ? "mxc://b" : nil, status: nil, call: nil)
        }
    }
    mutating func content() -> MessageContent {
        var body = ["hi", "a / \\"b\\"\\n", "👋🏽 שלום"][r.int(3)] + String(r.int(99))
        // a few long ones, so the byte limit ends some windows.
        if r.chance(3) { body += String(repeating: "x/", count: 60_000) }
        let html = r.chance(20) ? FormattedBody(format: .html, body: "<b>\\(body.prefix(20))</b>") : nil
        let source = MediaSource(address: "mxc://m\\(r.int(50))")
        let type: MessageType
        switch r.int(9) {
        case 0: type = .image(content: .init(source: source, caption: body, formattedCaption: html, info: .init(width: 1, height: 2, mimetype: r.chance(50) ? "image/gif" : nil)))
        case 1: type = .video(content: .init(source: source, caption: nil, formattedCaption: nil, info: .init(duration: 2, thumbnailSource: r.chance(50) ? source : nil)))
        case 2: type = .file(content: .init(filename: "n.pdf", caption: nil, formattedCaption: nil, source: source, info: nil))
        case 3: type = .audio(content: .init(filename: "a.ogg", caption: nil, formattedCaption: nil, source: source, info: nil, audio: .init(duration: 1, waveform: [1, 2, 3]), voice: r.chance(50) ? true : nil))
        default: type = .text(content: .init(body: body, formatted: html))
        }
        return .init(msgType: type, body: body, isEdited: r.chance(10))
    }
    mutating func quote() -> InReplyToDetails? {
        guard r.chance(25) else { return nil }
        let id = "$e\\(r.int(n + 1))"
        switch r.int(5) {
        case 0: return .init(id, .pending)
        case 1: return .init(id, r.chance(50) ? .unavailable : .error(message: ""))
        default:
            let quoted = TimelineItemContent.msgLike(content: .init(kind: r.chance(20) ? .redacted : .message(content: content()), inReplyTo: nil))
            return .init(id, .ready(content: quoted, sender: person(), senderProfile: r.chance(70) ? .unavailable : profile(), timestamp: 1, eventOrTransactionId: .eventId(eventId: id)))
        }
    }
    /// A new item; with \`as\`, a new state of the item that has this number.
    mutating func item(as number: Int? = nil) -> TimelineItem {
        n += 1
        time += UInt64(r.int(4))
        let id = number ?? n
        if r.chance(5) { return TimelineItem("i\\(id)", nil) }
        let kind: MsgLikeKind
        switch r.int(16) {
        case 0: kind = .redacted
        case 1: kind = .unableToDecrypt
        case 2: kind = .sticker(body: "", info: .init(), source: .init(address: "mxc://s"))
        case 3: kind = .poll(question: "q", a: 0, b: 0, c: 0, d: 0, e: 0, f: 0)
        default: kind = .message(content: content())
        }
        let sender = person(), local = sender == me && r.chance(15)
        var receipts: [String: Receipt] = [:]
        if r.chance(20) { for _ in 0...r.int(4) { receipts[person()] = .init(timestamp: r.chance(80) ? UInt64(r.int(30)) : nil) } }
        let states: [EventSendState] = [.notSentYet(progress: nil), .notSentYet(progress: .init(progress: .init(current: 1, total: 4))), .sendingFailed(error: "", isRecoverable: true), .sent]
        return TimelineItem("i\\(id)", EventTimelineItem(
            isRemote: !local, eventOrTransactionId: local ? .transactionId(transactionId: "t\\(id)") : .eventId(eventId: "$e\\(id)"),
            sender: sender, senderProfile: profile(), isOwn: sender == me, isEditable: r.chance(50),
            content: r.chance(15) ? .state : .msgLike(content: .init(kind: kind, inReplyTo: quote())),
            reactions: r.chance(20) ? [.init(key: "👍", senders: [.init(senderId: person()), .init(senderId: person())])] : [],
            timestamp: time, localSendState: local ? states[r.int(4)] : nil, readReceipts: receipts))
    }
}

func compare(seed: UInt64) {
    var chat = Chat(r: Random(state: seed))
    let deliveries = Deliveries(file: nil), services: Set<String> = seed % 3 == 0 ? [bot] : []
    let items = TimelineItems(me: me)
    items.deliveries = deliveries
    items.serviceMembers = services
    items.channelSenders = { services }
    var reference = Reference(deliveries: deliveries, services: services, channel: services)
    // the window as it was: over messages that are all made.
    var window = MessageWindow.Cursor()
    let live = LiveTimeline(timeline: Timeline(), items: items, handle: TaskHandle())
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
            update([.set(index: UInt32(index), value: chat.item(as: Int(reference.items[index].id.dropFirst())))])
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
            _ = deliveries.record(contentJson: "{\\"status\\":\\"SUCCESS\\",\\"m.relates_to\\":{\\"rel_type\\":\\"m.reference\\",\\"event_id\\":\\"$e\\(chat.r.int(chat.n + 1))\\"},\\"delivered_to_users\\":[\\"x\\"]}",
                                  sender: chat.person(), timestamp: UInt64(chat.r.int(30)), me: me)
        }
        // with no first message shown yet, the last ones up to the limit are the chat.
        let limit = [20, 100_000][chat.r.int(2)]
        let rows = reference.rows(), all = rows.map(\\.message), old = window.page(Array(rows.suffix(limit)), atStart: false)
        let new = live.page(limit: limit, windowed: true)
        check(new.messages == old.messages.map(\\.message) && new.atEnd == old.atEnd, "seed \\(seed): the window's messages differ")
        // the names of every loaded message are asked for, as before, not only the window's.
        check(items.names.take().sorted() == reference.names.take().sorted(), "seed \\(seed): the names asked for differ")
        check(live.page(limit: limit).messages == Array(all.suffix(limit)) && items.messages() == all, "seed \\(seed): the messages differ")
        check(items.newestTime() == all.map(\\.timestamp).max() ?? 0, "seed \\(seed): the newest message's time differs")
        check(items.unsent() == all.filter { $0.isOwn && $0.sendState != .sent }.map(\\.id), "seed \\(seed): the unsent messages differ")
        check(items.missingQuotes() == reference.missingQuotes(), "seed \\(seed): the quotes asked for differ")
        let receipt = UserReceipt(eventId: "$e\\(chat.r.int(chat.n + 3))", receipt: .init(timestamp: chat.r.chance(80) ? UInt64(chat.r.int(Int(chat.time))) : nil))
        let unread = items.firstUnread(after: receipt)
        check(unread == reference.firstUnread(receipt), "seed \\(seed): the first unread message differs")
        if let unread { check(live.shows(unread, limit: limit) == all.suffix(limit).contains { $0.id == unread }) }
    }
}

/// A change of a long chat reads only the events of the messages it answers with.
func reads() {
    var chat = Chat(r: Random(state: 1))
    let items = TimelineItems(me: me), live = LiveTimeline(timeline: Timeline(), items: items, handle: TaskHandle())
    items.onUpdate(diff: [.reset(values: (0..<5000).map { _ in chat.item() })])
    // Sizing and rendering the same snapshot share one conversion per row.
    let snapshot = items.rows()
    let pair = snapshot.all.suffix(2)
    TimelineItem.reads = 0
    for row in pair { check(row.windowBytes > 0) }
    let rendered = snapshot.all.suffix(2).compactMap(\\.message)
    check(rendered.map(\\.eventId) == pair.map(\\.eventId))
    check(TimelineItem.reads == 2, "sizing and rendering converted a row twice")

    live.show(last: 5000)
    TimelineItem.reads = 0
    let shown = live.page(limit: 20, windowed: true).messages.count
    check(shown > 20 && shown <= MessageWindow.rowLimit, "\\(shown) messages shown")
    // sizing can look at one row past the limit.
    check(TimelineItem.reads <= MessageWindow.rowLimit + 1, "\\(TimelineItem.reads) events read for \\(shown) messages")
    // the time an archive or a delete keeps reads none, nor does the search for a sent photo's echo.
    TimelineItem.reads = 0
    check(items.newestTime() == items.readLoaded { $0.compactMap(\\.event).last { $0.isMessage } }?.timestamp)
    check(!items.unsent().isEmpty)
    check(TimelineItem.reads == 0, "\\(TimelineItem.reads) events read for the newest time and the unsent messages")
}

/// Diffs, names and reads from several threads at once: the last page is the last state's.
func threads() {
    let items = TimelineItems(me: me), live = LiveTimeline(timeline: Timeline(), items: items, handle: TaskHandle())
    items.deliveries = Deliveries(file: nil)
    DispatchQueue.concurrentPerform(iterations: 8) { worker in
        var chat = Chat(r: Random(state: UInt64(worker)), n: worker * 100_000)
        for step in 0..<120 {
            switch worker {
            case 0..<3: items.onUpdate(diff: [.pushBack(value: chat.item())])
            case 3: items.names.found(chat.person(), "Found \\(step)")
            case 4: _ = items.newestForPreview()
            case 5: _ = live.showLatest(); live.showNewer(5)
            default:
                let page = live.page(limit: 50, windowed: true).messages
                check(page.count <= 50 && Set(page.map(\\.id)).count == page.count)
            }
        }
    }
    let ids = items.read { all, _ in all.filter { Message($0.event ?? hidden, id: "", me: me, name: { _ in nil }) != nil }.map { $0.id.dropFirst() } }
    check(live.page(limit: 1000, windowed: false).messages.map { $0.id.drop { !$0.isNumber } } == ids && items.read { all, _ in all.count } == 360)
}
/// A change the server refused for good is withdrawn once, or it holds the chat's later messages; one that waits
/// for the network stays.
func refusals() {
    let items = TimelineItems(me: me)
    nonisolated(unsafe) var withdrawn: [SendTarget] = []
    items.onRefused = { _, change in withdrawn.append(change) }
    let refused = EventSendState.sendingFailed(error: "", isRecoverable: false), offline = EventSendState.sendingFailed(error: "", isRecoverable: true)
    func message(_ state: EventSendState) -> TimelineItem {
        var event = hidden
        event.reactions = [Reaction(key: "👍", senders: [ReactionSenderData(senderId: "@x"), ReactionSenderData(senderId: me, sendState: state)]),
                           Reaction(key: "👎", senders: [ReactionSenderData(senderId: "@x")])]
        event.editSendState = state
        event.redactionSendState = state
        return TimelineItem("1", event)
    }
    items.onUpdate(diff: [.pushBack(value: message(offline))])
    items.onUpdate(diff: [.set(index: 0, value: message(.notSentYet(progress: nil)))])
    check(withdrawn.isEmpty, "a change that waits was withdrawn")
    items.onUpdate(diff: [.set(index: 0, value: message(refused))])
    items.onUpdate(diff: [.pushBack(value: message(.sent))])
    check(withdrawn == [.edit, .redaction, .reaction(key: "👍")], "withdrawn: \\(withdrawn)")
}
/// A refused edit of a message keeps its text until it is taken back, in its own item; a waiting one is not refused.
func refusedEdits() {
    let items = TimelineItems(me: me)
    nonisolated(unsafe) var withdrawn: [SendTarget] = []
    items.onRefused = { _, change in withdrawn.append(change) }
    func message(_ id: String, _ text: String, _ state: EventSendState?) -> TimelineItem {
        var event = hidden
        event.eventOrTransactionId = .eventId(eventId: "$" + id)
        event.content = .msgLike(content: .init(kind: .message(content: .init(msgType: .text(content: .init(body: text, formatted: .init(format: .html, body: "<b>new</b>"))), body: text, isEdited: true)), inReplyTo: nil))
        event.editSendState = state
        return TimelineItem(id, event)
    }
    let refused = EventSendState.sendingFailed(error: "", isRecoverable: false)
    items.onUpdate(diff: [.pushBack(value: message("1", "old", nil)), .pushBack(value: message("2", "**new**", .sendingFailed(error: "", isRecoverable: true)))])
    check(items.refusedEdit == nil, "an edit that waits for the network is told as refused")
    items.onUpdate(diff: [.set(index: 1, value: message("2", "**new**", refused))])
    check(items.refusedEdit == RefusedEdit(messageId: "$2", text: "**new**") && withdrawn.isEmpty, "a refused edit lost its text")
    items.onUpdate(diff: [.set(index: 1, value: message("2", "old", nil))])
    check(items.refusedEdit == nil, "an edit taken back is told again")
}
let hidden = EventTimelineItem(isRemote: true, eventOrTransactionId: .eventId(eventId: ""), sender: "", senderProfile: .pending, isOwn: false,
                               isEditable: false, content: .state, reactions: [], timestamp: 0, localSendState: nil, readReceipts: [:])

func echo(_ id: String, _ message: MessageContent) -> TimelineDiff {
    var event = hidden
    event.isRemote = false
    event.isOwn = true
    event.eventOrTransactionId = .transactionId(transactionId: id)
    event.content = .msgLike(content: .init(kind: .message(content: message), inReplyTo: nil))
    return .pushBack(value: TimelineItem(id, event))
}

// Delay the forward's echo until the next send is waiting for its own.
func forwardedEcho(_ type: MessageType, kind: SendEchoes.Kind) async throws {
    let items = TimelineItems(me: me), target = LiveTimeline(timeline: Timeline(), items: items, handle: TaskHandle())
    let message = MessageContent(msgType: type, body: "copy", isEdited: false), content = message
    ${slice('MessageActions', '        let target = try await sendingTimeline(targetRoomId', '\n    }').split('\n').slice(1).join('\n')}
    _ = try await items.enqueue(kind, body: "copy", presentationId: "draft") {
        for id in ["forward", "normal"] { items.onUpdate(diff: [echo(id, message)]) }
    }
    guard case .transactionId(let id) = items.eventOrTransactionId(of: "draft") else { return check(false, "missing draft") }
    check(id == "normal", "draft names " + id)
}

// The sdk can drop an accepted send's echo when its listener falls behind: the next message keeps its own name.
func lostEcho() async throws {
    let items = TimelineItems(me: me)
    _ = try await items.enqueue(.text, body: "lost", presentationId: "lost") {}
    // a reply's echo comes without the quoted lines its text starts with.
    for (id, text) in [("next", "next"), ("quote", "> a line\\n\\nanswer")] {
        let shown = MessageContent(msgType: .text(content: .init(body: "", formatted: nil)), body: text.components(separatedBy: "\\n").last!, isEdited: false)
        let name = try await items.enqueue(.text, body: text, presentationId: id) { items.onUpdate(diff: [echo(id, shown)]) }
        check(name == id, id + " is named " + (name ?? "nothing"))
    }
}

@main struct Check {
    static func main() async throws {
        try await forwardedEcho(.text(content: .init(body: "copy", formatted: nil)), kind: .text)
        try await forwardedEcho(.audio(content: .init(filename: "", caption: nil, formattedCaption: nil, source: .init(address: ""), info: nil, audio: nil, voice: true)), kind: .voice)
        try await lostEcho()
        DispatchQueue.concurrentPerform(iterations: 40) { compare(seed: UInt64($0)) }
        reads()
        threads()
        refusals()
        refusedEdits()
        print("ok")
    }
}
`;

test('a chat window has the messages that converting the whole timeline gives', () => {
  const dir = mkdtempSync(join(tmpdir(), 'mux-timeline-rows-'));
  try {
    const fixture = join(dir, 'Fixture.swift');
    const binary = join(dir, 'check');
    writeFileSync(fixture, [
      sdk,
      slice('ChatDetails', '/// A video message', 'extension MatrixAccount {'),
      slice('ChatDetails', 'extension MessageVideo {'),
      slice('Deliveries', 'struct SendStatus', "/// Hears a room's status events"),
      slice('Voice', 'public struct MessageAudio', 'extension MatrixAccount {'),
      slice('SendMedia', 'extension MessageFile {', "/// A sender's file name"),
      slice('MessageActions', 'extension Message {', "/// A sender's file name"),
      slice('MatrixAccount', 'final class LiveTimeline:', 'extension SignInError {'),
      slice('MatrixAccount', 'private func preview(_ content: TimelineItemContent)'),
      slice('Search', '    func containsEvent(', '\n}').replace(/^/, 'extension TimelineItems {\n') + '\n}',
      reference,
      checks,
    ].join('\n'));
    const sources = ['MatrixCore', 'TimelineRows', 'SendEchoes', 'MessageWindow', 'FormattedText', 'EditableText', 'TimelineJump'].map(name => join(core, `${name}.swift`));
    const build = Bun.spawnSync(['swiftc', '-O', '-swift-version', '5', '-parse-as-library', fixture, ...sources, '-o', binary]);
    if (build.exitCode !== 0) throw new Error(build.stderr.toString());
    const run = Bun.spawnSync([binary], { timeout: 60_000 });
    expect(run.stdout.toString() + run.stderr.toString()).toBe('ok\n');
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
}, 180_000);
