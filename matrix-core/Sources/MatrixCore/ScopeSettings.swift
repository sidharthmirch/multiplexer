import Foundation
import CoreFoundation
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
        var includePinned: Bool
    }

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
                let pinned = fields["include_pinned"] as? NSNumber
                return Rule(inbox: Inbox(rawValue: fields["inbox"] as? String ?? ""),
                            mute: Mute(rawValue: fields["mute"] as? String ?? ""),
                            includePinned: pinned.map { CFGetTypeID($0) == CFBooleanGetTypeID() && $0.boolValue } ?? false)
            }
        }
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
            for room in rooms {
                if let key = Self.numberKey(room), let rule = numbers[key] { append("number", room.id, rule) }
            }
        }
        return result
    }

    var mutedNetworks: Set<String> {
        Set((rules["network"] ?? [:]).compactMap { $0.value.mute == .muted ? $0.key : nil })
    }

    func hasInbox(_ kind: String) -> Bool {
        rules[kind]?.values.contains { $0.inbox != nil } == true
    }

    /// Whether data the first sync lacks (its spaces' rooms, its bridge's number) could hide or mute a chat.
    /// An archived chat whose mute is not known yet would return to the inbox and lose its mark.
    var needsUnsyncedData: Bool { ["space", "number"].contains { hasInbox($0) || hasMute($0) } }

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
        if kind == "number", field == "inbox", value != Inbox.none.rawValue {
            entry["include_pinned"] = nil
            entry["restore_inbox"] = nil
        }
        group[id] = entry.isEmpty ? nil : entry
        root[kind] = group.isEmpty ? nil : group
        return String(decoding: try JSONSerialization.data(withJSONObject: root, options: .sortedKeys), as: UTF8.self)
    }

    func changingNumberVisibility(keys: Set<String>, hidden: Bool, includePinned: Bool) throws -> String {
        guard var root = try JSONSerialization.jsonObject(with: data) as? Object,
              var group = (root["number"] ?? Object()) as? Object else { throw CocoaError(.propertyListReadCorrupt) }
        for key in keys {
            guard var entry = (group[key] ?? Object()) as? Object else { throw CocoaError(.propertyListReadCorrupt) }
            if hidden {
                if entry["inbox"] as? String != Inbox.none.rawValue { entry["restore_inbox"] = entry["inbox"] }
                entry["inbox"] = Inbox.none.rawValue
                if includePinned { entry["include_pinned"] = true }
            } else if entry["inbox"] as? String == Inbox.none.rawValue {
                let original = entry.removeValue(forKey: "restore_inbox")
                entry["inbox"] = original
                entry["include_pinned"] = nil
            }
            group[key] = entry.isEmpty ? nil : entry
        }
        root["number"] = group.isEmpty ? nil : group
        return String(decoding: try JSONSerialization.data(withJSONObject: root, options: .sortedKeys), as: UTF8.self)
    }

    static func numberKey(_ room: RoomSummary) -> String? {
        guard room.network == "whatsapp", room.isOneToOne, !room.receiver.isEmpty else { return nil }
        return "whatsapp:" + room.receiver
    }

    func hidesNumber(_ room: RoomSummary) -> Bool {
        guard let key = Self.numberKey(room), let rule = rules["number"]?[key], rule.inbox == Inbox.none else { return false }
        return !room.isPinned || rule.includePinned
    }

    func allowsGroupAvatar(_ room: RoomSummary) -> Bool {
        guard room.isKindKnown, !room.isDirect, !room.isOneToOne, room.avatarName.isEmpty,
              !room.isHidden, !room.isInboxHidden, !room.isNumberHidden,
              room.mergeId == nil, room.foldedInto == nil else { return false }
        // HIDE-01 resolves receivers for DMs. While a WhatsApp line is hidden, an
        // unresolved group cannot prove which line it belongs to.
        return room.network != "whatsapp"
            || rules["number"]?.contains { $0.key.hasPrefix("whatsapp:") && $0.value.inbox == Inbox.none } != true
    }

    func numberRule(_ key: String) -> (inbox: String, mute: String, includesPinned: Bool) {
        let rule = rules["number"]?[key]
        return (rule?.inbox?.rawValue ?? "default", rule?.mute?.rawValue ?? "inherit", rule?.includePinned == true)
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
        let numbers = numberKey(room).map { [$0] } ?? []
        let tiers = [rules("number", numbers), rules("label", labelsOf) + rules("space", spacesOf),
                     rules("network", [room.network])]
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

    /// Asked before merges fold, so a merged chat's row follows only the members the inbox shows.
    static func hiddenFromInbox(_ rooms: [RoomSummary], settings: ScopeSettings, labels: [ChatLabel],
                                spaces: [String: [String]]) -> Set<String> {
        guard !settings.rules.isEmpty else { return [] }
        var hidden = Set<String>()
        for room in rooms {
            if settings.hidesNumber(room) {
                hidden.insert(room.id)
                continue
            }
            guard !room.isPinned else { continue }
            let labelsOf = labels.filter { $0.contains(room) }.map(\.id)
            let mode = resolve(room, settings: settings, labelsOf: labelsOf, spacesOf: spaces[room.id] ?? []).inbox
            if mode == .none || (mode == .dms && !room.isOneToOne) { hidden.insert(room.id) }
        }
        return hidden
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

    func fillInboxHidden(_ rooms: inout [RoomSummary]) async {
        guard let settings = try? await scopeSettings() else { return }
        let labels = settings.hasInbox("label") ? ((try? await self.labels()) ?? []) : []
        var spaces: [String: [String]] = [:]
        if settings.hasInbox("space") {
            for space in await communities(among: rooms) {
                for id in space.rooms { spaces[id, default: []].append(space.id) }
            }
        }
        let hidden = ScopeSettings.hiddenFromInbox(rooms, settings: settings, labels: labels, spaces: spaces)
        for i in rooms.indices {
            rooms[i].isNumberHidden = settings.hidesNumber(rooms[i])
            rooms[i].isInboxHidden = hidden.contains(rooms[i].id)
        }
    }

    /// Refresh the fields an automatic action may have captured before a scope or pin changed.
    func currentNumberVisibility(_ rooms: [RoomSummary]) async throws -> [RoomSummary] {
        var result = rooms
        for i in result.indices where result[i].network == "whatsapp" && result[i].isOneToOne {
            let id = result[i].id
            if let room = try? client.getRoom(roomId: id), let info = try? await room.roomInfo() {
                result[i].isPinned = pins.isPinned(id, onServer: info.isFavourite)
            }
            result[i].receiver = roomKinds.receiver(id) ?? ""
        }
        guard result.contains(where: { ScopeSettings.numberKey($0) != nil }) else {
            for i in result.indices { result[i].isNumberHidden = false }
            return result
        }
        let settings = try await scopeSettings()
        for i in result.indices { result[i].isNumberHidden = settings.hidesNumber(result[i]) }
        return result
    }

    /// Apply one visibility change for all selected logins. Revalidate their opaque handles
    /// against current room evidence after waiting for earlier writes.
    public func setNumberVisibility(lineIds: [String], hidden: Bool, includePinned: Bool) async throws {
        let selected = Set(lineIds)
        guard !selected.isEmpty else { throw CocoaError(.coderInvalidValue) }
        try await chats.serially {
            try self.checkLogin()
            let keys = self.numberSelections.keys(for: selected)
            guard keys.count == selected.count else { throw CocoaError(.coderInvalidValue) }
            let rooms = try await self.roomsForSearch()
            let joined = Set(self.client.rooms().filter { $0.membership() == .joined }.map { $0.id() })
            var available: Set<String> = []
            for var summary in rooms where summary.network == "whatsapp" && summary.isOneToOne && !summary.isHidden && joined.contains(summary.id) {
                summary.receiver = self.roomKinds.receiver(summary.id) ?? ""
                if let key = ScopeSettings.numberKey(summary) { available.insert(key) }
            }
            guard keys.isSubset(of: available) else { throw CocoaError(.coderInvalidValue) }
            let current = try ScopeSettings(json: try await self.accountDataForChange(ScopeSettings.type))
            let json = try current.changingNumberVisibility(keys: keys, hidden: hidden, includePinned: includePinned)
            try self.checkLogin()
            try await self.client.setAccountData(eventType: ScopeSettings.type, content: json)
            self.scopeStates.wrote(try ScopeSettings(json: json))
            self.notify(.rooms)
        }
    }

    public func setScope(kind: String, id: String, field: String, value: String, lineId: String? = nil) async throws {
        guard ["network", "label", "space", "number"].contains(kind), !id.isEmpty,
              (field == "inbox" && (value == "default" || ScopeSettings.Inbox(rawValue: value) != nil)) ||
              (field == "mute" && (value == "inherit" || ScopeSettings.Mute(rawValue: value) != nil)) else { throw CocoaError(.coderInvalidValue) }
        try await chats.serially {
            try self.checkLogin()
            // The UI knows a room ID, never the private receiver or its mutable display name.
            let key: String
            if kind == "number" {
                key = try await self.numberKey(roomId: id, lineId: lineId)
            } else {
                key = id
            }
            let changed = {
                let current = try ScopeSettings(json: try await self.accountDataForChange(ScopeSettings.type))
                return try current.changing(kind: kind, id: key, field: field, value: value == "inherit" || value == "default" ? nil : value)
            }
            let next = try ScopeSettings(json: try await changed())
            // a mute reads the push rules and rooms before it saves: apply the choice again then.
            let save = {
                let json = try await changed()
                try self.checkLogin()
                try await self.client.setAccountData(eventType: ScopeSettings.type, content: json)
                self.scopeStates.wrote(try ScopeSettings(json: json))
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
