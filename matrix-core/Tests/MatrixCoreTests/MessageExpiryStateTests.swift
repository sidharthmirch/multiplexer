@testable import MatrixCore
import XCTest

final class MessageExpiryStateTests: XCTestCase {
    func testBridgeKeyedOfferWinsOverUnrelatedAndUnusableEvents() throws {
        let state = Data("""
        [
          {"type":"m.room.name","state_key":"","content":{"disappearing_timer":{"types":["after_send"],"timers":[1]}}},
          {"type":"com.beeper.room_features","state_key":"","content":{}},
          {"type":"com.beeper.room_features","state_key":"bridge-old","content":{"disappearing_timer":{"types":["after_read"],"timers":[2]}}},
          {"type":"com.beeper.room_features","state_key":"bridge-v2","content":{"disappearing_timer":{"types":["after_send"],"timers":[604800000,0,86400000,-1]}}}
        ]
        """.utf8)

        XCTAssertEqual(try MessageExpiry.offeredChoices(in: events(state)), [86_400_000, 604_800_000])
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

    private func events(_ state: Data) throws -> [[String: Any]] {
        try XCTUnwrap(JSONSerialization.jsonObject(with: state) as? [[String: Any]])
    }
}
