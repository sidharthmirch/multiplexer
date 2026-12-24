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
        XCTAssertEqual(choice.networks.count, 2)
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
        var saved = false
        var written: [G.Operation] = []
        try await sync.apply(allowed, beforeWrites: { saved = true }) { operation in
            XCTAssertTrue(saved)
            written.append(operation)
        }
        XCTAssertEqual(written, allowed)

        let legacyRules = try applying(oversized, to: defaults)
        let cleanup = G.clearGroupMutes(legacyRules)
        XCTAssertGreaterThan(cleanup.count, 204)
        written.removeAll()
        try await sync.apply(cleanup) { written.append($0) }
        XCTAssertEqual(written, cleanup)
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
        current.overrides = [legacy] + defaults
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

    func testFailedPartialUnmutePersistsExactDeletesAndClearsEachSuccess() async throws {
        try await checkPartialUnmute(relaunch: false)
    }

    func testFailedPartialUnmuteResumesAfterRelaunch() async throws {
        try await checkPartialUnmute(relaunch: true)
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
        var rules = try applying(G.plan(both, current: defaults), to: defaults)
        let canDelete = resumed.deletesOwed
        XCTAssertTrue(canDelete)
        try await resumed.reconcile(allowDeletes: canDelete) {
            try await resumed.apply(G.plan(signal, current: rules, allowDeletes: canDelete)) { operation in
                XCTAssertFalse(GroupMuteSync(storeDirectory: directory).deletesOwed)
                rules = try applying([operation], to: rules)
            }
        }
        XCTAssertEqual(rules, try applying(G.plan(signal, current: defaults), to: defaults))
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
        let background = G.plan(signal, current: rules, allowDeletes: false, pendingDeleteIDs: retry.pendingDeleteIDs)
        XCTAssertEqual(background, [.delete(mute), .delete(mention)])
        try await retry.reconcile(allowDeletes: false) {
            try await retry.apply(background) { operation in
                if operation == .delete(mention) {
                    XCTAssertEqual(GroupMuteSync(storeDirectory: directory).pendingDeleteIDs, [mention])
                }
                rules = try applying([operation], to: rules)
            }
        }
        XCTAssertEqual(rules, expected)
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
