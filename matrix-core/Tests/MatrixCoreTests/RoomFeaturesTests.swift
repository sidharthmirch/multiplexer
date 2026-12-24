@testable import MatrixCore
import XCTest

final class RoomFeaturesTests: XCTestCase {
    private let roomId = "!room+test:example.invalid"

    func testFreshPositiveAndNegativeEntriesSkipFetch() async {
        let clock = FeatureClock()
        let cache = RoomKinds(file: nil, now: { clock.now }, ttl: 60, negativeTTL: 5)
        cache.remember("positive", BridgedChat(kind: .direct, limits: RoomLimits(edit: 0)))
        cache.remember("negative", BridgedChat(kind: .group, limits: RoomLimits()))
        clock.advance(4)
        XCTAssertEqual(cache.limits("positive"), RoomLimits(edit: 0))
        XCTAssertEqual(cache.limits("negative"), RoomLimits())
        cache.ask(["positive", "negative"], limits: ["positive", "negative"], fetch: { _ in
            XCTFail("A fresh entry should skip the fetch")
            return nil
        }, done: {})
        await cache.stop()
    }

    func testLegacyEntryDiscoversKeyAndExpiryRefreshesSingleEventAfterReload() async throws {
        let clock = FeatureClock()
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        try json([roomId: ["kind": "direct", "receiver": "123", "limits": ["edit": 500]]]).write(to: file)
        let cache = RoomKinds(file: file, now: { clock.now }, ttl: 60)
        XCTAssertEqual(cache.limits(roomId), RoomLimits(edit: 500), "Legacy limits stay usable until refreshed")
        let key = "bridge/a b"
        let http = FeatureHTTP([
            (200, try json([event(key, ["edit_max_age": 20])])),
            (200, try json(["delete_max_age": 45]))
        ])
        let features = reader(http)
        let id = roomId
        let discovered = expectation(description: "discover the key")
        cache.ask([id], limits: [id], fetch: { id in
            await features.fetch(roomId: id, cached: cache.chat(id), at: clock.now)
        }, done: { discovered.fulfill() })
        await fulfillment(of: [discovered], timeout: 2)
        await cache.stop()
        let reloaded = RoomKinds(file: file, now: { clock.now }, ttl: 60)
        XCTAssertEqual(reloaded.limits(id), RoomLimits(edit: 20))
        XCTAssertEqual(reloaded.chat(id)?.featureStateKeys, [key])
        clock.advance(60)
        XCTAssertEqual(reloaded.limits(id), RoomLimits(edit: 20))
        let refreshed = expectation(description: "refresh the expired entry")
        reloaded.ask([id], limits: [id], fetch: { id in
            await features.fetch(roomId: id, cached: reloaded.chat(id), at: clock.now)
        }, done: { refreshed.fulfill() })
        await fulfillment(of: [refreshed], timeout: 2)
        await reloaded.stop()
        XCTAssertEqual(reloaded.limits(id), RoomLimits(delete: 45))
        XCTAssertEqual(reloaded.kind(id), .direct)
        XCTAssertEqual(reloaded.receiver(id), "123")
        let urls = await http.urls
        XCTAssertEqual(urls.count, 2)
        try assertDiscovery(XCTUnwrap(urls.first))
        XCTAssertTrue(urls.last?.absoluteString.hasSuffix("/state/com.beeper.room_features/bridge%2Fa%20b") == true)
    }

    func testExpiredNegativeEntrySkipsRoomListButRefreshesOnOpen() async throws {
        let clock = FeatureClock()
        let http = FeatureHTTP([(200, try json([])), (200, try json([event("", ["edit_max_age": 30])]))])
        let features = reader(http)
        let cache = RoomKinds(file: nil, now: { clock.now }, ttl: 60, negativeTTL: 5)
        let missing = await features.fetch(roomId: roomId, cached: nil, at: clock.now)
        cache.remember(roomId, try XCTUnwrap(missing))
        clock.advance(5)
        XCTAssertEqual(cache.limits(roomId), RoomLimits())
        cache.remember("positive", BridgedChat(kind: .direct, limits: RoomLimits(edit: 10)))
        clock.advance(60)
        let listed = expectation(description: "refresh only the positive entry from the room list")
        cache.ask([roomId, "positive"], limits: [roomId, "positive"], refreshNegativeLimits: false, fetch: { id in
            XCTAssertEqual(id, "positive")
            return BridgedChat(kind: .direct, limits: RoomLimits(edit: 20))
        }, done: { listed.fulfill() })
        await fulfillment(of: [listed], timeout: 2)
        XCTAssertEqual(cache.limits(roomId), RoomLimits())

        let enabled = expectation(description: "discover newly enabled features")
        cache.ask([roomId], limits: [roomId], fetch: { id in
            await features.fetch(roomId: id, cached: cache.chat(id), at: clock.now)
        }, done: { enabled.fulfill() })
        await fulfillment(of: [enabled], timeout: 2)
        await cache.stop()
        XCTAssertEqual(cache.limits(roomId), RoomLimits(edit: 30))
        XCTAssertEqual(cache.chat(roomId)?.featureStateKeys, [""])
        let urls = await http.urls
        XCTAssertEqual(urls.count, 2)
        try assertDiscovery(XCTUnwrap(urls.first))
    }

