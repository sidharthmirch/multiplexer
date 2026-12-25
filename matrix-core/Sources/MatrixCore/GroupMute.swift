import Foundation

public struct GroupMuteBatchLimit: LocalizedError {
    // Two rules per room, plus two anchors that each need a PUT and a disable.
    static let maximumWrites = 204
    let writes: Int

    public var errorDescription: String? {
        "This change needs \(writes) notification rule updates. The limit is \(Self.maximumWrites) per change. Choose a smaller group."
    }
}

enum GroupMute {
    static let prefix = "com.ramimaalouf.multiplexer.group."
    static let anchor = prefix + "anchor"
    static let netAnchor = prefix + "net.anchor"
    static let unmutePrefix = "com.ramimaalouf.multiplexer.unmute."

    // Synapse rejects both slash characters even if URL escaped. Leave ordinary
    // room IDs readable and reserve ~ for a collision-free encoded component.
    static func component(_ value: String) -> String {
        if !value.isEmpty && !value.hasPrefix("~") && !value.contains("/") && !value.contains("\\") {
            return value
        }
        return "~" + value.utf8.map { String(format: "%02x", $0) }.joined()
    }

    typealias Object = [String: Any]
    struct Rule: Equatable {
        let id: String
        let body: NSDictionary
        var enabled: Bool

        init(_ id: String, _ conditions: [Object], _ actions: [Any], enabled: Bool = true) {
            self.id = id
            body = ["conditions": conditions, "actions": actions]
            self.enabled = enabled
        }

        var owned: Bool { id.hasPrefix(prefix) || id.hasPrefix(unmutePrefix) }
        var exceptionRoom: String? {
            guard id.hasPrefix(unmutePrefix), let conditions = body["conditions"] as? [Object],
                  let room = conditions.first, room["key"] as? String == "room_id" else { return nil }
            return room["value"] as? String
        }
        var isDefault: Bool { id.hasPrefix(".") }
    }

    struct Snapshot {
        var overrides: [Rule] = []
        var rooms: [String: ScopeSettings.Mute] = [:]
        var explicit: [String: ScopeSettings.Mute] = [:]

        init() {}
        init(data: Data) throws {
            guard let root = try JSONSerialization.jsonObject(with: data) as? Object,
                  let global = root["global"] as? Object, let list = global["override"] as? [Object],
                  let roomRules = global["room"] as? [Object] else { throw URLError(.cannotParseResponse) }
            for (index, item) in (list + roomRules).enumerated() {
                guard let id = item["rule_id"] as? String, let actions = item["actions"] as? [Any],
                      let enabled = item["enabled"] as? Bool else { throw URLError(.cannotParseResponse) }
                let mode: ScopeSettings.Mute = actions.contains { $0 as? String == "notify" } ? .unmuted : .muted
                if index < list.count {
                    let conditions = item["conditions"] as? [Object] ?? []
                    let rule = Rule(id, conditions, actions, enabled: enabled)
                    overrides.append(rule)
                    if enabled, !rule.owned, !rule.isDefault, conditions.count == 1,
                       let match = conditions.first, match["key"] as? String == "room_id",
                       let room = (match["value"] ?? match["pattern"]) as? String,
                       explicit[room] == nil {
                        explicit[room] = mode
                    }
                } else if enabled {
                    rooms[id] = mode
                }
            }
        }

        var unmuted: Set<String> {
            Set(overrides.compactMap { $0.enabled ? $0.exceptionRoom : nil })
        }
    }

    static func roomMatch(_ id: String) -> Object {
        // Exact equality, including literal glob characters. Keep these separate
        // from the SDK's event_match room notification modes.
        ["kind": "event_property_is", "key": "room_id", "value": id]
    }

    // Remember an explicit choice across refreshes without matching any event
    // when omitting the room mute alone lets Matrix defaults take effect.
    static func explicitUnmute(_ id: String) -> Rule {
        Rule(unmutePrefix + component(id), [roomMatch(id), impossible], [])
    }

