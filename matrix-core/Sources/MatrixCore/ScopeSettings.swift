import Foundation
#if canImport(MatrixRustSDK)
import MatrixRustSDK
#endif

/// Private account data keyed by kind, then stable ID. Keep the original document
/// so changing one field preserves newer clients' fields and unknown scope kinds.
public struct ScopeSettings: Sendable {
    static let type = "com.ramimaalouf.multiplexer.scopes"
    enum Inbox: String, Sendable { case all, dms, none }
    enum Mute: String, Sendable { case muted, unmuted }
    private struct Rule: Sendable {
        var inbox: Inbox?
        var mute: Mute?
    }
    public var usesLabels: Bool { rules["label"]?.isEmpty == false }

    fileprivate let data: Data
    private let rules: [String: [String: Rule]]
    private typealias Object = [String: Any]

    init(json: String?) throws {
        let bytes = Data((json ?? "{}").utf8)
        guard let root = try JSONSerialization.jsonObject(with: bytes) as? Object else {
            throw CocoaError(.propertyListReadCorrupt)
        }
        data = try JSONSerialization.data(withJSONObject: root, options: .sortedKeys)
        rules = root.compactMapValues { group in
            (group as? Object)?.compactMapValues { entry in
                guard let fields = entry as? Object else { return nil }
                return Rule(inbox: Inbox(rawValue: fields["inbox"] as? String ?? ""),
                            mute: Mute(rawValue: fields["mute"] as? String ?? ""))
            }
        }
    }

    func changing(kind: String, id: String, inbox: Inbox?) throws -> String {
        try changing(kind: kind, id: id, field: "inbox", value: inbox?.rawValue)
    }

    // Expose both explicit choices, mapping private receivers to room IDs.
    public func inboxOverrides(for rooms: [RoomSummary]) -> [[String: String]] {
        var result: [[String: String]] = []
        func append(_ kind: String, _ id: String, _ rule: Rule) {
            guard rule.inbox != nil || rule.mute != nil else { return }
            result.append(["kind": kind, "id": id, "mode": rule.inbox?.rawValue ?? "default",
                           "mute": rule.mute?.rawValue ?? "inherit"])
        }
        for kind in ["network", "space", "label"] {
            for (id, rule) in rules[kind] ?? [:] { append(kind, id, rule) }
        }
        if let numbers = rules["number"] {
            for room in rooms where !room.receiver.isEmpty {
                if let rule = numbers["whatsapp:" + room.receiver] { append("number", room.id, rule) }
            }
        }
        return result
    }

    var mutedNetworks: Set<String> {
        Set((rules["network"] ?? [:]).compactMap { $0.value.mute == .muted ? $0.key : nil })
    }

    func hasMute(_ kind: String) -> Bool {
        rules[kind]?.values.contains { $0.mute != nil } == true
    }

    var hasMutedScopes: Bool {
        ["network", "number", "space", "label"].contains { rules[$0]?.values.contains { $0.mute == .muted } == true }
    }

    var hasMutes: Bool { ["network", "number", "space", "label"].contains(where: hasMute) }

    func changing(kind: String, id: String, field: String, value: String?) throws -> String {
        guard var root = try JSONSerialization.jsonObject(with: data) as? Object,
              var group = (root[kind] ?? Object()) as? Object,
              var entry = (group[id] ?? Object()) as? Object else { throw CocoaError(.propertyListReadCorrupt) }
        entry[field] = value
        group[id] = entry.isEmpty ? nil : entry
        root[kind] = group.isEmpty ? nil : group
        return String(decoding: try JSONSerialization.data(withJSONObject: root, options: .sortedKeys), as: UTF8.self)
    }

    func deletingLabel(_ id: String) throws -> String? {
        guard var root = try JSONSerialization.jsonObject(with: data) as? Object,
              var labels = root["label"] as? Object, labels.removeValue(forKey: id) != nil else { return nil }
        root["label"] = labels
        return String(decoding: try JSONSerialization.data(withJSONObject: root, options: .sortedKeys), as: UTF8.self)
    }

    func clearingMutes() throws -> String {
        guard var root = try JSONSerialization.jsonObject(with: data) as? Object else {
            throw CocoaError(.propertyListReadCorrupt)
        }
        for kind in ["network", "number", "space", "label"] {
            guard var group = root[kind] as? Object else { continue }
            for (id, rule) in rules[kind] ?? [:] where rule.mute != nil {
                guard var entry = group[id] as? Object else { continue }
                entry["mute"] = nil
                group[id] = entry
            }
            root[kind] = group
        }
        return String(decoding: try JSONSerialization.data(withJSONObject: root, options: .sortedKeys), as: UTF8.self)
    }

