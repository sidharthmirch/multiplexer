import Foundation
#if canImport(MatrixRustSDK)
import MatrixRustSDK
#endif

#if !MATRIX_CORE_PURE_TESTS
/// A chat's long-press actions: mark unread, mute, Low Priority, Archive and Delete (from this
/// app only). How each is kept on the server, and why: `matrix-core/NOTES.md`, "A chat's actions".
extension MatrixAccount {
    /// Marks a chat unread by hand (`m.marked_unread`), or takes the mark away. Reading the chat
    /// (`markRead`) takes it away too.
    public func setMarkedUnread(roomId: String, _ unread: Bool, timeout: TimeInterval = 30) async throws {
        let target = try await room(roomId, timeout: timeout)
        try await writeMark(target, unread)
    }

    /// Shows the mark at once, also while an earlier write of this chat's flag is still under way.

    func writeMark(_ target: Room, _ unread: Bool, afterRead read: Int? = nil) async throws {
        let roomId = target.id()
        guard let asked = chats.askMark(roomId, unread, afterRead: read) else { return }
        notify(.rooms)
        try await chats.serially(\.flagWrites[roomId]) {
            // marked unread by hand while it waited: the mark stays.
            if let read, !self.chats.canClearMark(read, of: roomId) { return self.chats.forget(.markedUnread, roomId, asked) }
            try await self.fulfilling(.markedUnread, roomId, asked) { try await target.setUnreadFlag(newValue: unread) }
        }
    }

    /// Shows a chat read before the server has its receipt; returns the read, to end it by.
    func showRead(_ target: Room) async -> Int {
        let roomId = target.id(), info = try? await target.roomInfo()
        let newest = await newestTimestamp(target), receipt = await ownReceipt(target)
        var seen = readyTimeline(roomId)?.items.eventIds(at: newest) ?? []
        seen.formUnion(receipt.split(separator: " ").map(String.init))
        if let stored = newestMessages.newest(roomId), stored.timestamp == newest { seen.insert(stored.eventId) }
        let read = chats.startRead(roomId, unread: Int(info?.numUnreadMessages ?? 0), mentions: Int(info?.numUnreadMentions ?? 0),
                                   newest: newest, receipt: receipt, seen: seen)
        if let info, info.numUnreadMessages > 0, (try? checkLogin()) != nil, let me = try? client.userId() {
            let listener = MessageLikeEventListener { [weak self] event in
                guard event.sender != me, ReadHere.isNewMessage(event.contentJson),
                      let self, self.chats.recordArrival(event.eventId, at: event.timestamp, roomId: roomId, read: read) else { return }
                self.notify(.rooms)
            }
            let handles = ["m.room.message", "m.sticker", "m.poll.start", "org.matrix.msc3381.poll.start"].map { type in
                target.subscribeToMessageLikeEvents(eventType: messageLikeEventTypeFromString(s: type), listener: listener)
            }
            chats.watchRead(read, roomId: roomId, watch: ReadWatch { for handle in handles { handle.cancel() } })
        }
        notify(.rooms)
        recheckRead(roomId)
        return read
    }

    /// Has the list look again once a read is too old to stand on its own, so that a count it hides comes back.
    func recheckRead(_ roomId: String) {
        Task { [weak self, chats] in
            try? await Task.sleep(for: .seconds(chats.readPatience + 0.1))
            if chats.expireReads(roomId) { self?.notify(.rooms) }
        }
    }

    /// The event this account's read receipt is at, as the store has it.
    func ownReceipt(_ room: Room) async -> String {
        guard let me = try? client.userId() else { return "" }
        var events: [String] = []
        for thread in [ReceiptThread.unthreaded, .main] {
            events.append((try? await room.loadUserReceipt(receiptType: .read, thread: thread, userId: me))?.eventId ?? "")
        }
        return events.joined(separator: " ")
    }

    /// Mutes a chat: its messages notify nothing (the room's override push rule with no actions, as
    /// Element mutes). A message that mentions this account is still highlighted, without a
    /// notification, so the list can show it (`RoomSummary.unreadMentions`).
    public func mute(roomId: String, timeout: TimeInterval = 30) async throws {
        _ = try await room(roomId, timeout: timeout)
        let me = try client.userId()
        try await chats.serially {
            try await self.expecting(.muted, roomId, true) {
                let settings = await self.notificationSettings()
                if try await self.mayHaveUnmuteException(roomId) {
                    let server = PushRulesServer(session: try self.savedSession())
                    let rules = try await server.snapshot().overrides
                    try await server.apply(rules.filter { $0.exceptionRoom == roomId }.map { .delete($0.id) })
                }
                // the mute first: setting it removes the room's other rules, and a mention rule alone
                // would already read as muted.
                try await settings.setRoomNotificationMode(roomId: roomId, mode: .mute)
                // a new rule goes first, so a mention matches it before the mute.
                try await settings.setCustomPushRule(
                    ruleId: Self.mentionRule(roomId), ruleKind: .override,
                    actions: [.setTweak(value: .highlight(value: true))],
                    conditions: [.eventMatch(key: "room_id", pattern: roomId),
                                 .eventPropertyContains(key: "content.m\\.mentions.user_ids", value: .string(value: me))])
            }
        }
    }