    static var impossible: Object { ["kind": "event_match", "key": "room_id", "pattern": "invalid"] }

    static func notifications(_ id: String, prefix: String, mention: Object, highlight: Object, dm: Bool) -> [Rule] {
        let room = roomMatch(id)
        let key = component(id)
        let sound: Object = ["set_tweak": "sound", "value": "default"]
        let actions: [Any] = dm ? ["notify", sound] : ["notify"]
        func equals(_ key: String, _ value: String) -> Object {
            ["kind": "event_property_is", "key": key, "value": value]
        }
        return [
            Rule(prefix + "mention." + key, [room, mention], ["notify", highlight, sound]),
            Rule(prefix + "edit." + key, [room, equals("content.m\\.relates_to.rel_type", "m.replace")], []),
            Rule(prefix + "notice." + key, [room, equals("content.msgtype", "m.notice")], []),
            Rule(prefix + "message." + key, [room, equals("type", "m.room.message")], actions),
            Rule(prefix + "encrypted." + key, [room, equals("type", "m.room.encrypted")], actions),
        ]
    }

    struct Desired {
        var exceptions: [[Rule]] = []
        var notifications: [[Rule]] = []
        var rooms: [Rule] = []
        var networks: [Rule] = []
        var muted = Set<String>()
    }

    static func desired(_ rooms: [RoomSummary], settings: ScopeSettings, labels: [ChatLabel],
                        spaces: [String: [String]], user: String, current: Snapshot) -> Desired {
        var result = Desired()
        let mention: Object = ["kind": "event_property_contains", "key": "content.m\\.mentions.user_ids", "value": user]
        let highlight: Object = ["set_tweak": "highlight", "value": true]
        let networks = settings.mutedNetworks
        let server = user.split(separator: ":", maxSplits: 1).dropFirst().first.map(String.init) ?? ""
        let exceptions = current.unmuted
        for bridge in RoomNetwork.words where networks.contains(bridge.network) {
            for word in bridge.words {
                func muteSender(_ key: String, _ pattern: String) {
                    let sender: Object = ["kind": "event_match", "key": "sender", "pattern": pattern]
                    result.networks.append(Rule(prefix + "net.mention." + component(key), [sender, mention], [highlight]))
                    result.networks.append(Rule(prefix + "net." + component(key), [sender], []))
                }
                muteSender(word, "@\(word)_*:\(server)")
                // WhatsApp channels post as the bot. One pair covers every channel.
                if bridge.network == "whatsapp" { muteSender(word + "bot", "@\(word)bot:\(server)") }
            }
        }
        // Folded rooms retain their own network, number and memberships.
        for room in rooms where room.mergeRooms.isEmpty {
            let id = room.id
            let network = room.network
            // The bot's own chat says when the bridge disconnects or needs a new login. Only a mute
            // meant for that chat silences it, not the network's rule for the bot's channel posts.
            let management = network == "whatsapp" && room.counterpart == "@whatsappbot:" + server
            var scoped = room
            if management { scoped.network = "" }
            let mode = ScopeSettings.resolve(scoped, settings: settings, labelsOf: labels.filter { $0.contains(room) }.map(\.id),
                                             spacesOf: spaces[id] ?? []).mute
            let covered = network != RoomNetwork.matrix && networks.contains(network)
            let explicit = current.rooms[id]
            let excepted = exceptions.contains(id) && (covered || mode == .muted)
            let outcome: ScopeSettings.Mute? = excepted ? .unmuted
                : (explicit ?? mode ?? (management ? .unmuted : nil))
            if (current.explicit[id] ?? outcome) == .muted {
                result.muted.insert(id)
            }
            // Room-kind rules (including bridge mutes) run below overrides.
            // Mirror any exception to a sender rule above the network tier.
            let key = component(id)
            if excepted && !covered {
                result.exceptions.append([explicitUnmute(id)])
            } else if outcome == .muted && !covered && mode == .muted {
                result.rooms.append(Rule(prefix + "mention." + key, [roomMatch(id), mention], [highlight]))
                result.rooms.append(Rule(prefix + "room." + key, [roomMatch(id)], []))
            } else if outcome == .unmuted && covered {
                let rules = notifications(id, prefix: excepted ? unmutePrefix : prefix + "allow.",
                                          mention: mention, highlight: highlight, dm: room.isOneToOne || room.isDirect)
                if excepted { result.exceptions.append(rules) }
                else { result.notifications.append(rules) }
            }
        }
        return result
    }

