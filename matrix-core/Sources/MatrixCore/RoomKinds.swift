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
    // nil on old caches; empty once state has been read without a verified iMessage DM.
    var iMessageBot: String?

    private enum CodingKeys: String, CodingKey {
        case kind, limits, iMessageBot
        // Old caches kept the first number even when the bridge state disagreed.
        case receiver = "confirmedReceiver"
    }

    init(kind: BridgedKind, receiver: String? = nil, limits: RoomLimits? = nil, iMessageBot: String? = nil) {
        self.kind = kind
        self.receiver = receiver
        self.limits = limits
        self.iMessageBot = iMessageBot
    }

    init(from decoder: Decoder) throws {
        if let legacy = try? BridgedKind(from: decoder) {
            self.init(kind: legacy)
        } else {
            let values = try decoder.container(keyedBy: CodingKeys.self)
            try self.init(kind: values.decode(BridgedKind.self, forKey: .kind),
                          receiver: values.decodeIfPresent(String.self, forKey: .receiver),
                          limits: values.decodeIfPresent(RoomLimits.self, forKey: .limits),
                          iMessageBot: values.decodeIfPresent(String.self, forKey: .iMessageBot))
        }
    }

    static func of(state data: Data) -> BridgedChat? {
        ((try? JSONSerialization.jsonObject(with: data)) as? [[String: Any]]).map(BridgedChat.init(events:))
    }

    /// The state event types `init(events:)` reads.
    static let stateTypes = ["m.bridge", "uk.half-shot.bridge", "com.beeper.room_features"]

    init(events: [[String: Any]]) {
        let bridgeEvents = events.filter { ["m.bridge", "uk.half-shot.bridge"].contains($0["type"] as? String) }
        let bridges = bridgeEvents.compactMap { $0["content"] as? [String: Any] }
        let receiverClaims = bridges.compactMap { content -> (Any, String?)? in
            guard let value = (content["channel"] as? [String: Any])?["fi.mau.receiver"] else { return nil }
            return (value, (content["protocol"] as? [String: Any])?["id"] as? String)
        }
        let numbers = Set(receiverClaims.compactMap { value, protocolId -> String? in
            guard protocolId == nil || protocolId == "whatsapp",
                  let number = value as? String, (1...15).contains(number.utf8.count),
                  number.utf8.allSatisfy({ (48...57).contains($0) }) else { return nil }
            return number
        })
        // An explicit invalid or foreign claim leaves the line unresolved. Legacy state without a
        // protocol can only be used when the room is independently classified as WhatsApp.
        let receiver = numbers.count == 1 && receiverClaims.allSatisfy({ value, protocolId in
            (protocolId == nil || protocolId == "whatsapp") && (value as? String).map(numbers.contains) == true
        }) ? (numbers.first ?? "") : ""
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
        self.init(kind: bridges.isEmpty ? .unknown : (direct ? .direct : .group), receiver: receiver,
                  limits: limits, iMessageBot: IMessageDirect.bot(in: bridgeEvents) ?? "")
    }
}

struct IMessageDirect: Equatable, Sendable {
    let bot: String
    let counterpart: String
    let contactName: String?
    var handle: IMessageHandle? { IMessageHandle(counterpart) }

    // Legacy mautrix can omit is_group for DMs. Its chat GUID carries '-' for a DM and '+' for
    // a group. Modern portals can declare dm directly. All bridge events must agree on the bot.
    static func bot(in events: [[String: Any]]) -> String? {
        let bots = events.compactMap(bot(in:))
        guard bots.count == events.count, let bot = bots.first, bots.allSatisfy({ $0 == bot }) else { return nil }
        return bot
    }

    private static func bot(in event: [String: Any]) -> String? {
        let protocols = ["imessage", "imessage-ios", "imessage-nosip", "imessagego"]
        guard let content = event["content"] as? [String: Any],
              let protocolId = (content["protocol"] as? [String: Any])?["id"] as? String,
              protocols.contains(protocolId),
              let bot = content["bridgebot"] as? String, bot.hasPrefix("@"),
              let colon = bot.firstIndex(of: ":"), colon > bot.index(after: bot.startIndex),
              colon < bot.index(before: bot.endIndex), !bot.contains(where: \.isWhitespace),
              let sender = event["sender"] as? String else { return nil }
        // A portal ghost may write the state on behalf of the bot.
        let server = bot[colon...]
        guard sender == bot || (sender == content["creator"] as? String
            && sender.hasPrefix("@imessage_") && sender.drop(while: { $0 != ":" }) == server) else { return nil }
        let channel = content["channel"] as? [String: Any]
        let groupKey = "fi.mau.imessage.is_group"
        let group = (channel?[groupKey] as? NSNumber)
            .flatMap { CFGetTypeID($0) == CFBooleanGetTypeID() ? $0.boolValue : nil }
        if channel?[groupKey] != nil, group == nil { return nil }
        let guid = (channel?["fi.mau.imessage.guid"] as? String)?.split(separator: ";", omittingEmptySubsequences: false)
        let types = ["com.beeper.room_type", "com.beeper.room_type.v2"].compactMap { content[$0] }
        guard group != true, !(guid?.count == 3 && guid?[1] == "+"),
              types.allSatisfy({ $0 as? String == "dm" }) else { return nil }
        let legacyDirect = guid?.count == 3 && guid?[0] == "iMessage" && guid?[1] == "-" && guid?[2].isEmpty == false
        return !types.isEmpty || group == false || legacyDirect ? bot : nil
    }