    private func mayHaveUnmuteException(_ roomId: String) async throws -> Bool {
        if try await scopeSettings().hasMutes || groupMuteSync.needsReset || groupMuteSync.deletesOwed ||
            !groupMuteSync.pendingDeleteIDs.isEmpty { return true }
        // Before the sync answers, or with no rules stored, only the server knows of an exception.
        guard syncHasAnswered, let rules = try await client.accountData(eventType: "m.push_rules") else { return true }
        // A reset on another device can sync the scopes before it removes the exceptions.
        guard rules.contains(GroupMute.unmutePrefix) else { return false }
        return try GroupMute.Snapshot(data: Data(rules.utf8)).overrides.contains { $0.exceptionRoom == roomId }
    }

    /// Unmutes a chat, muted here or elsewhere (a bridge mutes a chat muted on its network with a
    /// room rule that leaves mentions, which the sdk calls mentions only): the room's own rules go,
    /// so it follows the default unless a group needs an explicit exception. An archived chat stays archived until its next
    /// message.
    public func unmute(roomId: String, timeout: TimeInterval = 30) async throws {
        let target = try await room(roomId, timeout: timeout)
        let info = try await target.roomInfo()
        // the messages that came while it was muted do not bring it back: first, so it stays.
        if await chatMarks().archived[roomId] != nil {
            let newest = await newestTimestamp(target)
            // one that another device unarchived meanwhile stays out.
            try await changeMarks { if $0.archived[roomId] != nil { $0.mark(\.archived, roomId, newest) } }
        }
        try await chats.serially {
            try await self.expecting(.muted, roomId, false) {
                let settings = await self.notificationSettings()
                let usual = await settings.getDefaultRoomNotificationMode(
                    isEncrypted: info.encryptionState != .notEncrypted, isOneToOne: info.activeMembersCount == 2)
                if usual == .mute {
                    try await settings.setRoomNotificationMode(roomId: roomId, mode: .allMessages)
                } else {
                    try await settings.restoreDefaultRoomNotificationMode(roomId: roomId)
                }
                let scopes = try await self.scopeSettings()
                if scopes.hasMutes {
                    let server = PushRulesServer(session: try self.savedSession())
                    var current = try await server.snapshot()
                    let existing = current.overrides
                    current.overrides.append(GroupMute.explicitUnmute(roomId))
                    let desired = try await self.groupMutes(self.roomsForSearch(), settings: scopes, current: current)
                    try await server.apply(GroupMute.plan(desired, current: existing))
                }
            }
        }
    }

    /// Moves a chat to Low Priority (`m.lowpriority`), or back to the inbox. A pinned chat is
    /// unpinned: the sdk keeps the two tags apart.
    public func setLowPriority(roomId: String, _ low: Bool, timeout: TimeInterval = 30) async throws {
        let target = try await room(roomId, timeout: timeout)
        if low {
            pins.expect(roomId, pinned: false)
            pins.forget(roomId)
        }
        do {
            try await expecting(.lowPriority, roomId, low) { try await target.setIsLowPriority(isLowPriority: low, tagOrder: nil) }
        } catch {
            if low { pins.expect(roomId, pinned: nil) }
            throw error
        }
    }

    /// Archives a chat: it leaves the inbox for the Archive list until a newer message comes,
    /// unless it is muted.
    public func archive(roomId: String, timeout: TimeInterval = 30) async throws {
        let newest = await newestTimestamp(try await room(roomId, timeout: timeout))
        try await changeMarks { $0.mark(\.archived, roomId, newest) }
    }

    public func unarchive(roomId: String, timeout: TimeInterval = 30) async throws {
        _ = try await room(roomId, timeout: timeout)
        try await changeMarks { $0.archived[roomId] = nil }
    }

    /// Deletes a chat from this app only: it shows nowhere, on any of the account's devices, until
    /// a newer message comes, and then only the messages after the delete. The room stays joined,
    /// so the chat stays on its network: a bridge that is told the account left can leave the
    /// group there (`NOTES.md`).
    public func hide(roomId: String, timeout: TimeInterval = 30) async throws {
        let newest = await newestTimestamp(try await room(roomId, timeout: timeout))
        try await changeMarks {
            $0.mark(\.hidden, roomId, newest)
            $0.mark(\.cleared, roomId, newest)
        }
        readyTimeline(roomId)?.items.since = newest
    }

    /// one of a chat's actions, by name, for one chat or several (select chats).
    public enum ChatChange: String, CaseIterable, Sendable {
        case read, unread, mute, unmute, lowPriority, inbox, archive, unarchive, delete, pin, unpin
    }

    /// does `change` to one chat, as its long-press menu does.
    public func change(roomId: String, _ change: ChatChange, timeout: TimeInterval = 30) async throws {
        switch change {
        case .read: try await markRead(roomId: roomId, timeout: timeout)
        case .unread: try await setMarkedUnread(roomId: roomId, true, timeout: timeout)
        case .mute: try await mute(roomId: roomId, timeout: timeout)
        case .unmute: try await unmute(roomId: roomId, timeout: timeout)
        case .lowPriority: try await setLowPriority(roomId: roomId, true, timeout: timeout)
        case .inbox: try await setLowPriority(roomId: roomId, false, timeout: timeout)
        case .archive: try await archive(roomId: roomId, timeout: timeout)
        case .unarchive: try await unarchive(roomId: roomId, timeout: timeout)
        case .delete: try await hide(roomId: roomId, timeout: timeout)
        case .pin: try await pin(roomId: roomId, timeout: timeout)
        case .unpin: try await unpin(roomId: roomId, timeout: timeout)
        }
    }

