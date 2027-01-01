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

    static func addLinked(_ link: PersonLinkState.Link, defaultRoom: String, to merges: inout [ChatMerge]) throws {
        let ids = link.members.map(\.room)
        // A write can have reached the server even if its response was lost.
        if merges.contains(where: { Set($0.rooms) == Set(ids) }) { return }
        guard merges.allSatisfy({ $0.id != link.id && Set($0.rooms).isDisjoint(with: ids) }), let first = ids.first else {
            throw PersonLinkError.overlap
        }
        merges.append(ChatMerge(id: link.id, name: "", rooms: ids, defaultRoom: ids.contains(defaultRoom) ? defaultRoom : first))
    }

    /// Device-only links share the existing row and actions. A synced merge takes precedence
    /// over a local link with overlapping membership, even while some of its rooms load.
    static func linkedChats(_ links: [PersonLinkState.Link], alongside synced: [ChatMerge],
                            rooms: [RoomSummary], loading: Bool, endpoint: (RoomSummary) -> String?) -> [ChatMerge] {
        let byID = Dictionary(rooms.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let syncedIDs = Set(synced.map(\.id))
        var claimed = Set(synced.flatMap(\.rooms))
        return links.compactMap { link in
            guard link.groupsInInbox, !syncedIDs.contains(link.id),
                  claimed.isDisjoint(with: link.members.map(\.room)) else { return nil }
            let verified = link.members.filter { member in
                if let summary = byID[member.room] { return endpoint(summary) == member.endpoint }
                return loading
            }
            let ids = verified.map(\.room)
            guard ids.count >= 2, let first = link.members.first else { return nil }
            claimed.formUnion(ids)
            return ChatMerge(id: link.id, name: "", rooms: ids, defaultRoom: link.defaultRoom ?? first.room,
                             alwaysReplyOnDefault: link.alwaysReplyOnDefault ?? false)
        }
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

/// Reviewable chats with a single exact, authorized contact-card match.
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

enum MergeSuggestions {
    struct Candidate {
        let room: RoomSummary
        let key: String
        let contact: BookContact
    }

    static func groups(_ candidates: [Candidate], state: PersonLinkState, dismissed: Bool = false) -> [MergeSuggestion] {
        let ordered = candidates.sorted { $0.room.lastTimestamp != $1.room.lastTimestamp
            ? $0.room.lastTimestamp > $1.room.lastTimestamp : $0.room.id < $1.room.id }
        var seen = Set<String>()
        var seenRooms = Set<String>()
        let byCard = Dictionary(grouping: ordered.filter {
            PersonEndpoints.eligible($0.room) && $0.room.foldedInto == nil &&
                seenRooms.insert($0.room.id).inserted && seen.insert($0.key).inserted
        }, by: \.contact.id)
        var groups: [[Candidate]] = []
        for card in byCard.values {
            if dismissed {
                let hidden = card.filter { a in card.contains { state.isDismissed(a.key, $0.key) } }
                if hidden.count >= 2 { groups.append(hidden) }
                continue
            }
            var partitions: [[Candidate]] = []
            for candidate in card {
                if let i = partitions.firstIndex(where: { $0.allSatisfy { !state.isDismissed(candidate.key, $0.key) } }) {
                    partitions[i].append(candidate)
                } else {
                    partitions.append([candidate])
                }
            }
            groups += partitions.filter { Set($0.map(\.room.network)).count >= 2 }
        }
        return groups.compactMap { group -> (Candidate, MergeSuggestion)? in
            guard let first = group.first else { return nil }
            return (first, MergeSuggestion(name: RoomName.visible(first.contact.name) ?? first.room.name,
                                           defaultRoom: first.room.id, rooms: group.map(\.room.id)))
        }.sorted {
            $0.0.room.lastTimestamp != $1.0.room.lastTimestamp ? $0.0.room.lastTimestamp > $1.0.room.lastTimestamp
                : $0.1.defaultRoom < $1.1.defaultRoom
        }.map(\.1)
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
        if try await updateLinkedChat(id, defaultRoom: defaultRoom, alwaysReplyOnDefault: alwaysReplyOnDefault) { return }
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
        let merge = mergeId.isEmpty ? nil : await inboxMerge(mergeId)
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
        guard let merge = await inboxMerge(chatId) else { return [] }
        return merge.joinedRooms(loading: isLoading(client.rooms())) { id in
            (try? client.getRoom(roomId: id)).map { $0.membership() == .joined }
        }
    }

    private func inboxMerge(_ chatId: String, knownRooms: [RoomSummary]? = nil) async -> ChatMerge? {
        let synced = await merges()
        if let merge = synced.first(where: { $0.chatId == chatId }) { return merge }
        guard let links = try? personLinks.read().links,
              links.contains(where: { MergeStore.prefix + $0.id == chatId && $0.groupsInInbox }) else { return nil }
        let rooms: [RoomSummary]
        if let knownRooms { rooms = knownRooms }
        else if let loaded = try? await roomsForSearch() { rooms = loaded }
        else { return nil }
        let latestSynced = await merges()
        let current = (try? personLinks.read().links) ?? []
        return latestSynced.first { $0.chatId == chatId } ??
            deviceLinkedChats(current, alongside: latestSynced, rooms: rooms, loading: isLoading(client.rooms()))
                .first { $0.chatId == chatId }
    }

    func combinedHistorySources(_ chatId: String) async throws -> [RoomSummary] {
        try checkLogin()
        guard chatId.hasPrefix(MergeStore.prefix), let rooms = cachedRoomSummaries(),
              let merge = await inboxMerge(chatId, knownRooms: rooms) else { return [] }
        let candidates = rooms.filter { room in
            guard !room.isHidden, merge.rooms.contains(room.id),
                  let sdkRoom = try? client.getRoom(roomId: room.id) else { return false }
            return sdkRoom.membership() == .joined
        }
        let settings = try await scopeSettings()
        let current = try await currentNumberVisibility(candidates, strictSettings: settings)
        // A bridge's receiver may still be loading. It cannot establish visibility against a number rule.
        let hasNumberRules = settings.hasInbox("number")
        try checkLogin()
        return merge.rooms.compactMap { id in
            current.first {
                $0.id == id && !$0.isNumberHidden &&
                    !(hasNumberRules && $0.network == "whatsapp" && ($0.isOneToOne || !$0.isKindKnown) && $0.receiver.isEmpty)
            }
        }
    }

    func deviceLinkedChats(_ links: [PersonLinkState.Link], alongside synced: [ChatMerge],
                           rooms: [RoomSummary], loading: Bool) -> [ChatMerge] {
        guard links.contains(where: \.groupsInInbox) else { return [] }
        let (index, _) = contactBook.identitySnapshot()
        return MergeStore.linkedChats(links, alongside: synced, rooms: rooms, loading: loading) {
            index.endpoint(for: $0, includeHidden: true).map { DevicePersonLinks.key($0.identity) }
        }
    }

    /// Each synced merge or confirmed device link's rooms folded into one chat.
    func fillMerges(_ rooms: inout [RoomSummary], loading: Bool) async {
        let synced = await merges()
        let links = (try? personLinks.read().links) ?? []
        let local = deviceLinkedChats(links, alongside: synced, rooms: rooms, loading: loading)
        rooms = MergeStore.fold(rooms, synced + local, loading: loading)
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
