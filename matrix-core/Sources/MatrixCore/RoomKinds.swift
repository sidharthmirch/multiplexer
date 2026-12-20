import Foundation
#if canImport(MatrixRustSDK)
import MatrixRustSDK
#endif

/// What a bridged chat is on its network, as its bridge says in the room's `m.bridge` state
/// (`com.beeper.room_type`, mautrix-go bridgev2; Beeper reads the same). The member count cannot
/// tell a group with one other person from a chat with one person: both have that person and the
/// bridge's bot. The sync does not bring `m.bridge` (`matrix-core/NOTES.md`, "A chat's network"),
/// so the server resolves ambiguous kinds and identifies the account for WhatsApp direct chats.
public enum BridgedKind: String, Codable, Sendable {
    /// A chat with one person on its network (`dm`).
    case direct
    /// A group (no room type, `group_dm`, or a space's).
    case group
    /// The room has no bridge state: the member count decides.
    case unknown

    /// From a `GET /rooms/{id}/state` answer; nil when it is not a list of events.
    static func of(state data: Data) -> BridgedKind? {
        BridgedChat.of(state: data)?.kind
    }
}

struct BridgedChat: Codable, Equatable, Sendable {
    let kind: BridgedKind
    // nil on pre-number caches, empty when the lookup found no receiver.
    var receiver: String?

    init(kind: BridgedKind, receiver: String? = nil) {
        self.kind = kind
        self.receiver = receiver
    }

    init(from decoder: Decoder) throws {
        if let legacy = try? BridgedKind(from: decoder) {
            self.init(kind: legacy)
        } else {
            let values = try decoder.container(keyedBy: CodingKeys.self)
            try self.init(kind: values.decode(BridgedKind.self, forKey: .kind),
                          receiver: values.decodeIfPresent(String.self, forKey: .receiver))
        }
    }

    static func of(state data: Data) -> BridgedChat? {
        guard let events = (try? JSONSerialization.jsonObject(with: data)) as? [[String: Any]] else { return nil }
        let bridges = events.filter { ["m.bridge", "uk.half-shot.bridge"].contains($0["type"] as? String) }
            .compactMap { $0["content"] as? [String: Any] }
        let receiver = bridges.compactMap { ($0["channel"] as? [String: Any])?["fi.mau.receiver"] as? String }
            .first { !$0.isEmpty && $0.utf8.allSatisfy { (48...57).contains($0) } } ?? ""
        let direct = bridges.contains { content in
            ["com.beeper.room_type", "com.beeper.room_type.v2"].contains { content[$0] as? String == "dm" }
        }
        return BridgedChat(kind: bridges.isEmpty ? .unknown : (direct ? .direct : .group), receiver: receiver)
    }
}

extension RoomSummary {
    /// The filter menu's rule (`isOneToOne`): `people` are the room's members but the bridge's
    /// service members. More than 2 is a group. Marked direct (`m.direct`, which a bridge sets for
    /// its chats with one person) is a chat with one person. A bridged room not marked direct is
    /// what its bridge says it is (`kind`), else, with no bridge state or not asked yet, a chat
    /// with one person, as the count says. Any other room is a group.
    static func isOneToOne(people: UInt64, isDirect: Bool, bridged: Bool, kind: BridgedKind?) -> Bool {
        guard people <= 2 else { return false }
        if isDirect { return true }
        return bridged && kind != .group
    }

    /// Whether the rule above waits on the bridge's word for this room.
    static func needsKind(people: UInt64, isDirect: Bool, bridged: Bool) -> Bool {
        people <= 2 && !isDirect && bridged
    }
}

/// The bridged kinds read from the server, kept in the account's store folder: a chat's kind does
/// not change, so each successful lookup is cached, and the next launch (and the notification extension,
/// which opens the same folder) has it at once.
final class RoomKinds: @unchecked Sendable {
    static let fileName = "room-kinds.json"
    private let file: URL?
    private let lock = NSLock()
    private var kinds: [String: BridgedChat]
    private var inFlight: Set<String> = []
    /// The asks under way, which a sign-out stops and waits for (as `NewestMessages`).
    private var running: [Task<Void, Never>] = []
    private var stopped = false