    /// does `change` to several chats (select chats). archive, unarchive and delete write the
    /// account's marks once after resolving every room. the others go chat by chat, in the given
    /// order (so pins keep it), trying every chat and throwing the first failure after the rest.
    public func change(roomIds: [String], _ change: ChatChange, timeout: TimeInterval = 30) async throws {
        let ids = roomIds.reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
        switch change {
        case .archive, .delete:
            var newest: [String: UInt64] = [:]
            for id in ids { newest[id] = await newestTimestamp(try await room(id, timeout: timeout)) }
            let times = newest
            try await changeMarks { marks in
                for (id, time) in times {
                    if change == .archive {
                        marks.mark(\.archived, id, time)
                    } else {
                        marks.mark(\.hidden, id, time)
                        marks.mark(\.cleared, id, time)
                    }
                }
            }
            if change == .delete { for (id, time) in times { readyTimeline(id)?.items.since = time } }
        case .unarchive:
            for id in ids { _ = try await room(id, timeout: timeout) }
            try await changeMarks { marks in for id in ids { marks.archived[id] = nil } }
        default:
            var failure: Error?
            for id in ids {
                do { try await self.change(roomId: id, change, timeout: timeout) } catch { failure = failure ?? error }
            }
            if let failure { throw failure }
        }
    }

    /// does `change` to chats of the list: a merged chat's to each of its rooms. a chat with no room
    /// here (another device took the merge apart) throws, and none is changed.
    public func change(chatIds: [String], _ change: ChatChange) async throws {
        if change == .read {
            var targets: [(room: String, merge: String)] = []
            var seen: Set<String> = []
            for id in chatIds {
                let merge = id.hasPrefix(MergeStore.prefix) ? id : ""
                for room in try await roomsToMarkRead(id) where seen.insert(room).inserted {
                    targets.append((room, merge))
                }
            }
            var failure: Error?
            for target in targets {
                do { try await markRead(roomId: target.room, mergeId: target.merge) }
                catch { failure = failure ?? error }
            }
            if let failure { throw failure }
            return
        }
        var rooms: [String] = []
        for id in chatIds {
            let limitsToShown = [.pin, .unpin, .lowPriority, .unread].contains(change)
            let own = limitsToShown ? try await eligibleRoomsOf(id) : await roomsOf(id)
            guard !own.isEmpty else { throw MatrixCoreError.noRoom(id) }
            rooms += own
        }
        if rooms.count == 1 { try await self.change(roomId: rooms[0], change) } else { try await self.change(roomIds: rooms, change) }
    }

    /// The archive and delete marks: those this device just wrote until the server has them,
    /// else the store's.
    func chatMarks() async -> ChatMarks {
        let stored = ChatMarks(json: (try? await client.accountData(eventType: ChatMarks.type)) ?? nil)
        return chats.marks(stored: stored)
    }

    /// Whether each chat is muted, then whether it is archived or deleted now: a mark holds only
    /// until a newer message, unless the chat is muted and that message is not our own.
    func fillChatStates(_ rooms: inout [RoomSummary]) async -> Bool {
        var reconcile = false
        var quiet = await quietRooms()
        if let scopes = try? await scopeSettings() {
            if scopes.hasMutedScopes {
                let stored = try? await client.accountData(eventType: "m.push_rules")
                let snapshot = stored.flatMap { try? GroupMute.Snapshot(data: Data($0.utf8)) } ?? .init()
                if let group = try? await groupMutes(rooms, settings: scopes, current: snapshot) {
                    quiet.formUnion(group.muted)
                    reconcile = groupMuteSync.observe(group)
                }
            } else {
                reconcile = groupMuteSync.observe(nil)
            }
        }
        let marks = await chatMarks()
        for i in rooms.indices {
            rooms[i].isMuted = chats.value(.muted, of: rooms[i].id, onServer: quiet.contains(rooms[i].id))
        }
        let returned = marks.apply(to: &rooms)
        // Clear returned chats' marks before a later mute can revive them.
        if returned, chats.startDropping() {
            Task {
                try? await self.changeMarks(patience: 0) { _ in }
                self.chats.doneDropping()
            }
        }
        return reconcile
    }

    /// The chats whose messages do not notify: muted, or left to mentions only (a bridge mutes
    /// that way). The sdk's `RoomInfo.cachedUserDefinedNotificationMode` is not kept across
    /// launches, so this reads the push rules themselves.
    private func quietRooms() async -> Set<String> {
        let settings = await notificationSettings()
        var quiet = Set<String>()
        for roomId in await settings.getRoomsWithUserDefinedRules(enabled: true) {
            switch try? await settings.getUserDefinedRoomNotificationMode(roomId: roomId) {
            case .mute?, .mentionsAndKeywordsOnly?: quiet.insert(roomId)
            default: break
            }
        }
        return quiet
    }

    /// The account's push rules: read once from the store, then kept current by the sync and by
    /// this device's own changes. A change from another device tells the list.
    func notificationSettings() async -> NotificationSettings {
        await chats.settings { [self] in
            let settings = await self.client.getNotificationSettings()
            settings.setDelegate(delegate: SettingsChanged { [weak self] in self?.notify(.rooms) })
            return settings
        }
    }

    /// The push rule that keeps a muted chat's mentions; the room's own rules, so unmuting removes it.
    static func mentionRule(_ roomId: String) -> String { "com.ramimaalouf.multiplexer.mention.\(GroupMute.component(roomId))" }