    enum Position: Hashable { case top, after(String), before(String) }
    enum Operation: Equatable {
        case put(Rule, Position)
        case enable(String, Bool)
        case delete(String)
    }

    // A merge once shared one member's mute with every room in it. A background pass may lift what
    // is left of that: the chat shows as unmuted, and a mute still wanted comes back by itself.
    static func mergedMuteIDs(_ rooms: [RoomSummary]) -> Set<String> {
        Set(rooms.filter { $0.foldedInto != nil }.flatMap { room in
            [prefix + "mention.", prefix + "room."].map { $0 + component(room.id) }
        })
    }

    static func clearGroupMutes(_ rules: [Rule]) -> [Operation] {
        rules.filter(\.owned).reversed().map { .delete($0.id) }
    }

    static func plan(_ desired: Desired, current: [Rule], allowDeletes: Bool = true,
                     pendingDeleteIDs: Set<String> = []) -> [Operation] {
        let grouped = !desired.rooms.isEmpty || !desired.networks.isEmpty
        // Anchors cannot match an event even between creation and disabling.
        let top = Rule(anchor, [impossible], [], enabled: false)
        let net = Rule(netAnchor, [impossible], [], enabled: false)
        let tiers = grouped ? [top, net] + desired.rooms + desired.networks : []
        let wanted = Set((tiers + desired.exceptions.flatMap { $0 } + desired.notifications.flatMap { $0 }).map(\.id))
        var list = current.filter { !$0.isDefault }
        let stale = Set(list.filter {
            $0.owned && !wanted.contains($0.id) && (allowDeletes || pendingDeleteIDs.contains($0.id))
        }.map(\.id))
        // A chat's old exception is the only record that it was unmuted by hand, so it stays until
        // the rules that replace it are written.
        let excepted = Set(desired.exceptions.flatMap { $0 }.compactMap(\.exceptionRoom))
        let replaced = list.filter { stale.contains($0.id) && $0.exceptionRoom.map(excepted.contains) == true }
        var ops = clearGroupMutes(list.filter { stale.contains($0.id) && !replaced.contains($0) })
        list.removeAll { stale.contains($0.id) && !replaced.contains($0) }

        func ensure(_ rule: Rule, after parent: String?, before boundary: String? = nil) {
            let old = list.firstIndex { $0.id == rule.id }
            let start = parent.flatMap { p in list.firstIndex { $0.id == p } }.map { $0 + 1 } ?? 0
            let end = boundary.flatMap { b in list.firstIndex { $0.id == b } } ?? list.count
            let enabled = old.map { list[$0].enabled } ?? true
            if old.map({ $0 < start || $0 >= end || list[$0].body != rule.body }) ?? true {
                if let old { list.remove(at: old) }
                if let parent, let i = list.firstIndex(where: { $0.id == parent }) {
                    ops.append(.put(rule, .after(parent)))
                    list.insert(rule, at: i + 1)
                } else {
                    ops.append(.put(rule, list.first.map { .before($0.id) } ?? .top))
                    list.insert(rule, at: 0)
                }
            }
            if enabled != rule.enabled { ops.append(.enable(rule.id, rule.enabled)) }
        }
        // Keep each room's exceptions ordered, independent of room recency.
        func ordered(_ rules: [Rule], after parent: String?, before end: String?) {
            var boundary = end
            for rule in rules.reversed() {
                ensure(rule, after: parent, before: boundary)
                boundary = rule.id
            }
        }
        for rules in desired.exceptions { ordered(rules, after: nil, before: anchor) }
        ops += clearGroupMutes(replaced)
        list.removeAll(where: replaced.contains)
        guard grouped else { return ops }
        ensure(top, after: list.last { !$0.owned || $0.id.hasPrefix(unmutePrefix) }?.id)
        ensure(net, after: anchor)
        // Repeated inserts after the same parent reverse insertion order.
        // Independent pairs can stay in any order, even after room recency changes.
        func tier(_ rules: [Rule], _ parent: String, _ boundary: String?) {
            var sibling: String?
            for rule in rules.reversed() {
                let mention = rule.id.hasPrefix(prefix + "mention.") || rule.id.hasPrefix(prefix + "net.mention.")
                ensure(rule, after: parent, before: mention ? sibling : boundary)
                sibling = rule.id
            }
        }
        for rules in desired.notifications { ordered(rules, after: anchor, before: netAnchor) }
        let placed = list
        let serial = ops.count
        tier(desired.rooms, anchor, netAnchor)
        ops.replaceSubrange(serial..., with: spread(ops[serial...], from: placed, to: list))
        tier(desired.networks, netAnchor, nil)
        return ops
    }

