@testable import MatrixCore
import XCTest

final class GroupMuteTests: XCTestCase {
    typealias G = GroupMute
    private let user = "@me:example.org"

    private func desired(_ json: String) throws -> G.Desired {
        G.desired(settings: try ScopeSettings(json: json), user: user)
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
        let initial = [G.Rule("other", [], []), G.Rule(G.prefix + "room.other", [], []), G.Rule(".m.rule.message", [], ["notify"])]
        let plan = G.plan(target, current: initial)
        let final = try applying(plan, to: initial)
        XCTAssertEqual(final.map(\.id), [initial[0].id, initial[1].id, G.anchor, G.netAnchor,
                                        G.prefix + "net.mention.signal", G.prefix + "net.signal", ".m.rule.message"])
        XCTAssertFalse(final[2].enabled)
        XCTAssertFalse(final[3].enabled)
        let sender = try XCTUnwrap(final[5].body["conditions"] as? [G.Object])
        XCTAssertEqual(sender.first?["pattern"] as? String, "@signal_*:example.org")
        let actions = try XCTUnwrap(final[4].body["actions"] as? [G.Object])
        XCTAssertEqual(actions.count, 1)
        XCTAssertEqual(actions.first?["set_tweak"] as? String, "highlight")
        let conditions = try XCTUnwrap(final[4].body["conditions"] as? [G.Object])
        XCTAssertEqual(conditions.last?["value"] as? String, user)
        XCTAssertEqual(final[5].body["actions"] as? [String], [])
        XCTAssertTrue(G.plan(target, current: final).isEmpty)
        for n in plan.indices {
            let partial = try applying(Array(plan.prefix(n)), to: initial)
            XCTAssertEqual(try applying(G.plan(target, current: partial), to: partial), final)
        }
        XCTAssertTrue(G.plan(.init(), current: final, allowDeletes: false).isEmpty)
        var reversed = final
        reversed.swapAt(4, 5)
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
        XCTAssertFalse(resumed.retry())
        XCTAssertTrue(resumed.enable())
        XCTAssertTrue(resumed.takeWork())
        XCTAssertTrue(resumed.needsReset)
        try await resumed.reconcile(reset: true) {}
        XCTAssertFalse(resumed.takeWork())
        let clean = GroupMuteSync(storeDirectory: directory)
        XCTAssertFalse(clean.enable())
        XCTAssertFalse(clean.retry())
    }
}
