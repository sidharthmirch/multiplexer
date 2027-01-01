import Foundation
#if canImport(MatrixRustSDK)
import MatrixRustSDK
#endif

/// One person's chats on several networks shown as one chat (Merge Chats): its name, its rooms in
/// the order they were picked, and the room a new message goes to when no other is meant.
public struct ChatMerge: Equatable, Sendable {
    public var id: String
    public var name: String
    public var rooms: [String]
    public var defaultRoom: String
    public var alwaysReplyOnDefault: Bool

    public init(id: String, name: String, rooms: [String], defaultRoom: String, alwaysReplyOnDefault: Bool = false) {
        self.id = id
        self.name = name
        self.rooms = rooms
        self.defaultRoom = defaultRoom
        self.alwaysReplyOnDefault = alwaysReplyOnDefault
    }

    /// `joined` is nil for a room this device does not know: one still on its way while the account's
    /// rooms load, else one this account left.
    func joinedRooms(loading: Bool, _ joined: (String) -> Bool?) -> [String] {
        rooms.filter { joined($0) ?? loading }
    }

    /// The list's id for the merged chat.
    public var chatId: String { MergeStore.prefix + id }
}

enum MergeStoreError: Error, Equatable { case noMerge, notInMerge }

/// The account's merges: one global account data event, so its other devices show the same merged
/// chats, default included; no bridge reads it. Each network chat stays its own room.
enum MergeStore {
    static let type = "com.ramimaalouf.multiplexer.merges"
    static let prefix = "merge:"

    /// From `{"merges": [{"id", "name", "rooms": [...], "default"}]}`; one with fewer than two rooms
    /// is none.
    static func merges(json: String?) -> [ChatMerge] {
        guard let data = json?.data(using: .utf8),
              let content = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let all = content["merges"] as? [[String: Any]] else { return [] }
        return all.compactMap { m in
            guard let id = m["id"] as? String, let rooms = m["rooms"] as? [String], rooms.count >= 2 else { return nil }
            let fallback = rooms[0], chosen = m["default"] as? String ?? fallback
            return ChatMerge(id: id, name: m["name"] as? String ?? "", rooms: rooms, defaultRoom: rooms.contains(chosen) ? chosen : fallback,
                             alwaysReplyOnDefault: m["always_default"] as? Bool ?? false)
        }
    }

    static func json(_ merges: [ChatMerge]) -> String {
        let all = merges.map { merge in
            var record: [String: Any] = ["id": merge.id, "name": merge.name, "rooms": merge.rooms, "default": merge.defaultRoom]
            if merge.alwaysReplyOnDefault { record["always_default"] = true }
            return record
        }
        let data = (try? JSONSerialization.data(withJSONObject: ["merges": all], options: [.sortedKeys])) ?? Data("{}".utf8)
        return String(decoding: data, as: UTF8.self)
    }

    static func applyingUpdate(id: String, defaultRoom: String?, alwaysReplyOnDefault: Bool?, to merges: inout [ChatMerge]) throws {
        let key = id.hasPrefix(prefix) ? String(id.dropFirst(prefix.count)) : id
        guard let i = merges.firstIndex(where: { $0.id == key }) else { throw MergeStoreError.noMerge }
        if let defaultRoom {
            guard merges[i].rooms.contains(defaultRoom) else { throw MergeStoreError.notInMerge }
            merges[i].defaultRoom = defaultRoom
        }
        if let alwaysReplyOnDefault { merges[i].alwaysReplyOnDefault = alwaysReplyOnDefault }
    }

    /// The members the inbox shows by themselves, else those a setting keeps out of it, else Low
    /// Priority's, else the archived ones. Deleted rooms never contribute.
    static func listedMembers(_ chats: [RoomSummary]) -> [RoomSummary] {
        let shown = chats.filter { !$0.isHidden && !$0.isNumberHidden }
        let current = shown.filter { !$0.isArchived }
        let inbox = current.filter { !$0.isLowPriority }
        return [inbox.filter { !$0.isInboxHidden }, inbox, current].first { !$0.isEmpty } ?? shown
    }

