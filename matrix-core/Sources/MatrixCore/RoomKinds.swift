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

/// A chat's edit and delete time windows from `com.beeper.room_features`, in seconds.
/// nil field: the bridge did not declare a limit (the app falls back to `limits.ts`).
public struct RoomLimits: Codable, Equatable, Sendable {
    public var edit: Int?
    public var delete: Int?

    public init(edit: Int? = nil, delete: Int? = nil) {
        self.edit = edit
        self.delete = delete
    }
}

struct BridgedChat: Codable, Equatable, Sendable {
    let kind: BridgedKind
    // nil on pre-number caches, empty when the lookup found no receiver.
    var receiver: String?
    // nil on pre-limits caches; non-nil once state has been read (fields nil when absent).
    var limits: RoomLimits?

    init(kind: BridgedKind, receiver: String? = nil, limits: RoomLimits? = nil) {
        self.kind = kind
        self.receiver = receiver
        self.limits = limits
    }

    init(from decoder: Decoder) throws {
        if let legacy = try? BridgedKind(from: decoder) {
            self.init(kind: legacy)
        } else {
            let values = try decoder.container(keyedBy: CodingKeys.self)
            try self.init(kind: values.decode(BridgedKind.self, forKey: .kind),
                          receiver: values.decodeIfPresent(String.self, forKey: .receiver),
                          limits: values.decodeIfPresent(RoomLimits.self, forKey: .limits))
        }
    }

    static func of(state data: Data) -> BridgedChat? {
        ((try? JSONSerialization.jsonObject(with: data)) as? [[String: Any]]).map(BridgedChat.init(events:))
    }

    /// The state event types `init(events:)` reads.
    static let stateTypes = ["m.bridge", "uk.half-shot.bridge", "com.beeper.room_features"]

