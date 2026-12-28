@testable import MatrixCore
import MatrixRustSDK
import XCTest

/// The inbox reads its chats' bridge state by the page, and one chat at a time where it cannot.
/// Driven through the account's own room read, against a fake server.
final class BridgeInfoTests: XCTestCase {
    private let rooms = (0..<230).map { "!room\($0):x" }

    override class func setUp() {
        URLProtocol.registerClass(FakeHomeserver.self)
        URLProtocol.registerClass(FakeBridgeServer.self)
    }
    override class func tearDown() {
        URLProtocol.unregisterClass(FakeBridgeServer.self)
        URLProtocol.unregisterClass(FakeHomeserver.self)
    }

    /// What the bridge wrote in each room: nothing, one event with its own key, or several.
    private func state(_ room: String) -> [[String: Any]] {
        let i = rooms.firstIndex(of: room)!
        let member: [String: Any] = ["type": "m.room.member", "state_key": "@a:x", "content": ["membership": "join"]]
        if i % 4 == 0 { return [member] }
        func bridge(_ key: String, _ content: [String: Any]) -> [String: Any] {
            ["type": i % 4 == 1 ? "uk.half-shot.bridge" : "m.bridge", "state_key": key, "content": content]
        }
        return [
            member,
            bridge("whatsapp/\(i)", i % 4 == 3 ? [:] : ["com.beeper.room_type": "dm"]),
            bridge("whatsapp/\(i)/second", ["channel": ["fi.mau.receiver": "1555\(i)"]]),
            ["type": "com.beeper.room_features", "state_key": "whatsapp", "content": ["edit_max_age": i]],
        ]
    }

    /// The sliding sync answer: of each room's state, only the events the request asks for.
    private func answer(_ body: [String: Any], leavingOut: String? = nil) -> (Int, Data) {
        let wanted = body["room_subscriptions"] as! [String: [String: Any]]
        var found: [String: Any] = [:]
        for (room, request) in wanted where room != leavingOut {
            let types = request["required_state"] as! [[String]]
            let required = state(room).filter { event in
                types.contains { $0[0] == event["type"] as! String && ($0[1] == "*" || $0[1] == event["state_key"] as! String) }
            }
            found[room] = required.isEmpty ? ["initial": true] : ["initial": true, "required_state": required]
        }
        return (200, try! JSONSerialization.data(withJSONObject: ["pos": "1", "rooms": found]))
    }

    private func account(_ sync: @escaping @Sendable ([String: Any]) -> (Int, Data)?) throws -> MatrixAccount {
        FakeHomeserverState.shared.reset()
        let server = FakeBridgeServer.Script()
        server.sync = sync
        server.state = { try! JSONSerialization.data(withJSONObject: self.state($0)) }
        FakeBridgeServer.script = server
        let client = FakeClient()
        client.knownRooms = rooms.map(BridgedRoom.init)
        return try fakeAccount(client, in: self)
    }

    /// Reads the inbox, waits for every chat's kind, and returns the requests made.
    private func read(_ sync: @escaping @Sendable ([String: Any]) -> (Int, Data)?) async throws -> FakeBridgeServer.Script {
        let account = try account(sync)
        _ = try await account.storedRooms()
        for _ in 0..<2000 where rooms.contains(where: { account.roomKinds.kind($0) == nil }) {
            try await Task.sleep(nanoseconds: 5_000_000)
        }
        await account.roomKinds.stop()
        XCTAssertEqual(FakeBridgeServer.script.syncURLs, ["/_matrix/client/unstable/org.matrix.simplified_msc3575/sync"])
        // the pages, and each room read alone after them.
        XCTAssertEqual(FakeBridgeServer.script.authorizations, ["Bearer t"])
        let kinds = account.roomKinds
        for (i, room) in rooms.enumerated() {
            // a group's receiver is not kept.
            XCTAssertEqual(kinds.kind(room), i % 4 == 0 ? .unknown : (i % 4 == 3 ? .group : .direct), room)
            XCTAssertEqual(kinds.receiver(room), i % 4 == 0 ? "" : (i % 4 == 3 ? nil : "1555\(i)"), room)
            XCTAssertEqual(kinds.limits(room), RoomLimits(edit: i % 4 == 0 ? nil : i), room)
        }
        return FakeBridgeServer.script
    }

    private func subscribed(_ body: [String: Any]) -> [String] {
        (body["room_subscriptions"] as! [String: Any]).keys.sorted()
    }

    func testOnePageAtATimeWithOnlyTheBridgeStates() async throws {
        let paged = try await read { self.answer($0) }
        XCTAssertEqual(paged.syncs.map(subscribed),
                       [Array(rooms[0..<100]), Array(rooms[100..<200]), Array(rooms[200...])].map { $0.sorted() })
        XCTAssertEqual(paged.mostAtOnce, 1)
        XCTAssertEqual(paged.singles, [])
        for body in paged.syncs {
            XCTAssertEqual(body.keys.sorted(), ["conn_id", "room_subscriptions"])
            XCTAssertEqual(body["conn_id"] as? String, "mux-bridge-info")
            let room = (body["room_subscriptions"] as! [String: [String: Any]]).values.first!
            XCTAssertEqual(room["timeline_limit"] as? Int, 0)
            XCTAssertEqual(room["required_state"] as? [[String]],
                           [["m.bridge", "*"], ["uk.half-shot.bridge", "*"], ["com.beeper.room_features", "*"]])
        }
    }