    /// Shows `value` at once, writes it, and forgets it again if the server refused.
    private func expecting(_ field: ChatStates.Field, _ roomId: String, _ value: Bool,
                           _ write: @escaping () async throws -> Void) async throws {
        let asked = chats.expect(field, roomId, value)
        notify(.rooms)
        try await fulfilling(field, roomId, asked, write)
    }

    /// Writes what the list already shows. A refusal takes back only this change, not one asked for before or after it.
    private func fulfilling(_ field: ChatStates.Field, _ roomId: String, _ asked: Int, _ write: () async throws -> Void) async throws {
        chats.writing(field, roomId, asked)
        do {
            try await write()
        } catch {
            chats.forget(field, roomId, asked)
            notify(.rooms)
            throw error
        }
        chats.wrote(field, roomId, asked)
    }

    /// Changes the marks one at a time from the server's, dropping those of chats that came back.
    /// A failed save retries from fresh marks until `patience`; a late landing is repaired (`watchLateSaves`).
    func changeMarks(patience: TimeInterval = ChatStates.savePatience,
                             _ change: @escaping @Sendable (inout ChatMarks) -> Void) async throws {
        try await chats.serially(\.savingMarks) {
            let deadline = Date().addingTimeInterval(self.chats.gaveUpJustNow ? 0 : patience)
            var wait: TimeInterval = 1, failure: Error?
            while true {
                // the rooms first: nothing slow comes between the read and the write.
                let rooms = try await self.rooms()
                let found: String?
                do {
                    found = try await self.accountDataForChange(ChatMarks.type)
                } catch where failure != nil && Date() < deadline {
                    // the save can be there: only a read can tell.
                    try await Task.sleep(for: .seconds(min(1, max(0, deadline.timeIntervalSinceNow))))
                    continue
                }
                let content = try self.chats.lateSaves.puttingRight(found)
                let before = ChatMarks(json: content)
                var marks = before
                change(&marks)
                marks.dropReturned(rooms)
                if marks != ChatMarks(json: found) {
                    if let failure, Date() >= deadline {
                        if patience > 0 { self.chats.gaveUp() }
                        throw failure
                    }
                    let next = try marksContent(marks, on: content, from: before)
                    do {
                        try await saveMarks(next, session: self.savedSession())
                        self.chats.lateSaves.saved(next)
                    } catch let error as MarksNotSaved where error.isForNow {
                        failure = error
                        if error.mayLand {
                            self.chats.lateSaves.unanswered(next, on: content)
                            self.watchLateSaves()
                        }
                        let left = max(0, deadline.timeIntervalSinceNow)
                        try await Task.sleep(for: .seconds(min(left, max(wait, error.retryAfter))))
                        wait = min(wait * 2, 4)
                        continue
                    }
                }
                self.chats.lateSaves.settled(found)
                self.chats.wrote(marks)
                self.notify(.rooms)
                return
            }
        }
    }

    /// Reads the marks every few seconds while a save that got no answer can still land, and puts right what
    /// it replaced. The reads are also how it knows what another device saved before that.
    private func watchLateSaves() {
        guard chats.lateSaves.startWatching() else { return }
        Task { [weak self, chats] in
            while chats.lateSaves.keepWatching() {
                try? await Task.sleep(for: .seconds(3))
                guard let self else { break }
                try? await chats.serially(\.savingMarks) {
                    _ = try chats.lateSaves.puttingRight(try await self.accountDataForChange(ChatMarks.type))
                }
                if chats.lateSaves.hasLanded { try? await self.changeMarks(patience: 0) { _ in } }
            }
        }
    }

    /// The time of the chat's newest message (or own join): what a later message is newer than.
    private func newestTimestamp(_ room: Room) async -> UInt64 {
        var newest: UInt64 = 0
        switch await room.latestEvent() {
        case .remote(let timestamp, _, _, _, _), .local(let timestamp, _, _, _, _): newest = timestamp
        case .none: newest = newestMessages.newest(room.id())?.timestamp ?? 0
        case .remoteInvite: break
        }
        // the open chat's timeline can be ahead of the room's latest event, which the sdk computes
        // after the same sync: a chat deleted right after a message came must hide that one too.
        if let live = readyTimeline(room.id()) {
            newest = max(newest, live.items.newestTime())
        }
        return newest
    }
}

extension RoomSummary {
    /// What the room list service knows of the chat's actions, with this device's own changes
    /// shown before the server confirms them.
    mutating func fillActions(_ info: RoomInfo, chats: ChatStates) {
        unreadMentions = Int(info.numUnreadMentions)
        isLowPriority = chats.value(.lowPriority, of: id, onServer: info.isLowPriority)
        isMarkedUnread = chats.value(.markedUnread, of: id, onServer: info.isMarkedUnread)
    }

    /// Leaves out of the unread counts what was read here and the store does not know yet. Once the newest message is known.
    mutating func fillReads(_ chats: ChatStates, receipt: String) {
        // an answer sent from here is newer too, and no news.
        (unreadCount, unreadMentions) = chats.unread(id, count: unreadCount, mentions: unreadMentions,
                                                     newest: lastIsOwn || lastMessage.isEmpty || lastMessage == "Message deleted" ? 0 : lastTimestamp, receipt: receipt)
        if isMarkedUnread, chats.hidesMark(id) { isMarkedUnread = false }
    }
}
#endif