    init(events: [[String: Any]]) {
        let bridges = events.filter { ["m.bridge", "uk.half-shot.bridge"].contains($0["type"] as? String) }
            .compactMap { $0["content"] as? [String: Any] }
        let receiver = bridges.compactMap { ($0["channel"] as? [String: Any])?["fi.mau.receiver"] as? String }
            .first { !$0.isEmpty && $0.utf8.allSatisfy { (48...57).contains($0) } } ?? ""
        let direct = bridges.contains { content in
            ["com.beeper.room_type", "com.beeper.room_type.v2"].contains { content[$0] as? String == "dm" }
        }
        // Scan every `com.beeper.room_features` entry regardless of `state_key`: bridgev2 posts
        // under `state_key = <bridge id>` unless `NoBridgeInfoStateKey` is set.
        let features = events.filter { $0["type"] as? String == "com.beeper.room_features" }
            .compactMap { $0["content"] as? [String: Any] }
        func age(_ key: String) -> Int? {
            features.compactMap { content -> Int? in
                guard let number = content[key] as? NSNumber,
                      CFGetTypeID(number) != CFBooleanGetTypeID(),
                      let seconds = Int(exactly: number.doubleValue),
                      seconds >= 0 else { return nil }
                return seconds
            }.first
        }
        let limits = RoomLimits(edit: age("edit_max_age"), delete: age("delete_max_age"))
        self.init(kind: bridges.isEmpty ? .unknown : (direct ? .direct : .group), receiver: receiver, limits: limits)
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

/// The bridged kinds and metadata read from the server, kept in the account's store folder
/// for the next launch and the notification extension.
final class RoomKinds: @unchecked Sendable {
    static let fileName = "room-kinds.json"
    private let file: URL?
    private let uptime: @Sendable () -> TimeInterval
    private let lock = NSLock()
    private var kinds: [String: BridgedChat]
    private var receiverRetryAfter: [String: TimeInterval] = [:]
    /// When a chat's opening may read its room again: never once read in this session.
    private var refreshAfter: [String: TimeInterval] = [:]
    private var inFlight: Set<String> = []
    /// The asks under way, which a sign-out stops and waits for (as `NewestMessages`).
    private var running: [Task<Void, Never>] = []
    private var stopped = false

    /// `file`: where they are kept; nil keeps them in memory only.
    init(file: URL?, uptime: @escaping @Sendable () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }) {
        self.file = file
        self.uptime = uptime
        let data = file.flatMap { try? Data(contentsOf: $0) }
        kinds = data.flatMap { try? JSONDecoder().decode([String: BridgedChat].self, from: $0) } ?? [:]
    }

    /// The kept kinds of a store folder, for the notification extension.
    static func stored(in storeDirectory: URL) -> RoomKinds {
        RoomKinds(file: storeDirectory.appendingPathComponent(fileName))
    }

    func kind(_ roomId: String) -> BridgedKind? { lock.withLock { kinds[roomId]?.kind } }
    func receiver(_ roomId: String) -> String? { lock.withLock { kinds[roomId]?.receiver } }
    func limits(_ roomId: String) -> RoomLimits? { lock.withLock { kinds[roomId]?.limits } }

    /// Keeps a kind read now (the info page reads one at once).
    func remember(_ roomId: String, _ chat: BridgedChat) {
        let changed = lock.withLock { () -> Bool in
            let existing = kinds[roomId]
            let receiver = existing?.receiver?.isEmpty == false ? existing?.receiver : chat.receiver ?? existing?.receiver
            let value = BridgedChat(kind: chat.kind, receiver: receiver, limits: chat.limits ?? existing?.limits)
            guard existing != value else { return false }
            kinds[roomId] = value
            return true
        }
        if changed { save() }
    }

    /// How many rooms one `fetchAll` reads.
    static let pageSize = 100

    /// Asks for unknown room kinds: `fetchAll` by page, then `fetch` for each room it did not answer.
    /// `done` runs after each page, each eight successful fetches and the rest; a later ask retries failures.
    /// `refresh`: also rooms whose kept answer is from an earlier session (a failed read rests a minute).
    func ask(_ roomIds: [String], receivers: Set<String> = [], limits: Set<String> = [], refresh: Bool = false,
             fetchAll: @escaping @Sendable ([String]) async -> [String: BridgedChat]? = { _ in nil },
             fetch: @escaping @Sendable (String) async -> BridgedChat?,
             resolved: @escaping @Sendable (String, BridgedKind) -> Void = { _, _ in }, done: @escaping @Sendable () -> Void) {
        lock.withLock {
            guard !stopped else { return }
            let now = uptime()
            let todo = roomIds.filter { id in
                // an opening waits out its rest even with nothing kept yet.
                if refresh && now < (refreshAfter[id] ?? 0) { return false }
                let chat = kinds[id]
                let needsReceiver = receivers.contains(id) && chat?.kind != .group && chat?.receiver?.isEmpty != false
                    && now >= (receiverRetryAfter[id] ?? 0)
                return (chat == nil || needsReceiver || (limits.contains(id) && chat?.limits == nil) || refresh)
                    && inFlight.insert(id).inserted
            }
            if refresh { for id in todo { refreshAfter[id] = now + 60 } }
            guard !todo.isEmpty else { return }
            let task = Task.detached(priority: .utility) { [weak self] in
                var alone: [String] = []
                for start in stride(from: 0, to: todo.count, by: Self.pageSize) {
                    let page = Array(todo[start..<min(start + Self.pageSize, todo.count)])
                    let found = await fetchAll(page)
                    guard let self, !Task.isCancelled else { return }
                    guard let found else {
                        alone += todo[start...]
                        break
                    }
                    alone += page.filter { found[$0] == nil }
                    let read = page.compactMap { id in found[id].map { (id, $0) } }
                    for (id, chat) in read {
                        self.keep(id, chat, receivers: receivers, limits: limits)
                        resolved(id, chat.kind)
                    }
                    if !read.isEmpty {
                        self.save()
                        done()
                    }
                }
                var pending = 0
                await withTaskGroup(of: (String, BridgedChat?).self) { group in
                    var next = alone.makeIterator()
                    for _ in 0..<4 {
                        if let id = next.next() { group.addTask { (id, await fetch(id)) } }
                    }
                    for await (id, chat) in group {
                        guard let self else { return }
                        self.keep(id, chat, receivers: receivers, limits: limits)
                        if Task.isCancelled { continue }
                        if let chat {
                            resolved(id, chat.kind)
                            pending += 1
                        }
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

    /// Keeps what an ask read of a room, nil when it could not.
    private func keep(_ id: String, _ chat: BridgedChat?, receivers: Set<String>, limits: Set<String>) {
        lock.withLock {
            if let chat {
                if limits.contains(id) { refreshAfter[id] = .infinity }
                let existing = kinds[id]
                var receiver = existing?.receiver
                if receivers.contains(id), chat.kind != .group {
                    if let found = chat.receiver, receiver == nil || !found.isEmpty { receiver = found }
                    // A successful state read can precede the bridge's receiver.
                    // Give it time to arrive before an inbox refresh reads state again.
                    receiverRetryAfter[id] = receiver?.isEmpty != false ? uptime() + 60 : nil
                } else if chat.kind == .group {
                    receiverRetryAfter[id] = nil
                }
                kinds[id] = BridgedChat(
                    kind: chat.kind,
                    receiver: receiver,
                    limits: limits.contains(id) ? (chat.limits ?? existing?.limits) : existing?.limits
                )
            }
            inFlight.remove(id)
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
    /// Avoid downloading the full state of a large unbridged room on open.
    func openingFeatures(roomId: String) async -> BridgedChat? {
        let kind = roomKinds.kind(roomId)
        if kind != .direct && kind != .group {
            guard let room = try? client.getRoom(roomId: roomId), let info = try? await room.roomInfo(),
                  !info.serviceMembers.isEmpty || info.activeMembersCount <= 2 else { return nil }
        }
        // a large group's whole state holds every member: ask for the bridge's alone, as the inbox does,
        // and read it all only for a room that answer leaves out.
        if let session = try? savedSession(), let chat = await BridgeInfoServer(session: session).chats([roomId])?[roomId] {
            return chat
        }
        return await bridgedChat(roomId: roomId)
    }

    /// The room's bridge and features from server state, nil when unavailable.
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
