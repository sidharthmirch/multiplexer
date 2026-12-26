import Foundation
#if canImport(MatrixRustSDK)
import MatrixRustSDK
#endif

/// A message this account saved (B14's Bookmark), with what the list shows of it as it was then.
public struct Bookmark: Equatable, Sendable {
    public enum Kind: String, Sendable { case text, image, video, voice, audio, file, sticker, other }

    public var roomId: String
    /// The message's event: the chat opens at it (`showMessage`).
    public var eventId: String
    public var sender: String
    /// The sender's name when it was saved.
    public var senderName: String
    public var isOwn: Bool
    /// Its text, or a photo's, video's, voice message's or file's caption ("" for none), at most
    /// `Bookmarks.bodyLimit` characters.
    public var body: String
    public var kind: Kind
    /// A file's or an audio file's name; "" for others.
    public var fileName: String
    /// When the message was sent, in milliseconds since 1970.
    public var timestamp: UInt64
    /// When it was saved, in milliseconds since 1970.
    public var savedAt: UInt64
}

/// Bookmarks: one global account data event, so they follow the account to its other devices.
/// No bridge reads account data (`NOTES.md`, "Bookmarks"), so nothing of it reaches a network.
extension MatrixAccount {
    /// The saved messages, the last saved first (empty when neither the store nor the server can
    /// say).
    public func bookmarks(timeout: TimeInterval = 30) async -> [Bookmark] {
        // the sync first, as the rooms start it: a device that read its store before its first
        // sync timed out on that sync (seen in `BookmarksTests`).
        guard (try? await startSync(timeout: timeout)) != nil else { return [] }
        let me = (try? client.userId()) ?? ""
        return ((try? await currentBookmarks()) ?? Bookmarks()).items.map { $0.bookmark(me: me) }
    }

    /// Saves a message of an open chat (`messageId`, the chat's id for it). A message the server
    /// does not have yet cannot be saved: it has no event to open the chat at.
    @discardableResult
    public func bookmark(roomId: String, messageId: String, timeout: TimeInterval = 30) async throws -> Bookmark {
        try await startSync(timeout: timeout)
        let live = try await liveTimeline(roomId, limit: 20, timeout: timeout)
        guard let event = await event(of: messageId, in: live, roomId: roomId, timeout: timeout), case .eventId(let eventId) = event.eventOrTransactionId,
              let saved = SavedBookmark(event, roomId: roomId, eventId: eventId, savedAt: Self.now()) else {
            throw MatrixCoreError.notBookmarkable(messageId)
        }
        try await changeBookmarks { list in
            list.items.removeAll { $0.roomId == roomId && $0.eventId == eventId }
            list.items.insert(saved, at: 0)
        }
        return saved.bookmark(me: (try? client.userId()) ?? "")
    }

    /// Forgets a saved message, on every device.
    public func removeBookmark(roomId: String, eventId: String, timeout: TimeInterval = 30) async throws {
        try await startSync(timeout: timeout)
        try await changeBookmarks { $0.items.removeAll { $0.roomId == roomId && $0.eventId == eventId } }
    }

    /// The bookmarks this device just wrote until the store has them, else the store's, else the
    /// server's (`accountDataForList`), so a new device's list is not empty.
    private func currentBookmarks() async throws -> Bookmarks {
        bookmarkStates.value(stored: Bookmarks(json: try await accountDataForList(Bookmarks.type)))
    }

    /// Changes the bookmarks one change at a time, from the server's, so two changes in a row
    /// both stay. The list shows a change at once, also one another device already made.
    private func changeBookmarks(_ change: @escaping @Sendable (inout Bookmarks) -> Void) async throws {
        try await bookmarkStates.serially {
            let content = try await self.accountDataForChange(Bookmarks.type)
            let before = Bookmarks(json: content)
            var list = before
            change(&list)
            self.bookmarkStates.wrote(list)
            self.notify(.bookmarks)
            if list == before { return }
            do {
                try await self.saveAccountData(Bookmarks.type, on: content, from: before.json(), to: list.json())
            } catch {
                self.bookmarkStates.wrote(nil)
                self.notify(.bookmarks)
                throw error
            }
        }
    }

    private static func now() -> UInt64 { UInt64((Date().timeIntervalSince1970 * 1000).rounded()) }
}

/// The event's content: `{"bookmarks": [{"room": "!…", "event": "$…", "sender": "@…", "senderName":
/// "…", "body": "…", "kind": "text", "fileName": "", "ts": <ms>, "savedAt": <ms>}]}`, the last saved
/// first. Other keys are kept as they are.
struct Bookmarks: Equatable, Sendable {
    static let type = "com.ramimaalouf.multiplexer.bookmarks"
    /// A long text is kept to its start: the list shows three lines, and the chat the rest.
    static let bodyLimit = 500

    var items: [SavedBookmark] = []
    /// The content's other keys, as JSON, so a later version's do not get lost.
    var other: String = "{}"

    init() {}

