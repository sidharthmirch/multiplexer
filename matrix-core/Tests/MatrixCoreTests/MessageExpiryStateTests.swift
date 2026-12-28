@testable import MatrixCore
import XCTest

final class MessageExpiryStateTests: XCTestCase {
    func testBridgeKeyedOfferWinsOverUnrelatedAndUnusableEvents() throws {
        let state = Data("""
        [
          {"type":"m.room.name","state_key":"","content":{"disappearing_timer":{"types":["after_send"],"timers":[1]}}},
          {"type":"m.bridge","state_key":"left","sender":"@old:x","content":{}},
          {"type":"m.bridge","state_key":"bridge-v2","sender":"@bot:x","content":{"protocol":{"id":"whatsapp"}}},
          {"type":"m.bridge","state_key":"other","sender":"@other:x","content":{"protocol":{"id":"example"}}},
          {"type":"com.beeper.room_features","state_key":"other","sender":"@bot:x","content":{"disappearing_timer":{"types":["after_send"],"timers":[3]}}},
          {"type":"com.beeper.room_features","state_key":"left","sender":"@old:x","content":{"disappearing_timer":{"types":["after_send"],"timers":[4]}}},
          {"type":"com.beeper.room_features","state_key":"bridge-old","sender":"@bot:x","content":{"disappearing_timer":{"types":["after_send"],"timers":[2]}}},
          {"type":"com.beeper.room_features","state_key":"bridge-v2","sender":"@bot:x","content":{"disappearing_timer":{"types":["after_send"],"timers":[604800000,0,86400000,-1]}}}
        ]
        """.utf8)

        let keyed = try events(state)
        let fallback: [String: Any] = ["type": MessageExpiry.featuresEventType, "state_key": "",
                                       "content": ["disappearing_timer": ["types": ["after_send"], "timers": [5]]]]
        XCTAssertEqual(MessageExpiry.offeredChoices(in: keyed), [86_400_000, 604_800_000])
        XCTAssertEqual(MessageExpiry.offeredChoices(in: [fallback] + keyed), [86_400_000, 604_800_000])
        XCTAssertEqual(MessageExpiry.offeredChoices(in: keyed + [fallback]), [86_400_000, 604_800_000])
    }

    func testEmptyStateKeyStillOffersTimers() throws {
        let state = Data("""
        [{"type":"com.beeper.room_features","state_key":"","content":{"disappearing_timer":{"types":["after_send"],"timers":[86400000]}}}]
        """.utf8)

        XCTAssertEqual(try MessageExpiry.offeredChoices(in: events(state)), [86_400_000])
    }

    func testNoUsableOfferLeavesExpiryUnavailable() throws {
        let state = Data("""
        [
          {"type":"com.beeper.room_features","state_key":"bridge-v2","content":{}},
          {"type":"com.beeper.room_features","state_key":"","content":{"disappearing_timer":{"types":["after_send"],"timers":[0]}}}
        ]
        """.utf8)

        XCTAssertNil(try MessageExpiry.offeredChoices(in: events(state)))
        XCTAssertNil(MessageExpiry.offeredChoices(in: []))
    }

    // a timer is a menu row's key and what is sent back: whole milliseconds above zero, each once.
    func testOnlyUniquePositiveWholeMillisecondsAreTimers() throws {
        XCTAssertEqual(MessageExpiry.choices(from: ["disappearing_timer": ["types": ["after_send"], "timers": [true, 1.7, 1]]]), [1])

        let state = Data("""
        [{"type":"com.beeper.room_features","state_key":"","content":{"disappearing_timer":{"types":["after_send"],
          "timers":[true,false,1.7,1,1,"2",null,0,-5,1e30,86400000.0,86400000]}}}]
        """.utf8)

        XCTAssertEqual(try MessageExpiry.offeredChoices(in: events(state)), [1, 86_400_000])
        XCTAssertNil(MessageExpiry.choices(from: ["disappearing_timer": ["types": ["after_send"], "timers": [Double.nan, Double.infinity]]]))
        // more digits than a Double holds: it is not 1.
        let precise = try events(Data(#"[{"timers":[1.00000000000000001]}]"#.utf8))[0]["timers"]
        XCTAssertNil(MessageExpiry.milliseconds((precise as? [Any])?.first))
    }

    private func events(_ state: Data) throws -> [[String: Any]] {
        try XCTUnwrap(JSONSerialization.jsonObject(with: state) as? [[String: Any]])
    }
}
