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

    func testWhatsAppWarningLabelsKeepFullLoginNumbersNative() throws {
        let data = Data(#"""
        {"network":{"displayname":"WhatsApp","network_id":"whatsapp"},"logins":[
          {"id":"16045550123","name":"+1 (604) 555-0123","profile":{"name":"Work"}},
          {"id":"16045550124","profile":{"name":"Account 604-555-0124"}},
          {"id":"16045550125","profile":{"name":"16045550123"}}
        ]}
        """#.utf8)
        let who = try JSONDecoder().decode(ConversationWhoami.self, from: data)
        XCTAssertEqual(who.connections(now: now).map(\.label), ["Work", "··0124", "··0125"])
    }

    func testStatusAndGracePeriod() {
        for event in [nil, "", "UNKNOWN", "CONNECTED", "STARTING", "CONNECTING", "BACKFILLING"] {
            XCTAssertEqual(BridgeConnections.status(event: event, timestamp: 0, now: now), .ok)
        }
        for event in ["TRANSIENT_DISCONNECT", "STOPPED", "UNKNOWN_ERROR"] {
            XCTAssertEqual(BridgeConnections.status(event: event, timestamp: nil, now: now), .reconnecting)
            XCTAssertEqual(BridgeConnections.status(event: event, timestamp: 401, now: now), .reconnecting)
            XCTAssertEqual(BridgeConnections.status(event: event, timestamp: 400, now: now), .disconnected)
            XCTAssertEqual(BridgeConnections.status(event: event, timestamp: 999, now: now, grace: 1), .disconnected)
        }
        for event in ["BAD_CREDENTIALS", "LOGGED_OUT"] {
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

    func testMergeIssuesPreservesOnlyIssuesForFailedNetworks() {
        let meta = BridgeConnection(network: "instagram", login: "", label: "", status: .signedOut)
        let oldSignal = BridgeConnection(network: "signal", login: "alice", label: "alice", status: .disconnected)
        let newSignal = BridgeConnection(network: "signal", login: "bob", label: "bob", status: .disconnected)
        let merged = BridgeConnections.mergeIssues([meta, oldSignal], with: [newSignal], failedNetworks: ["facebook"])
        XCTAssertEqual(merged, [newSignal, meta])
    }

    func testPartialFailureKeepsWhatsAppIssueUntilBridgeRecovers() async {
        let health = BridgeHealth()
        let networks: Set<String> = ["whatsapp", "signal"]
        let issue = BridgeConnection(network: "whatsapp", login: "work", label: "work", status: .disconnected)
        let now = self.now
        let initial = http(whatsApp("BAD_CREDENTIALS"), signal)
        let changed = expectation(description: "WhatsApp disconnects and then recovers")
        changed.expectedFulfillmentCount = 2
        await health.refresh(now: now, chatNetworks: networks, fetch: { await initial.connections(now: now) },
                             done: { changed.fulfill() })?.value
        XCTAssertEqual(health.snapshot(), [issue])

        let partial = http(failure, signal)
        await health.refresh(now: now.addingTimeInterval(60), chatNetworks: networks,
                             fetch: { await partial.connections(now: now) },
                             done: { XCTFail("partial failure changed the issues") })?.value
        XCTAssertEqual(health.snapshot(), [issue])
        XCTAssertNil(health.refresh(now: now.addingTimeInterval(89), chatNetworks: networks, fetch: { nil }))

        let recovered = http(whatsApp("CONNECTED"), signal)
        await health.refresh(now: now.addingTimeInterval(90), chatNetworks: networks,
                             fetch: { await recovered.connections(now: now) }, done: { changed.fulfill() })?.value
        XCTAssertEqual(health.snapshot(), [])
        await fulfillment(of: [changed], timeout: 1)
    }

    func testFullFailureKeepsAllIssues() async {
        let health = BridgeHealth()
        let networks: Set<String> = ["whatsapp", "signal"]
        let now = self.now
        let signedOutSignal = ("whoami", 200, #"{"network":{"displayname":"Signal","network_id":"signal"},"logins":[]}"#)
        let initial = http(whatsApp("BAD_CREDENTIALS"), signedOutSignal)
        await health.refresh(now: now, chatNetworks: networks, fetch: { await initial.connections(now: now) })?.value
        let issues = health.snapshot()
        XCTAssertEqual(issues.map(\.network), ["whatsapp", "signal"])

        let failed = http(failure, failure)
        await health.refresh(now: now.addingTimeInterval(60), chatNetworks: networks,
                             fetch: { await failed.connections(now: now) },
                             done: { XCTFail("full failure changed the issues") })?.value
        XCTAssertEqual(health.snapshot(), issues)
    }

    func testRefreshOnlyNotifiesChangesAndRetainsIssuesOnFailure() async {
        let health = BridgeHealth()
        let networks: Set<String> = ["whatsapp"]
        let whatsapp = URL(string: "https://chat.example.org/whatsapp")!
        let issues = ["home", "work"].map {
            BridgeConnection(network: "whatsapp", login: $0, label: $0, status: .disconnected)
        }
        let initial = BridgeConnectionPoll(logins: issues, networksByBase: [whatsapp: "whatsapp"])
        let reordered = BridgeConnectionPoll(logins: issues.reversed(), networksByBase: initial.networksByBase)
        let empty = BridgeConnectionPoll(logins: [], networksByBase: [:])
        let changed = expectation(description: "initial issues and recovery")
        changed.expectedFulfillmentCount = 2
        await health.refresh(now: now, chatNetworks: networks, fetch: { initial }, done: { changed.fulfill() })?.value
        XCTAssertEqual(health.snapshot(), issues)
        XCTAssertNil(health.refresh(now: now.addingTimeInterval(59), chatNetworks: networks, fetch: { empty }))
        await health.refresh(now: now.addingTimeInterval(60), chatNetworks: networks, fetch: { reordered },
                             done: { XCTFail("order changed only") })?.value
        await health.refresh(now: now.addingTimeInterval(120), chatNetworks: networks, fetch: { nil },
                             done: { XCTFail("failed request") })?.value
        XCTAssertEqual(health.snapshot(), issues)
        XCTAssertNil(health.refresh(now: now.addingTimeInterval(149), chatNetworks: networks, fetch: { empty }))
        await health.refresh(now: now.addingTimeInterval(150), chatNetworks: networks, fetch: { empty },
                             done: { changed.fulfill() })?.value
        XCTAssertEqual(health.snapshot(), [])
        await fulfillment(of: [changed], timeout: 1)
        await health.stop()
        XCTAssertNil(health.refresh(now: now.addingTimeInterval(300), chatNetworks: networks, fetch: { initial }))
    }

    private let failure = ("whoami", 503, "{}")
    private let signal = ("whoami", 200, #"{"network":{"displayname":"Signal","network_id":"signal"},"logins":[{"id":"personal","state_event":"CONNECTED"}]}"#)

    private func whatsApp(_ state: String) -> (String, Int, String) {
        ("whoami", 200, #"{"network":{"displayname":"WhatsApp","network_id":"whatsapp"},"logins":[{"id":"work","state_event":"\#(state)"}]}"#)
    }

    private func http(_ whatsapp: (String, Int, String), _ signal: (String, Int, String)) -> ConversationHTTP {
        let bridges = ("mautrix", 200, #"{"fi.mau.bridges":["https://chat.example.org/a-whatsapp","https://chat.example.org/b-signal"]}"#)
        return ConversationsTests.http([bridges, whatsapp, signal], in: self)
    }
}