    init?(bot: String, ownUserId: String, activeMembers: UInt64, others: [String: String]) {
        // The active count includes us. A second participant or missing membership is ambiguous.
        guard activeMembers == 3, !ownUserId.isEmpty, bot != ownUserId,
              others.count == 2, others[bot] != nil,
              let contact = others.first(where: { $0.key != bot && $0.key != ownUserId }) else { return nil }
        self.bot = bot
        self.counterpart = contact.key
        self.contactName = RoomName.visible(contact.value)
    }
}

enum IMessageHandle: Equatable {
    case number(String)
    case email(String)

    var label: String {
        switch self { case .number(let label), .email(let label): return label }
    }

    var phone: String? {
        if case .number(let number) = self { return number }
        return nil
    }

    var email: String? {
        if case .email(let address) = self { return address }
        return nil
    }

    init?(_ userId: String) {
        let prefix = "@imessage_"
        guard userId.hasPrefix(prefix), let colon = userId.firstIndex(of: ":"),
              colon < userId.index(before: userId.endIndex) else { return nil }
        let local = userId[..<colon].dropFirst(prefix.count)
        // The bridge strips '+' from international numbers and Matrix-encodes email addresses.
        if (8...15).contains(local.count), local.utf8.allSatisfy({ (48...57).contains($0) }) {
            self = .number("+" + local)
            return
        }
        guard let email = Self.decode(local), !email.contains(where: \.isWhitespace),
              !email.unicodeScalars.contains(where: {
                  $0.properties.generalCategory == .control || $0.properties.generalCategory == .format
              }) else { return nil }
        let parts = email.split(separator: "@", omittingEmptySubsequences: false)
        guard parts.count == 2, !parts[0].isEmpty, !parts[1].isEmpty else { return nil }
        self = .email(email)
    }

