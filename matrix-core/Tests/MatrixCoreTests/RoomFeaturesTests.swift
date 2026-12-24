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
        XCTAssertNil(cache.limits(roomId), "Legacy limits lack a timestamp")
        let key = "bridge/a b"
        let http = FeatureHTTP([
            (200, try sync([event(key, ["edit_max_age": 20])])),
            (200, try json(["delete_max_age": 45]))
        ])
        let features = reader(http)
        let id = roomId
        let discovered = expectation(description: "discover the key")
        cache.ask([id], limits: [id], fetch: { id in
            await features.fetch(roomId: id, cached: cache.chat(id))
        }, done: { discovered.fulfill() })
        await fulfillment(of: [discovered], timeout: 2)
        await cache.stop()
        let reloaded = RoomKinds(file: file, now: { clock.now }, ttl: 60)
        XCTAssertEqual(reloaded.limits(id), RoomLimits(edit: 20))
        XCTAssertEqual(reloaded.chat(id)?.featureStateKeys, [key])
        clock.advance(60)
        XCTAssertNil(reloaded.limits(id))
        let refreshed = expectation(description: "refresh the expired entry")
        reloaded.ask([id], limits: [id], fetch: { id in
            await features.fetch(roomId: id, cached: reloaded.chat(id))
        }, done: { refreshed.fulfill() })
        await fulfillment(of: [refreshed], timeout: 2)
        await reloaded.stop()
        XCTAssertEqual(reloaded.limits(id), RoomLimits(delete: 45))
        XCTAssertEqual(reloaded.kind(id), .direct)
        XCTAssertEqual(reloaded.receiver(id), "123")
        let urls = await http.urls
        XCTAssertEqual(urls.count, 2)
        try assertDiscovery(XCTUnwrap(urls.first), types: [BridgedChat.featureType])
        XCTAssertTrue(urls.last?.absoluteString.hasSuffix("/state/com.beeper.room_features/bridge%2Fa%20b") == true)
    }

    func testNegativeEntryExpiresAndNewFeaturesAreFound() async throws {
        let clock = FeatureClock()
        let http = FeatureHTTP([(200, try sync([])), (200, try sync([event("", ["edit_max_age": 30])]))])
        let features = reader(http)
        let cache = RoomKinds(file: nil, now: { clock.now }, ttl: 60, negativeTTL: 5)
        let missing = await features.fetch(roomId: roomId, cached: nil)
        cache.remember(roomId, try XCTUnwrap(missing))
        clock.advance(5)
        XCTAssertNil(cache.limits(roomId))
        let enabled = expectation(description: "discover newly enabled features")
        cache.ask([roomId], limits: [roomId], fetch: { id in
            await features.fetch(roomId: id, cached: cache.chat(id))
        }, done: { enabled.fulfill() })
        await fulfillment(of: [enabled], timeout: 2)
        await cache.stop()
        XCTAssertEqual(cache.limits(roomId), RoomLimits(edit: 30))
        XCTAssertEqual(cache.chat(roomId)?.featureStateKeys, [""])
        let urls = await http.urls
        XCTAssertEqual(urls.count, 2)
        try assertDiscovery(XCTUnwrap(urls.first), types: BridgedChat.bridgeTypes + [BridgedChat.featureType])
    }

    func testOnly404DiscoversReplacementKey() async throws {
        var cached = BridgedChat(kind: .group, limits: RoomLimits(edit: 20))
        cached.featureStateKeys = [""]
        let body = try json([:])
        let replaced = FeatureHTTP([(404, body), (200, try sync([event("replacement", ["delete_max_age": 75])]))])
        let result = await reader(replaced).fetch(roomId: roomId, cached: cached)
        XCTAssertEqual(result?.limits, RoomLimits(delete: 75))
        XCTAssertEqual(result?.featureStateKeys, ["replacement"])
        let urls = await replaced.urls
        XCTAssertEqual(urls.count, 2)
        XCTAssertTrue(urls.first?.absoluteString.hasSuffix("/state/com.beeper.room_features/") == true)
        try assertDiscovery(XCTUnwrap(urls.last), types: [BridgedChat.featureType])

        for status in [403, 429, 500] {
            let failure = FeatureHTTP([(status, body)])
            let unavailable = await reader(failure).fetch(roomId: roomId, cached: cached)
            let attempts = await failure.urls.count
            XCTAssertNil(unavailable)
            XCTAssertEqual(attempts, 1)
        }
        let malformed = FeatureHTTP([(404, body), (200, body)])
        let unavailable = await reader(malformed).fetch(roomId: roomId, cached: cached)
        XCTAssertNil(unavailable, "An invalid sync response is not a negative cache entry")

        let removed = FeatureHTTP([(404, body), (200, try sync([]))])
        let absent = await reader(removed).fetch(roomId: roomId, cached: cached)
        XCTAssertEqual(absent?.limits, RoomLimits())
        XCTAssertEqual(absent?.featureStateKeys, [])
    }

    func testSplitLimitsKeepUsingFilteredDiscovery() async throws {
        let events = [event("", ["delete_max_age": 40]), event("bridge", ["edit_max_age": 20])]
        let body = try sync(events)
        let http = FeatureHTTP([(200, body), (200, body)])
        let features = reader(http)
        let discovered = await features.fetch(roomId: roomId, cached: nil)
        let refreshed = await features.fetch(roomId: roomId, cached: discovered)
        XCTAssertEqual(refreshed?.limits, RoomLimits(edit: 20, delete: 40))
        let urls = await http.urls
        XCTAssertEqual(urls.count, 2)
        try assertDiscovery(XCTUnwrap(urls.last), types: [BridgedChat.featureType])
    }

    private func reader(_ http: FeatureHTTP) -> RoomFeatures {
        RoomFeatures(base: URL(string: "https://example.invalid/prefix")!, accessToken: "") { request in
            try await http.load(request)
        }
    }

    private func json(_ value: Any) throws -> Data { try JSONSerialization.data(withJSONObject: value) }

    private func sync(_ events: [[String: Any]]) throws -> Data {
        try json(["rooms": ["join": [roomId: ["state": ["events": events]]]]])
    }

    private func event(_ key: String, _ content: [String: Any]) -> [String: Any] {
        ["type": BridgedChat.featureType, "state_key": key, "content": content]
    }

    private func assertDiscovery(_ url: URL, types: [String]) throws {
        XCTAssertEqual(url.path, "/prefix/_matrix/client/v3/sync")
        let components = try XCTUnwrap(URLComponents(url: url, resolvingAgainstBaseURL: false))
        XCTAssertTrue(components.percentEncodedQuery?.contains("%2B") == true)
        let query = try XCTUnwrap(components.queryItems)
        XCTAssertEqual(query.first { $0.name == "full_state" }?.value, "true")
        let filter = try XCTUnwrap(query.first { $0.name == "filter" }?.value)
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(filter.utf8)) as? [String: Any])
        let room = try XCTUnwrap(json["room"] as? [String: Any])
        XCTAssertEqual(room["rooms"] as? [String], [roomId])
        XCTAssertEqual((room["state"] as? [String: [String]])?["types"], types)
        XCTAssertEqual((room["timeline"] as? [String: Any])?["limit"] as? Int, 0)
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
