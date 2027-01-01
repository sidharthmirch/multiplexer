import Foundation
#if canImport(MatrixRustSDK)
import MatrixRustSDK
#endif

/// A message's long-press actions: edit and delete your own, forward a message to another chat,
/// the original of a photo or file to share, and the emojis this account reacts with most.
extension MatrixAccount {
    /// Read a kept edit without paging or repositioning the open chat. A focused timeline
    /// applies the SDK's decryption, edits and redactions just like the live one.
    public func editTarget(roomId: String, eventId: String, transaction: String = "", timeout: TimeInterval = 15) async throws -> ChatOpening {
        // A local send may have been kept before it acquired an event id: its transaction names it.
        if eventId.isEmpty {
            // its event is kept while this looks: one still unsent, or that this throws for, can be looked for again,
            // but an edit given up must not keep it for good.
            if !transaction.isEmpty { seekSentEvent(transaction) }
            defer { if !transaction.isEmpty { stopSeekingSentEvent(transaction) } }
            let message = transaction.isEmpty ? nil : try await unsentTarget(roomId, transaction, timeout: timeout)
            return ChatOpening(messages: message.map { [$0] } ?? [], firstUnread: nil, atStart: false, settling: false, limits: roomKinds.limits(roomId))
        }
        let message: Message?
        if let loaded = readyTimeline(roomId)?.items.rows().all.first(where: { $0.eventId == eventId }) {
            message = loaded.message
        } else {
            let event = try await timeline(of: eventId, roomId: roomId, timeout: timeout).getEventTimelineItemByEventId(eventId: eventId)
            message = Message(event, id: eventId, me: try client.userId(), name: { _ in nil })
        }
        guard let message, message.isEditable || message.isDeleted else { throw MatrixCoreError.notEditable(eventId) }
        return ChatOpening(messages: [message], firstUnread: nil, atStart: false, settling: false, limits: roomKinds.limits(roomId))
    }

