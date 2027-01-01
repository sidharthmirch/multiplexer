@testable import MatrixCore
import MatrixRustSDK
import XCTest

/// A change of account data keeps what other devices saved since the last sync. The account's own change
/// functions, on an account whose store is behind a fake server: nothing leaves the machine.
final class AccountDataChangeTests: XCTestCase {
    /// One account data event: how to write it with some entries, read its entries, and add one
    /// through the account's own change.
    private struct Value {
        var type: String
        var json: ([String]) -> String
        var entries: (String?) -> Set<String>
        var add: (MatrixAccount, String) async throws -> Void
    }

    private static func saved(_ id: String) -> SavedBookmark {
        SavedBookmark(roomId: "!r", eventId: id, sender: "@b:x", senderName: "B", body: "", kind: .text, fileName: "", timestamp: 1, savedAt: 2)
    }
    private static func merge(_ id: String) -> ChatMerge { ChatMerge(id: id, name: id, rooms: ["!a" + id, "!b" + id], defaultRoom: "!a" + id) }
    private static func reminder(_ id: String) -> Reminder { Reminder(roomId: id, at: 2, setAt: 1) }
    private static func names(_ type: String, _ states: @escaping (MatrixAccount) -> ChatInfoStates) -> Value {
        Value(type: type, json: { CustomNames.json(Dictionary(uniqueKeysWithValues: $0.map { ($0, "Name") })) },
              entries: { Set(CustomNames.names(json: $0).keys) },
              add: { try await $0.writeName(roomId: $1, key: $1, name: "Name", type: type, states: states($0)) })
    }
    private static func scopes(_ ids: [String], _ field: String, _ value: String) -> String {
        ids.reduce("{}") { json, id in try! ScopeSettings(json: json).changing(kind: "network", id: id, field: field, value: value) }
    }
    private static func scopeIds(_ json: String?) -> Set<String> {
        let root = try! JSONSerialization.jsonObject(with: Data((json ?? "{}").utf8)) as! [String: Any]
        return Set((root["network"] as? [String: Any] ?? [:]).keys)
    }

    private static let values: [String: Value] = [
        "bookmarks": Value(type: Bookmarks.type, json: { ids in var list = Bookmarks(); list.items = ids.map(saved); return list.json() },
                           entries: { Set(Bookmarks(json: $0).items.map(\.eventId)) },
                           add: { account, id in try await account.changeBookmarks { $0.items.insert(saved(id), at: 0) } }),
        "marks": Value(type: ChatMarks.type, json: { ChatMarks(archived: Dictionary(uniqueKeysWithValues: $0.map { ($0, 1) })).json() },
                       entries: { Set(ChatMarks(json: $0).archived.keys) },
                       add: { account, id in try await account.changeMarks { $0.archived[id] = 1 } }),
        "names": names(CustomNames.type) { $0.infoStates },
        "numbers": names(ChatNumbers.type) { $0.numberStates },
        "reminders": Value(type: ReminderStore.type, json: { ReminderStore.json(Dictionary(uniqueKeysWithValues: $0.map { ($0, reminder($0)) })) },
                           entries: { Set(ReminderStore.reminders(json: $0).keys) },
                           add: { account, id in try await account.changeReminders { $0[id] = reminder(id) } }),
        "merges": Value(type: MergeStore.type, json: { MergeStore.json($0.map(merge)) },
                        entries: { Set(MergeStore.merges(json: $0).map(\.id)) },
                        add: { account, id in try await account.changeMerges { $0.append(merge(id)) } }),
        "emojis": Value(type: MatrixAccount.recentEmojiType,
                        json: { ids in var uses = EmojiUses(); ids.forEach { uses.add($0) }; return uses.json() },
                        entries: { Set(EmojiUses(json: $0).frequent(limit: 100)) },
                        add: { account, id in try await account.changeEmojiUses { $0.add(id) } }),
        "scopes": Value(type: ScopeSettings.type, json: { scopes($0, "inbox", "none") }, entries: scopeIds,
                        add: { try await $0.setScope(kind: "network", id: $1, field: "inbox", value: "none") }),
    ]

    private var server: FakeHomeserverState { .shared }
    private var client: FakeClient!
    private var account: MatrixAccount!

    override class func setUp() { URLProtocol.registerClass(FakeHomeserver.self) }
    override class func tearDown() { URLProtocol.unregisterClass(FakeHomeserver.self) }