extension RoomSummary {
    /// Archived until a newer message (a muted chat stays), deleted until a newer message.
    mutating func fillMarks(_ marks: ChatMarks) {
        isArchived = marks.archived[id].map { lastTimestamp <= $0 || (isMuted && !lastIsOwn) } ?? false
        isHidden = marks.hidden[id].map { lastTimestamp <= $0 } ?? false
    }
}

/// The chats this account archived or deleted, each with the time of its newest message then.
/// One global account data event (`type`) holds them: the sdk reads it from its store, and no
/// bridge reads it, so neither reaches the chat's network.
struct ChatMarks: Equatable, Sendable {
    static let type = "com.ramimaalouf.multiplexer.chats"

    var archived: [String: UInt64] = [:]
    var hidden: [String: UInt64] = [:]
    /// The time of each deleted chat's newest message at its delete, kept after it comes back:
    /// the chat shows only the messages after it.
    var cleared: [String: UInt64] = [:]
    /// The content's other keys, from a later version of the app, kept as they are.
    private var other: String = "{}"

    init(archived: [String: UInt64] = [:], hidden: [String: UInt64] = [:], cleared: [String: UInt64] = [:]) {
        self.archived = archived
        self.hidden = hidden
        self.cleared = cleared
    }

    /// From the event's content (`{"archived": {"<room id>": {"ts": <ms>}}, "hidden": {...},
    /// "cleared": {...}}`);
    /// empty for none.
    init(json: String?) {
        guard let data = json?.data(using: .utf8),
              var content = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return }
        func times(_ key: String) -> [String: UInt64] {
            ((content.removeValue(forKey: key) as? [String: Any]) ?? [:]).compactMapValues {
                (($0 as? [String: Any])?["ts"] as? NSNumber)?.uint64Value
            }
        }
        archived = times("archived")
        hidden = times("hidden")
        cleared = times("cleared")
        other = (try? JSONSerialization.data(withJSONObject: content)).flatMap { String(data: $0, encoding: .utf8) } ?? "{}"
    }

    func json() -> String {
        var content = (other.data(using: .utf8).flatMap { try? JSONSerialization.jsonObject(with: $0) } as? [String: Any]) ?? [:]
        content["archived"] = archived.mapValues { ["ts": $0] }
        content["hidden"] = hidden.mapValues { ["ts": $0] }
        content["cleared"] = cleared.mapValues { ["ts": $0] }
        let data = (try? JSONSerialization.data(withJSONObject: content, options: [.sortedKeys])) ?? Data("{}".utf8)
        return String(decoding: data, as: UTF8.self)
    }

    /// Apply marks after mute resolution and report whether archive cleanup is needed.
    func apply(to rooms: inout [RoomSummary]) -> Bool {
        var returned = false
        for i in rooms.indices {
            rooms[i].fillMarks(self)
            if archived[rooms[i].id] != nil && !rooms[i].isArchived && !rooms[i].isTimeUnresolved { returned = true }
        }
        return returned
    }

    /// Marks a chat, unless another device marked it at a newer message.
    mutating func mark(_ marks: WritableKeyPath<ChatMarks, [String: UInt64]>, _ roomId: String, _ time: UInt64) {
        self[keyPath: marks][roomId] = max(time, self[keyPath: marks][roomId] ?? 0)
    }

    /// Drops the marks of chats a newer message brought back (a muted chat's only by our own); a
    /// chat not in `rooms` keeps its mark. A delete's cut stays.
    mutating func dropReturned(_ rooms: [RoomSummary]) {
        for room in rooms where !room.isTimeUnresolved {
            if let ts = archived[room.id], !room.isMuted || room.lastIsOwn, room.lastTimestamp > ts { archived[room.id] = nil }
            if let ts = hidden[room.id], room.lastTimestamp > ts { hidden[room.id] = nil }
        }
    }

    static func == (a: ChatMarks, b: ChatMarks) -> Bool { a.archived == b.archived && a.hidden == b.hidden && a.cleared == b.cleared }
}

#if !MATRIX_CORE_PURE_TESTS
/// The server did not take the marks: `status` is its answer, nil when none came.
struct MarksNotSaved: Error {
    let status: Int?
    /// How long the server asks to wait, in seconds.
    var retryAfter: TimeInterval = 0

    /// Whether a later try can work. An expired token (401) is refreshed as the marks are read again.
    var isForNow: Bool { status.map { $0 >= 500 || $0 == 429 || $0 == 401 } ?? true }
    /// Whether the server can still take it: no answer came, or a proxy's, which can give up before the server.
    var mayLand: Bool { status.map { $0 > 500 } ?? true }
}

/// The event's content with `marks`, and a name of its own for this save: `LateSaves` knows it again by that.
func marksContent(_ marks: ChatMarks, on content: String?, from before: ChatMarks) throws -> String {
    var next = try LateSaves.object(applyingChange(from: LateSaves.object(before.json()), to: LateSaves.object(marks.json()),
                                                   on: LateSaves.object(content)))
    next[LateSaves.key] = UUID().uuidString
    return try LateSaves.json(next)
}