    /// The unsent message of a transaction, from all the live chat's messages, shown or not; nil once it is gone. The
    /// timeline shows the queue's messages a moment after it opens, so the queue itself says which are gone. One it
    /// holds and the chat does not show in time throws, and is looked for again.
    private func unsentTarget(_ roomId: String, _ transaction: String, timeout: TimeInterval) async throws -> Message? {
        let live = try await liveTimeline(roomId, limit: 20, timeout: timeout)
        func shown() -> Message? { live.items.messages().first { $0.transactionId == transaction } }
        if let message = shown() { return message }
        let queue = QueuedTransactions()
        // the listener hears of every queued message before this returns.
        let handle = try await room(roomId, timeout: timeout).subscribeToSendQueueUpdates(listener: queue)
        defer { handle.cancel() }
        let start = Date()
        while queue.holds(transaction) {
            if let message = shown() { return message }
            guard Date().timeIntervalSince(start) < timeout else { throw MatrixCoreError.timedOut("the unsent message") }
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        // sent is not gone: its event finds it before the chat shows it, still named by the edit's transaction.
        if let message = shown() { return message }
        guard let eventId = queue.sentEvent(transaction) ?? sentEvent(transaction) else { return nil }
        var message = try await editTarget(roomId: roomId, eventId: eventId, timeout: timeout).messages.first
        message?.transactionId = transaction
        return message
    }

    /// Changes the text of your own text message (`Message.isEditable`). Everyone in the chat sees
    /// the new text, marked edited; a bridge passes the edit on where its network allows one.
    public func edit(roomId: String, messageId: String, text: String, timeout: TimeInterval = 30) async throws {
        let live = try await sendingTimeline(roomId, timeout: timeout)
        // a kept edit names its message by its event, which the chat may not have loaded.
        let event = live.items.event(of: messageId)
        if event == nil, messageId.hasPrefix("$") { return try await editUnloaded(roomId: roomId, eventId: messageId, text: text, timeout: timeout) }
        guard let event, case .msgLike(let like) = event.content,
              case .message(let message) = like.kind, Message.isEditable(event, message) else {
            throw MatrixCoreError.notEditable(messageId)
        }
        try await live.timeline.edit(eventOrTransactionId: event.eventOrTransactionId,
                                     newContent: .roomMessage(content: try typedContent(text)))
    }

    /// The chat tells a refused edit on its message (`refusedEdit`), and shows none it has not loaded: the edit would
    /// hold the queue unseen. So this one waits for the server's answer, and a refused edit leaves the queue and throws.
    private func editUnloaded(roomId: String, eventId: String, text: String, timeout: TimeInterval) async throws {
        let timeline = try await timeline(of: eventId, roomId: roomId, timeout: timeout)
        let items = TimelineItems(me: try client.userId()), handle = await timeline.addListener(listener: items)
        defer { handle.cancel() }
        try await timeline.edit(eventOrTransactionId: .eventId(eventId: eventId), newContent: .roomMessage(content: try typedContent(text)))
        let start = Date()
        while Date().timeIntervalSince(start) < timeout {
            let event = items.rows().all.first.flatMap { items.event(of: $0.eventId) }
            switch event?.editSendState {
            case .sendingFailed(_, isRecoverable: false)?:
                _ = try await timeline.abortSend(itemId: .eventId(eventId: eventId), target: .edit)
                throw MatrixCoreError.notEditable(eventId)
            // offline, say: the queue sends it later.
            case .sent?, .sendingFailed?: return
            case .notSentYet?: break
            // the server's own copy has no send state: the message says the new text.
            case nil: if case .msgLike(let like)? = event?.content, case .message(let message) = like.kind, message.body == text { return }
            }
            try await Task.sleep(nanoseconds: 50_000_000)
        }
    }

    /// The chat's message, or the server's when the chat has not loaded it (a menu held on the saved copy).
    func event(of messageId: String, in live: LiveTimeline, roomId: String, timeout: TimeInterval) async -> EventTimelineItem? {
        if let event = live.items.event(of: messageId) { return event }
        guard messageId.hasPrefix("$") else { return nil }
        return try? await timeline(of: messageId, roomId: roomId, timeout: timeout).getEventTimelineItemByEventId(eventId: messageId)
    }

    /// One message's own timeline, which leaves the open chat's page alone.
    private func timeline(of eventId: String, roomId: String, timeout: TimeInterval) async throws -> Timeline {
        let room = try await room(roomId, timeout: timeout)
        try? await watchSendQueue()
        return try await room.timelineWithConfiguration(configuration: TimelineConfiguration(
            focus: .event(eventId: eventId, numContextEvents: 0, threadMode: .automatic(hideThreadedEvents: false)),
            filter: .all, internalIdPrefix: nil, dateDividerMode: .monthly, trackReadReceipts: .disabled, reportUtds: false))
    }

    /// Takes back an edit the server refused (`ChatOpening.refusedEdit`), once the person answered its alert: the
    /// message shows as the server has it, and what waits behind the edit goes.
    public func withdrawEdit(roomId: String, messageId: String, timeout: TimeInterval = 30) async throws {
        let live = try await liveTimeline(roomId, limit: 20, timeout: timeout)
        guard let event = live.items.event(of: messageId), event.refusedChanges.contains(.edit) else { return }
        _ = try await live.timeline.abortSend(itemId: event.eventOrTransactionId, target: .edit)
        // the timeline shows it gone a moment after: a chat read before that would tell the same edit again.
        let start = Date()
        while live.items.event(of: messageId)?.refusedChanges.contains(.edit) == true, Date().timeIntervalSince(start) < 1 {
            try await Task.sleep(nanoseconds: 20_000_000)
        }
    }

    /// What a typed text sends: its Markdown as formatting, unless that would drop words of it.
    func typedContent(_ text: String) throws -> RoomMessageEventContentWithoutRelation {
        guard FormattedText.losesWords(markdown: text) else { return messageEventContentFromMarkdown(md: text) }
        return try messageEventContentNew(msgtype: .text(content: TextMessageContent(body: text, formatted: nil)))
    }

    /// Deletes a message for everyone in the chat (a redaction): it then shows as deleted
    /// (`Message.isDeleted`), here, for the others and in the list's preview. A message still in
    /// the send queue is not sent.
    public func delete(roomId: String, messageId: String, timeout: TimeInterval = 30) async throws {
        let live = try await liveTimeline(roomId, limit: 20, timeout: timeout)
        guard let itemId = live.items.eventOrTransactionId(of: messageId) else { throw MatrixCoreError.noMessage(messageId) }
        do {
            try await live.timeline.redactEvent(eventOrTransactionId: itemId, reason: nil)
        } catch {
            // a sent message is not in the queue, so what waits there goes. one still waiting would be sent.
            if case .eventId = itemId { try? await room(roomId, timeout: timeout).enableSendQueue(enable: true) }
            throw error
        }
        // only now: a queue started before would send the message being deleted.
        try await room(roomId, timeout: timeout).enableSendQueue(enable: true)
    }

    /// Sends a copy of a message to another chat, through that chat's send queue: its text, or its
    /// photo or file with its caption, from the same media on the server (no new upload). The copy
    /// answers no message, and Matrix has no mark for a forwarded message.
    public func forward(roomId: String, messageId: String, to targetRoomId: String, timeout: TimeInterval = 30,
                        beforeDispatch: (@Sendable () async throws -> Void)? = nil) async throws {
        let live = try await liveTimeline(roomId, limit: 20, timeout: timeout)
        guard let event = await event(of: messageId, in: live, roomId: roomId, timeout: timeout), case .msgLike(let like) = event.content,
              case .message(let message) = like.kind else {
            throw MatrixCoreError.notForwardable(messageId)
        }
        let content = try contentWithoutRelationFromMessage(message: message)
        let target = try await sendingTimeline(targetRoomId, timeout: timeout)
        if let kind = TimelineItems.echoKind(message.msgType) {
            _ = try await target.items.enqueue(kind, body: message.body, presentationId: "") {
                try await beforeDispatch?()
                _ = try await target.timeline.send(msg: content)
            }
        } else {
            try await beforeDispatch?()
            _ = try await target.timeline.send(msg: content)
        }
    }

    /// Forwards a message to each of these chats, whatever happens to the others: the ones it did not go to.
    public func forward(roomId: String, messageId: String, to targets: [String], timeout: TimeInterval = 30) async throws -> [String] {
        var failed: [String] = []
        for target in targets {
            do {
                try await forward(roomId: roomId, messageId: messageId, to: target, timeout: timeout)
            } catch {
                failed.append(target)
            }
        }
        return failed
    }

    /// A photo's, a video's or a file's original in `directory`, under the name its sender gave it,
    /// to share. Downloaded once; later calls return the same file.
    public func mediaFile(roomId: String, messageId: String, directory: URL, timeout: TimeInterval = 30) async throws -> URL {
        let live = try await liveTimeline(roomId, limit: 20, timeout: timeout)
        guard let event = live.items.event(of: messageId), case .msgLike(let like) = event.content,
              case .message(let message) = like.kind else { throw MatrixCoreError.noFile(messageId) }
        switch message.msgType {
        case .image(let content):
            let file = directory.appendingPathComponent(mediaKey(content.source.url()), isDirectory: true)
                .appendingPathComponent(shareName(content.filename, fallback: "Photo.jpg"))
            if FileManager.default.fileExists(atPath: file.path) { return file }
            let data = try await client.getMediaContent(mediaSource: content.source)
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: file, options: .atomic)
            return file
        case .file:
            return try await fileContent(roomId: roomId, messageId: messageId, directory: directory, timeout: timeout)
        case .video(let content):
            // a folder of its own, as a file's; the video downloads under the cache's name, and the
            // share sheet gets it under its sender's (a link to the same bytes).
            let folder = directory.appendingPathComponent(mediaKey(content.source.url()), isDirectory: true)
            let named = folder.appendingPathComponent(shareName(content.filename, fallback: "Video.mp4"))
            if FileManager.default.fileExists(atPath: named.path) { return named }
            let downloaded = try await videoFile(roomId: roomId, messageId: messageId, directory: folder, timeout: timeout)
            if downloaded.lastPathComponent == named.lastPathComponent { return downloaded }
            do { try FileManager.default.linkItem(at: downloaded, to: named) } catch { try FileManager.default.copyItem(at: downloaded, to: named) }
            return named
        case .audio(let content):
            let file = directory.appendingPathComponent(mediaKey(content.source.url()), isDirectory: true)
                .appendingPathComponent(shareName(content.filename, fallback: "Voice message.ogg"))
            if FileManager.default.fileExists(atPath: file.path) { return file }
            let data = try await client.getMediaContent(mediaSource: content.source)
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: file, options: .atomic)
            return file
        default:
            throw MatrixCoreError.noFile(messageId)
        }
    }

    /// The emojis this account reacts with most, the most used first (the latest among equals), at
    /// most `limit`. They are the account's (`io.element.recent_emoji`, as Element keeps them), so
    /// its other devices and Element share them.
    public func frequentEmojis(limit: Int = 18) async throws -> [String] {
        await currentEmojiUses().frequent(limit: limit)
    }

    /// Forgets the emojis this account reacted with, on every device.
    public func resetFrequentEmojis() async throws {
        try await changeEmojiUses { $0 = EmojiUses() }
    }

    static let recentEmojiType = "io.element.recent_emoji"

    /// Counts a reaction this account adds among its frequent emojis. The sdk's own
    /// `addRecentEmoji` counts from its store, which the sync fills up to half a minute later, so
    /// a second reaction before that would drop the first.
    func countReaction(_ key: String) async {
        try? await changeEmojiUses { $0.add(key) }
    }

    /// The emojis this device last wrote until the store has them, else the store's.
    private func currentEmojiUses() async -> EmojiUses {
        emojiUses.uses(stored: EmojiUses(json: (try? await client.accountData(eventType: Self.recentEmojiType)) ?? nil))
    }

    /// Changes the emoji counts one change at a time, from the server's.
    func changeEmojiUses(_ change: @escaping @Sendable (inout EmojiUses) -> Void) async throws {
        try await emojiUses.serially {
            let content = try await self.accountDataForChange(Self.recentEmojiType)
            let before = EmojiUses(json: content)
            var uses = before
            change(&uses)
            self.emojiUses.wrote(uses)
            do {
                try await self.saveAccountData(Self.recentEmojiType, on: content, from: before.json(), to: uses.json())
            } catch {
                self.emojiUses.wrote(nil)
                throw error
            }
        }
    }
}

