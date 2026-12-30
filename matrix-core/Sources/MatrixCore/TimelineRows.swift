import Foundation
#if canImport(MatrixRustSDK)
import MatrixRustSDK
#endif

/// A timeline item with what a chat needs before making its message, read once as reading copies it all.
/// An sdk item never changes (a new state is a new item), so these facts stay true.
final class LoadedItem: Sendable {
    struct Event: Sendable {
        let sender: String
        /// The name the event carries for its sender; nil until their profile is loaded.
        let senderName: String?
        let timestamp: UInt64
        /// "" while the server does not have it.
        let eventId: String
        /// It came from the server, unlike an echo of a send.
        let isRemote: Bool
        /// The chat shows it as a message (`Message.init` gives one).
        let isMessage: Bool
        /// It can be unread: a message that is not deleted.
        let canBeUnread: Bool
        /// This account's message, still sending or failed to send (`Message.sendState`).
        let isUnsent: Bool
        let failedToSend: Bool
        let receipts: [String: Receipt]
        /// The sender of the message it quotes, when the quote carries no name for them.
        let unnamedQuote: String?
        /// It quotes a message the sdk has not loaded.
        let missesQuote: Bool
        /// The text of this account's edit of it that the server refused for good, as it was typed.
        let refusedEdit: String?

        init(_ event: EventTimelineItem) {
            sender = event.sender
            if case .ready(let name?, _, _, _, _) = event.senderProfile { senderName = name } else { senderName = nil }
            timestamp = event.timestamp
            if case .eventId(let id) = event.eventOrTransactionId { eventId = id } else { eventId = "" }
            isRemote = event.isRemote
            receipts = event.readReceipts
            var isMessage = false, canBeUnread = false, quotes = false, isUnsent = false
            var quote: EmbeddedEventDetails?, refusedEdit: String?
            if case .msgLike(let like) = event.content {
                quote = like.inReplyTo?.event()
                switch like.kind {
                case .message(let message):
                    if event.refusedChanges.contains(.edit) { refusedEdit = message.body }
                    (isMessage, canBeUnread, quotes) = (true, true, true)
                    switch event.localSendState {
                    case .notSentYet, .sendingFailed: isUnsent = event.isOwn
                    case .sent, nil: break
                    }
                case .sticker: (isMessage, canBeUnread, quotes) = (true, true, true)
                case .unableToDecrypt: (isMessage, canBeUnread) = (true, true)
                case .redacted: isMessage = true
                default: break
                }
            }
            self.isMessage = isMessage
            self.canBeUnread = canBeUnread
            self.isUnsent = isUnsent
            if case .sendingFailed? = event.localSendState { failedToSend = isUnsent }
            else { failedToSend = false }
            self.refusedEdit = refusedEdit
            switch quote {
            case nil:
                (unnamedQuote, missesQuote) = (nil, false)
            case .ready(_, let sender, let profile, _, _)?:
                missesQuote = false
                if case .ready(_?, _, _, _, _) = profile { unnamedQuote = nil } else { unnamedQuote = quotes ? sender : nil }
            default:
                (unnamedQuote, missesQuote) = (nil, true)
            }
        }
    }

    let item: TimelineItem
    let id: String
    /// Nil for a date divider and the like.
    let event: Event?

    init(_ item: TimelineItem, event: EventTimelineItem?) {
        self.item = item
        id = item.uniqueId().id
        self.event = event.map(Event.init)
    }

    func isEvent(_ eventId: String) -> Bool { !eventId.isEmpty && event?.eventId == eventId }
}

extension SendEchoes {
    func presentationId(_ item: LoadedItem) -> String { presentationId(item: item.id, event: item.event?.eventId ?? "") }

    /// `Message.id`.
    func messageId(_ item: LoadedItem) -> String {
        if let eventId = item.event?.eventId, !eventId.isEmpty { return eventId }
        return presentationId(item)
    }
}

/// A message of a chat, made only when its size or its content is asked for.
struct ChatRow: WindowRow {
    fileprivate let rows: ChatRows
    fileprivate let index: Int

    var windowId: String { rows.items[index].id }
    var eventId: String { rows.items[index].event?.eventId ?? "" }
    var windowBytes: Int { message?.windowBytes ?? 0 }
    /// Nil never happens for a row: `LoadedItem.Event.isMessage` says so.
    var message: Message? { rows.message(index) }
}

