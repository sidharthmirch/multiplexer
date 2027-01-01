@testable import MatrixCore
import XCTest

final class GroupMuteTests: XCTestCase {
    typealias G = GroupMute
    private let user = "@me:example.org"
    private let id = "!a:example.org"
    private var room: RoomSummary {
        var chat = RoomSummary(id: id, name: id, isDirect: true, lastMessage: "", lastSenderName: "",
                               lastIsOwn: false, lastTimestamp: 0)
        chat.network = "whatsapp"
        chat.isOneToOne = true
        chat.receiver = "123"
        return chat
    }

    private func desired(_ json: String, _ current: G.Snapshot = .init()) throws -> G.Desired {
        G.desired([room], settings: try ScopeSettings(json: json),
                  labels: [ChatLabel(id: "work", name: "Work", roomIds: [id])],
                  spaces: [id: ["home"]], user: user, current: current)
    }

    func testTiersAndBridgeRoomMute() throws {
        let tie = """
        {"network":{"whatsapp":{"mute":"muted"}},"label":{"work":{"mute":"muted"}},
         "space":{"home":{"mute":"unmuted"}}}
        """
        let choice = try desired(tie)
        XCTAssertTrue(choice.muted.isEmpty)
        XCTAssertEqual(choice.notifications.first?.count, 5)
        XCTAssertEqual(choice.networks.count, 4)
        let number = try ScopeSettings(json: tie).changing(kind: "number", id: "whatsapp:123", field: "mute", value: "muted")
        XCTAssertEqual(try desired(number).muted, [id])
        var current = try G.Snapshot(data: Data("""
        {"global":{"override":[],"room":[{"rule_id":"!a:example.org","enabled":true,"actions":[]}]}}
        """.utf8))
        XCTAssertEqual(try desired(tie, current).muted, [id])
        XCTAssertTrue(try desired(tie, current).rooms.isEmpty)
        current.rooms[id] = .unmuted
        XCTAssertTrue(try desired(number, current).muted.isEmpty)
        current.overrides = [G.explicitUnmute(id)]
        current.rooms = [:]
        XCTAssertTrue(try desired(number, current).muted.isEmpty)
    }

