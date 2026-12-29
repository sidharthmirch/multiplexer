import Foundation
#if canImport(MatrixRustSDK)
import MatrixRustSDK
#endif

/// The newest message each chat's preview showed, kept in the account's store folder, so the list
/// says "Message deleted" when the newest message was deleted, as the chat does. The sdk's latest
/// event leaves deleted messages out: after a delete it goes back to the message before. So a
/// latest event older than the message shown before means that message was deleted. Kept across
/// launches, this also catches a delete made while the app was closed, once the list showed the
/// message.
final class LatestMessages: @unchecked Sendable {
    struct Shown: Codable, Equatable {
        var timestamp: UInt64
        var senderName: String
        var isOwn: Bool
    }

    private let file: URL?
    private let lock = NSLock()
    private var shown: [String: Shown]
    private var changed = false

    /// `file`: where they are kept; nil keeps them in memory only.
    init(file: URL?) {
        self.file = file
        let data = file.flatMap { try? Data(contentsOf: $0) }
        shown = data.flatMap { try? JSONDecoder().decode([String: Shown].self, from: $0) } ?? [:]
    }

    /// Fills a summary whose newest message is on the server: "Message deleted" when the newest
    /// message shown before is newer than it, else that message is the one shown. A deleted one keeps
    /// its own time, as for a delete seen in an open chat (`fillDeleted`).
    func fill(_ summary: inout RoomSummary) {
        lock.withLock {
            guard summary.lastTimestamp > 0, !summary.lastMessage.isEmpty else { return }
            if let before = shown[summary.id], summary.lastTimestamp < before.timestamp {
                summary.showDeleted(senderName: before.senderName, isOwn: before.isOwn)
                summary.lastTimestamp = before.timestamp
                return
            }
            let now = Shown(timestamp: summary.lastTimestamp, senderName: summary.lastSenderName, isOwn: summary.lastIsOwn)
            if shown[summary.id] != now {
                shown[summary.id] = now
                changed = true
            }
        }
    }

    /// The open chat knows when a deleted message was sent: the time listed for it may be an edit's.
    /// A chat behind on the newest deletion says an older time for a moment; the newer one is taken back.
    func correct(_ roomId: String, time: UInt64) {
        lock.withLock {
            guard let known = shown[roomId], known.timestamp != time else { return }
            shown[roomId]?.timestamp = time
            changed = true
        }
    }

    /// Writes them, if one changed since the last write.
    func save() {
        let data: Data? = lock.withLock {
            guard changed else { return nil }
            changed = false
            return try? JSONEncoder().encode(shown)
        }
        if let data, let file { try? data.write(to: file, options: .atomic) }
    }
}

/// Watches the account data that another device of the account changes and the room list does
/// not show: the archived and deleted chats (`ChatMarks`), the own names (`CustomNames`), the
/// reminders (`ReminderStore`), the merged chats (`MergeStore`) and the bookmarks (`Bookmarks`). The sdk observes only its own
/// types, so this reads them from the store (no request) every `interval` seconds while the
/// account syncs, and calls `changed` with the types that differ.
final class AccountDataWatch: @unchecked Sendable {
    static let types = [ChatMarks.type, CustomNames.type, ChatNumbers.type, ReminderStore.type, MergeStore.type, Bookmarks.type,
                        LabelStore.type, LabelStore.markerType, ScopeSettings.type]
    private var task: Task<Void, Never>?
    private let lock = NSLock()
    private var _starts = 0
    /// How often it was started, for the tests.
    var starts: Int { lock.withLock { _starts } }

    static func values(_ client: Client) async -> [String: String] {
        var values: [String: String] = [:]
        for type in types { values[type] = (try? await client.accountData(eventType: type)) ?? "" }
        return values
    }

    func start(_ client: Client, interval: TimeInterval = 2, initial: [String: String]? = nil,
               changed: @escaping @Sendable (Set<String>) -> Void) {
        let task = Task {
            var last: [String: String]
            if let initial { last = initial } else { last = await Self.values(client) }
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: UInt64(interval * 1_000_000_000))
                let now = await Self.values(client)
                let differ = Set(Self.types.filter { now[$0] != last[$0] })
                if !differ.isEmpty, !Task.isCancelled {
                    last = now
                    changed(differ)
                }
            }
        }
        lock.withLock {
            self.task?.cancel()
            self.task = task
            _starts += 1
        }
    }

    func stop() {
        lock.withLock {
            task?.cancel()
            task = nil
        }
    }

    deinit { task?.cancel() }
}