    // Matrix localpart encoding escapes a byte as =hh, a capital as _a, and '_' as '__'.
    private static func decode(_ local: Substring) -> String? {
        var input = local.utf8.makeIterator()
        var bytes: [UInt8] = []
        while let byte = input.next() {
            switch byte {
            case 61:
                guard let first = input.next(), let second = input.next(),
                      let value = UInt8(String(decoding: [first, second], as: UTF8.self), radix: 16) else { return nil }
                bytes.append(value)
            case 95:
                guard let next = input.next(), next == 95 || (97...122).contains(next) else { return nil }
                bytes.append(next == 95 ? next : next - 32)
            case 43, 45, 46, 48...57, 97...122:
                bytes.append(byte)
            default:
                return nil
            }
        }
        return String(bytes: bytes, encoding: .utf8)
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
    func receiver(_ roomId: String) -> String? {
        lock.withLock { kinds[roomId].flatMap { $0.kind == .group ? nil : $0.receiver } }
    }
    func needsReceiverRefresh(_ roomId: String) -> Bool {
        lock.withLock { kinds[roomId]?.kind != .group && uptime() >= (receiverRetryAfter[roomId] ?? 0) }
    }
    func limits(_ roomId: String) -> RoomLimits? { lock.withLock { kinds[roomId]?.limits } }
    func iMessageBot(_ roomId: String) -> String? { lock.withLock { kinds[roomId]?.iMessageBot } }

    /// Keeps a kind read now (the info page reads one at once).
    func remember(_ roomId: String, _ chat: BridgedChat) {
        let changed = lock.withLock { () -> Bool in
            guard !inFlight.contains(roomId) else { return false }
            let existing = kinds[roomId]
            // Only the serialized lookup updates the receiver. A parallel Chat Info request can
            // finish late and must not overwrite the newer answer.
            let value = BridgedChat(kind: chat.kind, receiver: existing?.receiver, limits: chat.limits ?? existing?.limits,
                                    iMessageBot: chat.iMessageBot ?? existing?.iMessageBot)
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
    func ask(_ roomIds: [String], receivers: Set<String> = [], limits: Set<String> = [], iMessage: Set<String> = [], refresh: Bool = false,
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
                let needsReceiver = receivers.contains(id) && chat?.kind != .group && now >= (receiverRetryAfter[id] ?? 0)
                return (chat == nil || needsReceiver || (limits.contains(id) && chat?.limits == nil)
                        || (iMessage.contains(id) && chat?.iMessageBot == nil) || refresh)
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
                        self.keep(id, chat, receivers: receivers, limits: limits, refresh: refresh)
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
                        self.keep(id, chat, receivers: receivers, limits: limits, refresh: refresh)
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
    private func keep(_ id: String, _ chat: BridgedChat?, receivers: Set<String>, limits: Set<String>, refresh: Bool) {
        lock.withLock {
            if let chat {
                if limits.contains(id) { refreshAfter[id] = .infinity }
                let existing = kinds[id]
                var receiver = existing?.receiver
                if chat.kind == .group {
                    receiver = nil
                    receiverRetryAfter[id] = nil
                } else if receivers.contains(id) || (refresh && receiver != nil) {
                    if let found = chat.receiver { receiver = found }
                    // A successful state read can precede the bridge's receiver.
                    // Give it time to arrive before an inbox refresh reads state again.
                    receiverRetryAfter[id] = uptime() + (receiver?.isEmpty != false ? 60 : 600)
                }
                kinds[id] = BridgedChat(
                    kind: chat.kind,
                    receiver: receiver,
                    limits: limits.contains(id) ? (chat.limits ?? existing?.limits) : existing?.limits,
                    iMessageBot: chat.iMessageBot ?? existing?.iMessageBot
                )
            } else if receivers.contains(id), kinds[id]?.receiver?.isEmpty == false {
                // Keep confirmed DM evidence across a transient refresh failure.
                receiverRetryAfter[id] = uptime() + 60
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
    func needsIMessageState(_ info: RoomInfo, isDirect: Bool, ownUserId: String) -> Bool {
        roomKinds.iMessageBot(info.id) == nil && mayBeIMessage(info, isDirect: isDirect, ownUserId: ownUserId)
    }

    private func mayBeIMessage(_ info: RoomInfo, isDirect: Bool, ownUserId: String) -> Bool {
        info.activeMembersCount == 3 && (isDirect || RoomNetwork.mayBeIMessage(
            serviceMembers: info.serviceMembers, heroes: info.heroes.map(\.userId), ownUserId: ownUserId))
    }

    func iMessageDirect(_ room: Room, info: RoomInfo, ownUserId: String) async -> IMessageDirect? {
        guard let bot = roomKinds.iMessageBot(info.id), !bot.isEmpty else { return nil }
        return await IMessageDirect.resolve(in: room, info: info, ownUserId: ownUserId, bot: bot)
    }

    /// Avoid downloading the full state of a large unbridged room on open.
    func openingFeatures(roomId: String) async -> BridgedChat? {
        let kind = roomKinds.kind(roomId)
        if kind != .direct && kind != .group {
            guard let room = try? client.getRoom(roomId: roomId), let info = try? await room.roomInfo(),
                  !info.serviceMembers.isEmpty || info.activeMembersCount <= 2
                    || mayBeIMessage(info, isDirect: info.isDirect, ownUserId: (try? client.userId()) ?? "")
            else { return nil }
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

extension IMessageDirect {
    static func resolve(in room: Room, info: RoomInfo, ownUserId: String, bot: String) async -> IMessageDirect? {
        guard info.activeMembersCount == 3 else { return nil }
        var others: [String: String] = [:]
        for hero in info.heroes where hero.userId != ownUserId {
            others[hero.userId] = hero.displayName ?? ""
        }
        if let direct = Self(bot: bot, ownUserId: ownUserId, activeMembers: info.activeMembersCount, others: others) {
            return direct
        }
        // Named rooms can have no heroes. Consult the SDK's local memberships.
        guard let members = try? await room.membersNoSync() else { return nil }
        others.removeAll()
        while let chunk = members.nextChunk(chunkSize: 32) {
            for member in chunk where member.userId != ownUserId && (member.membership == .join || member.membership == .invite) {
                others[member.userId] = member.displayName ?? ""
            }
            if others.count > 2 { return nil }
        }
        return Self(bot: bot, ownUserId: ownUserId, activeMembers: info.activeMembersCount, others: others)
    }
}