extension RoomSummary {
    /// A deleted message newer than the sdk's latest event, which leaves deleted messages out: the
    /// preview says so, as the chat does. Only an open chat's timeline knows it. Keep the row's
    /// resolved time so the deletion alone does not move the chat.
    mutating func fillDeleted(_ newest: Message) {
        guard newest.isDeleted, newest.timestamp >= lastTimestamp else { return }
        showDeleted(senderName: !newest.isOwn && channelSenders.contains(newest.sender) ? "" : newest.senderName, isOwn: newest.isOwn)
    }
}

/// The emojis an account reacted with, as `io.element.recent_emoji` keeps them for Element:
/// `{"recent_emoji": [["👍", 3], ...]}`, the latest first, each with its count.
struct EmojiUses: Equatable, Sendable {
    /// The most kept, as Element keeps them.
    static let limit = 100

    var uses: [Use] = []

    struct Use: Equatable, Sendable {
        var emoji: String
        var count: Int
    }

    init() {}

    /// From the event's content; empty for none.
    init(json: String?) {
        guard let data = json?.data(using: .utf8),
              let content = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let list = content["recent_emoji"] as? [Any] else { return }
        uses = list.compactMap { entry in
            guard let pair = entry as? [Any], pair.count == 2, let emoji = pair[0] as? String,
                  let count = (pair[1] as? NSNumber)?.intValue else { return nil }
            return Use(emoji: emoji, count: count)
        }
    }

