import Foundation
#if canImport(MatrixRustSDK)
import MatrixRustSDK
#endif

/// Resolve the newest message behind an edit, state change or empty sdk preview.
/// Cache the raw event time alongside the answer so another edit triggers a fresh lookup.
final class NewestMessages: @unchecked Sendable {
    struct SendTime: Codable, Equatable {
        let queued: UInt64
        let timestamp: UInt64
    }

    struct Found: Codable, Equatable {
        var eventId: String
        var timestamp: UInt64
        var sender: String
        var senderName: String
        var isOwn: Bool
        var preview: String
        var seen: UInt64?
        /// What the message is (`RoomSummary.lastKind`); nil in a file written before it was kept.
        var kind: String? = nil
        /// The sender's picture as a media url; nil: a fetched event has none, and a member lookup per row is no cost to pay.
        var senderPicture: String? = nil
        /// Set for a message this device sent whose time on the server is not known yet: when it was queued here.
        /// `timestamp` is then this device's guess, good for the chat's place only.
        var queued: UInt64? = nil
        var isProvisional: Bool { queued != nil }
        /// The last send whose confirmed time moved past its queue time. Keep it as the preview advances.
        var resolvedSend: SendTime? = nil

        func fill(_ summary: inout RoomSummary) {
            summary.lastTimestamp = timestamp
            let channel = !isOwn && summary.channelSenders.contains(sender)
            summary.showLast(message: preview, kind: kind ?? "", senderName: channel ? "" : senderName,
                             senderPicture: channel ? "" : senderPicture ?? "", isOwn: isOwn)
        }
    }

    struct Request: Hashable {
        let id: String
        let raw: UInt64
    }

    /// At most this many chats are asked at once.
    static let width = 4
    private let file: URL?
    private let lock = NSLock()
    private var found: [String: Found]
    /// Each ask by its number, and for each chat the last ask that no longer counts once `found` changed.
    private var asked: [Request: Int] = [:]
    private var lastAsk = 0
    private var overtaken: [String: Int] = [:]
    private var failed: Set<Request> = []
    private var changed = false
    /// The asks under way, which a sign-out stops and waits for: a request still running when the
    /// client signs out made the sign-out fail, and the device stayed on the server (seen 2026-11-06).
    private var running: [Task<Void, Never>] = []
    private var stopped = false
    /// The chats whose first latest event is waited for, since when; and those that had one, or waited enough.
    private var blank: [String: ContinuousClock.Instant] = [:]
    private var waited: Set<String> = []
    private var blankWait: Task<Void, Never>?
    /// How long (seconds) a chat's first latest event is waited for, once the list has settled and before.
    var patience: (settled: TimeInterval, loading: TimeInterval) = (5, 30)
    var settled: @Sendable () -> Bool = { false }

    /// `file`: where they are kept; nil keeps them in memory only.
    init(file: URL?) {
        self.file = file
        let data = file.flatMap { try? Data(contentsOf: $0) }
        found = data.flatMap { try? JSONDecoder().decode([String: Found].self, from: $0) } ?? [:]
    }

    func newest(_ roomId: String) -> Found? { lock.withLock { found[roomId] } }

    /// What holds the chat's place until the request is answered.
    func pending(_ request: Request, ownSender: String? = nil) -> Found? {
        lock.withLock {
            guard let previous = found[request.id] else { return nil }
            // Even after a failed lookup, the send can still be the SDK's own preview. A reply cannot be it.
            if previous.isProvisional { return ownSender == previous.sender ? previous : nil }
            return !failed.contains(request) && (previous.seen ?? 0) > 0 ? previous : nil
        }
    }

    func correctingSendTimes(in marks: ChatMarks) -> ChatMarks {
        lock.withLock {
            var corrected = marks
            for field in [\ChatMarks.archived, \ChatMarks.hidden, \ChatMarks.cleared] {
                for (room, time) in marks[keyPath: field] {
                    if let send = found[room]?.resolvedSend, time == send.queued {
                        corrected[keyPath: field][room] = send.timestamp
                    }
                }
            }
            return corrected
        }
    }