/// Writes the marks once. Not `saveAccountData`: the sdk repeats a failing request for minutes
/// (`NOTES.md`) and cannot be stopped, so an old copy could replace what another device saved since.
func saveMarks(_ content: String, session: SavedSession) async throws {
    guard let base = URL(string: session.homeserverUrl) else { throw URLError(.badURL) }
    var request = URLRequest(url: base.appendingPathComponent("_matrix/client/v3/user").appendingPathComponent(session.userId)
        .appendingPathComponent("account_data").appendingPathComponent(ChatMarks.type), timeoutInterval: 10)
    request.httpMethod = "PUT"
    request.setValue("Bearer \(session.accessToken)", forHTTPHeaderField: "Authorization")
    request.setValue("application/json", forHTTPHeaderField: "Content-Type")
    request.httpBody = Data(content.utf8)
    guard let (data, response) = try? await URLSession.shared.data(for: request) else { throw MarksNotSaved(status: nil) }
    let status = (response as? HTTPURLResponse)?.statusCode ?? 0
    let answer = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    // a page that is not the server's (a Wi-Fi's login page) saved nothing.
    guard status == 200, answer != nil else {
        throw MarksNotSaved(status: status, retryAfter: ((answer?["retry_after_ms"] as? NSNumber)?.doubleValue ?? 0) / 1000)
    }
}

/// Saves of the marks that got no answer. One can still land, and it holds all the marks as they were when it
/// was sent, so it replaces what this device or another saved since.
final class LateSaves: @unchecked Sendable {
    /// The content's key that names the save it came from; every version keeps the keys it does not know.
    static let key = "save"
    /// How long a save can still land.
    private static let patience: TimeInterval = 60
    private struct Save {
        let id: String, content: String, base: String?
        let until = Date().addingTimeInterval(LateSaves.patience)
        /// This device saved a change since, or found it saved: what this save asked for no longer counts.
        var isOld = false
    }

    private let lock = NSLock()
    private var saves: [Save] = []
    /// The marks as this device last read or saved them, without what a late save replaced.
    private var known: String?
    private var landed = false
    private var watching = false

    static func object(_ json: String?) throws -> [String: Any] { try object(JSONSerialization.jsonObject(with: Data((json ?? "{}").utf8))) }
    static func object(_ value: Any?) throws -> [String: Any] {
        guard let object = (value ?? [String: Any]()) as? [String: Any] else { throw CocoaError(.propertyListReadCorrupt) }
        return object
    }
    /// The content with each kind of mark, an empty one too, so that two contents' marks are put together.
    private static func whole(_ json: String?) throws -> [String: Any] {
        try object(json).merging(["archived": [String: Any](), "hidden": [String: Any](), "cleared": [String: Any]()]) { kept, _ in kept }
    }
    static func json(_ object: [String: Any]) throws -> String {
        String(decoding: try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys]), as: UTF8.self)
    }
    private static func id(_ content: String?) -> String? { (try? object(content))?[key] as? String }

    /// `asked`, the marks with what a late save asked for, but a mark that changed since the save's `base`
    /// stays: the save can only move it to a newer message.
    private static func keepingNewer(_ known: String?, than base: String?, in asked: [String: Any]) throws -> [String: Any] {
        let old = ChatMarks(json: base), now = ChatMarks(json: known), before = ChatMarks(json: try json(asked))
        var kept = before
        for marks in [\ChatMarks.archived, \.hidden, \.cleared] {
            for room in Set(old[keyPath: marks].keys).union(now[keyPath: marks].keys)
            where now[keyPath: marks][room] != old[keyPath: marks][room] {
                kept[keyPath: marks][room] = now[keyPath: marks][room].map { max($0, before[keyPath: marks][room] ?? 0) }
            }
        }
        return try object(applyingChange(from: object(before.json()), to: object(kept.json()), on: asked))
    }

    /// The marks a change starts from: `found` on the server or, when a late save landed there, those it
    /// replaced with what it asked for and what came on top of it.
    func puttingRight(_ found: String?) throws -> String? {
        try lock.withLock {
            saves.removeAll { $0.until < Date() }
            let id = Self.id(found)
            let late = saves.first { $0.id == id }
            landed = late != nil
            guard let late else { known = found; return found }
            var kept: Any? = try Self.whole(known)
            if !late.isOld {
                let asked = try applyingChange(from: Self.whole(late.base), to: Self.whole(late.content), on: kept)
                kept = try Self.keepingNewer(known, than: late.base, in: Self.object(asked))
            }
            kept = try applyingChange(from: Self.whole(late.content), to: Self.whole(found), on: kept)
            known = try Self.json(Self.object(kept))
            return known
        }
    }

    func unanswered(_ content: String, on base: String?) {
        lock.withLock { if let id = Self.id(content) { saves.append(Save(id: id, content: content, base: base)) } }
    }

    func saved(_ content: String) {
        lock.withLock {
            known = content
            for i in saves.indices { saves[i].isOld = true }
        }
    }

    /// The save that `found` came from has landed, and the marks are right again. This device's change is
    /// there, so its earlier tries ask for nothing more.
    func settled(_ found: String?) {
        lock.withLock {
            let id = Self.id(found)
            saves.removeAll { $0.id == id }
            for i in saves.indices { saves[i].isOld = true }
            landed = false
        }
    }

    var hasLanded: Bool { lock.withLock { landed } }
    func startWatching() -> Bool {
        lock.withLock {
            defer { watching = true }
            return !watching
        }
    }
    /// Whether a save can still land; when none can, the next one with no answer starts the watch again.
    func keepWatching() -> Bool {
        lock.withLock {
            watching = saves.contains { $0.until > Date() }
            return watching
        }
    }
}

/// A chat read on this device: what the store counted unread then, its newest message and the account's receipt.
struct ReadHere {
    let number: Int, unread: Int, mentions: Int, newest: UInt64, receipt: String
    var seen: Set<String> = []
    var arrivals: Set<String> = []
    var watch: ReadWatch?
    var since = Date()
    /// The server took the receipt.
    var isTaken = false