    override func setUp() async throws {
        server.reset()
        client = FakeClient()
        client.services = [FakeSyncService(.ready)]
        account = try fakeAccount(client, in: self)
    }

    override func tearDown() async throws {
        try? await account.signOut()
        (account, client) = (nil, nil)
        server.reset()
    }

    private func check(_ what: String, _ type: String, _ entries: (String?) -> Set<String>, _ wanted: Set<String>,
                       file: StaticString = #filePath, line: UInt = #line) {
        let gone = wanted.subtracting(entries(server.events[type]))
        XCTAssert(gone.isEmpty, what + " lost " + gone.sorted().joined(separator: ","), file: file, line: line)
    }

    private func firstAndNextChange(_ name: String) async throws {
        let value = Self.values[name]!
        // the store is behind: another device has added since its last sync.
        client.store[value.type] = value.json(["old"])
        server.events[value.type] = value.json(["old", "other"])
        try await value.add(account, "mine")
        check("the first change", value.type, value.entries, ["old", "other", "mine"])
        // and adds again right after this device's own write.
        server.events[value.type] = value.json(value.entries(server.events[value.type]).sorted() + ["late"])
        try await value.add(account, "next")
        check("the next change", value.type, value.entries, ["old", "other", "mine", "late", "next"])
        // a server that cannot be read gets no write.
        server.down = true
        let before = server.events[value.type]
        do { try await value.add(account, "offline"); XCTFail("a change with no server read did not fail") } catch {}
        XCTAssertEqual(server.events[value.type], before, "a change with no server read was written")
    }

    func testBookmarks() async throws { try await firstAndNextChange("bookmarks") }
    func testMarks() async throws { try await firstAndNextChange("marks") }
    func testNames() async throws { try await firstAndNextChange("names") }
    func testNumbers() async throws { try await firstAndNextChange("numbers") }
    func testReminders() async throws { try await firstAndNextChange("reminders") }
    func testMerges() async throws { try await firstAndNextChange("merges") }
    func testEmojis() async throws { try await firstAndNextChange("emojis") }
    func testScopes() async throws { try await firstAndNextChange("scopes") }

