import Foundation

enum GroupMute {
    static let prefix = "com.ramimaalouf.multiplexer.group."
    static let anchor = prefix + "anchor"
    static let netAnchor = prefix + "net.anchor"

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

        var owned: Bool { id == anchor || id.hasPrefix(prefix + "net.") }
        var isDefault: Bool { id.hasPrefix(".") }
    }

    struct Snapshot {
        var overrides: [Rule] = []

        init() {}
        init(data: Data) throws {
            guard let root = try JSONSerialization.jsonObject(with: data) as? Object,
                  let global = root["global"] as? Object, let list = global["override"] as? [Object]
            else { throw URLError(.cannotParseResponse) }
            for item in list {
                guard let id = item["rule_id"] as? String, let actions = item["actions"] as? [Any],
                      let enabled = item["enabled"] as? Bool else { throw URLError(.cannotParseResponse) }
                overrides.append(Rule(id, item["conditions"] as? [Object] ?? [], actions, enabled: enabled))
            }
        }
    }

    static var impossible: Object { ["kind": "event_match", "key": "room_id", "pattern": "invalid"] }

    struct Desired {
        var networks: [Rule] = []
    }

    static func desired(settings: ScopeSettings, user: String) -> Desired {
        var result = Desired()
        let mention: Object = ["kind": "event_property_contains", "key": "content.m\\.mentions.user_ids", "value": user]
        let highlight: Object = ["set_tweak": "highlight", "value": true]
        let networks = settings.mutedNetworks
        let server = user.split(separator: ":", maxSplits: 1).dropFirst().first.map(String.init) ?? ""
        for bridge in RoomNetwork.words where networks.contains(bridge.network) {
            for word in bridge.words {
                let sender: Object = ["kind": "event_match", "key": "sender", "pattern": "@\(word)_*:\(server)"]
                result.networks.append(Rule(prefix + "net.mention." + word, [sender, mention], [highlight]))
                result.networks.append(Rule(prefix + "net." + word, [sender], []))
            }
        }
        return result
    }

    enum Position: Equatable { case top, after(String), before(String) }
    enum Operation: Equatable {
        case put(Rule, Position)
        case enable(String, Bool)
        case delete(String)
    }

    static func clearGroupMutes(_ rules: [Rule]) -> [Operation] {
        rules.filter(\.owned).reversed().map { .delete($0.id) }
    }

    static func plan(_ desired: Desired, current: [Rule], allowDeletes: Bool = true) -> [Operation] {
        let grouped = !desired.networks.isEmpty
        // Anchors cannot match an event even between creation and disabling.
        let top = Rule(anchor, [impossible], [], enabled: false)
        let net = Rule(netAnchor, [impossible], [], enabled: false)
        let tiers = grouped ? [top, net] + desired.networks : []
        let wanted = Set(tiers.map(\.id))
        var list = current.filter { !$0.isDefault }
        var ops: [Operation] = []
        if allowDeletes {
            ops = clearGroupMutes(list.filter { !wanted.contains($0.id) })
            list.removeAll { $0.owned && !wanted.contains($0.id) }
        }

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
        guard grouped else { return ops }
        ensure(top, after: list.last { !$0.owned }?.id)
        ensure(net, after: anchor)
        // Repeated inserts after the same parent reverse insertion order.
        var sibling: String?
        for rule in desired.networks.reversed() {
            let mention = rule.id.hasPrefix(prefix + "net.mention.")
            ensure(rule, after: netAnchor, before: mention ? sibling : nil)
            sibling = rule.id
        }
        return ops
    }
}

// Per account. Only the app opts in, after checking its drive mutation policy.
final class GroupMuteSync: @unchecked Sendable {
    private let lock = NSLock()
    private var enabled = false
    private var groupMutePendingRetry = false
    private var running = false
    private var dirty = false

    private let marker: URL?
    private var pendingReset: Bool

    init(storeDirectory: URL? = nil) {
        marker = storeDirectory?.appendingPathComponent("group-mute-pending.json")
        pendingReset = marker.map { FileManager.default.fileExists(atPath: $0.path) } ?? false
        groupMutePendingRetry = pendingReset
    }

    var needsReset: Bool { lock.withLock { pendingReset } }

    func enable() -> Bool {
        lock.withLock {
            guard !enabled else { return false }
            enabled = true
            return pendingReset && enqueue()
        }
    }

    func retry() -> Bool {
        lock.withLock { enabled && groupMutePendingRetry && enqueue() }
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
                lock.withLock { pendingReset = true }
                if let marker { try Data("true".utf8).write(to: marker, options: .atomic) }
            }
            try await apply()
            // An add-only pass may still see pre-reset account data on relaunch.
            if (reset || allowDeletes) && needsReset {
                if let marker { try FileManager.default.removeItem(at: marker) }
                lock.withLock { pendingReset = false }
            }
            record(success: true)
        } catch {
            record(success: false)
            throw error
        }
    }

    func record(success: Bool) {
        lock.withLock { groupMutePendingRetry = pendingReset || !success }
    }
}