    func testARoomTheAnswerLeavesOutIsReadAlone() async throws {
        let missing = rooms[7]
        let partly = try await read { self.answer($0, leavingOut: missing) }
        XCTAssertEqual(partly.singles, [missing])
    }

    func testOneFailedPageSendsTheRoomsLeftToBeReadAlone() async throws {
        // nil: the request runs out of its own time.
        let failures: [(Int, Data)?] = [(404, Data(#"{"errcode":"M_UNRECOGNIZED"}"#.utf8)), (200, Data("<html>".utf8)), nil]
        for failure in failures {
            let failed = try await read { _ in failure }
            XCTAssertEqual(failed.syncs.count, 1)
            XCTAssertEqual(failed.singles.sorted(), rooms.sorted())
            XCTAssertEqual(failed.timeouts, [15])
        }
    }

    func testAFailedSecondPageKeepsTheFirst() async throws {
        let first = rooms[0]
        let lost = try await read { body in self.subscribed(body).contains(first) ? self.answer(body) : (500, Data()) }
        XCTAssertEqual(lost.syncs.count, 2)
        XCTAssertEqual(lost.singles.sorted(), rooms[100...].sorted())
    }

    func testASignOutDoesNotWaitForAHangingRead() async throws {
        let account = try account { _ in (0, Data()) }
        _ = try await account.storedRooms()
        for _ in 0..<400 where FakeBridgeServer.script.syncs.isEmpty { try await Task.sleep(nanoseconds: 5_000_000) }
        let start = Date()
        await account.roomKinds.stop()
        XCTAssertLessThan(Date().timeIntervalSince(start), 10)
        XCTAssertEqual(FakeBridgeServer.script.syncs.count, 1)
        XCTAssertEqual(FakeBridgeServer.script.singles, [])
        XCTAssertTrue(rooms.allSatisfy { account.roomKinds.kind($0) == nil })
    }
}

/// A WhatsApp chat with one person that is not marked direct: its bridge has the last word.
private final class BridgedRoom: FakeRoom, @unchecked Sendable {
    override func isDirect() async -> Bool { false }
    override func roomInfo() async throws -> RoomInfo {
        var info = fakeRoomInfo(roomId)
        info.isDirect = false
        info.activeMembersCount = 2
        info.serviceMembers = ["@whatsappbot:home.test"]
        return info
    }
}

/// The server's bridge state requests. A sync answered with status 0 never answers.
private final class FakeBridgeServer: URLProtocol {
    final class Script: @unchecked Sendable {
        @FakeLocked var syncs: [[String: Any]] = []
        @FakeLocked var singles: [String] = []
        @FakeLocked var timeouts: Set<TimeInterval> = []
        @FakeLocked var authorizations: Set<String> = []
        @FakeLocked var syncURLs: Set<String> = []
        @FakeLocked var atOnce = 0
        @FakeLocked var mostAtOnce = 0
        var sync: @Sendable ([String: Any]) -> (Int, Data)? = { _ in nil }
        var state: @Sendable (String) -> Data = { _ in Data() }
    }
    nonisolated(unsafe) static var script = Script()
    private var synced: (Int, Data)?

    override class func canInit(with request: URLRequest) -> Bool {
        guard let url = request.url, url.host == "home.test" else { return false }
        return url.path.hasSuffix("msc3575/sync") || url.path.hasSuffix("/state")
    }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        let script = Self.script, url = request.url!
        script.authorizations.insert(request.value(forHTTPHeaderField: "Authorization") ?? "")
        if url.path.hasSuffix("/state") {
            let room = url.pathComponents[url.pathComponents.count - 2]
            script.singles.append(room)
            return respond(200, script.state(room))
        }
        script.timeouts.insert(request.timeoutInterval)
        let parts = URLComponents(url: url, resolvingAgainstBaseURL: false)!
        script.syncURLs.insert(parts.percentEncodedPath + (parts.percentEncodedQuery.map { "?" + $0 } ?? ""))
        script.atOnce += 1
        script.mostAtOnce = max(script.mostAtOnce, script.atOnce)
        let stream = request.httpBodyStream!
        stream.open()
        var data = Data(), bytes = [UInt8](repeating: 0, count: 4096)
        while case let n = stream.read(&bytes, maxLength: bytes.count), n > 0 { data.append(contentsOf: bytes[..<n]) }
        let body = try! JSONSerialization.jsonObject(with: data) as! [String: Any]
        script.syncs.append(body)
        synced = script.sync(body)
        // answered a little later, so a page asked for before this one is answered overlaps it.
        if synced?.0 != 0 { perform(#selector(answerSync), with: nil, afterDelay: 0.05) }
    }
    @objc private func answerSync() {
        Self.script.atOnce -= 1
        guard let (status, answer) = synced else { client?.urlProtocol(self, didFailWithError: URLError(.timedOut)); return }
        respond(status, answer)
    }
    private func respond(_ status: Int, _ data: Data) {
        let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: data)
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() { NSObject.cancelPreviousPerformRequests(withTarget: self) }
}