    static func resolve(_ room: RoomSummary, settings: ScopeSettings, labelsOf: [String], spacesOf: [String])
        -> (inbox: Inbox, mute: Mute?) {
        func rules(_ kind: String, _ ids: [String]) -> [Rule] {
            ids.compactMap { settings.rules[kind]?[$0] }
        }
        let receivers = room.mergeRooms.isEmpty ? [room.receiver] : room.mergeRooms.map(\.receiver)
        let numbers = receivers.filter { !$0.isEmpty }.map { "whatsapp:" + $0 }
        let tiers = [rules("number", numbers), rules("label", labelsOf) + rules("space", spacesOf),
                     rules("network", room.networks)]
        // Each field inherits independently. An absent field casts no vote.
        var inbox: Inbox?
        var mute: Mute?
        for tier in tiers {
            let modes = tier.compactMap(\.inbox)
            let sounds = tier.compactMap(\.mute)
            if inbox == nil { inbox = modes.contains(.all) ? .all : modes.contains(.dms) ? .dms : modes.first }
            if mute == nil { mute = sounds.contains(.unmuted) ? .unmuted : sounds.first }
        }
        return (inbox ?? .all, mute)
    }

    public static func hiddenFromInbox(_ rooms: [RoomSummary], settings: ScopeSettings, labels: [ChatLabel],
                                       spaces: [String: [String]]) -> Set<String> {
        guard !settings.rules.isEmpty else { return [] }
        return Set(rooms.compactMap { room -> String? in
            guard !room.isPinned else { return nil }
            let memberships = (spaces[room.id] ?? []) + room.mergeRooms.flatMap { spaces[$0.id] ?? [] }
            let labelsOf = labels.filter { $0.contains(room) }.map(\.id)
            switch resolve(room, settings: settings, labelsOf: labelsOf, spacesOf: memberships).inbox {
            case .all: return nil
            case .dms: return room.isOneToOne ? nil : room.id
            case .none: return room.id
            }
        })
    }
}

/// Bridge the interval between a successful write and the SDK syncing it back.
final class ScopeStates: @unchecked Sendable {
    private let lock = NSLock()
    private var pending: (settings: ScopeSettings, since: Date)?

    func wrote(_ settings: ScopeSettings) { lock.withLock { pending = (settings, Date()) } }

    func value(stored: ScopeSettings) -> ScopeSettings {
        lock.withLock {
            guard let pending else { return stored }
            if pending.settings.data == stored.data || Date().timeIntervalSince(pending.since) > 30 {
                self.pending = nil
                return stored
            }
            return pending.settings
        }
    }
}

#if !MATRIX_CORE_PURE_TESTS
extension MatrixAccount {
    public func scopeSettings() async throws -> ScopeSettings {
        let stored = try await client.accountData(eventType: ScopeSettings.type)
        return scopeStates.value(stored: try ScopeSettings(json: stored))
    }

    public func setScope(kind: String, id: String, inbox: String) async throws {
        try await setScope(kind: kind, id: id, field: "inbox", value: inbox)
    }

    public func setScope(kind: String, id: String, field: String, value: String) async throws {
        guard ["network", "label", "space", "number"].contains(kind), !id.isEmpty,
              (field == "inbox" && (value == "default" || ScopeSettings.Inbox(rawValue: value) != nil)) ||
              (field == "mute" && (value == "inherit" || ScopeSettings.Mute(rawValue: value) != nil)) else { throw CocoaError(.coderInvalidValue) }
        try await chats.serially {
            // The UI knows a room ID, never the private receiver or its mutable display name.
            let key: String
            if kind == "number" {
                guard let room = try await self.roomsForSearch().first(where: { $0.id == id }),
                      room.network == "whatsapp", room.isOneToOne, !room.receiver.isEmpty
                else { throw MatrixCoreError.noRoom(id) }
                key = "whatsapp:" + room.receiver
            } else {
                key = id
            }
            let stored = try await self.accountDataForChange(ScopeSettings.type)
            let current = self.scopeStates.value(stored: try ScopeSettings(json: stored))
            let json = try current.changing(kind: kind, id: key, field: field, value: value == "inherit" || value == "default" ? nil : value)
            let next = try ScopeSettings(json: json)
            let save = {
                try await self.client.setAccountData(eventType: ScopeSettings.type, content: json)
                self.scopeStates.wrote(next)
            }
            defer { self.notify(.rooms) }
            if field == "mute" && next.hasMutedScopes {
                // Refuse an oversized batch before committing the scope choice.
                try await self.applyGroupMutes(next, beforeWrites: save)
            } else {
                try await save()
                if field == "mute" { try await self.applyGroupMutes(next) }
            }
        }
    }
}
#endif