    /// Keep membership in account data and project the routes eligible for the row.
    /// An unnamed merge takes its default chat's name, so new messages do not rename it; the newest
    /// chat's only while the default is missing or deleted.
    /// One member is a merge too while the account's rooms still load: the others may be on their way.
    static func fold(_ rooms: [RoomSummary], _ merges: [ChatMerge], loading: Bool = false) -> [RoomSummary] {
        var out = rooms
        for merge in merges {
            let members = merge.rooms.compactMap { id in out.firstIndex { $0.id == id } }
            guard members.count >= (loading ? 1 : 2) else { continue }
            let chats = members.map { out[$0] }
            let eligible = chats.filter { !$0.isNumberHidden }
            let listed = listedMembers(eligible)
            let active = listed.isEmpty ? eligible : listed
            guard let lead = active.max(by: { $0.lastTimestamp < $1.lastTimestamp }) else {
                for i in members { out[i].foldedInto = merge.id }
                continue
            }
            var row = lead
            row.id = merge.chatId
            let named = eligible.first { $0.id == merge.defaultRoom && !$0.isHidden } ?? lead
            row.name = merge.name.isEmpty ? named.name : merge.name
            row.nameBeforeContacts = merge.name.isEmpty ? named.nameBeforeContacts : nil
            row.mergeNameSource = merge.name.isEmpty ? named.id : nil
            row.roomName = row.name
            row.unreadCount = active.reduce(0) { $0 + $1.unreadCount }
            row.unreadMentions = active.reduce(0) { $0 + $1.unreadMentions }
            row.isMarkedUnread = active.contains { $0.isMarkedUnread }
            row.isMuted = active.allSatisfy(\.isMuted)
            row.isPinned = eligible.contains(where: \.isPinned)
            row.pinOrder = eligible.compactMap(\.pinOrder).min()
            row.isInboxHidden = lead.isInboxHidden && !row.isPinned
            row.reminderAt = eligible.compactMap(\.reminderAt).min()
            row.isOneToOne = true
            row.mergeId = merge.id
            row.receiver = ""
            row.numberLabel = ""
            row.hasCustomNumberName = false
            row.mergeRooms = eligible.map { MergedRoom(id: $0.id, network: $0.network, numberLabel: $0.numberLabel, receiver: $0.receiver) }
            row.mergeDefault = eligible.contains { $0.id == merge.defaultRoom } ? merge.defaultRoom : ""
            row.mergeDefaultHidden = chats.contains { $0.id == merge.defaultRoom && $0.isNumberHidden }
            row.mergeAlways = merge.alwaysReplyOnDefault
            let ids = Set(active.map(\.id))
            let usual = !lead.lastIsOwn && lead.lastTimestamp > 0 ? lead.id : (ids.contains(merge.defaultRoom) ? merge.defaultRoom : lead.id)
            // what waits to be read opens first, its newest if on several networks; then a chat marked
            // unread by hand, unless the usual one is marked too.
            let unread = active.filter { $0.unreadCount > 0 }
            let marked = active.filter(\.isMarkedUnread)
            let waiting = unread.isEmpty && !marked.contains { $0.id == usual } ? marked : unread
            row.opens = waiting.max { $0.lastTimestamp < $1.lastTimestamp }?.id ?? usual
            for i in members { out[i].foldedInto = merge.id }
            out.insert(row, at: members.filter { ids.contains(out[$0].id) }.min()!)
        }
        return out
    }
}

/// Chats that look like one person's on two or more networks, offered to Merge Chats (no state: each
/// call reads the rooms as they are).
public struct MergeSuggestion: Equatable, Sendable {
    public var name: String
    public var defaultRoom: String
    public var rooms: [String]

    public init(name: String, defaultRoom: String, rooms: [String]) {
        self.name = name
        self.defaultRoom = defaultRoom
        self.rooms = rooms
    }
}