    /// The server took this device's new message `eventId`, queued at `queued`, at about `at`, by this device's clock. The sdk's latest
    /// event tells neither its id nor that it is no edit: without this, the row held the time of the message
    /// before until the lookup under way ended.
    func sent(_ eventId: String, at: UInt64, queued: UInt64? = nil, by me: String, in roomId: String) {
        lock.withLock {
            guard !stopped else { return }
            if let known = found[roomId], known.eventId == eventId || known.timestamp >= at { return }
            // no raw time is its own, so it is still looked up; an answer to an earlier ask does not replace it.
            found[roomId] = Found(eventId: eventId, timestamp: at, sender: me, senderName: me, isOwn: true,
                                  preview: "", queued: min(queued ?? at, at), resolvedSend: found[roomId]?.resolvedSend)
            overtaken[roomId] = lastAsk
            changed = true
        }
    }

    /// The chat has a latest event.
    func hasLatest(_ roomId: String) {
        lock.withLock {
            waited.insert(roomId)
            blank[roomId] = nil
        }
    }

    /// Whether a chat without a latest event has none to come: it had one (`showed`: in an earlier launch), so
    /// its message was deleted, or none came for a while. The sdk works out a chat's first one after the chat
    /// is in the list, and a lookup then would only be asked again by its time. `due` runs when a wait ends.
    func isBlank(_ roomId: String, showed before: Bool, due: @escaping @Sendable () -> Void) -> Bool {
        lock.withLock {
            guard !stopped else { return false }
            if before || waited.contains(roomId) || found[roomId] != nil { return true }
            if blank[roomId] == nil { blank[roomId] = .now }
            if blankWait == nil { blankWait = Task { [weak self] in await self?.waitForBlank(due) } }
            return false
        }
    }

    /// One wait for all the chats; the read that `due` asks for starts the next, for those not due yet.
    private func waitForBlank(_ due: @Sendable () -> Void) async {
        while true {
            try? await Task.sleep(for: .milliseconds(500))
            if Task.isCancelled { return }
            let limit = Duration.seconds(settled() ? patience.settled : patience.loading)
            let (over, ends) = lock.withLock { () -> (Bool, Bool) in
                let over = blank.filter { .now - $0.value >= limit }.keys
                for id in over {
                    blank[id] = nil
                    waited.insert(id)
                }
                let ends = !over.isEmpty || blank.isEmpty
                if ends { blankWait = nil }
                return (!over.isEmpty, ends)
            }
            if over { due() }
            if ends { return }
        }
    }

    /// Ask once per room and raw time per launch, at most `width` at a time.
    /// `done` runs (and what is found is written) after each `batch` updates, and at the end.
    func ask(_ requests: [Request], batch: Int = 8, fetch: @escaping @Sendable (String) async -> Found?, done: @escaping @Sendable () -> Void) {
        let todo = lock.withLock { () -> [Request] in
            guard !stopped else { return [] }
            return requests.filter {
                guard asked[$0] == nil else { return false }
                lastAsk += 1
                asked[$0] = lastAsk
                return true
            }
        }
        guard !todo.isEmpty else { return }
        let task = Task.detached(priority: .utility) { [weak self] in
            var unsaid = 0
            await withTaskGroup(of: (Request, Found?).self) { group in
                var next = todo.makeIterator()
                for _ in 0..<Self.width { if let request = next.next() { group.addTask { (request, await fetch(request.id)) } } }
                for await (request, newest) in group {
                    if let self, self.store(newest, for: request) {
                        unsaid += 1
                        if unsaid >= batch {
                            unsaid = 0
                            self.save()
                            done()
                        }
                    }
                    if !Task.isCancelled, let request = next.next() { group.addTask { (request, await fetch(request.id)) } }
                }
            }
            self?.save()
            if unsaid > 0, !Task.isCancelled { done() }
        }
        // an ask that begins as a sign-out stops is stopped at once.
        if lock.withLock({ running.append(task); return stopped }) { task.cancel() }
    }

    private func store(_ message: Found?, for request: Request) -> Bool {
        lock.withLock {
            guard !stopped else { return false }
            let known = found[request.id], seen = known?.seen ?? 0, number = asked[request] ?? 0
            let isLate = number <= overtaken[request.id] ?? 0
            if isLate, let known, !known.isProvisional || message?.eventId != known.eventId {
                // A send or a newer lookup overtook this answer. The same raw time can be asked for again.
                asked[request] = nil
                return true
            }
            // A provisional time comes from another clock, so it is not compared. Neither is a raw time that the
            // sdk gave this device's message before its sync, when a later ask finds as new a message.
            guard var newest = message, request.raw == 0 || known?.isProvisional == true || seen <= request.raw
                    || (!isLate && newest.timestamp >= known?.timestamp ?? 0) else {
                // Keep the request in asked, and notify rows that were holding the previous time.
                failed.insert(request)
                return seen > 0 || known?.isProvisional == true
            }
            newest.seen = request.raw
            newest.resolvedSend = known?.resolvedSend
            if newest.eventId == known?.eventId, let queued = known?.queued, newest.timestamp > queued {
                newest.resolvedSend = SendTime(queued: queued, timestamp: newest.timestamp)
            }
            overtaken[request.id] = max(number, overtaken[request.id] ?? 0)
            if found[request.id] != newest {
                found[request.id] = newest
                changed = true
            }
            return true
        }
    }

