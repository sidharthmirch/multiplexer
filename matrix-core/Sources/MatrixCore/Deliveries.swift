import Foundation
#if canImport(MatrixRustSDK)
import MatrixRustSDK
#endif

/// What a bridge's `com.beeper.message_send_status` event says about one of this account's
/// messages: the message it is about, whether the network took it, and whether the network said
/// that it reached a recipient's device (`delivered_to_users` names at least one user). A bridge
/// that reports no delivery leaves that list out, so its messages stay "sent" until they are read.
struct SendStatus: Equatable {
    static let eventType = "com.beeper.message_send_status"
    var eventId: String
    var isSuccess: Bool
    var isDelivered: Bool

    /// Nil when the content is no json object or names no message.
    static func parse(_ contentJson: String) -> SendStatus? {
        guard let object = try? JSONSerialization.jsonObject(with: Data(contentJson.utf8)) as? [String: Any],
              let relation = object["m.relates_to"] as? [String: Any],
              relation["rel_type"] as? String == "m.reference",
              let eventId = relation["event_id"] as? String, !eventId.isEmpty else { return nil }
        let users = (object["delivered_to_users"] as? [Any])?.compactMap { $0 as? String }.filter { !$0.isEmpty } ?? []
        return SendStatus(eventId: eventId, isSuccess: object["status"] as? String == "SUCCESS", isDelivered: !users.isEmpty)
    }
}

/// Delivery evidence from room sync, kept in the account's store so both the list and chat can
/// show it after a restart. The pinned SDK only reports custom events received after subscribing.
///
/// Also the status events themselves, by sender and time (`reports`). The sdk counts any event a
/// member sends as that member having read the chat up to it, so a status event made its sender
/// a reader of the message it reports (seen 2026-11-18: the message said "Seen" a moment after its
/// delivery report). A read receipt with a status event's sender and time is that event's, not a
/// reading (`isReport`).
final class Deliveries: @unchecked Sendable {
    static let limit = 2000
    private struct Event: Codable, Hashable {
        let roomId: String
        let eventId: String
    }

    private struct Report: Codable, Hashable {
        let roomId: String
        let sender: String
        let timestamp: UInt64
    }

    private struct Kept: Codable {
        var delivered: [Event] = []
        var reports: [Report] = []
    }

    private let file: URL?
    private let lock = NSLock()
    private let writeLock = NSLock()
    private var needsSave = false
    /// The oldest first, so the cap drops the oldest.
    private var kept: Kept
    private var ids: Set<Event>
    private var reports: Set<Report>

    /// `file`: where they are kept; nil keeps them in memory only.
    init(file: URL?) {
        self.file = file
        let data = file.flatMap { try? Data(contentsOf: $0) }
        // The old file stored bare event IDs from any sender. It cannot establish room or bridge attribution.
        let read = data.flatMap { try? JSONDecoder().decode(Kept.self, from: $0) } ?? Kept()
        kept = Kept(delivered: Array(read.delivered.suffix(Self.limit)), reports: Array(read.reports.suffix(Self.limit)))
        ids = Set(kept.delivered)
        reports = Set(kept.reports)
    }

    func contains(_ eventId: String, in roomId: String) -> Bool {
        lock.withLock { ids.contains(Event(roomId: roomId, eventId: eventId)) }
    }

    /// Whether `message` is this account's and was reported as delivered.
    func delivered(_ message: Message, in roomId: String) -> Bool {
        message.isOwn && message.sendState == .sent && contains(message.eventId, in: roomId)
    }

    /// Whether a read receipt of `userId` at `timestamp` is a status event's own, not a reading.
    func isReport(_ userId: String, _ timestamp: UInt64?, in roomId: String) -> Bool {
        guard let timestamp else { return false }
        return lock.withLock { reports.contains(Report(roomId: roomId, sender: userId, timestamp: timestamp)) }
    }

    /// Records what a status event says; true when it changes what a chat shows: a message is now
    /// delivered, or a receipt is now known as the event's own. Only a service member named by
    /// the room can report a delivery. An ordinary member's status event is still no reading.
    func record(contentJson: String, roomId: String, sender: String, timestamp: UInt64, me: String,
                serviceMembers: [String]) -> Bool {
        guard !me.isEmpty, !sender.isEmpty, sender != me, let status = SendStatus.parse(contentJson) else { return false }
        let delivered = status.isSuccess && status.isDelivered && serviceMembers.contains(sender)
            ? Event(roomId: roomId, eventId: status.eventId) : nil
        let changed = lock.withLock {
            let report = Report(roomId: roomId, sender: sender, timestamp: timestamp)
            let newReport = reports.insert(report).inserted
            let newDelivery = delivered.map { ids.insert($0).inserted } ?? false
            guard newReport || newDelivery else { return false }
            if newReport { kept.reports.append(report) }
            if newDelivery, let delivered { kept.delivered.append(delivered) }
            if kept.reports.count > Self.limit {
                for old in kept.reports.prefix(kept.reports.count - Self.limit) { reports.remove(old) }
                kept.reports.removeFirst(kept.reports.count - Self.limit)
            }
            if kept.delivered.count > Self.limit {
                for old in kept.delivered.prefix(kept.delivered.count - Self.limit) { ids.remove(old) }
                kept.delivered.removeFirst(kept.delivered.count - Self.limit)
            }
            needsSave = true
            return true
        }
        guard changed, let file else { return changed }
        // take the latest snapshot after acquiring the writer so overlapping callbacks coalesce.
        writeLock.withLock {
            let snapshot: Kept? = lock.withLock {
                guard needsSave else { return nil }
                needsSave = false
                return kept
            }
            if let snapshot {
                do { try JSONEncoder().encode(snapshot).write(to: file, options: .atomic) }
                catch { lock.withLock { needsSave = true } }
            }
        }
        return true
    }
}

/// Hears a room's status events from the sync and hands each to `handler`.
final class MessageLikeEventListener: RoomMessageLikeEventsListener, @unchecked Sendable {
    private let handler: @Sendable (RoomMessageLikeEvent) -> Void
    init(_ handler: @escaping @Sendable (RoomMessageLikeEvent) -> Void) { self.handler = handler }
    func onEvent(event: RoomMessageLikeEvent) { handler(event) }
}

/// One sync subscription per joined chat, with the lifetime of the account rather than the transcript.
final class DeliveryWatch: @unchecked Sendable {
    private let lock = NSLock()
    private var handles: [String: TaskHandle] = [:]
    private var stopped = false

    func watch(_ room: Room, account: MatrixAccount, me: String) {
        let roomId = room.id()
        lock.withLock {
            guard !stopped, handles[roomId] == nil else { return }
            handles[roomId] = room.subscribeToMessageLikeEvents(
                eventType: messageLikeEventTypeFromString(s: SendStatus.eventType),
                listener: MessageLikeEventListener { [weak account] event in
                    Task {
                        guard let account, let room = try? account.client.getRoom(roomId: roomId),
                              room.membership() == .joined else { return }
                        let services = (try? await room.roomInfo())?.serviceMembers ?? []
                        guard (try? account.checkLogin()) != nil,
                              account.deliveries.record(contentJson: event.contentJson, roomId: roomId, sender: event.sender,
                                                        timestamp: event.timestamp, me: me, serviceMembers: services) else { return }
                        account.notify(.room(roomId))
                        account.notify(.rooms)
                    }
                })
        }
    }

    func stop() {
        let active = lock.withLock {
            stopped = true
            defer { handles.removeAll() }
            return Array(handles.values)
        }
        for handle in active { handle.cancel() }
    }

    deinit { stop() }
}