    func json() -> String {
        let content = ["recent_emoji": uses.map { [$0.emoji, $0.count] as [Any] }]
        let data = (try? JSONSerialization.data(withJSONObject: content)) ?? Data(#"{"recent_emoji":[]}"#.utf8)
        return String(decoding: data, as: UTF8.self)
    }

    /// One more use of `emoji`: it moves to the front.
    mutating func add(_ emoji: String) {
        let count = (uses.first { $0.emoji == emoji }?.count ?? 0) + 1
        uses.removeAll { $0.emoji == emoji }
        uses.insert(Use(emoji: emoji, count: count), at: 0)
        uses = Array(uses.prefix(Self.limit))
    }

    /// The most used first, the latest among equals.
    func frequent(limit: Int) -> [String] {
        uses.enumerated().sorted { ($0.element.count, -$0.offset) > ($1.element.count, -$1.offset) }
            .prefix(limit).map(\.element.emoji)
    }
}

/// The emoji counts this device wrote, until the store has them, and the change under way.
final class EmojiUseStates: @unchecked Sendable {
    /// Counts the server never confirms (another device changed them) are forgotten after this.
    private static let patience: TimeInterval = 60
    private let lock = NSLock()
    private var written: (uses: EmojiUses, since: Date)?
    private var changing: Task<Void, Error>?