    // Reach the same final list, but place each pair relative to one written about half as
    // many pairs away instead of all at the anchor, so most writes need not wait for each other.
    // The rules written are one run right after the anchor: every insert above goes there.
    private static func spread(_ ops: ArraySlice<Operation>, from old: [Rule], to new: [Rule]) -> [Operation] {
        let written = Set(ops.compactMap { if case .put(let rule, _) = $0 { return rule.id } else { return nil } })
        guard let top = new.firstIndex(where: { $0.id == anchor }) else { return Array(ops) }
        let run = new[(top + 1)...].prefix { written.contains($0.id) }
        guard run.count == written.count, run.endIndex < new.endIndex else { return Array(ops) }

        var units: [[Rule]] = []
        for rule in run {
            if let mention = units.last?.last, mention.id.hasPrefix(prefix + "mention."),
               rule.id == prefix + "room." + mention.id.dropFirst((prefix + "mention.").count) {
                units[units.count - 1].append(rule)
            } else { units.append([rule]) }
        }
        let below = new[run.endIndex].id
        let above = Set(old.prefix { $0.id != below }.map(\.id))
        var result: [Operation] = []
        var gaps = [(units.indices, below)]
        var next = 0
        while next < gaps.count {
            let (gap, end) = gaps[next]
            next += 1
            guard !gap.isEmpty else { continue }
            let middle = gap.lowerBound + gap.count / 2
            let unit = units[middle]
            if unit.count == 2, above.contains(unit[1].id) {
                // An active mute above the run moves down first, or its mention rule would pass it.
                result += [.put(unit[1], .before(end)), .put(unit[0], .before(unit[1].id))]
            } else {
                // Otherwise the mention rule goes first, so its mute is never active alone.
                result.append(.put(unit[0], .before(end)))
                if unit.count == 2 { result.append(.put(unit[1], .after(unit[0].id))) }
            }
            gaps.append((gap.lowerBound..<middle, unit[0].id))
            gaps.append(((middle + 1)..<gap.upperBound, end))
        }
        // Rare: another client disabled one of our rules. Mention rules come back first, mutes last.
        let enables = ops.filter { if case .enable = $0 { return true } else { return false } }
        func isMention(_ op: Operation) -> Bool {
            if case .enable(let id, _) = op { return id.hasPrefix(prefix + "mention.") }
            return false
        }
        return enables.filter(isMention) + result + enables.filter { !isMention($0) }
    }