    /// `file`: where they are kept; nil keeps them in memory only.
    init(file: URL?) {
        self.file = file
        let data = file.flatMap { try? Data(contentsOf: $0) }
        kinds = data.flatMap { try? JSONDecoder().decode([String: BridgedChat].self, from: $0) } ?? [:]
    }

    /// The kept kinds of a store folder, for the notification extension.
    static func stored(in storeDirectory: URL) -> RoomKinds {
        RoomKinds(file: storeDirectory.appendingPathComponent(fileName))
    }

    func kind(_ roomId: String) -> BridgedKind? { lock.withLock { kinds[roomId]?.kind } }
    func receiver(_ roomId: String) -> String? { lock.withLock { kinds[roomId]?.receiver } }

    /// Keeps a kind read now (the info page reads one at once).
    func remember(_ roomId: String, _ chat: BridgedChat) {
        let changed = lock.withLock { () -> Bool in
            let value = BridgedChat(kind: chat.kind, receiver: kinds[roomId]?.receiver ?? chat.receiver)
            guard kinds[roomId] != value else { return false }
            kinds[roomId] = value
            return true
        }
        if changed { save() }
    }

    /// Asks the server for each room's kind not known yet, one request per room at a time.
    /// Failed lookups can be retried by a later ask; `done` runs after each batch of eight successes and the remainder.
    func ask(_ roomIds: [String], receivers: Set<String> = [],
             fetch: @escaping @Sendable (String) async -> BridgedChat?, done: @escaping @Sendable () -> Void) {
        lock.withLock {
            guard !stopped else { return }
            let todo = roomIds.filter {
                (kinds[$0] == nil || (receivers.contains($0) && kinds[$0]?.receiver == nil)) && inFlight.insert($0).inserted
            }
            guard !todo.isEmpty else { return }
            let task = Task.detached(priority: .utility) { [weak self] in
                var pending = 0
                await withTaskGroup(of: (String, BridgedChat?).self) { group in
                    var next = todo.makeIterator()
                    for _ in 0..<4 {
                        if let id = next.next() { group.addTask { (id, await fetch(id)) } }
                    }
                    for await (id, chat) in group {
                        guard let self else { return }
                        self.lock.withLock {
                            if let chat {
                                self.kinds[id] = receivers.contains(id) ? chat : BridgedChat(kind: chat.kind, receiver: self.kinds[id]?.receiver)
                            }
                            self.inFlight.remove(id)
                        }
                        if Task.isCancelled { continue }
                        if chat != nil { pending += 1 }
                        if pending == 8 {
                            self.save()
                            done()
                            pending = 0
                        }
                        if let id = next.next() { group.addTask { (id, await fetch(id)) } }
                    }
                }
                if pending > 0, let self, !Task.isCancelled {
                    self.save()
                    done()
                }
            }
            // stop must see the task before it can return, even if this ask has just begun.
            running.append(task)
        }
    }

    /// Stops the asks under way and waits for them to end; no ask starts after.
    func stop() async {
        let tasks = lock.withLock { () -> [Task<Void, Never>] in
            stopped = true
            defer { running = [] }
            return running
        }
        for task in tasks { task.cancel() }
        for task in tasks { await task.value }
    }

    private func save() {
        lock.withLock {
            if let file, let data = try? JSONEncoder().encode(kinds) {
                try? data.write(to: file, options: .atomic)
            }
        }
    }
}

extension MatrixAccount {
    /// The room's bridged kind, read from the server's state of the room; nil when it cannot be
    /// asked. Asked only for a room of at most two people besides its bridge's bot, so the state
    /// is small.
    func bridgedChat(roomId: String) async -> BridgedChat? {
        guard let session = try? savedSession(), let base = URL(string: session.homeserverUrl) else { return nil }
        let url = base.appendingPathComponent("_matrix/client/v3/rooms").appendingPathComponent(roomId).appendingPathComponent("state")
        var request = URLRequest(url: url, timeoutInterval: 15)
        request.setValue("Bearer \(session.accessToken)", forHTTPHeaderField: "Authorization")
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return BridgedChat.of(state: data)
    }
}