    func testNumberVisibilityRetriesAtomicallyAndKeepsConcurrentScopeEdits() async throws {
        let server = FakeHomeserverState.shared
        server.reset()
        defer { server.reset() }
        let client = FakeClient()
        client.knownRooms = [NumberScopeRoom("!a:x"), NumberScopeRoom("!b:x")]
        let account = try fakeAccount(client, in: self)
        let known = expectation(description: "two confirmed direct-room receivers")
        account.roomKinds.ask(["!a:x", "!b:x"], receivers: ["!a:x", "!b:x"], fetchAll: { _ in
            ["!a:x": BridgedChat(kind: .direct, receiver: "15550101", limits: RoomLimits()),
             "!b:x": BridgedChat(kind: .direct, receiver: "15550102", limits: RoomLimits())]
        }, fetch: { _ in nil }, done: { known.fulfill() })
        await fulfillment(of: [known], timeout: 2)
        _ = try await account.storedRooms()
        let ids = try await account.whatsAppLines().lines.map(\.id)
        XCTAssertEqual(ids.count, 2)
        let original = #"{"number":{"whatsapp:15550101":{"mute":"muted","next":3}}}"#
        server.events[ScopeSettings.type] = original
        for invalid in [ids + ["stale"], ids] {
            server.down = invalid == ids
            do {
                try await account.setNumberVisibility(lineIds: invalid, hidden: true, includePinned: true)
                XCTFail("invalid or offline write succeeded")
            } catch {}
            XCTAssertEqual(server.events[ScopeSettings.type], original)
        }
        server.down = false
        client.writeDelay = 20_000_000
        async let hide: Void = account.setNumberVisibility(lineIds: ids + ids, hidden: true, includePinned: false)
        async let edit: Void = account.setScope(kind: "network", id: "signal", field: "inbox", value: "dms")
        _ = try await (hide, edit)
        let final = try XCTUnwrap(server.events[ScopeSettings.type])
        XCTAssertEqual(final, #"{"network":{"signal":{"inbox":"dms"}},"number":{"whatsapp:15550101":{"inbox":"none","mute":"muted","next":3},"whatsapp:15550102":{"inbox":"none"}}}"#)
    }

    private static func unmuteRules() throws -> String {
        let rules = ["!a", "!b"].map { room in
            ["rule_id": GroupMute.unmutePrefix + room, "enabled": true, "actions": [],
             "conditions": [GroupMute.roomMatch(room)]] as [String: Any]
        }
        let data = try JSONSerialization.data(withJSONObject: ["global": ["override": rules, "room": []]])
        return String(decoding: data, as: UTF8.self)
    }

    func testOrdinaryMuteNeedsNoPushRules() async throws {
        // synced rules with only another chat's exception: the server's rules are not asked for.
        client.store["m.push_rules"] = String(decoding: try JSONSerialization.data(withJSONObject: ["global": ["override": [
            ["rule_id": GroupMute.unmutePrefix + "!b", "enabled": true, "actions": [], "conditions": [GroupMute.roomMatch("!b")]] as [String: Any],
        ], "room": []]]), as: UTF8.self)
        try await account.startSync(timeout: 1)
        server.down = true
        try await account.mute(roomId: "!a")
        XCTAssert(server.reads == 0 && server.muted == ["!a"], "ordinary mute needed push rules or skipped the SDK")
    }

    private func muteRemovesJustItsOwnException(_ synced: Bool = true, _ arrange: () async throws -> Void) async throws {
        let id = GroupMute.unmutePrefix + "!a"
        server.events["pushrules"] = try Self.unmuteRules()
        server.events[id] = "{}"
        try await arrange()
        if synced { try await account.startSync(timeout: 1) }
        try await account.mute(roomId: "!a")
        XCTAssertEqual(server.deleted, [id], "mute failed to remove just its own exception")
        XCTAssertEqual(server.muted, ["!a"])
    }

    func testMuteWithAnActiveGroupMute() async throws {
        try await muteRemovesJustItsOwnException { client.store[ScopeSettings.type] = Self.scopes(["net"], "mute", "muted") }
    }

    func testMuteAfterAFailedReset() async throws {
        try await muteRemovesJustItsOwnException {
            try? await account.groupMuteSync.reconcile(reset: true) { throw URLError(.timedOut) }
        }
    }

    func testMuteWithALeftoverException() async throws {
        try await muteRemovesJustItsOwnException { client.store["m.push_rules"] = server.events["pushrules"] }
    }

    // no rules stored yet: only the server knows of the exception.
    func testMuteWithNoStoredRules() async throws {
        try await muteRemovesJustItsOwnException {}
    }

    // the stored rules are an earlier launch's, from before the exception.
    func testMuteBeforeTheSyncAnswers() async throws {
        try await muteRemovesJustItsOwnException(false) {
            client.store["m.push_rules"] = #"{"global": {"override": [], "room": []}}"#
        }
    }

    // the list still shows a bookmark another device removed: removing it updates the list.
    func testARemovedBookmarkIsNotShown() async throws {
        client.store[Bookmarks.type] = Self.values["bookmarks"]!.json(["old"])
        server.events[Bookmarks.type] = Self.values["bookmarks"]!.json([])
        try await account.removeBookmark(roomId: "!r", eventId: "old")
        let shown = account.bookmarkStates.value(stored: Bookmarks(json: client.store[Bookmarks.type]))
        XCTAssert(shown.items.isEmpty, "a removed bookmark still shows")
    }

    // another device already did it, and this one's store does not know: the list takes the server's.
    func testWhatAnotherDeviceDidIsTaken() async throws {
        for name in ["marks", "reminders", "merges", "scopes"] {
            let value = Self.values[name]!
            client.store[value.type] = name == "scopes" ? Self.scopes(["old"], "mute", "muted") : value.json(["old"])
            server.events[value.type] = value.json([])
        }
        try await account.changeMarks { $0.archived["old"] = nil }
        try await account.changeReminders { $0["old"] = nil }
        try await account.changeMerges { $0.removeAll { $0.id == "old" } }
        try await account.clearGroupMutes()
        let store = client.store
        XCTAssert(account.chats.marks(stored: ChatMarks(json: store[ChatMarks.type])).archived.isEmpty, "an unarchived chat still shows archived")
        let reminders = await account.reminders()
        XCTAssert(reminders.isEmpty, "a cleared reminder still shows")
        XCTAssert(account.mergeStates.merges(stored: MergeStore.merges(json: store[MergeStore.type])).isEmpty, "a merge taken apart still shows")
        XCTAssertFalse(try account.scopeStates.value(stored: ScopeSettings(json: store[ScopeSettings.type])).hasMutes, "a group mute reset still mutes")
    }

    // a chat just added to a space, which no group mute follows: a failed read must not say it was not.
    func testASavedSpaceChangeNeedsNoRead() async throws {
        client.store[ScopeSettings.type] = Self.scopes(["old"], "mute", "muted")
        server.down = true
        try await account.refreshGroupMutes(kind: "space")
    }

    // three changes at one moment, the first held by the server's rate limit.
    func testChangesAtOneMomentAreAllKept() async throws {
        for (name, value) in Self.values {
            server.events[value.type] = value.json(["old"])
            client.writeDelay = 100_000_000
            let account = account!
            async let first: Void = value.add(account, "1")
            async let second: Void = value.add(account, "2")
            async let third: Void = value.add(account, "3")
            _ = try await (first, second, third)
            check(name, value.type, value.entries, ["old", "1", "2", "3"])
        }
    }

    // another device took the chat out of the archive: unmuting it here does not put it back.
    func testUnmuteKeepsTheArchiveAsTheServerHasIt() async throws {
        let marks = Self.values["marks"]!
        client.store[marks.type] = marks.json(["old", "kept"])
        server.events[marks.type] = marks.json(["kept"])
        try await account.unmute(roomId: "old")
        XCTAssertEqual(marks.entries(server.events[marks.type]), ["kept"], "an unmute archived the chat again")
        // an archived one stays archived through the messages that came while it was muted.
        try await account.unmute(roomId: "kept")
        XCTAssertEqual(ChatMarks(json: server.events[marks.type]).archived["kept"], 9, "an unmute left an old archive mark")
    }

    // a reminder answered here that another device already cleared: every refresh of the list finds it.
    func testAnAnsweredReminderIsAskedOnce() async throws {
        client.store[ReminderStore.type] = Self.values["reminders"]!.json(["old"])
        server.events[ReminderStore.type] = Self.values["reminders"]!.json([])
        for _ in 0..<20 {
            var rooms = [RoomSummary(id: "old", name: "", isDirect: true, lastMessage: "", lastSenderName: "", lastIsOwn: true, lastTimestamp: 5)]
            await account.fillReminders(&rooms)
            XCTAssertNil(rooms[0].reminderAt, "an answered reminder shows")
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        try await Task.sleep(nanoseconds: 200_000_000)
        XCTAssertEqual(server.reads, 1, "20 refreshes read the server again")
    }

    // another device changes while a mute reads the push rules and rooms.
    func testAMuteKeepsAScopeSavedMeanwhile() async throws {
        let type = ScopeSettings.type
        server.events[type] = Self.scopes(["old"], "mute", "muted")
        server.readingPushRules = { [server] in server.events[type] = Self.scopes(["old", "other"], "mute", "muted") }
        try await account.setScope(kind: "network", id: "mine", field: "mute", value: "muted")
        check("a mute", type, Self.scopeIds, ["old", "other", "mine"])
    }

    // or while it lists the rooms, which follows its read of the event.
    func testAMuteKeepsAScopeSavedWhileTheRoomsAreRead() async throws {
        let type = ScopeSettings.type
        server.events[type] = Self.scopes(["old"], "mute", "muted")
        client.listingRooms = { [server] in server.events[type] = Self.scopes(["old", "other"], "mute", "muted") }
        try await account.setScope(kind: "network", id: "mine", field: "mute", value: "muted")
        check("a mute", type, Self.scopeIds, ["old", "other", "mine"])
    }

    // another device archives while the marks' change reads the rooms.
    func testAnArchiveKeepsOneMadeWhileTheRoomsAreRead() async throws {
        let value = Self.values["marks"]!
        server.events[value.type] = value.json(["old"])
        client.listingRooms = { [server] in server.events[value.type] = value.json(["old", "other"]) }
        try await value.add(account, "mine")
        check("an archive", value.type, value.entries, ["old", "other", "mine"])
    }

    func testAChangeWithAnExpiredToken() async throws {
        let value = Self.values["reminders"]!
        server.events[value.type] = value.json(["old"])
        server.token = "refreshed"
        try await value.add(account, "mine")
        check("a change with an expired token", value.type, value.entries, ["old", "mine"])
    }

    func testForeignAnswersReplaceNothing() async throws {
        for (name, value) in Self.values {
            let kept = value.json(["old"])
            server.events[value.type] = kept
            for answer in [(200, "<html>Sign in to this Wi-Fi</html>"), (200, ""), (200, "[]"), (404, "<html>Not found</html>"),
                           (404, #"{"errcode": "M_UNRECOGNIZED"}"#)] {
                server.foreign = answer
                do { try await value.add(account, "mine"); XCTFail("\(name): \(answer) did not fail") } catch {}
                XCTAssertEqual(server.events[value.type], kept, "\(name): \(answer) replaced the event")
            }
            // no event yet, and one that is empty.
            server.foreign = nil
            for none in [nil, "{}"] {
                server.events[value.type] = none
                try await value.add(account, "mine")
                check("\(name): the first change of all", value.type, value.entries, ["mine"])
            }
        }
    }

    // what a newer version of the app adds, beside and in the entries, stays.
    func testWhatANewerVersionAddsStays() async throws {
        func object(_ json: String?) -> [String: Any] { try! JSONSerialization.jsonObject(with: Data(json!.utf8)) as! [String: Any] }
        func text(_ object: [String: Any]) -> String { String(decoding: try! JSONSerialization.data(withJSONObject: object), as: UTF8.self) }
        for (name, value) in Self.values {
            var content = object(value.json(["old"]))
            content["later"] = ["key": 1]
            for (key, entries) in content where key != "later" {
                if var list = entries as? [[String: Any]] {
                    for i in list.indices { list[i]["later"] = 1 }
                    content[key] = list
                } else if var map = entries as? [String: Any] {
                    for (id, entry) in map { if var entry = entry as? [String: Any] { entry["later"] = 1; map[id] = entry } }
                    // an entry of a kind this version cannot read.
                    if name != "scopes" { map["unread"] = ["kind": "later"] }
                    content[key] = map
                }
            }
            server.events[value.type] = text(content)
            try await value.add(account, "mine")
            check(name, value.type, value.entries, ["old", "mine"])
            let after = object(server.events[value.type])
            XCTAssertNotNil(after["later"], "\(name) lost a newer key")
            for (key, entries) in content where key != "later" {
                for (id, entry) in entries as? [String: Any] ?? [:] {
                    XCTAssertEqual((after[key] as! [String: Any])[id] as? NSObject, entry as? NSObject, "\(name) lost a newer \(id)")
                }
                for entry in entries as? [[String: Any]] ?? [] {
                    XCTAssert((after[key] as! [NSObject]).contains(entry as NSObject), "\(name) lost a newer entry's key")
                }
            }
            // entries kept in a way this version cannot read: the change fails.
            for later: Any in ["v2", [["v2": 1]]] {
                let kept = text(Dictionary(uniqueKeysWithValues: content.map { ($0.key, $0.key == "later" ? $0.value : later) }))
                if later is [Any], !(content.values.contains { $0 is [Any] }) { continue }
                server.events[value.type] = kept
                do { try await value.add(account, "mine") } catch {}
                if name != "scopes" { XCTAssertEqual(server.events[value.type], kept, "\(name) replaced entries it cannot read") }
            }
        }
        // a changed merge keeps its newer keys, and removing what is there still works.
        server.events[MergeStore.type] = #"{"merges": [{"id": "a", "name": "", "rooms": ["!1", "!2"], "default": "!1", "later": 1}, {"id": "b", "name": "", "rooms": ["!3", "!4"], "default": "!3"}]}"#
        try await account.changeMerges { $0[0].defaultRoom = "!2"; $0.remove(at: 1) }
        let merges = object(server.events[MergeStore.type])["merges"] as! [[String: Any]]
        XCTAssert(merges.count == 1 && merges[0]["default"] as? String == "!2" && merges[0]["later"] != nil, "a changed merge: \(merges)")
        server.events[ReminderStore.type] = Self.values["reminders"]!.json(["old", "other"])
        try await account.changeReminders { $0["old"] = nil }
        XCTAssertEqual(Self.values["reminders"]!.entries(server.events[ReminderStore.type]), ["other"], "a cleared reminder stayed")
    }

    func testClearingMutesKeepsOtherScopes() async throws {
        let type = ScopeSettings.type
        client.store[type] = Self.scopes(["old"], "mute", "muted")
        server.events[type] = Self.scopes(["old", "other"], "mute", "muted")
        try await account.clearGroupMutes()
        check("clearing mutes", type, Self.scopeIds, ["old", "other"])
    }
}

private final class NumberScopeRoom: FakeRoom, @unchecked Sendable {
    override func roomInfo() async throws -> RoomInfo {
        var info = fakeRoomInfo(roomId)
        info.serviceMembers = ["@whatsappbot:home.test"]
        return info
    }
}