/// A timeline's messages, oldest first, with others' receipts (not bridge bots' or delivery reports).
/// A hidden event's receipt counts for the message before. Not thread-safe: made messages are unlocked.
final class ChatRows {
    /// What the messages depend on beside their items.
    struct Context {
        var me: String
        var deliveries: Deliveries?
        var serviceMembers: Set<String> = []
        var channelSenders: Set<String> = []
        var echoes = SendEchoes()
        /// Messages up to this time do not show.
        var cut: UInt64 = 0
        /// `TimelineItems.resetCount` at this moment.
        var resets = 0
    }

    fileprivate let items: [LoadedItem]
    private let context: Context
    /// The names known at this moment, so every message made later has the same ones.
    private let known: [String: String]
    private var made: [Int: Message] = [:]
    /// The indices of the items the chat shows as messages.
    private let shown: [Int]
    private let failedSendIndex: Int?
    let reachesCut: Bool
    var resets: Int { context.resets }

    init(_ items: [LoadedItem], names: MemberNames, context: Context) {
        self.items = items
        self.context = context
        var carried: [String: String] = [:], asked: Set<String> = [], shown: [Int] = []
        var failedSendIndex: Int?
        var reachesCut = false
        /// The sender of the last message, on which a hidden event's receipts count.
        var reader: String?
        for (index, item) in items.enumerated() {
            guard let event = item.event else { continue }
            if failedSendIndex == nil, event.failedToSend { failedSendIndex = index }
            // the names the timeline's own events carry: a quote or a receipt of the same person uses them.
            if let name = event.senderName { carried[event.sender] = name }
            if context.cut > 0, event.timestamp <= context.cut { reachesCut = true }
            if let sender = event.unnamedQuote { asked.insert(sender) }
            if event.isMessage {
                reader = event.sender
                if event.timestamp > context.cut { shown.append(index) }
            }
            guard let reader else { continue }
            for (user, receipt) in event.receipts where Self.isReading(user, receipt, of: reader, context) { asked.insert(user) }
        }
        self.shown = shown
        self.failedSendIndex = failedSendIndex
        self.reachesCut = reachesCut
        // every loaded message's names are asked for, also those of messages not made here: a chat
        // that then shows older ones has them.
        known = names.learn(carried, asking: asked)
    }

    var all: [ChatRow] { shown.map { ChatRow(rows: self, index: $0) } }

    private static func isReading(_ user: String, _ receipt: Receipt, of sender: String, _ context: Context) -> Bool {
        user != context.me && user != sender && !context.serviceMembers.contains(user)
            && !(context.deliveries?.isReport(user, receipt.timestamp) ?? false)
    }

    fileprivate func message(_ index: Int) -> Message? {
        if let message = made[index] { return message }
        guard let event = items[index].item.asEvent(),
              var message = Message(event, id: context.echoes.messageId(items[index]), me: context.me, name: { known[$0] }) else { return nil }
        if !message.isOwn, context.channelSenders.contains(event.sender) {
            message.senderName = ""
            message.senderPicture = ""
        }
        message.readBy = receipts(index, sender: event.sender)
            .map { MessageReader(userId: $0.key, name: known[$0.key] ?? "", timestamp: $0.value.timestamp) }
            .sorted { ($0.timestamp ?? 0, $0.userId) < ($1.timestamp ?? 0, $1.userId) }
        message.presentationId = context.echoes.presentationId(items[index])
        message.transactionId = context.echoes.transactionId(presentationId: message.presentationId)
        message.isDelivered = context.deliveries?.delivered(message) == true
        if message.isOwn, message.sendState == .sending, let failedSendIndex, index > failedSendIndex {
            message.isWaitingToSend = true
        }
        made[index] = message
        return message
    }

    /// The readings on a message and on the hidden events after it, up to the next message.
    private func receipts(_ index: Int, sender: String) -> [String: Receipt] {
        var found: [String: Receipt] = [:]
        for next in items[index...].indices {
            guard let event = items[next].event else { continue }
            if next > index, event.isMessage { break }
            if event.receipts.isEmpty { continue }
            found.merge(event.receipts.filter { Self.isReading($0.key, $0.value, of: sender, context) }) { kept, _ in kept }
        }
        return found
    }
}
