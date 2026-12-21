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
        XCTAssertEqual(choice.rooms.first?.body["actions"] as? [String], ["notify"])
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
        current.overrides = [G.unmute(id)]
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
        let initial = [G.unmute(id), G.Rule("bridge", [], []), G.Rule(".m.rule.message", [], ["notify"])]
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
        XCTAssertTrue(G.explicitUnmute(id, current: final).isEmpty)
        let defaults = [initial[2]]
        let fresh = try applying(G.plan(target, current: defaults), to: defaults)
        let excepted = try applying(G.explicitUnmute(id, current: fresh), to: fresh)
        XCTAssertEqual(excepted.first, G.unmute(id))
        XCTAssertTrue(G.plan(target, current: excepted).isEmpty)
    }

    func testRuleAndURLComponents() throws {
        let unsafe = "!a/b\\c:host"
        let key = G.component(unsafe)
        XCTAssertFalse(key.contains("/"))
        XCTAssertFalse(key.contains("\\"))
        XCTAssertNotEqual(key, G.component(key))
        let base = try XCTUnwrap(URL(string: "https://example.org/proxy"))
        let url = try PushRulesServer.endpoint(base, id: "!a?#%:host", position: .after("a+b/c&d"))
        XCTAssertEqual(url.absoluteString, "https://example.org/proxy/_matrix/client/v3/pushrules/global/override/%21a%3F%23%25%3Ahost?after=a%2Bb%2Fc%26d")
    }
}