    /// What is unread of the store's counts beside what was read; nil once the store knows of the read.
    func left(count: Int, mentions: Int, newest: UInt64, receipt: String) -> (Int, Int)? {
        // the count went down, or the receipt moved and as many new messages came as were read.
        if count < unread || (receipt != self.receipt && (newest > self.newest || !arrivals.isEmpty)) { return nil }
        return (max(count - unread, arrivals.count), max(0, mentions - self.mentions))
    }

    static func isNewMessage(_ contentJson: String) -> Bool {
        guard let content = try? JSONSerialization.jsonObject(with: Data(contentJson.utf8)) as? [String: Any],
              !content.isEmpty else { return false }
        let relation = content["m.relates_to"] as? [String: Any]
        return relation?["rel_type"] as? String != "m.replace"
    }
}

final class ReadWatch: Sendable {
    private let cancel: @Sendable () -> Void
    init(_ cancel: @escaping @Sendable () -> Void) { self.cancel = cancel }
    deinit { cancel() }
}

/// What this device asked for and the server has not confirmed yet, so the list shows it at once.
final class ChatStates: @unchecked Sendable {
    enum Field: Hashable { case markedUnread, muted, lowPriority }

    /// An answer the server never gives (another device changed it back) is forgotten after this.
    private static let patience: TimeInterval = 30
    private let lock = NSLock()
    /// A change asked for here. The server can say the same before it is written, from an earlier change.
    private struct Asked {
        let number: Int, value: Bool
        var since = Date()
        var isWritten = false
        var isOld: Bool { Date().timeIntervalSince(since) > ChatStates.patience }
    }
    /// Each chat's changes, oldest first: the last one shows.
    private var expected: [Field: [String: [Asked]]] = [:]
    private var lastAsked = 0
    /// The marks this device last wrote, until the store has them.
    private var written: (marks: ChatMarks, since: Date)?
    /// The change of push rules under way: the next one waits for it.
    private var changing: Task<Void, Error>?
    /// The change of marks under way. Its own, so a mute the server does not answer holds up no archive.
    fileprivate var savingMarks: Task<Void, Error>?
    fileprivate let lateSaves = LateSaves()
    /// How long a change of the marks is tried again before it fails.
    static let savePatience: TimeInterval = 15
    private var gaveUpAt: Date?
    /// A change that drops the marks of chats that came back is under way.
    private var dropping = false
    /// The account's push rules (`MatrixAccount.notificationSettings`), made once.
    private var notificationSettings: Task<NotificationSettings, Never>?
    /// The chats read here whose receipts the store does not have yet, oldest first.
    private var reads: [String: [ReadHere]] = [:]
    /// The number of the last read, or of the last mark by hand, whichever came last; and each chat's last mark.
    private var lastRead = 0
    private var lastMark: [String: Int] = [:]
    fileprivate var flagWrites: [String: Task<Void, Error>] = [:]
    /// How long a read stands with no answer, and then with no sync that brings it back.
    var readPatience: TimeInterval = 30

    /// The value to show: as asked here, until the server says the same.
    func value(_ field: Field, of roomId: String, onServer: Bool) -> Bool {
        lock.withLock {
            guard var asked = expected[field]?[roomId] else { return onServer }
            asked.removeAll { $0.isWritten && $0.isOld }
            if let last = asked.last, last.isWritten, last.value == onServer { asked = [] }
            expected[field]?[roomId] = asked.isEmpty ? nil : asked
            return asked.last { !$0.isOld }?.value ?? onServer
        }
    }

    /// Records a change asked for here. Returns its number, for its answer.
    func expect(_ field: Field, _ roomId: String, _ value: Bool) -> Int { lock.withLock { ask(field, roomId, value) } }

    private func ask(_ field: Field, _ roomId: String, _ value: Bool) -> Int {
        lastAsked += 1
        expected[field, default: [:]][roomId, default: []].append(Asked(number: lastAsked, value: value))
        return lastAsked
    }

    /// The change is on its way: its patience starts now, not when it was asked for.
    func writing(_ field: Field, _ roomId: String, _ number: Int) { change(field, roomId, number) { $0.since = Date() } }
    func wrote(_ field: Field, _ roomId: String, _ number: Int) { change(field, roomId, number) { $0.isWritten = true } }

    private func change(_ field: Field, _ roomId: String, _ number: Int, _ change: (inout Asked) -> Void) {
        lock.withLock {
            guard let i = expected[field]?[roomId]?.firstIndex(where: { $0.number == number }) else { return }
            change(&expected[field]![roomId]![i])
        }
    }

    /// The server refused the change, or a newer one took its place.
    func forget(_ field: Field, _ roomId: String, _ number: Int) {
        lock.withLock { expected[field]?[roomId]?.removeAll { $0.number == number } }
    }

    /// The chat is read as it is now. Returns the read's number, for its answer.
    func startRead(_ roomId: String, unread: Int, mentions: Int, newest: UInt64, receipt: String, seen: Set<String> = []) -> Int {
        lock.withLock {
            lastRead += 1
            reads[roomId, default: []].append(ReadHere(number: lastRead, unread: unread, mentions: mentions, newest: newest, receipt: receipt, seen: seen))
            return lastRead
        }
    }