/// Which unmerged one-to-one chats share a phone number (`PhoneNumber.same`) on at least two networks.
enum MergeSuggestions {
    /// A group's rooms newest first; its newest names it and is its default. Groups newest first.
    static func suggest(_ rooms: [RoomSummary]) -> [MergeSuggestion] {
        let eligible = rooms.filter {
            $0.isOneToOne && $0.mergeId == nil && $0.foldedInto == nil && !$0.isHidden && !$0.isNumberHidden && !$0.phones.isEmpty
        }
            .sorted { ($0.lastTimestamp, $1.id) > ($1.lastTimestamp, $0.id) }
        var parent = Array(eligible.indices)
        func root(_ i: Int) -> Int {
            var i = i
            while parent[i] != i { parent[i] = parent[parent[i]]; i = parent[i] }
            return i
        }
        // the last 7 digits file a room; only a number that is the same one joins rooms.
        var byKey: [String: [Int]] = [:]
        for (i, room) in eligible.enumerated() {
            for key in Set(room.phones.compactMap(PhoneNumber.key)) { byKey[key, default: []].append(i) }
        }
        for members in byKey.values {
            for (n, i) in members.enumerated() {
                for j in members[(n + 1)...] where eligible[i].phones.contains(where: { a in eligible[j].phones.contains { PhoneNumber.same(a, $0) } }) {
                    parent[root(i)] = root(j)
                }
            }
        }
        var groups: [Int: [RoomSummary]] = [:]
        for (i, room) in eligible.enumerated() { groups[root(i), default: []].append(room) }
        // rooms are newest first: an id listed twice counts at its newest.
        let times = Dictionary(eligible.map { ($0.id, $0.lastTimestamp) }, uniquingKeysWith: { first, _ in first })
        return groups.values.compactMap { group in
            guard Set(group.map(\.network)).count >= 2, let newest = group.first else { return nil }
            return MergeSuggestion(name: newest.name, defaultRoom: newest.id, rooms: group.map(\.id))
        }.sorted { a, b in
            let (x, y) = (times[a.defaultRoom] ?? 0, times[b.defaultRoom] ?? 0)
            return x != y ? x > y : a.defaultRoom < b.defaultRoom
        }
    }
}

/// A room of a merged chat, and its network.
public struct MergedRoom: Equatable, Sendable {
    public var id: String
    public var network: String
    public var numberLabel = ""
    var receiver = "" // native only, for number scope membership
}

extension RoomSummary {
    /// Every network the chat is on: a merged chat's, else its own.
    public var networks: [String] {
        guard !mergeRooms.isEmpty else { return [network] }
        var seen = Set<String>()
        return mergeRooms.map(\.network).filter { seen.insert($0).inserted }
    }
    /// The room the chat opens: a merged chat's choice (`MergeStore.fold`), else itself.
    public var opensRoom: String { opens ?? id }
}

/// The merges this device wrote and the server has not confirmed, and one change at a time.
final class MergeStates: @unchecked Sendable {
    private static let patience: TimeInterval = 30
    private let lock = NSLock()
    private var written: (merges: [ChatMerge], since: Date)?
    private var changing: Task<Void, Error>?

    func merges(stored: [ChatMerge]) -> [ChatMerge] {
        lock.withLock {
            guard let written else { return stored }
            if written.merges == stored || Date().timeIntervalSince(written.since) > Self.patience {
                self.written = nil
                return stored
            }
            return written.merges
        }
    }

    func wrote(_ merges: [ChatMerge]?) { lock.withLock { written = merges.map { ($0, Date()) } } }

    func serially(_ work: @escaping @Sendable () async throws -> Void) async throws {
        let task: Task<Void, Error> = lock.withLock {
            let before = changing
            let next = Task {
                _ = try? await before?.value
                try await work()
            }
            changing = next
            return next
        }
        try await task.value
    }
}

#if !MATRIX_CORE_PURE_TESTS
extension MatrixAccount {
    /// The account's merged chats: those this device just wrote until the store has them.
    public func merges() async -> [ChatMerge] {
        let stored = MergeStore.merges(json: (try? await client.accountData(eventType: MergeStore.type)) ?? nil)
        return mergeStates.merges(stored: stored)
    }

    /// Merges `rooms` (two or more) into one chat named `name`, sending to `defaultRoom` when no
    /// other is meant. A room already in another merge leaves it. Returns the merged chat's id.
    @discardableResult
    public func merge(rooms: [String], name: String, defaultRoom: String) async throws -> String {
        let unique = rooms.reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
        guard unique.count >= 2 else { throw MatrixCoreError.mergeNeedsTwo }
        for roomId in unique { _ = try await room(roomId, timeout: 30) }
        let made = ChatMerge(id: UUID().uuidString.lowercased(), name: name.trimmingCharacters(in: .whitespacesAndNewlines),
                             rooms: unique, defaultRoom: unique.contains(defaultRoom) ? defaultRoom : unique[0])
        try await changeMerges { all in
            all = all.map { var m = $0; m.rooms.removeAll { unique.contains($0) }; return m }.filter { $0.rooms.count >= 2 }
            for i in all.indices where !all[i].rooms.contains(all[i].defaultRoom) { all[i].defaultRoom = all[i].rooms[0] }
            all.append(made)
        }
        return made.chatId
    }

    public func updateMerge(_ id: String, defaultRoom: String? = nil, alwaysReplyOnDefault: Bool? = nil) async throws {
        try await changeMerges { all in
            do {
                try MergeStore.applyingUpdate(id: id, defaultRoom: defaultRoom, alwaysReplyOnDefault: alwaysReplyOnDefault, to: &all)
            } catch MergeStoreError.noMerge {
                throw MatrixCoreError.noMerge
            } catch MergeStoreError.notInMerge {
                throw MatrixCoreError.notInMerge
            }
        }
    }