    // Only a room pair's placement may overlap other writes.
    static func canOverlap(_ operation: Operation) -> Bool {
        guard case .put(let rule, let position) = operation, position != .top else { return false }
        return rule.id.hasPrefix(prefix + "mention.") || rule.id.hasPrefix(prefix + "room.")
    }

    // For each write, the earlier writes that must finish first. Two relative inserts give the same
    // list in either order unless one places the other's reference, or both use the same side of one rule.
    static func prerequisites(_ operations: [Operation]) -> [Set<Int>] {
        var placed: [String: Int] = [:]
        var used: [Position: Int] = [:]
        return operations.enumerated().map { index, operation in
            guard case .put(let rule, let position) = operation else { return Set(0..<index) }
            var reference: String?
            switch position {
            case .top: return Set(0..<index)
            case .after(let id), .before(let id): reference = id
            }
            let waits = [placed[rule.id], reference.flatMap { placed[$0] }, used[position],
                         used[.after(rule.id)], used[.before(rule.id)]].compactMap { $0 }
            placed[rule.id] = index
            used[position] = index
            return Set(waits)
        }
    }
}

// Per account. Only the app opts in, after checking its drive mutation policy.
// Compare effective rule membership, independent of room recency or unread counts.
final class GroupMuteSync: @unchecked Sendable {
    private let lock = NSLock()
    private var enabled = false
    private var membership: Set<String>?
    private var running = false
    private var dirty = false

    private struct Pending: Codable, Equatable {
        var pendingReset = false
        var pendingRetry = false
        var pendingDeleteIDs: Set<String> = []
        var deletesOwed: Bool?
    }

    private let marker: URL?
    private var pending = Pending()
    private var firstObservation = true

    init(storeDirectory: URL? = nil) {
        marker = storeDirectory?.appendingPathComponent("group-mute-pending.json")
        if let marker, let data = try? Data(contentsOf: marker) {
            // Older versions stored a bare `true` for a pending reset.
            if data == Data("true".utf8) { pending = Pending(pendingReset: true, pendingRetry: true) }
            else if let saved = try? JSONDecoder().decode(Pending.self, from: data) { pending = saved }
        }
    }

    var needsReset: Bool { lock.withLock { pending.pendingReset } }
    var pendingDeleteIDs: Set<String> { lock.withLock { pending.pendingDeleteIDs } }
    var deletesOwed: Bool { lock.withLock { pending.deletesOwed == true } }

    func enable() { lock.withLock { enabled = true } }

    func observe(_ desired: GroupMute.Desired?) -> Bool {
        lock.withLock {
            guard enabled else { return false }
            let next = desired.map { group in
                Set((group.rooms + group.networks + group.exceptions.flatMap { $0 } +
                     group.notifications.flatMap { $0 }).map(\.id))
            }
            let resume = firstObservation && pending.pendingRetry
            firstObservation = false
            guard resume || next != membership else { return false }
            membership = next
            return enqueue()
        }
    }

    func retry() -> Bool {
        lock.withLock { enabled && pending.pendingRetry && enqueue() }
    }

    private func enqueue() -> Bool {
        dirty = true
        guard !running else { return false }
        running = true
        return true
    }

    func takeWork() -> Bool {
        lock.withLock {
            guard dirty else { running = false; return false }
            dirty = false
            return true
        }
    }

    func reconcile(reset: Bool = false, allowDeletes: Bool = true, _ apply: () async throws -> Void) async throws {
        do {
            if reset {
                try updatePending { $0.pendingReset = true; $0.pendingRetry = true }
            }
            try await apply()
            // An add-only pass may still see pre-reset account data on relaunch.
            try updatePending {
                if reset || allowDeletes { $0.pendingReset = false }
                $0.pendingRetry = $0.pendingReset || !$0.pendingDeleteIDs.isEmpty || $0.deletesOwed == true
            }
        } catch {
            recordFailure()
            throw error
        }
    }