    func watchRead(_ number: Int, roomId: String, watch: ReadWatch) {
        lock.withLock {
            guard let i = reads[roomId]?.firstIndex(where: { $0.number == number }) else { return }
            reads[roomId]![i].watch = watch
        }
    }

    func recordArrival(_ eventId: String, at timestamp: UInt64, roomId: String, read number: Int) -> Bool {
        lock.withLock {
            guard !eventId.isEmpty, let i = reads[roomId]?.firstIndex(where: { $0.number == number }),
                  timestamp >= reads[roomId]![i].newest, !reads[roomId]![i].seen.contains(eventId) else { return false }
            return reads[roomId]![i].arrivals.insert(eventId).inserted
        }
    }

    func clearReads() { lock.withLock { reads.removeAll() } }

    func expireReads(_ roomId: String) -> Bool {
        lock.withLock {
            guard let pending = reads[roomId], !pending.isEmpty else { return false }
            let active = pending.filter { Date().timeIntervalSince($0.since) <= readPatience }
            reads[roomId] = active.isEmpty ? nil : active
            return active.count < pending.count
        }
    }

    /// The server refused the receipt: what it hid shows again.
    func refusedRead(_ number: Int, of roomId: String) {
        lock.withLock { reads[roomId]?.removeAll { $0.number == number } }
    }

    /// The server took the receipt: the read stands until a sync brings it back. False when the chat was
    /// marked unread by hand after it.
    func tookRead(_ number: Int, of roomId: String) -> Bool {
        lock.withLock {
            // none: the sync came before the answer.
            if let i = reads[roomId]?.firstIndex(where: { $0.number == number }) {
                (reads[roomId]![i].since, reads[roomId]![i].isTaken) = (Date(), true)
            }
            return number > lastMark[roomId] ?? 0
        }
    }

    /// Records a chat marked unread by hand, whose mark the reads under way leave, or its mark taken away. Returns
    /// the change's number; nil for a read (`afterRead`) older than the last mark.
    func askMark(_ roomId: String, _ unread: Bool, afterRead read: Int?) -> Int? {
        lock.withLock {
            if let read, read <= lastMark[roomId] ?? 0 { return nil }
            if unread {
                lastRead += 1
                lastMark[roomId] = lastRead
            }
            return ask(.markedUnread, roomId, unread)
        }
    }

    func canClearMark(_ number: Int, of roomId: String) -> Bool {
        lock.withLock { number > lastMark[roomId] ?? 0 }
    }

    func hasReads(_ roomId: String) -> Bool { lock.withLock { !(reads[roomId] ?? []).isEmpty } }
    /// A read on its way takes the mark set by hand before it.
    func hidesMark(_ roomId: String) -> Bool {
        lock.withLock { (reads[roomId] ?? []).contains { !$0.isTaken && $0.number > lastMark[roomId] ?? 0 } }
    }

    /// The store's counts without what was read here.
    func unread(_ roomId: String, count: Int, mentions: Int, newest: UInt64, receipt: String) -> (Int, Int) {
        lock.withLock {
            var left = (count, mentions)
            let active = (reads[roomId] ?? []).filter { read in
                guard Date().timeIntervalSince(read.since) <= readPatience,
                      let now = read.left(count: count, mentions: mentions, newest: newest, receipt: receipt) else { return false }
                left = (min(left.0, now.0), min(left.1, now.1))
                return true
            }
            reads[roomId] = active.isEmpty ? nil : active
            return left
        }
    }

    func marks(stored: ChatMarks) -> ChatMarks {
        lock.withLock {
            guard let written else { return stored }
            if written.marks == stored || Date().timeIntervalSince(written.since) > Self.patience {
                self.written = nil
                return stored
            }
            return written.marks
        }
    }

    /// True when no drop is under way, which the caller then starts.
    func startDropping() -> Bool {
        lock.withLock {
            if dropping { return false }
            dropping = true
            return true
        }
    }

    func doneDropping() { lock.withLock { dropping = false } }

    func wrote(_ marks: ChatMarks?) {
        lock.withLock { written = marks.map { ($0, Date()) } }
    }

    /// A change just used up its patience: those that waited behind it try once, so they do not each wait as long.
    var gaveUpJustNow: Bool { lock.withLock { gaveUpAt.map { Date().timeIntervalSince($0) < 3 } ?? false } }
    func gaveUp() { lock.withLock { gaveUpAt = Date() } }

    func settings(_ make: @escaping @Sendable () async -> NotificationSettings) async -> NotificationSettings {
        let task: Task<NotificationSettings, Never> = lock.withLock {
            if let made = notificationSettings { return made }
            let making = Task { await make() }
            notificationSettings = making
            return making
        }
        return await task.value
    }

    func serially(_ queue: ReferenceWritableKeyPath<ChatStates, Task<Void, Error>?> = \.changing,
                  _ work: @escaping @Sendable () async throws -> Void) async throws {
        let task: Task<Void, Error> = lock.withLock {
            let before = self[keyPath: queue]
            let next = Task {
                _ = try? await before?.value
                try await work()
            }
            self[keyPath: queue] = next
            return next
        }
        defer { lock.withLock { if self[keyPath: queue] == task { self[keyPath: queue] = nil } } }
        try await task.value
    }
}

/// Tells the list when the account's push rules change.
private final class SettingsChanged: NotificationSettingsDelegate, @unchecked Sendable {
    private let changed: @Sendable () -> Void

    init(_ changed: @escaping @Sendable () -> Void) { self.changed = changed }

    func settingsDidChange() { changed() }
}
#endif
