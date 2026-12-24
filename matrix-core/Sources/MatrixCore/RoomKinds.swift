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
    static let bridgeTypes = ["m.bridge", "uk.half-shot.bridge"]
    static let featureType = "com.beeper.room_features"

    let kind: BridgedKind
    // nil on pre-number caches, empty when the lookup found no receiver.
    var receiver: String?
    // nil on pre-limits caches; non-nil once state has been read (fields nil when absent).
    var limits: RoomLimits?
    var limitsReadAt: Date?
    // A single discovered key can be refreshed directly. Multiple keys require discovery
    // again because the edit and delete limits may come from different events.
    var featureStateKeys: [String]?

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
            limitsReadAt = try values.decodeIfPresent(Date.self, forKey: .limitsReadAt)
            featureStateKeys = try values.decodeIfPresent([String].self, forKey: .featureStateKeys)
        }
    }

    static func of(state data: Data) -> BridgedChat? {
        guard let events = (try? JSONSerialization.jsonObject(with: data)) as? [[String: Any]] else { return nil }
        return of(events: events)
    }

    static func of(events: [[String: Any]]) -> BridgedChat {
        let bridges = events.filter { bridgeTypes.contains($0["type"] as? String ?? "") }
            .compactMap { $0["content"] as? [String: Any] }
        let receiver = bridges.compactMap { ($0["channel"] as? [String: Any])?["fi.mau.receiver"] as? String }
            .first { !$0.isEmpty && $0.utf8.allSatisfy { (48...57).contains($0) } } ?? ""
        let direct = bridges.contains { content in
            ["com.beeper.room_type", "com.beeper.room_type.v2"].contains { content[$0] as? String == "dm" }
        }
        let features = events.filter { $0["type"] as? String == featureType }
        var chat = BridgedChat(kind: bridges.isEmpty ? .unknown : (direct ? .direct : .group), receiver: receiver,
                               limits: featureLimits(features.compactMap { $0["content"] as? [String: Any] }))
        chat.featureStateKeys = features.compactMap { $0["state_key"] as? String }
        return chat
    }

    static func featureLimits(_ features: [[String: Any]]) -> RoomLimits {
        func age(_ key: String) -> Int? {
            features.compactMap { content -> Int? in
                guard let number = content[key] as? NSNumber,
                      CFGetTypeID(number) != CFBooleanGetTypeID(),
                      let seconds = Int(exactly: number.doubleValue),
                      seconds >= 0 else { return nil }
                return seconds
            }.first
        }
        return RoomLimits(edit: age("edit_max_age"), delete: age("delete_max_age"))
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
    private let now: @Sendable () -> Date
    private let ttl: TimeInterval
    private let negativeTTL: TimeInterval
    private var kinds: [String: BridgedChat]
    private var inFlight: Set<String> = []
    /// The asks under way, which a sign-out stops and waits for (as `NewestMessages`).
    private var running: [UUID: Task<Void, Never>] = [:]
    private var stopped = false

    /// `file`: where they are kept; nil keeps them in memory only.
    init(file: URL?, now: @escaping @Sendable () -> Date = { Date() },
         ttl: TimeInterval = 3600, negativeTTL: TimeInterval = 300) {
        self.file = file
        self.now = now
        self.ttl = ttl
        self.negativeTTL = negativeTTL
        let data = file.flatMap { try? Data(contentsOf: $0) }
        kinds = data.flatMap { try? JSONDecoder().decode([String: BridgedChat].self, from: $0) } ?? [:]
    }

    /// The kept kinds of a store folder, for the notification extension.
    static func stored(in storeDirectory: URL) -> RoomKinds {
        RoomKinds(file: storeDirectory.appendingPathComponent(fileName))
    }

    func kind(_ roomId: String) -> BridgedKind? { lock.withLock { kinds[roomId]?.kind } }
    func receiver(_ roomId: String) -> String? { lock.withLock { kinds[roomId]?.receiver } }
    func chat(_ roomId: String) -> BridgedChat? { lock.withLock { kinds[roomId] } }
    func limits(_ roomId: String) -> RoomLimits? { lock.withLock { freshLimits(kinds[roomId], at: now()) } }

    private func freshLimits(_ chat: BridgedChat?, at date: Date) -> RoomLimits? {
        guard let limits = chat?.limits, let readAt = chat?.limitsReadAt else { return nil }
        let lifetime = limits.edit == nil && limits.delete == nil ? negativeTTL : ttl
        let age = date.timeIntervalSince(readAt)
        return age >= 0 && age < lifetime ? limits : nil
    }

    private func keepLimits(_ chat: inout BridgedChat, existing: BridgedChat?) {
        if chat.limits != nil {
            chat.limitsReadAt = now()
        } else {
            chat.limits = existing?.limits
            chat.limitsReadAt = existing?.limitsReadAt
            chat.featureStateKeys = existing?.featureStateKeys
        }
    }

    /// Keeps a kind read now (the info page reads one at once).
    func remember(_ roomId: String, _ chat: BridgedChat) {
        let changed = lock.withLock { () -> Bool in
            let existing = kinds[roomId]
            var value = chat
            value.receiver = existing?.receiver ?? chat.receiver
            keepLimits(&value, existing: existing)
            guard kinds[roomId] != value else { return false }
            kinds[roomId] = value
            return true
        }
        if changed { save() }
    }

    /// Asks the server for each room's kind not known yet, one request per room at a time.
    /// Failed lookups can be retried by a later ask; `done` runs after each batch of eight successes and the remainder.
    func ask(_ roomIds: [String], receivers: Set<String> = [], limits: Set<String> = [],
             fetch: @escaping @Sendable (String) async -> BridgedChat?, done: @escaping @Sendable () -> Void) {
        lock.withLock {
            guard !stopped else { return }
            let date = now()
            let todo = roomIds.filter {
                (kinds[$0] == nil
                 || (receivers.contains($0) && kinds[$0]?.receiver == nil)
                 || (limits.contains($0) && freshLimits(kinds[$0], at: date) == nil))
                && inFlight.insert($0).inserted
            }
            guard !todo.isEmpty else { return }
            let lookup = UUID()
            let task = Task.detached(priority: .utility) { [weak self] in
                defer {
                    if let self { self.lock.withLock { _ = self.running.removeValue(forKey: lookup) } }
                }
                var pending = 0
                await withTaskGroup(of: (String, BridgedChat?).self) { group in
                    var next = todo.makeIterator()
                    for _ in 0..<4 {
                        if let id = next.next() { group.addTask { (id, await fetch(id)) } }
                    }
                    for await (id, chat) in group {
                        guard let self else { return }
                        self.lock.withLock {
                            if var chat {
                                let existing = self.kinds[id]
                                chat.receiver = receivers.contains(id) ? (chat.receiver ?? existing?.receiver) : existing?.receiver
                                self.keepLimits(&chat, existing: existing)
                                self.kinds[id] = chat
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
            running[lookup] = task
        }
    }

    /// Stops the asks under way and waits for them to end; no ask starts after.
    func stop() async {
        let tasks = lock.withLock { () -> [Task<Void, Never>] in
            stopped = true
            defer { running = [:] }
            return Array(running.values)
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

/// Reads remote state because the SDK's local state store does not get bridge events from sync.
struct RoomFeatures: Sendable {
    let base: URL
    let accessToken: String
    var load: @Sendable (URLRequest) async throws -> (Data, URLResponse) = { try await URLSession.shared.data(for: $0) }

    func fetch(roomId: String, cached: BridgedChat?, needsReceiver: Bool = false) async -> BridgedChat? {
        let api = base.appendingPathComponent("_matrix/client/v3")
        let needsBridge = cached == nil || (needsReceiver && cached?.receiver == nil)
        do {
            // Dot segments are normalized by HTTP clients and proxies. Discover them via sync.
            if !needsBridge, var chat = cached, let keys = chat.featureStateKeys, keys.count == 1,
               let key = keys.first, key != ".", key != ".." {
                let url = api.appendingPathComponent("rooms").appending(component: roomId)
                    .appendingPathComponent("state").appendingPathComponent(BridgedChat.featureType)
                    .appending(component: key)
                if let data = try await get(url, allowMissing: true) {
                    guard let content = try JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
                    chat.limits = BridgedChat.featureLimits([content])
                    return chat
                }
            }
            let types = (needsBridge ? BridgedChat.bridgeTypes : []) + [BridgedChat.featureType]
            let url = try discoveryURL(api.appendingPathComponent("sync"), roomId: roomId, types: types)
            guard let data = try await get(url),
                  let sync = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let rooms = sync["rooms"] as? [String: Any],
                  let joined = rooms["join"] as? [String: [String: Any]],
                  let state = joined[roomId]?["state"] as? [String: Any],
                  let events = state["events"] as? [[String: Any]] else { return nil }
            let discovered = BridgedChat.of(events: events)
            guard !needsBridge, var chat = cached else { return discovered }
            chat.limits = discovered.limits
            chat.featureStateKeys = discovered.featureStateKeys
            return chat
        } catch {
            return nil
        }
    }

    /// The room /state endpoint has no filter. Use one zero-timeline sync of the requested room,
    /// allowing only the relevant state event types. The normal sync retains its own position.
    private func discoveryURL(_ url: URL, roomId: String, types: [String]) throws -> URL {
        let empty = ["types": [String]()]
        let filter: [String: Any] = [
            "presence": empty, "account_data": empty,
            "room": [
                "rooms": [roomId], "state": ["types": types],
                "timeline": ["types": [String](), "limit": 0],
                "ephemeral": empty, "account_data": empty
            ]
        ]
        let json = try JSONSerialization.data(withJSONObject: filter, options: .sortedKeys)
        guard var components = URLComponents(url: url, resolvingAgainstBaseURL: false) else { throw URLError(.badURL) }
        components.queryItems = [URLQueryItem(name: "filter", value: String(decoding: json, as: UTF8.self)),
                                 URLQueryItem(name: "full_state", value: "true"),
                                 URLQueryItem(name: "set_presence", value: "offline")]
        components.percentEncodedQuery = components.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        guard let url = components.url else { throw URLError(.badURL) }
        return url
    }

    private func get(_ url: URL, allowMissing: Bool = false) async throws -> Data? {
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
        request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
        let (data, response) = try await load(request)
        switch (response as? HTTPURLResponse)?.statusCode {
        case 200: return data
        case 404 where allowMissing: return nil
        default: throw URLError(.badServerResponse)
        }
    }
}

extension MatrixAccount {
    /// Skip bridge state lookups for large rooms that show no sign of a bridge.
    func openingFeatures(roomId: String) async -> BridgedChat? {
        let kind = roomKinds.kind(roomId)
        if kind != .direct && kind != .group {
            guard let room = try? client.getRoom(roomId: roomId), let info = try? await room.roomInfo(),
                  !info.serviceMembers.isEmpty || info.activeMembersCount <= 2 else { return nil }
        }
        return await bridgedChat(roomId: roomId)
    }

    /// The room's bridge and features from server state, nil when unavailable.
    func bridgedChat(roomId: String, needsReceiver: Bool = false) async -> BridgedChat? {
        guard let session = try? savedSession(), let base = URL(string: session.homeserverUrl) else { return nil }
        return await RoomFeatures(base: base, accessToken: session.accessToken)
            .fetch(roomId: roomId, cached: roomKinds.chat(roomId), needsReceiver: needsReceiver)
    }
}