    init(json: String?) {
        guard let data = json?.data(using: .utf8),
              var content = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return }
        items = ((content["bookmarks"] as? [Any]) ?? []).compactMap { ($0 as? [String: Any]).flatMap(SavedBookmark.init(json:)) }
        content["bookmarks"] = nil
        other = String(decoding: (try? JSONSerialization.data(withJSONObject: content, options: [.sortedKeys])) ?? Data("{}".utf8), as: UTF8.self)
    }

    func json() -> String {
        var content = ((try? JSONSerialization.jsonObject(with: Data(other.utf8))) as? [String: Any]) ?? [:]
        content["bookmarks"] = items.map(\.json)
        let data = (try? JSONSerialization.data(withJSONObject: content, options: [.sortedKeys])) ?? Data(#"{"bookmarks":[]}"#.utf8)
        return String(decoding: data, as: UTF8.self)
    }
}

struct SavedBookmark: Equatable, Sendable {
    var roomId: String
    var eventId: String
    var sender: String
    var senderName: String
    var body: String
    var kind: Bookmark.Kind
    var fileName: String
    var timestamp: UInt64
    var savedAt: UInt64

    init(roomId: String, eventId: String, sender: String, senderName: String, body: String, kind: Bookmark.Kind,
         fileName: String, timestamp: UInt64, savedAt: UInt64) {
        self.roomId = roomId
        self.eventId = eventId
        self.sender = sender
        self.senderName = senderName
        self.body = String(body.prefix(Bookmarks.bodyLimit))
        self.kind = kind
        self.fileName = fileName
        self.timestamp = timestamp
        self.savedAt = savedAt
    }

    /// What the list shows of a message; nil for an event that is no message (a state change, a
    /// deleted message, one this device cannot read).
    init?(_ event: EventTimelineItem, roomId: String, eventId: String, savedAt: UInt64) {
        guard case .msgLike(let like) = event.content else { return nil }
        var name = event.sender
        if case .ready(let shown?, _, _, _, _) = event.senderProfile, !shown.isEmpty { name = shown }
        var body = "", kind = Bookmark.Kind.other, fileName = ""
        switch like.kind {
        case .message(let message):
            switch message.msgType {
            case .image(let content): (kind, body) = (.image, FormattedText.caption(content.caption, content.formattedCaption))
            case .video(let content): (kind, body) = (.video, FormattedText.caption(content.caption, content.formattedCaption))
            case .file(let content): (kind, body, fileName) = (.file, FormattedText.caption(content.caption, content.formattedCaption), content.filename)
            case .audio(let content):
                (kind, body) = (content.voice == nil ? .audio : .voice, FormattedText.caption(content.caption, content.formattedCaption))
                if content.voice == nil { fileName = content.filename }
            case .text, .notice, .emote: (kind, body) = (.text, FormattedText.words(message.msgType) ?? message.body)
            default: (kind, body) = (.other, message.body)
            }
        case .sticker:
            kind = .sticker
        default:
            return nil
        }
        self.init(roomId: roomId, eventId: eventId, sender: event.sender, senderName: name, body: body, kind: kind,
                  fileName: fileName, timestamp: event.timestamp, savedAt: savedAt)
    }

    init?(json: [String: Any]) {
        guard let roomId = json["room"] as? String, let eventId = json["event"] as? String, !roomId.isEmpty, !eventId.isEmpty else { return nil }
        self.init(roomId: roomId, eventId: eventId, sender: json["sender"] as? String ?? "",
                  senderName: json["senderName"] as? String ?? "", body: json["body"] as? String ?? "",
                  kind: Bookmark.Kind(rawValue: json["kind"] as? String ?? "") ?? .other, fileName: json["fileName"] as? String ?? "",
                  timestamp: (json["ts"] as? NSNumber)?.uint64Value ?? 0, savedAt: (json["savedAt"] as? NSNumber)?.uint64Value ?? 0)
    }

    var json: [String: Any] {
        ["room": roomId, "event": eventId, "sender": sender, "senderName": senderName, "body": body, "kind": kind.rawValue,
         "fileName": fileName, "ts": timestamp, "savedAt": savedAt]
    }

    func bookmark(me: String) -> Bookmark {
        Bookmark(roomId: roomId, eventId: eventId, sender: sender, senderName: senderName.isEmpty ? sender : senderName,
                 isOwn: sender == me, body: body, kind: kind, fileName: fileName, timestamp: timestamp, savedAt: savedAt)
    }
}

/// The bookmarks this device wrote, until the store has them, and the change under way.
final class BookmarkStates: @unchecked Sendable {
    /// A list the server never confirms (another device changed it) is forgotten after this.
    private static let patience: TimeInterval = 30
    private let lock = NSLock()
    private var written: (list: Bookmarks, since: Date)?
    private var changing: Task<Void, Error>?

    func value(stored: Bookmarks) -> Bookmarks {
        lock.withLock {
            guard let written else { return stored }
            if written.list == stored || Date().timeIntervalSince(written.since) > Self.patience {
                self.written = nil
                return stored
            }
            return written.list
        }
    }

    func wrote(_ list: Bookmarks?) {
        lock.withLock { written = list.map { ($0, Date()) } }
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