    /// Stops the asks under way and waits for them to end; no ask starts after.
    func stop() async {
        let tasks = lock.withLock { () -> [Task<Void, Never>] in
            stopped = true
            defer { (running, blankWait) = ([], nil) }
            return running + [blankWait].compactMap { $0 }
        }
        for task in tasks { task.cancel() }
        for task in tasks { await task.value }
    }

    /// Writes them, if one changed since the last write.
    func save() {
        let data: Data? = lock.withLock {
            guard changed else { return nil }
            changed = false
            return try? JSONEncoder().encode(found)
        }
        if let data, let file { try? data.write(to: file, options: .atomic) }
    }
}

extension MatrixAccount {
    /// The chat's newest message on the server: the newest message, sticker, poll or encrypted event
    /// that is no edit and not deleted, read through the sdk (which decrypts it), with its preview as
    /// the list shows one. Nil when there is none or the server cannot be asked.
    func newestMessage(roomId: String) async -> NewestMessages.Found? {
        guard let session = try? savedSession(), let room = try? client.getRoom(roomId: roomId),
              let ids = try? await newestMessageIds(roomId: roomId, session: session) else { return nil }
        let me = (try? client.userId()) ?? ""
        for id in ids {
            guard !Task.isCancelled else { return nil }
            guard let event = try? await room.loadOrFetchEvent(eventId: id) else { return nil }
            guard case .messageLike(let content)? = try? event.content() else { continue }
            let text: String, kind: String
            switch content {
            case .roomMessage(let type, _): text = preview(type); kind = previewKind(for: type)
            case .sticker: text = "Sticker"; kind = "sticker"
            case .poll(let question): text = question; kind = "poll"
            case .roomEncrypted: text = "Encrypted message"; kind = ""
            default: continue
            }
            let sender = event.senderId()
            let name = await room.storedMemberName(sender)
            return NewestMessages.Found(eventId: id, timestamp: event.timestamp(), sender: sender,
                                        senderName: name ?? sender,
                                        isOwn: sender == me, preview: text, kind: kind)
        }
        return nil
    }
}

/// The ids of a room's newest message events on the server, newest first (`GET /rooms/{id}/messages`,
/// backwards from the room's end): no edit (its message is older), no deleted message.
func newestMessageIds(roomId: String, session: SavedSession, limit: Int = 20) async throws -> [String] {
    guard let base = URL(string: session.homeserverUrl) else { throw URLError(.badURL) }
    let filter = #"{"types":["m.room.message","m.sticker","m.room.encrypted","m.poll.start","org.matrix.msc3381.poll.start"]}"#
    var url = URLComponents(url: base.appendingPathComponent("_matrix/client/v3/rooms").appendingPathComponent(roomId)
        .appendingPathComponent("messages"), resolvingAgainstBaseURL: false)
    url?.queryItems = [URLQueryItem(name: "dir", value: "b"), URLQueryItem(name: "limit", value: String(limit)),
                       URLQueryItem(name: "filter", value: filter)]
    guard let address = url?.url else { throw URLError(.badURL) }
    var request = URLRequest(url: address, timeoutInterval: 15)
    request.setValue("Bearer \(session.accessToken)", forHTTPHeaderField: "Authorization")
    let (data, response) = try await URLSession.shared.data(for: request)
    guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
    return newestMessageIds(json: data)
}

/// The usable ids of a `/messages` answer, in its order: an edit (`m.replace`) and a deleted event
/// (no content) are left out.
func newestMessageIds(json data: Data) -> [String] {
    guard let answer = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
          let chunk = answer["chunk"] as? [[String: Any]] else { return [] }
    return chunk.compactMap { event in
        guard let id = event["event_id"] as? String, let content = event["content"] as? [String: Any], !content.isEmpty else { return nil }
        if let relation = content["m.relates_to"] as? [String: Any], relation["rel_type"] as? String == "m.replace" { return nil }
        return id
    }
}