    /// Takes a merge apart: its rooms show as their own chats again. `id` is the merge's id or its chat's.
    public func unmerge(_ id: String) async throws {
        let key = id.hasPrefix(MergeStore.prefix) ? String(id.dropFirst(MergeStore.prefix.count)) : id
        try await changeMerges { all in all.removeAll { $0.id == key } }
    }

    /// Mark only the rooms represented by the row's unread count.
    public func roomsToMarkRead(_ chatId: String) async throws -> [String] {
        guard chatId.hasPrefix(MergeStore.prefix) else { return [chatId] }
        let joined = Set(await roomsOf(chatId))
        let chats = try await roomsForSearch().filter { joined.contains($0.id) }
        let current = try await currentNumberVisibility(chats)
        return MergeStore.listedMembers(current).map(\.id)
    }

    public func eligibleRoomsOf(_ chatId: String) async throws -> [String] {
        guard chatId.hasPrefix(MergeStore.prefix) else { return [chatId] }
        let membership = await roomsOf(chatId)
        let joined = Set(membership)
        let chats = try await roomsForSearch().filter { joined.contains($0.id) }
        let current = try await currentNumberVisibility(chats)
        let eligible = Set(current.filter { !$0.isNumberHidden }.map(\.id))
        return membership.filter { eligible.contains($0) }
    }

    /// Check a prepared destination against current account data before dispatching it.
    /// A physical room chosen directly can still be opened and used deliberately.
    public func permitsAutomaticDestination(_ roomId: String, mergeId: String = "", useDefault: Bool = false) async throws -> Bool {
        let merge = mergeId.isEmpty ? nil : await merges().first { $0.chatId == mergeId }
        if !mergeId.isEmpty && merge?.rooms.contains(roomId) != true { return false }
        let defaultRoom = useDefault && merge?.alwaysReplyOnDefault == true ? merge?.defaultRoom : nil
        let candidates = try await roomsForSearch().filter { $0.id == roomId || $0.id == defaultRoom }
        let current = try await currentNumberVisibility(candidates)
        try checkLogin()
        guard let target = current.first(where: { $0.id == roomId }), !target.isNumberHidden else { return false }
        if let defaultRoom, current.contains(where: { $0.id == defaultRoom && $0.isNumberHidden }) { return false }
        return true
    }

    /// The rooms a chat id stands for: a merged chat's rooms, else the room itself.
    public func roomsOf(_ chatId: String) async -> [String] {
        guard chatId.hasPrefix(MergeStore.prefix) else { return [chatId] }
        let key = String(chatId.dropFirst(MergeStore.prefix.count))
        guard let merge = await merges().first(where: { $0.id == key }) else { return [] }
        return merge.joinedRooms(loading: isLoading(client.rooms())) { id in
            (try? client.getRoom(roomId: id)).map { $0.membership() == .joined }
        }
    }

    /// Chats on two or more networks that share a phone number, from the rooms already loaded (after
    /// contact names and merges: a merged or deleted chat is not offered). No request is made.
    public func mergeSuggestions() async -> [MergeSuggestion] {
        guard let rooms = try? await roomsForSearch(),
              let current = try? await currentNumberVisibility(rooms) else { return [] }
        return MergeSuggestions.suggest(current)
    }

    /// Each merge's rooms folded into one chat (`MergeStore.fold`).
    func fillMerges(_ rooms: inout [RoomSummary], loading: Bool) async {
        let merges = await merges()
        guard !merges.isEmpty else { return }
        rooms = MergeStore.fold(rooms, merges, loading: loading)
    }

    func changeMerges(_ change: @escaping @Sendable (inout [ChatMerge]) throws -> Void) async throws {
        try await mergeStates.serially {
            let content = try await self.accountDataForChange(MergeStore.type)
            var all = MergeStore.merges(json: content)
            let before = all
            try change(&all)
            // shown at once, also when another device already made the change.
            self.mergeStates.wrote(all)
            self.notify(.rooms)
            guard all != before else { return }
            do {
                try await self.saveAccountData(MergeStore.type, on: content, from: MergeStore.json(before), to: MergeStore.json(all))
            } catch {
                self.mergeStates.wrote(nil)
                self.notify(.rooms)
                throw error
            }
        }
    }
}
#endif