    func testInheritAndClearKeepOtherFields() throws {
        let settings = try ScopeSettings(json: """
        {"number":{"a":{"inbox":"none"}},"label":{"work":{"inbox":"dms","color":"red","mute":"muted"}},"future":42}
        """)
        let json = try settings.changing(kind: "label", id: "work", field: "mute", value: nil)
        XCTAssertEqual(json, try settings.clearingMutes())
        XCTAssertEqual(json, #"{"future":42,"label":{"work":{"color":"red","inbox":"dms"}},"number":{"a":{"inbox":"none"}}}"#)
    }

    func testOversizedMuteBatchIsRefusedBeforeSavingOrWritingRules() async throws {
        let settings = try ScopeSettings(json: #"{"label":{"work":{"mute":"muted"}}}"#)
        func plan(_ count: Int) -> [G.Operation] {
            let rooms = (0..<count).map { index in
                RoomSummary(id: "!work\(index):example.org", name: "Work", isDirect: false,
                            lastMessage: "", lastSenderName: "", lastIsOwn: false, lastTimestamp: 0)
            }
            let labels = [ChatLabel(id: "work", name: "Work", roomIds: rooms.map(\.id))]
            return G.plan(G.desired(rooms, settings: settings, labels: labels, spaces: [:], user: user, current: .init()),
                          current: defaults)
        }
        let sync = GroupMuteSync()
        let oversized = plan(200)
        XCTAssertEqual(oversized.count, 404)
        do {
            try await sync.apply(oversized, beforeWrites: { XCTFail("Scope choice must not be saved") }) { _ in
                XCTFail("No rules should be written")
            }
            XCTFail("Expected the batch to be refused")
        } catch let error as GroupMuteBatchLimit {
            XCTAssertEqual(error.writes, oversized.count)
            XCTAssertTrue(error.localizedDescription.contains("204"))
        }

        let allowed = plan(100)
        XCTAssertEqual(allowed.count, 204)
        let saved = Locked(false)
        let written = Locked<[G.Operation]>([])
        try await sync.apply(allowed, beforeWrites: { saved.set(true) }) { operation in
            XCTAssertTrue(saved.value)
            written.change { $0.append(operation) }
        }
        // pairs overlap, so they can land in any order.
        XCTAssertEqual(written.value.count, allowed.count)
        let landed = try applying(written.value, to: defaults), planned = try applying(allowed, to: defaults)
        XCTAssertEqual(landed.count, planned.count)
        XCTAssertTrue(planned.allSatisfy(landed.contains))

        let legacyRules = try applying(oversized, to: defaults)
        let cleanup = G.clearGroupMutes(legacyRules)
        XCTAssertGreaterThan(cleanup.count, 204)
        written.set([])
        try await sync.apply(cleanup) { operation in written.change { $0.append(operation) } }
        XCTAssertEqual(written.value, cleanup)
    }

    private func applying(_ ops: [G.Operation], to original: [G.Rule]) throws -> [G.Rule] {
        var rules = original
        for op in ops {
            switch op {
            case .put(var rule, let position):
                let old = rules.first { $0.id == rule.id }
                rules.removeAll { $0.id == rule.id }
                rule.enabled = old?.enabled ?? true
                let index: Int
                switch position {
                case .top:
                    XCTAssertTrue(rules.allSatisfy(\.isDefault))
                    index = rules.first?.id == ".m.rule.master" ? 1 : 0
                case .after(let id) where id.hasPrefix("."), .before(let id) where id.hasPrefix("."):
                    throw URLError(.badServerResponse)
                case .after(let id): index = try XCTUnwrap(rules.firstIndex { $0.id == id }) + 1
                case .before(let id): index = try XCTUnwrap(rules.firstIndex { $0.id == id })
                }
                rules.insert(rule, at: index)
            case .enable(let id, let flag):
                let index = try XCTUnwrap(rules.firstIndex { $0.id == id })
                rules[index].enabled = flag
            case .delete(let id): rules.removeAll { $0.id == id }
            }
        }
        return rules
    }

    func testDisabledAnchorsMentionsAndRecovery() throws {
        let target = try desired(#"{"network":{"signal":{"mute":"muted"}},"label":{"work":{"mute":"muted"}}}"#)
        let initial = [G.Rule("other", [], []), G.Rule("bridge", [], []), G.Rule(".m.rule.message", [], ["notify"])]
        let plan = G.plan(target, current: initial)
        let final = try applying(plan, to: initial)
        XCTAssertEqual(final.map(\.id), [initial[0].id, "bridge", G.anchor, G.prefix + "mention." + id,
                                        G.prefix + "room." + id, G.netAnchor, G.prefix + "net.mention.signal",
                                        G.prefix + "net.signal", ".m.rule.message"])
        XCTAssertFalse(final[2].enabled)
        XCTAssertFalse(final[5].enabled)
        for i in [3, 6] {
            let actions = try XCTUnwrap(final[i].body["actions"] as? [G.Object])
            XCTAssertEqual(actions.count, 1)
            XCTAssertEqual(actions.first?["set_tweak"] as? String, "highlight")
            let conditions = try XCTUnwrap(final[i].body["conditions"] as? [G.Object])
            XCTAssertEqual(conditions.last?["value"] as? String, user)
            XCTAssertEqual(final[i + 1].body["actions"] as? [String], [])
        }
        XCTAssertTrue(G.plan(target, current: final).isEmpty)
        for n in plan.indices {
            let partial = try applying(Array(plan.prefix(n)), to: initial)
            XCTAssertEqual(try applying(G.plan(target, current: partial), to: partial), final)
        }
        var reversed = final
        reversed.swapAt(3, 4)
        XCTAssertEqual(try applying(G.plan(target, current: reversed), to: reversed), final)
        XCTAssertEqual(try applying(G.clearGroupMutes(final), to: final), initial)
    }

    private var defaults: [G.Rule] {
        [G.Rule(".m.rule.master", [], [], enabled: false), G.Rule(".m.rule.message", [], ["notify"])]
    }

    func testWhatsAppChannelSenderUpgradesExistingNetworkMute() throws {
        let target = try desired(#"{"network":{"whatsapp":{"mute":"muted"}}}"#)
        var old = target
        old.networks = old.networks.filter { $0.id.hasSuffix(".whatsapp") }
        let existing = try applying(G.plan(old, current: defaults), to: defaults)
        let upgrade = G.plan(target, current: existing, allowDeletes: false)
        XCTAssertEqual(upgrade.count, 2)
        let rules = try applying(upgrade, to: existing)
        let bot = rules.filter { rule in
            let sender = (rule.body["conditions"] as? [G.Object])?.first
            return sender?["key"] as? String == "sender" && sender?["pattern"] as? String == "@whatsappbot:example.org"
        }
        XCTAssertEqual(bot.map { ($0.body["conditions"] as? [G.Object])?.count }, [2, 1])
        XCTAssertEqual(bot.last?.body["actions"] as? [String], [])
        XCTAssertTrue(G.plan(target, current: rules).isEmpty)
        XCTAssertEqual(try applying(G.plan(.init(), current: rules), to: rules), defaults)
    }

    func testWhatsAppMuteKeepsTheBridgeBotsOwnChatLoud() throws {
        let settings = try ScopeSettings(json: #"{"network":{"whatsapp":{"mute":"muted"}}}"#)
        var management = room
        management.receiver = ""
        management.counterpart = "@whatsappbot:example.org"
        func choice(_ settings: ScopeSettings, _ current: G.Snapshot = .init()) -> G.Desired {
            G.desired([management], settings: settings, labels: [], spaces: [id: ["home"]], user: user, current: current)
        }
        let loud = choice(settings)
        XCTAssertTrue(loud.muted.isEmpty)
        let rules = try applying(G.plan(loud, current: defaults), to: defaults)
        let allowed = try XCTUnwrap(rules.firstIndex { $0.id == G.prefix + "allow.message." + id })
        XCTAssertEqual(rules[allowed].body["actions"] as? NSArray, ["notify"] + [["set_tweak": "sound", "value": "default"]] as NSArray)
        XCTAssertLessThan(allowed, try XCTUnwrap(rules.firstIndex { $0.id == G.prefix + "net.whatsappbot" }))
        // Muting the chat itself, or a space that holds it, still wins.
        var muted = G.Snapshot()
        muted.rooms[id] = .muted
        XCTAssertEqual(choice(settings, muted).muted, [id])
        let space = try ScopeSettings(json: #"{"network":{"whatsapp":{"mute":"muted"}},"space":{"home":{"mute":"muted"}}}"#)
        XCTAssertEqual(choice(space).muted, [id])
        XCTAssertTrue(choice(space).notifications.isEmpty)
    }

    func testUpgradeLiftsAMergedMembersStaleMuteInBackground() throws {
        // Older versions gave every room of a merge the mute of one of them.
        func mute(_ room: String) -> [G.Rule] {
            [G.Rule(G.prefix + "mention." + room, [G.roomMatch(room)], []), G.Rule(G.prefix + "room." + room, [G.roomMatch(room)], [])]
        }
        var old = G.Desired()
        old.rooms = mute("!a") + mute("!b") + mute("!unloaded")
        let before = try applying(G.plan(old, current: defaults), to: defaults)
        var target = G.Desired()
        target.rooms = mute("!a")
        func chat(_ id: String, merge: String?) -> RoomSummary {
            var chat = room
            chat.id = id
            chat.foldedInto = merge
            return chat
        }
        let stale = G.mergedMuteIDs([chat("!a", merge: "m"), chat("!b", merge: "m"), chat("!c", merge: nil)])
        let plan: [G.Operation] = G.plan(target, current: before, allowDeletes: false, pendingDeleteIDs: stale)
        XCTAssertEqual(plan, [.delete(G.prefix + "room.!b"), .delete(G.prefix + "mention.!b")])
        XCTAssertTrue(G.plan(target, current: try applying(plan, to: before), allowDeletes: false, pendingDeleteIDs: stale).isEmpty)
    }

    func testCleanAccountPlacement() throws {
        let target = try desired(#"{"network":{"whatsapp":{"mute":"muted"}}}"#)
        let ops = G.plan(target, current: defaults)
        guard case .put(let anchor, .top) = ops.first else { return XCTFail("Expected bare PUT") }
        XCTAssertEqual(anchor.id, G.anchor)
        XCTAssertEqual(ops[1], .enable(G.anchor, false))
        guard case .put(let child, .after(let parent)) = ops[2] else { return XCTFail("Expected after") }
        XCTAssertEqual(parent, G.anchor)
        XCTAssertEqual(child.id, G.netAnchor)
        XCTAssertEqual(ops[3], .enable(G.netAnchor, false))
        let rules = try applying(ops, to: defaults)
        XCTAssertFalse(rules[1].enabled)
        XCTAssertFalse(rules[2].enabled)
        XCTAssertTrue(G.plan(target, current: rules).isEmpty)
        let base = try XCTUnwrap(URL(string: "https://example.org"))
        XCTAssertNil(try PushRulesServer.endpoint(base, id: G.anchor, position: .top).query)
        XCTAssertEqual(try PushRulesServer.endpoint(base, id: child.id, position: .after(parent)).query, "after=" + parent)
        XCTAssertTrue(try PushRulesServer.endpoint(base, id: parent, enabled: true).path.hasSuffix("/enabled"))
    }

    func testNetworkExceptionAndCleanup() throws {
        let network = #"{"network":{"whatsapp":{"mute":"muted"}}}"#
        var current = G.Snapshot()
        let legacy = G.Rule(G.unmutePrefix + id, [G.roomMatch(id)], ["notify"])
        // the server lists its master rule above every rule of the account's.
        current.overrides = [defaults[0], legacy, defaults[1]]
        let target = try desired(network, current)
        let rules = try applying(G.plan(target, current: current.overrides), to: current.overrides)
        let exceptions = rules.filter { $0.exceptionRoom == id }
        guard exceptions.count == 5, rules.count > 6 else { return XCTFail("Missing exception rules") }
        XCTAssertEqual(Array(rules[1...5]), exceptions)
        XCTAssertEqual(rules[6].id, G.anchor)
        let matches = try exceptions.map { try XCTUnwrap(($0.body["conditions"] as? [G.Object])?.last) }
        XCTAssertEqual(matches.map { $0["value"] as? String }, [user, "m.replace", "m.notice", "m.room.message", "m.room.encrypted"])
        XCTAssertEqual(matches.map { $0["key"] as? String }, ["content.m\\.mentions.user_ids", "content.m\\.relates_to.rel_type", "content.msgtype", "type", "type"])
        let actions = try exceptions.map { try XCTUnwrap($0.body["actions"] as? [Any]) }
        XCTAssertEqual(actions.map(\.count), [3, 0, 0, 2, 2])
        XCTAssertEqual((actions[0][1] as? G.Object)?["set_tweak"] as? String, "highlight")
        for i in [0, 3, 4] {
            XCTAssertEqual(actions[i].first as? String, "notify")
            XCTAssertEqual((actions[i].last as? G.Object)?["value"] as? String, "default")
        }
        var group = room
        group.isDirect = false
        group.isOneToOne = false
        let groupTarget = G.desired([group], settings: try ScopeSettings(json: network), labels: [],
                                    spaces: [:], user: user, current: current)
        let groupRules = try XCTUnwrap(groupTarget.exceptions.first)
        for rule in groupRules.suffix(2) {
            XCTAssertEqual(rule.body["actions"] as? [String], ["notify"])
        }
        current.overrides = rules
        XCTAssertTrue(G.plan(try desired(network, current), current: rules).isEmpty)
        let other = try desired(#"{"network":{"signal":{"mute":"muted"}}}"#, current)
        let remaining = try applying(G.plan(other, current: rules), to: rules)
        XCTAssertFalse(remaining.contains { $0.id.hasPrefix(G.unmutePrefix) })
        XCTAssertEqual(try applying(G.clearGroupMutes(rules), to: rules), defaults)
        XCTAssertEqual(try applying(G.plan(.init(), current: [legacy]), to: [legacy]), [])
    }

    func testLocalExceptionsAndBridgeMute() throws {
        var current = G.Snapshot()
        current.overrides = [G.explicitUnmute(id)]
        for json in [#"{"label":{"work":{"mute":"muted"}}}"#, #"{"space":{"home":{"mute":"muted"}}}"#] {
            let target = try desired(json, current)
            XCTAssertTrue(target.rooms.isEmpty)
            XCTAssertTrue(target.muted.isEmpty)
            let rules = try applying(G.plan(target, current: defaults), to: defaults)
            XCTAssertEqual(rules[1], G.explicitUnmute(id))
            XCTAssertEqual(rules[1].body["actions"] as? [String], [])
            XCTAssertEqual(try applying(G.plan(.init(), current: rules), to: rules), defaults)
        }
        current.overrides = []
        current.rooms[id] = .muted
        let target = try desired(#"{"label":{"work":{"mute":"unmuted"}}}"#, current)
        XCTAssertEqual(target.muted, [id])
        XCTAssertTrue(target.rooms.isEmpty)
    }

    func testRuleAndURLComponents() throws {
        let unsafe = "!a/b\\c:host"
        let key = G.component(unsafe)
        XCTAssertFalse(key.contains("/"))
        XCTAssertFalse(key.contains("\\"))
        XCTAssertNotEqual(key, G.component(key))
        let base = try XCTUnwrap(URL(string: "https://example.org/proxy"))
        let unicode = try PushRulesServer.endpoint(base, id: "\u{00E9}", position: .before("\u{6771}"))
        XCTAssertTrue(unicode.absoluteString.hasSuffix("/%C3%A9?before=%E6%9D%B1"))
        let url = try PushRulesServer.endpoint(base, id: "!a?#%:host", position: .after("a+b/c&d"))
        XCTAssertEqual(url.absoluteString, "https://example.org/proxy/_matrix/client/v3/pushrules/global/override/%21a%3F%23%25%3Ahost?after=a%2Bb%2Fc%26d")
    }
}

extension GroupMuteTests {
    func testPartialMembershipOnlyDeletesOnExplicitEdit() throws {
        let target = try desired(#"{"space":{"home":{"mute":"muted"}}}"#)
        let rules = try applying(G.plan(target, current: defaults), to: defaults)
        XCTAssertTrue(G.plan(.init(), current: rules, allowDeletes: false).isEmpty)
        XCTAssertEqual(try applying(G.plan(.init(), current: rules, allowDeletes: true), to: rules), defaults)
        let additions = G.plan(target, current: defaults, allowDeletes: false)
        XCTAssertEqual(try applying(additions, to: defaults), rules)
    }

    func testFailedResetResumesOnceAfterRelaunch() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let sync = GroupMuteSync(storeDirectory: directory)
        do {
            try await sync.reconcile(reset: true) { throw URLError(.timedOut) }
            XCTFail("Expected a failed reset")
        } catch let error as URLError { XCTAssertEqual(error.code, .timedOut) }

        let stale = GroupMuteSync(storeDirectory: directory)
        try await stale.reconcile(allowDeletes: false) {}
        let resumed = GroupMuteSync(storeDirectory: directory)
        XCTAssertFalse(resumed.observe(nil))
        resumed.enable()
        XCTAssertTrue(resumed.observe(nil))
        XCTAssertTrue(resumed.takeWork())
        XCTAssertTrue(resumed.needsReset)
        try await resumed.reconcile(reset: true) {}
        XCTAssertFalse(resumed.takeWork())
        let clean = GroupMuteSync(storeDirectory: directory)
        clean.enable()
        XCTAssertFalse(clean.observe(nil))
        XCTAssertFalse(clean.retry())
    }

    func testFailedPartialUnmutePersistsExactDeletesUntilThePassEnds() async throws {
        try await checkPartialUnmute(relaunch: false)
    }

    func testFailedPartialUnmuteResumesAfterRelaunch() async throws {
        try await checkPartialUnmute(relaunch: true)
    }

    func testBarePendingResetFromOlderVersionsStillRuns() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        try Data("true".utf8).write(to: directory.appendingPathComponent("group-mute-pending.json"))
        let sync = GroupMuteSync(storeDirectory: directory)
        XCTAssertTrue(sync.needsReset)
        sync.enable()
        XCTAssertTrue(sync.retry())
    }

    func testFailedPlanningResumesUnmuteAfterRelaunch() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let marker = directory.appendingPathComponent("group-mute-pending.json")
        try Data(#"{"pendingReset":false,"pendingRetry":true,"pendingDeleteIDs":[]}"#.utf8).write(to: marker)
        let sync = GroupMuteSync(storeDirectory: directory)
        sync.enable()
        XCTAssertTrue(sync.retry())
        XCTAssertFalse(sync.deletesOwed)
        do {
            try await sync.reconcile {
                try await sync.plan(allowDeletes: true) { throw URLError(.timedOut) }
            }
            XCTFail("Expected a failed push-rules read")
        } catch let error as URLError { XCTAssertEqual(error.code, .timedOut) }
        XCTAssertTrue(sync.pendingDeleteIDs.isEmpty)

        let resumed = GroupMuteSync(storeDirectory: directory)
        resumed.enable()
        let both = try desired(#"{"space":{"home":{"mute":"muted"}},"network":{"signal":{"mute":"muted"}}}"#)
        let signal = try desired(#"{"network":{"signal":{"mute":"muted"}}}"#)
        XCTAssertTrue(resumed.observe(signal))
        XCTAssertTrue(resumed.takeWork())
        let rules = Locked(try applying(G.plan(both, current: defaults), to: defaults))
        let canDelete = resumed.deletesOwed
        XCTAssertTrue(canDelete)
        try await resumed.reconcile(allowDeletes: canDelete) {
            try await resumed.apply(G.plan(signal, current: rules.value, allowDeletes: canDelete)) { operation in
                XCTAssertFalse(GroupMuteSync(storeDirectory: directory).deletesOwed)
                try rules.change { $0 = try self.applying([operation], to: $0) }
            }
        }
        XCTAssertEqual(rules.value, try applying(G.plan(signal, current: defaults), to: defaults))
        XCTAssertFalse(resumed.retry())
        XCTAssertFalse(FileManager.default.fileExists(atPath: marker.path))
    }

    private func checkPartialUnmute(relaunch: Bool) async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let sync = GroupMuteSync(storeDirectory: directory)
        let both = try desired(#"{"space":{"home":{"mute":"muted"}},"network":{"signal":{"mute":"muted"}}}"#)
        let signal = try desired(#"{"network":{"signal":{"mute":"muted"}}}"#)
        var rules = try applying(G.plan(both, current: defaults), to: defaults)
        let mention = G.prefix + "mention." + id
        let mute = G.prefix + "room." + id
        let edit = G.plan(signal, current: rules)

        do {
            try await sync.reconcile {
                try await sync.apply(edit) { operation in
                    XCTAssertEqual(GroupMuteSync(storeDirectory: directory).pendingDeleteIDs, [mention, mute])
                    XCTAssertEqual(operation, .delete(mute))
                    throw URLError(.timedOut)
                }
            }
            XCTFail("Expected a failed partial unmute")
        } catch let error as URLError { XCTAssertEqual(error.code, .timedOut) }
        XCTAssertEqual(sync.pendingDeleteIDs, [mention, mute])

        let retry = relaunch ? GroupMuteSync(storeDirectory: directory) : sync
        retry.enable()
        if relaunch { XCTAssertTrue(retry.observe(signal)) }
        else { XCTAssertTrue(retry.retry()) }
        XCTAssertTrue(retry.takeWork())
        XCTAssertFalse(retry.needsReset)
        let other = G.Rule(G.prefix + "room.!unrelated:example.org", [G.impossible], [])
        rules.insert(other, at: rules.count - 1)
        let expected = rules.filter { $0.id != mention && $0.id != mute }
        let left = Locked(rules)
        let background = G.plan(signal, current: rules, allowDeletes: false, pendingDeleteIDs: retry.pendingDeleteIDs)
        XCTAssertEqual(background, [.delete(mute), .delete(mention)])
        try await retry.reconcile(allowDeletes: false) {
            try await retry.apply(background) { operation in
                if operation == .delete(mention) {
                    // deletes already sent stay saved until the pass ends.
                    XCTAssertEqual(GroupMuteSync(storeDirectory: directory).pendingDeleteIDs, [mention, mute])
                }
                try left.change { $0 = try self.applying([operation], to: $0) }
            }
        }
        XCTAssertEqual(left.value, expected)
        XCTAssertTrue(retry.pendingDeleteIDs.isEmpty)
        XCTAssertFalse(retry.takeWork())
        XCTAssertFalse(retry.retry())
        XCTAssertFalse(FileManager.default.fileExists(atPath: directory.appendingPathComponent("group-mute-pending.json").path))
    }

    func testRetryCancelsDeletesForRulesWantedAgain() async throws {
        let sync = GroupMuteSync()
        let target = try desired(#"{"space":{"home":{"mute":"muted"}}}"#)
        let rules = try applying(G.plan(target, current: defaults), to: defaults)
        do {
            try await sync.reconcile {
                try await sync.apply(G.plan(.init(), current: rules)) { _ in throw URLError(.timedOut) }
            }
            XCTFail("Expected a failed partial unmute")
        } catch let error as URLError { XCTAssertEqual(error.code, .timedOut) }
        XCTAssertFalse(sync.pendingDeleteIDs.isEmpty)

        let retry = G.plan(target, current: rules, allowDeletes: false, pendingDeleteIDs: sync.pendingDeleteIDs)
        XCTAssertTrue(retry.isEmpty)
        try await sync.reconcile(allowDeletes: false) {
            try await sync.apply(retry) { _ in XCTFail("No writes needed") }
        }
        XCTAssertTrue(sync.pendingDeleteIDs.isEmpty)
    }

    func testNewScopeMemberAndStableRefresh() throws {
        for json in [#"{"number":{"whatsapp:123":{"mute":"muted"}}}"#,
                     #"{"label":{"work":{"mute":"muted"}}}"#, #"{"space":{"home":{"mute":"muted"}}}"#] {
            let sync = GroupMuteSync()
            let target = try desired(json)
            XCTAssertFalse(sync.observe(target)) // read-only drive
            sync.enable()
            XCTAssertTrue(sync.observe(.init()))
            XCTAssertFalse(sync.observe(target)) // folded into first pass
            XCTAssertTrue(sync.takeWork())
            XCTAssertEqual(target.rooms.map(\.id), [G.prefix + "mention." + id, G.prefix + "room." + id])
            let rules = try applying(G.plan(target, current: defaults), to: defaults)
            XCTAssertTrue(G.plan(target, current: rules).isEmpty)
            XCTAssertFalse(sync.observe(target))
            XCTAssertFalse(sync.takeWork())
            XCTAssertTrue(sync.observe(.init())) // left the scope
            XCTAssertTrue(sync.takeWork())
            XCTAssertFalse(sync.takeWork())
            XCTAssertTrue(sync.observe(target)) // entered again
        }
    }

    func testNoMutedScopesOrPendingCleanup() async throws {
        let sync = GroupMuteSync()
        sync.enable()
        XCTAssertFalse(try ScopeSettings(json: #"{"label":{"work":{"mute":"unmuted"}}}"#).hasMutedScopes)
        XCTAssertFalse(sync.observe(nil))
        XCTAssertFalse(sync.retry())
        do {
            try await sync.reconcile { throw URLError(.timedOut) }
            XCTFail("Expected a failed push-rule write")
        } catch let error as URLError { XCTAssertEqual(error.code, .timedOut) }
        XCTAssertTrue(sync.retry())
        XCTAssertTrue(sync.takeWork())
        try await sync.reconcile {}
        XCTAssertFalse(sync.retry())
        XCTAssertFalse(sync.takeWork())
    }

    func testSavedLabelSurvivesRefreshFailure() async throws {
        let sync = GroupMuteSync()
        sync.enable()
        let labels = LabelStates()
        try await labels.change(.membership("work", [id], true), fetch: {
            var snapshot = LabelStore.Snapshot()
            snapshot.legacy.labels = [ChatLabel(id: "work", name: "Work", roomIds: [])]
            return snapshot
        }, write: { _ in }, mark: {}, changed: {})
        await sync.afterLabelSave { throw URLError(.notConnectedToInternet) }
        let saved = try await labels.labels(fetch: { throw URLError(.notConnectedToInternet) })
        XCTAssertEqual(saved.first?.roomIds, [id])
        XCTAssertTrue(sync.retry())
    }
}

/// A value the overlapping writes of one pass can change.
private final class Locked<Value>: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: Value
    init(_ value: Value) { stored = value }
    var value: Value { lock.withLock { stored } }
    func set(_ value: Value) { lock.withLock { stored = value } }
    func change<T>(_ body: (inout Value) throws -> T) rethrows -> T { try lock.withLock { try body(&stored) } }
}

/// Holds each write until the test lets it finish, in the order the test chooses.
private actor HeldWrites {
    private(set) var held: [(operation: GroupMute.Operation, finish: CheckedContinuation<Void, Error>)] = []

    func hold(_ operation: GroupMute.Operation) async throws {
        try await withCheckedThrowingContinuation { held.append((operation, $0)) }
    }

    func take(_ index: Int) -> (operation: GroupMute.Operation, finish: CheckedContinuation<Void, Error>) {
        held.remove(at: index)
    }

    func wait(for count: Int) async throws {
        let limit = Date().addingTimeInterval(20)
        while held.count < count {
            guard Date() < limit else { throw URLError(.timedOut) }
            await Task.yield()
        }
        // a write too many would arrive now.
        for _ in 0..<20 { await Task.yield() }
        XCTAssertEqual(held.count, count)
    }
}

private struct Seeded: RandomNumberGenerator {
    var state: UInt64
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

// Room rules are written up to 8 at a time.
extension GroupMuteTests {
    private func roomID(_ index: Int) -> String { "!work\(index):example.org" }
    private func pair(_ index: Int) -> [String] {
        [G.prefix + "mention." + roomID(index), G.prefix + "room." + roomID(index)]
    }

    private func muted(_ indices: some Sequence<Int>, network: Bool = false) throws -> G.Desired {
        let rooms = indices.map {
            RoomSummary(id: roomID($0), name: "Work", isDirect: false, lastMessage: "", lastSenderName: "",
                        lastIsOwn: false, lastTimestamp: 0)
        }
        let signal = network ? #""network":{"signal":{"mute":"muted"}},"# : ""
        return G.desired(rooms, settings: try ScopeSettings(json: "{\(signal)\"label\":{\"work\":{\"mute\":\"muted\"}}}"),
                         labels: [ChatLabel(id: "work", name: "Work", roomIds: rooms.map(\.id))],
                         spaces: [:], user: user, current: .init())
    }

    /// Every mute on the server has its mention rule ahead of it.
    private func assertMentionsLead(_ rules: [G.Rule], _ note: String = "", line: UInt = #line) {
        var mentions = Set<String>()
        for rule in rules {
            if rule.id.hasPrefix(G.prefix + "mention.") { mentions.insert(String(rule.id.dropFirst((G.prefix + "mention.").count))) }
            if rule.id.hasPrefix(G.prefix + "room.") {
                XCTAssertTrue(mentions.contains(String(rule.id.dropFirst((G.prefix + "room.").count))), "\(rule.id) \(note)", line: line)
            }
        }
    }

    /// Every pair sits between the anchors, mention first, and no `allow.` block is split.
    private func assertTiers(_ rules: [G.Rule], pairs: some Sequence<Int>, _ note: String = "", line: UInt = #line) throws {
        let ids = rules.map(\.id)
        let top = try XCTUnwrap(ids.firstIndex(of: G.anchor), line: line)
        let bottom = try XCTUnwrap(ids.firstIndex(of: G.netAnchor), line: line)
        for index in pairs {
            let mention = try XCTUnwrap(ids.firstIndex(of: pair(index)[0]), note, line: line)
            let mute = try XCTUnwrap(ids.firstIndex(of: pair(index)[1]), note, line: line)
            XCTAssertTrue(top < mention && mention < mute && mute < bottom, "pair \(index) \(note)", line: line)
        }
        let allowed = ids.indices.filter { ids[$0].hasPrefix(G.prefix + "allow.") }
        for block in Dictionary(grouping: allowed, by: { ids[$0].components(separatedBy: "!").last }).values {
            XCTAssertEqual(block.count, 5, note, line: line)
            XCTAssertEqual(block.last! - block.first!, 4, "split allow block \(note)", line: line)
            XCTAssertTrue(top < block.first! && block.last! < bottom, note, line: line)
        }
    }

    /// Runs a plan, finishing held writes in random order. At each step exactly the writes that may
    /// run do run. The write numbered `failing` fails, after reaching the server when `reached`.
    private func run(_ plan: [G.Operation], on start: [G.Rule], seed: UInt64, failing: Int? = nil, reached: Bool = false,
                     mentionsLead: Bool = true) async throws -> (rules: [G.Rule], most: Int, writes: Int, failed: Bool) {
        var random = Seeded(state: seed)
        var rules = start, most = 0, writes = 0, failed = false
        let held = HeldWrites()
        let sync = GroupMuteSync()
        let task = Task { try await sync.reconcile { try await sync.apply(plan) { try await held.hold($0) } } }

        var next = 0
        while next < plan.count, !failed {
            let batch = plan[next...].prefix { G.pairKey($0) != nil }
            // one queue of writes for each pair; anything else is a queue of its own.
            var queues: [[G.Operation]] = []
            for operation in batch.isEmpty ? [plan[next]] : Array(batch) {
                if let last = queues.last?.last, G.pairKey(last) != nil, G.pairKey(last) == G.pairKey(operation) {
                    queues[queues.count - 1].append(operation)
                } else { queues.append([operation]) }
            }
            next += max(batch.count, 1)
            var active: [[G.Operation]] = []
            while true {
                while !failed, active.count < 8, !queues.isEmpty { active.append(queues.removeFirst()) }
                if active.isEmpty { break }
                try await held.wait(for: active.count)
                let current = await held.held.map { "\($0.operation)" }
                XCTAssertEqual(Set(current), Set(active.map { "\($0[0])" }))
                most = max(most, active.count)
                let write = await held.take(Int.random(in: 0..<active.count, using: &random))
                let slot = try XCTUnwrap(active.firstIndex { $0[0] == write.operation })
                let fails = writes == failing
                if !fails || reached { rules = try applying([write.operation], to: rules) }
                if mentionsLead { assertMentionsLead(rules, "seed \(seed), write \(writes)") }
                writes += 1
                active[slot].removeFirst()
                if active[slot].isEmpty || failed || fails { active.remove(at: slot) }
                if fails { failed = true; write.finish.resume(throwing: URLError(.badServerResponse)) }
                else if failed { write.finish.resume(throwing: URLError(.timedOut)) } // a later error is not the one thrown
                else { write.finish.resume() }
            }
        }
        do {
            try await task.value
            XCTAssertFalse(failed)
        } catch let error as URLError {
            XCTAssertTrue(failed)
            XCTAssertEqual(error.code, .badServerResponse)
        }
        try await held.wait(for: 0)
        sync.enable()
        XCTAssertEqual(sync.retry(), failed)
        return (rules, most, writes, failed)
    }

    func testRoomRulesFinishInAnyOrderWithTheSameResult() async throws {
        let target = try muted(0..<100)
        let plan = G.plan(target, current: defaults)
        XCTAssertEqual(plan.count, 204)
        let expected = [".m.rule.master", G.anchor] + (0..<100).flatMap(pair) + [G.netAnchor, ".m.rule.message"]
        for seed in 0..<6 as Range<UInt64> {
            let result = try await run(plan, on: defaults, seed: seed)
            XCTAssertEqual(result.rules.map(\.id).sorted(), expected.sorted())
            try assertTiers(result.rules, pairs: 0..<100, "seed \(seed)")
            XCTAssertEqual(result.most, 8)
            XCTAssertEqual(result.writes, 204)
            XCTAssertTrue(G.plan(target, current: result.rules).isEmpty)
        }
    }

    func testMixedStartsFinishInAnyOrderWithTheSameResult() async throws {
        let bridge = G.Rule("bridge", [], [])
        let old = try applying(G.plan(try muted(10..<20, network: true), current: defaults), to: defaults)
        // a rule another client adds below ours moves the anchors and then every pair under it.
        var below = old
        below.insert(bridge, at: below.count - 1)
        // pairs left under a net anchor that is gone.
        let noNet = old.filter { $0.id != G.netAnchor }
        // broken pairs: a mute alone, a mention alone, one in the wrong order.
        var broken = old.filter { $0.id != pair(11)[0] && $0.id != pair(13)[1] }
        let wrong = try XCTUnwrap(broken.firstIndex { $0.id == pair(15)[0] })
        broken.swapAt(wrong, wrong + 1)
        // a mute of ours whose contents another client changed is written again, above its old neighbours.
        var edited = old
        let changed = try XCTUnwrap(edited.firstIndex { $0.id == pair(12)[1] })
        edited[changed] = G.Rule(edited[changed].id, [G.roomMatch(roomID(12))], ["dont_notify"])
        let tail = [G.netAnchor, G.prefix + "net.mention.signal", G.prefix + "net.signal", ".m.rule.message"]
        let cases: [(String, [G.Rule], Bool)] = [
            ("added to", old, true), ("moved down", below, true), ("moved up", noNet, true),
            ("edited", edited, true), ("broken", broken, false),
        ]
        let target = try muted(0..<20, network: true)
        for (name, start, mentionsLead) in cases {
            for seed in 0..<8 as Range<UInt64> {
                let result = try await run(G.plan(target, current: start), on: start, seed: seed, mentionsLead: mentionsLead)
                XCTAssertEqual(result.rules.count, old.count + 20 + (name == "moved down" ? 1 : 0), name)
                XCTAssertEqual(result.rules.suffix(4).map(\.id), tail, name)
                try assertTiers(result.rules, pairs: 0..<20, "\(name), seed \(seed)")
                XCTAssertFalse(result.rules.contains { $0.owned && $0.enabled == [G.anchor, G.netAnchor].contains($0.id) }, name)
                XCTAssertTrue(G.plan(target, current: result.rules).isEmpty, name)
            }
        }
    }

    func testEachRoomPairCaseWritesOnlyWhatItNeeds() throws {
        let target = try muted(0..<1)
        let base = try applying(G.plan(target, current: defaults), to: defaults)
        let mention = target.rooms[0], mute = target.rooms[1]
        let m = try XCTUnwrap(base.firstIndex { $0.id == mention.id })
        let r = m + 1
        func check(_ start: [G.Rule], _ expected: [G.Operation], _ note: String) throws {
            let plan = G.plan(target, current: start)
            XCTAssertEqual(plan, expected, note)
            var rules = start
            for operation in plan {
                rules = try applying([operation], to: rules)
                assertMentionsLead(rules, note)
            }
            try assertTiers(rules, pairs: 0..<1, note)
            XCTAssertTrue(G.plan(target, current: rules).isEmpty, note)
        }
        try check(base, [], "both kept")
        var off = base
        off[m].enabled = false
        off[r].enabled = false
        try check(off, [.enable(mention.id, true), .enable(mute.id, true)], "both disabled")
        // and the enables still lead while other pairs are placed.
        let more = G.plan(try muted(0..<3), current: off)
        XCTAssertEqual(more.count, 6)
        XCTAssertEqual(Array(more.prefix(2)), [.enable(mention.id, true), .enable(mute.id, true)])
        var noMention = base
        noMention.remove(at: m)
        try check(noMention, [.put(mention, .before(mute.id))], "mention missing")
        var noMute = base
        noMute.remove(at: r)
        noMute[m].enabled = false
        try check(noMute, [.enable(mention.id, true), .put(mute, .after(mention.id))], "mute missing")
        var neither = base
        neither.removeSubrange(m...r)
        try check(neither, [.put(mention, .before(G.netAnchor)), .put(mute, .after(mention.id))], "both missing")
        // another client moved our anchors below an active pair.
        var above = base
        let pairRules = Array(above[m...r])
        above.removeSubrange(m...r)
        above.insert(contentsOf: pairRules, at: 1)
        try check(above, [.put(mute, .before(G.netAnchor)), .put(mention, .before(mute.id))], "both above the anchor")
        // both rewritten where they are: the mention rule is put right first, then the mute under it.
        var edited = base
        for i in m...r { edited[i] = G.Rule(edited[i].id, [G.impossible], []) }
        try check(edited, [.put(mention, .before(mute.id)), .put(mute, .after(mention.id))], "both edited")
    }

    /// Every start of the first room pair, around the anchors of `base`: each rule missing, or with its
    /// contents current or stale and on or off, above, between or below the anchors, in either order.
    private func pairStarts(_ base: [G.Rule]) throws -> [[G.Rule]] {
        let target = try muted(0..<1)
        let mention = target.rooms[0], mute = target.rooms[1]
        let top = try XCTUnwrap(base.first { $0.id == G.anchor })
        let net = try XCTUnwrap(base.first { $0.id == G.netAnchor })
        func states(_ rule: G.Rule) -> [G.Rule?] {
            let stale = G.Rule(rule.id, [G.impossible], [])
            return [nil] + [rule, stale].flatMap { body in
                [true, false].map { on in
                    var copy = body
                    copy.enabled = on
                    return copy
                }
            }
        }
        var starts: [[G.Rule]] = []
        for upper in states(mention) {
            for lower in states(mute) {
                for first in 0..<(upper == nil ? 1 : 3) {
                    for second in 0..<(lower == nil ? 1 : 3) {
                        for swapped in upper != nil && lower != nil && first == second ? [false, true] : [false] {
                            var regions: [[G.Rule]] = [[], [], []]
                            if let upper { regions[first].append(upper) }
                            if let lower { regions[second].insert(lower, at: swapped ? 0 : regions[second].count) }
                            starts.append([defaults[0]] + regions[0] + [top] + regions[1] + [net] + regions[2] + [defaults[1]])
                        }
                    }
                }
            }
        }
        return starts
    }

    /// Every start of one room pair: each rule missing, or with its contents current or stale and on or
    /// off, placed above, between or below the anchors, in either order. No pass turns off a mute that is
    /// on. After every write of the pass, and of a pass resumed from there, a mute that is on has its mention
    /// rule on, current and above it, except where no single write can get there: the mention rule is off
    /// and also stale or below the mute, and a replaced rule keeps its off flag.
    func testEveryPairStartKeepsAnActiveMuteUnderItsMention() throws {
        let target = try muted(0..<1)
        let mention = target.rooms[0], mute = target.rooms[1]
        let base = try applying(G.plan(target, current: defaults), to: defaults)
        func unguarded(_ rules: [G.Rule]) -> Bool {
            guard let muteAt = rules.firstIndex(where: { $0.id == mute.id }), rules[muteAt].enabled else { return false }
            return !rules[..<muteAt].contains { $0 == mention }
        }
        func stuck(_ rules: [G.Rule]) -> Bool {
            guard unguarded(rules), let muteAt = rules.firstIndex(where: { $0.id == mute.id }),
                  let mentionAt = rules.firstIndex(where: { $0.id == mention.id }), !rules[mentionAt].enabled else { return false }
            return rules[mentionAt].body != mention.body || mentionAt > muteAt
        }
        // The narrower harm: the mute this pass wants starts suppressing with no mention rule above it.
        func suppressing(_ rules: [G.Rule]) -> Bool { rules.contains(mute) && unguarded(rules) }
        let starts = try pairStarts(base)
        XCTAssertEqual(starts.count, 217)

        var unsafe = 0, unsafeStarts = 0, introduced = 0, unfinished = 0, turnedOff = 0, longest = 0
        var stuckCases = Set<Int>(), unsafeCases = Set<Int>(), activatedCases = Set<Int>(), number = 0
        func check(_ start: [G.Rule]) throws -> [[G.Rule]] {
            var rules = start
            var passed: [[G.Rule]] = []
            let plan = G.plan(target, current: start)
            longest = max(longest, plan.count)
            for operation in plan {
                if operation == .enable(mute.id, false), rules.contains(where: { $0.id == mute.id && $0.enabled }) { turnedOff += 1 }
                rules = try applying([operation], to: rules)
                passed.append(rules)
                if unguarded(rules) {
                    unsafe += 1
                    unsafeCases.insert(number)
                    if !unguarded(start) { introduced += 1 }
                }
                if suppressing(rules), !suppressing(start) { activatedCases.insert(number) }
            }
            let ids = rules.map(\.id)
            if !rules.contains(mention) || !rules.contains(mute) || unguarded(rules)
                || ids != [defaults[0].id, G.anchor, mention.id, mute.id, G.netAnchor, defaults[1].id]
                || !G.plan(target, current: rules).isEmpty { unfinished += 1 }
            return passed
        }
        for (index, start) in starts.enumerated() {
            number = index
            if unguarded(start) { unsafeStarts += 1 }
            if stuck(start) { stuckCases.insert(index) }
            for partial in try check(start) { _ = try check(partial) }
        }
        print("pair starts \(starts.count), already unguarded \(unsafeStarts), unguarded states \(unsafe), introduced \(introduced), mutes turned off \(turnedOff), longest pass \(longest), starts with an unguarded state \(unsafeCases.count), "
              + "starts that begin suppressing unguarded \(activatedCases.count), unfinished \(unfinished)")
        // One state for each stuck start, after its first write, and none when a pass resumes.
        XCTAssertEqual(stuckCases.count, 36)
        XCTAssertEqual(unsafeCases, stuckCases)
        XCTAssertEqual(unsafe, stuckCases.count)
        XCTAssertEqual(introduced, 0)
        XCTAssertEqual(turnedOff, 0)
        XCTAssertEqual(longest, 4)
        XCTAssertTrue(activatedCases.isEmpty)
        XCTAssertEqual(unfinished, 0)
    }

    /// The same starts for one pair inside a 100 room batch too big to guard: ten other mutes sit above
    /// the anchor without their mention rules, and 89 pairs are missing. A pass may leave a loose mute loose
    /// for one more write, but it starts no suppression and reaches the same end.
    func testEveryPairStartInAnOversizedBatchStartsNoSuppression() throws {
        let target = try muted(0..<100)
        let mention = target.rooms[0], mute = target.rooms[1]
        let done = try applying(G.plan(try muted(0..<1), current: defaults), to: defaults)
        let others = (1...10).map { target.rooms[$0 * 2 + 1] }
        let key = G.pairKey(.enable(mention.id, true))
        func unguarded(_ rules: [G.Rule]) -> Bool {
            guard let muteAt = rules.firstIndex(where: { $0.id == mute.id }), rules[muteAt].enabled else { return false }
            return !rules[..<muteAt].contains { $0 == mention }
        }
        func suppressing(_ rules: [G.Rule]) -> Bool { rules.contains(mute) && unguarded(rules) }

        var unsafe = 0, introduced = 0, unfinished = 0, turnedOff = 0, longest = 0
        var unsafeCases = Set<Int>(), activatedCases = Set<Int>(), number = 0
        // Only the first pair's writes are applied to judge it: other pairs never move its rules apart.
        func check(_ start: [G.Rule]) throws -> [[G.Rule]] {
            let plan = G.plan(target, current: start)
            let own = plan.filter { G.pairKey($0) == key }
            XCTAssertEqual(plan.count - own.count, 198, "start \(number) was not over the limit")
            XCTAssertLessThanOrEqual(plan.count, 204)
            longest = max(longest, own.count)
            var rules = start
            var passed: [[G.Rule]] = []
            for operation in own {
                if operation == .enable(mute.id, false), rules.contains(where: { $0.id == mute.id && $0.enabled }) { turnedOff += 1 }
                rules = try applying([operation], to: rules)
                passed.append(rules)
                if unguarded(rules) {
                    unsafe += 1
                    unsafeCases.insert(number)
                    if !unguarded(start) { introduced += 1 }
                }
                if suppressing(rules), !suppressing(start) { activatedCases.insert(number) }
            }
            let whole = try applying(plan, to: start)
            let ids = whole.map(\.id)
            let mentionAt = ids.firstIndex(of: mention.id)
            if !whole.contains(mention) || !whole.contains(mute) || unguarded(whole)
                || mentionAt.map({ ids[$0 + 1] != mute.id }) != false
                || !G.plan(target, current: whole).isEmpty { unfinished += 1 }
            return passed
        }
        let starts = try pairStarts(done)
        XCTAssertEqual(starts.count, 217)
        for (index, start) in starts.enumerated() {
            number = index
            var full = start
            full.insert(contentsOf: others, at: 1)
            let before = unsafe
            for partial in try check(full) { _ = try check(partial) }
            // The mute sits above its enabled mention, both above the anchor: moving the mute first guards it at once.
            if index == 17 {
                XCTAssertEqual(Array(start[1...2]), [mute, mention])
                XCTAssertEqual(G.plan(target, current: full).filter { G.pairKey($0) == key },
                               [.put(mute, .before(G.netAnchor)), .put(mention, .before(mute.id))])
                XCTAssertEqual(unsafe, before)
            }
        }
        print("batch pair starts \(starts.count), unguarded states \(unsafe), introduced \(introduced), mutes turned off \(turnedOff), longest pair \(longest), "
              + "starts with an unguarded state \(unsafeCases.count), starts that begin suppressing unguarded \(activatedCases.count), unfinished \(unfinished)")
        XCTAssertEqual(introduced, 0)
        XCTAssertEqual(turnedOff, 0)
        XCTAssertEqual(longest, 4)
        XCTAssertTrue(activatedCases.isEmpty)
        XCTAssertEqual(unfinished, 0)
    }

    /// A rule already in place is enabled ahead of the moves, which costs no write.
    func testOversizedBatchStillEnablesAMentionThatIsAboveItsMute() throws {
        let target = try muted(0..<100)
        let done = try applying(G.plan(target, current: defaults), to: defaults)
        let top = try XCTUnwrap(done.first { $0.id == G.anchor })
        let net = try XCTUnwrap(done.first { $0.id == G.netAnchor })
        let mention = target.rooms[10], mute = target.rooms[11]
        var off = mention
        off.enabled = false
        let loose = (0..<5).map { target.rooms[$0 * 2 + 1] }
        let start = [defaults[0]] + loose + [off, mute, top, net, defaults[1]]
        let plan = G.plan(target, current: start)
        XCTAssertEqual(plan.count, 201)
        let own = plan.filter { G.pairKey($0) == G.pairKey(.enable(mention.id, true)) }
        XCTAssertEqual(own, [.enable(mention.id, true), .put(mute, .before(G.netAnchor)), .put(mention, .before(mute.id))])
        var rules = start
        for operation in plan {
            rules = try applying([operation], to: rules)
            if let at = rules.firstIndex(where: { $0.id == mute.id }) {
                XCTAssertTrue(rules[..<at].contains(mention) || !own.contains(operation), "\(operation)")
            }
        }
        try assertTiers(rules, pairs: 0..<100)
        XCTAssertTrue(G.plan(target, current: rules).isEmpty)
    }

    /// Stale mutes above the anchor cost two writes each, mention first, and none suppresses early.
    func testOversizedBatchRewritesStaleMutesAboveTheAnchorUnderTheirMentions() async throws {
        let target = try muted(0..<100)
        let done = try applying(G.plan(target, current: defaults), to: defaults)
        let top = try XCTUnwrap(done.first { $0.id == G.anchor })
        let net = try XCTUnwrap(done.first { $0.id == G.netAnchor })
        let stale = (0..<5).map { G.Rule(target.rooms[$0 * 2 + 1].id, [G.impossible], []) }
        let start = [defaults[0]] + stale + [top, net, defaults[1]]
        let plan = G.plan(target, current: start)
        XCTAssertEqual(plan.count, 200)
        let written = Locked(0)
        try await GroupMuteSync().apply(plan) { _ in written.change { $0 += 1 } }
        XCTAssertEqual(written.value, 200)
        var rules = start
        for operation in plan {
            rules = try applying([operation], to: rules)
            for index in 0..<5 {
                let mention = target.rooms[index * 2], mute = target.rooms[index * 2 + 1]
                if let at = rules.firstIndex(of: mute) {
                    XCTAssertTrue(rules[..<at].contains(mention), "pair \(index) after \(operation)")
                }
            }
        }
        try assertTiers(rules, pairs: 0..<100)
        XCTAssertTrue(G.plan(target, current: rules).isEmpty)
    }

    /// The guard writes give way in a batch they would push over the limit.
    func testGuardWritesNeverPushABatchOverTheLimit() throws {
        let target = try muted(0..<100)
        let done = try applying(G.plan(target, current: defaults), to: defaults)
        let top = try XCTUnwrap(done.first { $0.id == G.anchor })
        let net = try XCTUnwrap(done.first { $0.id == G.netAnchor })
        func mute(_ index: Int) -> G.Rule { target.rooms[index * 2 + 1] }
        let offMentions = (0..<2).map { G.Rule(target.rooms[$0 * 2].id, [G.impossible], [], enabled: false) }
        let below = [defaults[0]] + offMentions + [top, net] + (0..<2).map(mute) + [defaults[1]]
        let above = [defaults[0]] + (0..<5).map(mute) + [top, net, defaults[1]]
        for (start, writes) in [(below, 202), (above, 200)] {
            let plan = G.plan(target, current: start)
            XCTAssertEqual(plan.count, writes)
            XCTAssertFalse(plan.contains { if case .enable(_, false) = $0 { return true } else { return false } })
            let rules = try applying(plan, to: start)
            try assertTiers(rules, pairs: 0..<100)
            XCTAssertTrue(G.plan(target, current: rules).isEmpty)
        }
        // A batch with room to spare guards all five first, one write more for each.
        let small = try muted(0..<5)
        let start = [defaults[0]] + (0..<5).map(mute) + [top, net, defaults[1]]
        var rules = start
        XCTAssertEqual(G.plan(small, current: start).count, 15)
        for (index, operation) in G.plan(small, current: start).enumerated() {
            rules = try applying([operation], to: rules)
            if index % 3 == 0 { XCTAssertEqual(operation, .put(small.rooms[index / 3 * 2], .before(mute(index / 3).id))) }
        }
    }

    func testInterleavedPairsKeepAllowBlocksAndAnchors() async throws {
        let rooms = (0..<24).map { index in
            var chat = RoomSummary(id: roomID(index), name: "Work", isDirect: false, lastMessage: "",
                                   lastSenderName: "", lastIsOwn: false, lastTimestamp: 0)
            if index >= 20 { chat.network = "whatsapp" }
            return chat
        }
        let settings = try ScopeSettings(json: #"{"network":{"whatsapp":{"mute":"muted"}},"label":{"work":{"mute":"muted"}},"space":{"home":{"mute":"unmuted"}}}"#)
        let allowed = rooms.suffix(4).map(\.id)
        func choice(_ count: Int) -> G.Desired {
            let labels = [ChatLabel(id: "work", name: "Work", roomIds: rooms.prefix(count).map(\.id))]
            return G.desired(rooms, settings: settings, labels: labels,
                             spaces: Dictionary(uniqueKeysWithValues: allowed.map { ($0, ["home"]) }), user: user, current: .init())
        }
        let old = try applying(G.plan(choice(8), current: defaults), to: defaults)
        let target = choice(20)
        XCTAssertEqual(target.notifications.count, 4)
        for start in [defaults, old] {
            for seed in 0..<12 as Range<UInt64> {
                let result = try await run(G.plan(target, current: start), on: start, seed: seed)
                XCTAssertEqual(result.most, 8)
                try assertTiers(result.rules, pairs: 0..<20, "seed \(seed)")
                XCTAssertTrue(G.plan(target, current: result.rules).isEmpty)
            }
        }
    }

    func testDeletesSaveProgressOnce() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let marker = directory.appendingPathComponent("group-mute-pending.json")
        let rules = try applying(G.plan(try muted(0..<10), current: defaults), to: defaults)
        let deletes = G.clearGroupMutes(rules)
        let all = Set(deletes.compactMap { if case .delete(let id) = $0 { return id } else { return nil } })
        for failing in [0, 7, deletes.count] {
            let sync = GroupMuteSync(storeDirectory: directory)
            // an atomic write replaces the file, so an unchanged file number means no write.
            let files = Locked(Set<Int>())
            let sent = Locked(0)
            do {
                try await sync.apply(deletes) { _ in
                    let number = try FileManager.default.attributesOfItem(atPath: marker.path)[.systemFileNumber] as! Int
                    files.change { _ = $0.insert(number) }
                    XCTAssertEqual(GroupMuteSync(storeDirectory: directory).pendingDeleteIDs, all)
                    if sent.change({ count in defer { count += 1 }; return count == failing }) { throw URLError(.timedOut) }
                }
                XCTAssertEqual(failing, deletes.count)
            } catch let error as URLError { XCTAssertEqual(error.code, .timedOut) }
            XCTAssertEqual(files.value.count, 1)
            let left = Set(deletes.dropFirst(failing).compactMap { if case .delete(let id) = $0 { return id } else { return nil } })
            XCTAssertEqual(sync.pendingDeleteIDs, left)
            XCTAssertEqual(GroupMuteSync(storeDirectory: directory).pendingDeleteIDs, left)
        }
    }

    func testFailureStopsNewWritesAndRetryConverges() async throws {
        let target = try muted(0..<30)
        let plan = G.plan(target, current: defaults)
        for failing in stride(from: 0, to: plan.count, by: 3) {
            for reached in [false, true] {
                let result = try await run(plan, on: defaults, seed: UInt64(failing), failing: failing, reached: reached)
                XCTAssertTrue(result.failed)
                // only the writes already running finish after the failure.
                XCTAssertLessThanOrEqual(result.writes, failing + 8)
                let retry = try await run(G.plan(target, current: result.rules), on: result.rules, seed: UInt64(failing) + 1)
                let whole = try applying(plan, to: defaults)
                XCTAssertEqual(retry.rules.count, whole.count)
                XCTAssertTrue(whole.allSatisfy(retry.rules.contains))
                assertMentionsLead(retry.rules)
                XCTAssertTrue(G.plan(target, current: retry.rules).isEmpty)
            }
        }
    }

    func testAnchorsNetworksAndDeletesNeverOverlap() async throws {
        let old = try applying(G.plan(try muted(0..<20, network: true), current: defaults), to: defaults)
        let target = try muted(20..<40, network: true)
        let plan = G.plan(target, current: old)
        let running = Locked<[G.Operation]>([])
        let rules = Locked(old)
        let deletes = Locked<[G.Operation]>([])
        let saved = Set(plan.compactMap { if case .delete(let id) = $0 { return id } else { return nil } })
        let sync = GroupMuteSync()
        try await sync.apply(plan) { operation in
            running.change { $0.append(operation) }
            for _ in 0..<5 { await Task.yield() }
            let others = running.value
            if G.pairKey(operation) == nil { XCTAssertEqual(others, [operation]) }
            XCTAssertTrue(others.count <= 8)
            XCTAssertEqual(sync.pendingDeleteIDs, saved)
            if case .delete = operation { deletes.change { $0.append(operation) } }
            try rules.change { $0 = try self.applying([operation], to: $0) }
            running.change { list in list.removeAll { $0 == operation } }
        }
        XCTAssertEqual(deletes.value, G.clearGroupMutes(old.filter { rule in (0..<20).contains { self.pair($0).contains(rule.id) } }))
        XCTAssertTrue(sync.pendingDeleteIDs.isEmpty)
        XCTAssertEqual(rules.value.count, try applying(plan, to: old).count)
        try assertTiers(rules.value, pairs: 20..<40)
        XCTAssertTrue(G.plan(target, current: rules.value).isEmpty)
        for operation in G.plan(target, current: defaults) + G.clearGroupMutes(rules.value) where G.pairKey(operation) != nil {
            guard case .put(let rule, _) = operation else { return XCTFail("Only pair placements overlap here") }
            XCTAssertFalse(rule.id.contains("net.") || rule.id.hasSuffix("anchor"))
        }
    }

    /// Fails every write of the pass that replaces a chat's exception, before and after it reaches the
    /// server: the chat stays unmuted throughout, and the background retry reaches the same rules.
    private func checkReplacedException(from old: String, to new: String, deletes: Int) async throws {
        func target(_ rules: [G.Rule]) throws -> G.Desired {
            var current = G.Snapshot()
            current.overrides = rules
            return try desired(new, current)
        }
        var chosen = G.Snapshot()
        chosen.overrides = [G.explicitUnmute(id)]
        let bridge = G.Rule("bridge", [], [])
        let start = try applying(G.plan(try desired(old, chosen), current: [bridge] + defaults), to: [bridge] + defaults)
        XCTAssertEqual(start.filter { $0.exceptionRoom == id }.count, deletes)
        let plan = G.plan(try target(start), current: start)
        let expected = try applying(plan, to: start)
        // the order of a pass that deletes the old exception before it writes anything.
        let without = start.filter { rule in !plan.contains(.delete(rule.id)) }
        XCTAssertEqual(expected, try applying(G.plan(try target(start), current: without), to: without))

        for failing in plan.indices {
            for reached in [false, true] {
                let sync = GroupMuteSync()
                let rules = Locked(start), writes = Locked(0)
                let note = "write \(failing), reached \(reached)"
                do {
                    try await sync.reconcile {
                        try await sync.apply(plan) { operation in
                            let fails = writes.change { count in defer { count += 1 }; return count == failing }
                            if !fails || reached { try rules.change { $0 = try self.applying([operation], to: $0) } }
                            if fails { throw URLError(.timedOut) }
                        }
                    }
                    XCTFail("Expected a failed pass, \(note)")
                } catch let error as URLError { XCTAssertEqual(error.code, .timedOut) }
                XCTAssertEqual(writes.value, failing + 1)
                XCTAssertTrue(try target(rules.value).muted.isEmpty, note)

                sync.enable()
                XCTAssertTrue(sync.retry(), note)
                let retry = G.plan(try target(rules.value), current: rules.value, allowDeletes: sync.deletesOwed,
                                   pendingDeleteIDs: sync.pendingDeleteIDs)
                try await sync.reconcile(allowDeletes: sync.deletesOwed) {
                    try await sync.apply(retry) { operation in try rules.change { $0 = try self.applying([operation], to: $0) } }
                }
                XCTAssertEqual(rules.value, expected, note)
                XCTAssertTrue(try target(rules.value).muted.isEmpty, note)
                XCTAssertFalse(sync.retry(), note)
            }
        }
    }

    func testMutingANetworkKeepsAChatUnmutedByHandAtEveryFailure() async throws {
        let label = #"{"label":{"work":{"mute":"muted"}}}"#
        let both = #"{"network":{"whatsapp":{"mute":"muted"}},"label":{"work":{"mute":"muted"}}}"#
        try await checkReplacedException(from: label, to: #"{"network":{"whatsapp":{"mute":"muted"}}}"#, deletes: 1)
        try await checkReplacedException(from: label, to: both, deletes: 1)
        // and back, when only the label still mutes it.
        try await checkReplacedException(from: both, to: label, deletes: 5)
    }

    func testCancellationDuringTheLastRoomWriteStopsTheNetworkWrites() async throws {
        let plan = G.plan(try muted(0..<1, network: true), current: defaults)
        let last = try XCTUnwrap(plan.lastIndex { G.pairKey($0) != nil })
        XCTAssertLessThan(last, plan.count - 1)
        let held = HeldWrites()
        let sent = Locked<[G.Operation]>([])
        let sync = GroupMuteSync()
        let task = Task {
            try await sync.reconcile {
                try await sync.apply(plan) { operation in
                    sent.change { $0.append(operation) }
                    if operation == plan[last] { try await held.hold(operation) }
                }
            }
        }
        try await held.wait(for: 1)
        task.cancel()
        await held.take(0).finish.resume()
        do {
            try await task.value
            XCTFail("Expected a cancelled pass")
        } catch is CancellationError {}
        XCTAssertEqual(sent.value, Array(plan[...last]))
        sync.enable()
        XCTAssertTrue(sync.retry())
    }

    func testCancellationStopsNewWritesAndKeepsTheRetry() async throws {
        let plan = G.plan(try muted(0..<30), current: defaults)
        let held = HeldWrites()
        let sync = GroupMuteSync()
        let task = Task { try await sync.reconcile { try await sync.apply(plan) { try await held.hold($0) } } }
        for _ in 0..<4 { // the anchors
            try await held.wait(for: 1)
            await held.take(0).finish.resume()
        }
        try await held.wait(for: 8)
        task.cancel()
        // the writes already sent are waited for, and succeed.
        for left in (0..<8).reversed() {
            await held.take(0).finish.resume()
            try await held.wait(for: left)
        }
        do {
            try await task.value
            XCTFail("Expected a cancelled pass")
        } catch is CancellationError {}
        sync.enable()
        XCTAssertTrue(sync.retry())
    }
}