    func testOnly404DiscoversReplacementKey() async throws {
        var cached = BridgedChat(kind: .group, limits: RoomLimits(edit: 20))
        cached.featureStateKeys = [""]
        let body = try json([:])
        let replaced = FeatureHTTP([(404, body), (200, try json([event("replacement", ["delete_max_age": 75])]))])
        let result = await reader(replaced).fetch(roomId: roomId, cached: cached)
        XCTAssertEqual(result?.limits, RoomLimits(delete: 75))
        XCTAssertEqual(result?.featureStateKeys, ["replacement"])
        let urls = await replaced.urls
        XCTAssertEqual(urls.count, 2)
        XCTAssertTrue(urls.first?.absoluteString.hasSuffix("/state/com.beeper.room_features/") == true)
        try assertDiscovery(XCTUnwrap(urls.last))

        for status in [403, 429, 500] {
            let failure = FeatureHTTP([(status, body)])
            let unavailable = await reader(failure).fetch(roomId: roomId, cached: cached)
            let attempts = await failure.urls.count
            XCTAssertNil(unavailable)
            XCTAssertEqual(attempts, 1)
        }
        let malformed = FeatureHTTP([(404, body), (200, body)])
        let unavailable = await reader(malformed).fetch(roomId: roomId, cached: cached)
        XCTAssertNil(unavailable, "An invalid room state response is not a negative cache entry")

        let removed = FeatureHTTP([(404, body), (200, try json([]))])
        let absent = await reader(removed).fetch(roomId: roomId, cached: cached)
        XCTAssertEqual(absent?.limits, RoomLimits())
        XCTAssertEqual(absent?.featureStateKeys, [])
    }

    func testSplitLimitsKeepUsingRoomState() async throws {
        let events = [event("", ["delete_max_age": 40]), event("bridge", ["edit_max_age": 20])]
        let body = try json(events)
        let http = FeatureHTTP([(200, body), (200, body)])
        let features = reader(http)
        let discovered = await features.fetch(roomId: roomId, cached: nil)
        let refreshed = await features.fetch(roomId: roomId, cached: discovered)
        XCTAssertEqual(refreshed?.limits, RoomLimits(edit: 20, delete: 40))
        let urls = await http.urls
        XCTAssertEqual(urls.count, 2)
        try assertDiscovery(XCTUnwrap(urls.last))
    }

    func testFailedRefreshKeepsExpiredLimits() async {
        let clock = FeatureClock()
        let cache = RoomKinds(file: nil, now: { clock.now }, ttl: 60)
        cache.remember(roomId, BridgedChat(kind: .direct, limits: RoomLimits(edit: 20)))
        clock.advance(60)
        let id = roomId
        let attempted = expectation(description: "attempt an expired-limit refresh")
        cache.ask([id], limits: [id], fetch: { _ in
            XCTAssertEqual(cache.limits(id), RoomLimits(edit: 20))
            attempted.fulfill()
            return nil
        }, done: { XCTFail("Failed refresh must not publish a new value") })
        await fulfillment(of: [attempted], timeout: 2)
        await cache.stop()
        XCTAssertEqual(cache.limits(id), RoomLimits(edit: 20))
    }

    func testPeriodicDiscoveryFindsSecondKeyAfterCachedKeyReturns200() async throws {
        let clock = FeatureClock()
        let first = event("first", ["edit_max_age": 20])
        let second = event("second", ["delete_max_age": 75])
        let http = FeatureHTTP([
            (200, try json([first])),
            (200, try json(["edit_max_age": 25])),
            (200, try json([first, second]))
        ])
        let features = reader(http)
        let discovered = await features.fetch(roomId: roomId, cached: nil, at: clock.now)
        clock.advance(23 * 3600)
        let refreshed = await features.fetch(roomId: roomId, cached: try XCTUnwrap(discovered), at: clock.now)
        XCTAssertEqual(refreshed?.limits, RoomLimits(edit: 25))
        clock.advance(3600)
        let rediscovered = await features.fetch(roomId: roomId, cached: try XCTUnwrap(refreshed), at: clock.now)
        XCTAssertEqual(rediscovered?.limits, RoomLimits(edit: 20, delete: 75))
        XCTAssertEqual(rediscovered?.featureStateKeys, ["first", "second"])
        let urls = await http.urls
        XCTAssertEqual(urls.count, 3)
        try assertDiscovery(XCTUnwrap(urls.first))
        XCTAssertTrue(urls.contains { $0.path.hasSuffix("/state/com.beeper.room_features/first") })
        try assertDiscovery(XCTUnwrap(urls.last))
    }

    private func reader(_ http: FeatureHTTP) -> RoomFeatures {
        RoomFeatures(base: URL(string: "https://example.invalid/prefix")!, accessToken: "") { request in
            try await http.load(request)
        }
    }

    private func json(_ value: Any) throws -> Data { try JSONSerialization.data(withJSONObject: value) }

    private func event(_ key: String, _ content: [String: Any]) -> [String: Any] {
        ["type": BridgedChat.featureType, "state_key": key, "content": content]
    }

    private func assertDiscovery(_ url: URL) {
        XCTAssertEqual(url.path, "/prefix/_matrix/client/v3/rooms/\(roomId)/state")
        XCTAssertNil(url.query)
    }
}

private final class FeatureClock: @unchecked Sendable {
    private let lock = NSLock()
    private var date = Date(timeIntervalSince1970: 1000)
    var now: Date { lock.withLock { date } }
    func advance(_ seconds: TimeInterval) { lock.withLock { date.addTimeInterval(seconds) } }
}

private actor FeatureHTTP {
    private var replies: [(Int, Data)]
    private(set) var urls: [URL] = []

    init(_ replies: [(Int, Data)]) { self.replies = replies }

    func load(_ request: URLRequest) throws -> (Data, URLResponse) {
        let url = try XCTUnwrap(request.url)
        urls.append(url)
        guard !replies.isEmpty else { throw URLError(.badServerResponse) }
        let (status, data) = replies.removeFirst()
        return (data, try XCTUnwrap(HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil)))
    }
}
