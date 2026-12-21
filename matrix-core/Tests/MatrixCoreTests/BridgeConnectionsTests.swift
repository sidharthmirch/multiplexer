@testable import MatrixCore
import XCTest

final class BridgeConnectionsTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1000)

    func testLoginStatesAndLabels() throws {
        let data = Data(#"""
        {"network":{"displayname":"WhatsApp","network_id":"whatsapp"},"logins":[
          {"id":"a","name":" Work ","profile":{"name":" Alex "},"state_event":"CONNECTED","state_ts":400,
           "state":{"state_event":"STOPPED","timestamp":401}},
          {"id":"b","state_event":"STOPPED","state_ts":400},
          {"id":"c"},{"id":"d","state":{"state_event":"NEW_EVENT"}}
        ]}
        """#.utf8)
        let who = try JSONDecoder().decode(ConversationWhoami.self, from: data)
        let logins = who.connections(now: now)
        XCTAssertEqual(logins.map(\.status), [.reconnecting, .disconnected, .ok, .ok])
        XCTAssertEqual(logins.map(\.label), ["Alex (Work)", "b", "c", "d"])
        XCTAssertEqual(logins.first?.network, "whatsapp")
    }

    func testStatusAndGracePeriod() {
        for event in [nil, "", "UNKNOWN", "CONNECTED", "STARTING", "CONNECTING", "BACKFILLING"] {
            XCTAssertEqual(BridgeConnections.status(event: event, timestamp: 0, now: now), .ok)
        }
        for event in ["TRANSIENT_DISCONNECT", "STOPPED"] {
            XCTAssertEqual(BridgeConnections.status(event: event, timestamp: nil, now: now), .reconnecting)
            XCTAssertEqual(BridgeConnections.status(event: event, timestamp: 401, now: now), .reconnecting)
            XCTAssertEqual(BridgeConnections.status(event: event, timestamp: 400, now: now), .disconnected)
            XCTAssertEqual(BridgeConnections.status(event: event, timestamp: 999, now: now, grace: 1), .disconnected)
        }
        for event in ["BAD_CREDENTIALS", "LOGGED_OUT", "UNKNOWN_ERROR"] {
            XCTAssertEqual(BridgeConnections.status(event: event, timestamp: nil, now: now), .disconnected)
        }
        XCTAssertEqual(BridgeConnections.status(event: "UNCONFIGURED", timestamp: nil, now: now), .signedOut)
    }

    func testEmptyReachableBridgesAndMultipleLogins() {
        let healthy = BridgeConnection(network: "whatsapp", login: "a", label: "Home", status: .ok)
        let bad = BridgeConnection(network: "whatsapp", login: "b", label: "Work", status: .disconnected)
        let recovering = BridgeConnection(network: "signal", login: "c", label: "", status: .reconnecting)
        let signedOut = BridgeConnection(network: "telegram", login: "d", label: "", status: .signedOut)
        let issues = BridgeConnections.issues([healthy, bad, recovering, signedOut],
            reachable: ["whatsapp", "signal", "telegram", "facebook", "linkedin"],
            chatNetworks: ["whatsapp", "signal", "telegram", "instagram", "messenger", "discord"])
        XCTAssertEqual(issues, [bad, signedOut,
            BridgeConnection(network: "instagram", login: "", label: "", status: .signedOut),
            BridgeConnection(network: "messenger", login: "", label: "", status: .signedOut)])
        XCTAssertEqual(BridgeConnections.affectedChatNetworks("facebook"), ["instagram", "messenger"])
        XCTAssertEqual(BridgeConnections.affectedChatNetworks("whatsapp"), ["whatsapp"])
    }

    func testRefreshOnlyNotifiesChangesAndRetainsIssuesOnFailure() async {
        let health = BridgeHealth()
        let issues = BridgeConnections.issues([], reachable: ["facebook"], chatNetworks: ["instagram", "messenger"])
        let changed = expectation(description: "initial issues and recovery")
        changed.expectedFulfillmentCount = 2
        await health.refresh(now: now, fetch: { issues }, done: { changed.fulfill() })?.value
        XCTAssertEqual(health.snapshot(), issues)
        XCTAssertNil(health.refresh(now: now.addingTimeInterval(59), fetch: { [] }))
        await health.refresh(now: now.addingTimeInterval(60), fetch: { issues.reversed() },
                             done: { XCTFail("order changed only") })?.value
        await health.refresh(now: now.addingTimeInterval(120), fetch: { nil },
                             done: { XCTFail("failed request") })?.value
        XCTAssertEqual(health.snapshot(), issues)
        XCTAssertNil(health.refresh(now: now.addingTimeInterval(149), fetch: { [] }))
        await health.refresh(now: now.addingTimeInterval(150), fetch: { [] }, done: { changed.fulfill() })?.value
        XCTAssertEqual(health.snapshot(), [])
        await fulfillment(of: [changed], timeout: 1)
        await health.stop()
        XCTAssertNil(health.refresh(now: now.addingTimeInterval(300), fetch: { issues }))
    }
}