    func uses(stored: EmojiUses) -> EmojiUses {
        lock.withLock {
            guard let written else { return stored }
            if written.uses == stored || Date().timeIntervalSince(written.since) > Self.patience {
                self.written = nil
                return stored
            }
            return written.uses
        }
    }

    func wrote(_ uses: EmojiUses?) {
        lock.withLock { written = uses.map { ($0, Date()) } }
    }

    func serially(_ work: @escaping @Sendable () async throws -> Void) async throws {
        let task: Task<Void, Error> = lock.withLock {
            let before = changing
            let next = Task {
                _ = try? await before?.value
                try await work()
            }
            changing = next
            return next
        }
        try await task.value
    }
}

extension Message {
    /// A deleted message: who sent it and when, without its content.
    init(deleted event: EventTimelineItem, id: String, senderName: String, senderPicture: String) {
        self.init(id: id, sender: event.sender, senderName: senderName, body: "", timestamp: event.timestamp,
                  isOwn: event.isOwn, sendState: .sent, image: nil, senderPicture: senderPicture)
        isDeleted = true
    }

    /// Your own text message, which the sdk can still edit; a photo's or file's caption is not
    /// offered.
    static func isEditable(_ event: EventTimelineItem, _ message: MessageContent) -> Bool {
        guard event.isOwn, event.isEditable, case .text = message.msgType else { return false }
        return true
    }
}

/// A sender's file name as one safe path component, or `fallback` when it has none.
private func shareName(_ name: String, fallback: String) -> String {
    let last = name.split(separator: "/").last.map(String.init) ?? ""
    let trimmed = last.trimmingCharacters(in: CharacterSet(charactersIn: ". ").union(.whitespacesAndNewlines))
    return trimmed.isEmpty ? fallback : trimmed
}

/// The transactions a room's send queue holds.
private final class QueuedTransactions: SendQueueListener, @unchecked Sendable {
    private let lock = NSLock()
    private var held: Set<String> = []
    private var sent: [String: String] = [:]

    func sentEvent(_ transaction: String) -> String? { lock.withLock { sent[transaction] } }
    func holds(_ transaction: String) -> Bool { lock.withLock { held.contains(transaction) } }

    func onUpdate(update: RoomSendQueueUpdate) {
        lock.withLock {
            switch update {
            case .newLocalEvent(let transaction): held.insert(transaction)
            case .cancelledLocalEvent(let transaction): held.remove(transaction)
            case .sentEvent(let transaction, let eventId): (sent[transaction], _) = (eventId, held.remove(transaction))
            default: break
            }
        }
    }
}