    func plan<T>(allowDeletes: Bool, _ build: () async throws -> T) async throws -> T {
        do { return try await build() }
        catch {
            recordFailure(deletesOwed: allowDeletes)
            throw error
        }
    }

    func apply(_ operations: [GroupMute.Operation], beforeWrites: () async throws -> Void = {},
               perform: @escaping @Sendable (GroupMute.Operation) async throws -> Void) async throws {
        // Cleanup must still be possible for scopes created before the limit.
        if operations.count > GroupMuteBatchLimit.maximumWrites, operations.contains(where: {
            if case .delete = $0 { return false }
            return true
        }) {
            let error = GroupMuteBatchLimit(writes: operations.count)
            NSLog("Group mute batch refused. %@", error.localizedDescription)
            throw error
        }
        try await beforeWrites()
        // A fresh plan cancels deletes for wanted rules and confirms rules already absent.
        // Save the remaining exact deletes before sending any writes.
        try updatePending {
            $0.deletesOwed = nil
            $0.pendingDeleteIDs = Set(operations.compactMap {
                if case .delete(let id) = $0 { return id }
                return nil
            })
            if !$0.pendingDeleteIDs.isEmpty { $0.pendingRetry = true }
        }
        var rest = operations[...]
        while let operation = rest.first {
            let batch = Array(rest.prefix(while: GroupMute.canOverlap))
            if !batch.isEmpty {
                try await Self.overlapping(batch, perform)
                rest = rest.dropFirst(batch.count)
                continue
            }
            rest = rest.dropFirst()
            try await perform(operation)
            if case .delete(let id) = operation {
                try updatePending { $0.pendingDeleteIDs.remove(id) }
            }
        }
    }

    static let maximumOverlap = 8

    // Start each write once those it depends on have succeeded. After the first failure or a
    // cancellation, start nothing more, let the running writes finish, then throw.
    private static func overlapping(_ operations: [GroupMute.Operation],
                                    _ perform: @escaping @Sendable (GroupMute.Operation) async throws -> Void) async throws {
        let prerequisites = GroupMute.prerequisites(operations)
        let failure = await withTaskGroup(of: (Int, Error?).self) { group -> Error? in
            var waiting = Array(operations.indices)
            var done = Set<Int>()
            var running = 0
            var failure: Error?
            while true {
                if failure == nil, !waiting.isEmpty, Task.isCancelled { failure = CancellationError() }
                if failure == nil {
                    waiting.removeAll { index in
                        guard running < maximumOverlap, prerequisites[index].isSubset(of: done) else { return false }
                        running += 1
                        let operation = operations[index]
                        group.addTask {
                            do { try await perform(operation); return (index, nil) }
                            catch { return (index, error) }
                        }
                        return true
                    }
                }
                guard let (index, error) = await group.next() else { break }
                running -= 1
                if let error { failure = failure ?? error } else { done.insert(index) }
            }
            return failure
        }
        if let failure { throw failure }
    }

    private func updatePending(_ change: (inout Pending) -> Void) throws {
        try lock.withLock {
            var next = pending
            change(&next)
            guard next != pending else { return }
            if let marker {
                if next != Pending() {
                    try JSONEncoder().encode(next).write(to: marker, options: .atomic)
                } else if FileManager.default.fileExists(atPath: marker.path) {
                    try FileManager.default.removeItem(at: marker)
                }
            }
            pending = next
        }
    }

    func recordFailure(deletesOwed: Bool = false) {
        let mark: (inout Pending) -> Void = {
            $0.pendingRetry = true
            if deletesOwed { $0.deletesOwed = true }
        }
        do { try updatePending(mark) }
        catch { lock.withLock { mark(&pending) } }
    }

    // The label mutation has already committed. Its caller must not retry it.
    func afterLabelSave(_ refresh: () async throws -> Void) async {
        do { try await refresh() }
        catch {
            recordFailure()
            NSLog("Label saved. Group mute refresh failed and will retry on foreground.")
        }
    }
}
