import Foundation
@testable import MatrixCore
import XCTest

final class HomeserverMoveTests: XCTestCase {
    private static let old = "https://127.0.0.1:9443"
    private static let new = "https://127.0.0.1:9444/matrix"
    private static let session = SavedSession(userId: "@fixture:127.0.0.1:9443", deviceId: "test-device",
        homeserverUrl: old, accessToken: "synthetic-token", refreshToken: nil, oauthData: nil, nativeSlidingSync: true)

    private actor Server {
        var advertised = HomeserverMoveTests.new
        var oldStatus = 200
        var newStatus = 200
        var discoveryStatus = 200
        var identity: [String: String] = ["user_id": HomeserverMoveTests.session.userId, "device_id": HomeserverMoveTests.session.deviceId]
        var failure: URLError.Code?
        var requests: [URLRequest] = []

        func advertise(_ address: String) { advertised = address }
        func refuseDiscovery(_ status: Int) { discoveryStatus = status }
        func failNewConnection(_ code: URLError.Code) { failure = code }
        func setIdentity(_ fields: [String: String]) { identity = fields }
        func setStatus(old: Int, new: Int) { (oldStatus, newStatus) = (old, new) }

        func respond(_ request: URLRequest) throws -> (Data, URLResponse) {
            requests.append(request)
            let url = try XCTUnwrap(request.url)
            let data: Data, status: Int
            if url.path == "/.well-known/matrix/client" {
                XCTAssertEqual(url.absoluteString, HomeserverMoveTests.old + "/.well-known/matrix/client")
                XCTAssertNil(request.value(forHTTPHeaderField: "Authorization"))
                XCTAssertEqual(request.value(forHTTPHeaderField: "User-Agent"), "Mux (Matrix client)")
                data = try JSONSerialization.data(withJSONObject: ["m.homeserver": ["base_url": advertised]])
                status = discoveryStatus
            } else {
                XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer \(HomeserverMoveTests.session.accessToken)")
                if url.absoluteString == HomeserverMoveTests.new + "/_matrix/client/v3/account/whoami" {
                    if let failure { throw URLError(failure) }
                    status = newStatus
                } else {
                    XCTAssertEqual(url.absoluteString, HomeserverMoveTests.old + "/_matrix/client/v3/account/whoami")
                    status = oldStatus
                }
                data = try JSONEncoder().encode(identity)
            }
            return (data, try XCTUnwrap(HTTPURLResponse(url: url, statusCode: status, httpVersion: nil,
                headerFields: ["Location": "\(HomeserverMoveTests.old)/redirect-trap"])))
        }
    }

    func testDiscoveryMovesEvenWhenTheOldAddressIsUp() async {
        let server = Server()
        let change = await HomeserverDiscovery { try await server.respond($0) }.change(from: Self.session, fallback: nil, discover: true)
        XCTAssertEqual(change, .init(address: Self.new, fallback: Self.old))
        let requests = await server.requests
        XCTAssertEqual(requests.map { $0.url?.port }, [9443, 9444])
    }

    func testIdentityMustMatchExactlyAndIncludeDevice() async {
        let server = Server()
        let discover = HomeserverDiscovery { try await server.respond($0) }
        for identity in [["user_id": "@other:127.0.0.1:9443", "device_id": Self.session.deviceId],
                         ["user_id": Self.session.userId, "device_id": "wrong-device"],
                         ["user_id": Self.session.userId]] {
            await server.setIdentity(identity)
            let found = await discover.change(from: Self.session, fallback: nil, discover: true)
            XCTAssertNil(found)
        }
    }

    func testUntrustedUrlsAndDiscoveryRedirectNeverReceiveCredentials() async {
        let server = Server()
        let discover = HomeserverDiscovery { try await server.respond($0) }
        for address in ["http://127.0.0.1:9444", "https://127.0.0.1:9443@127.0.0.1:9444", "//127.0.0.1:9444",
                        "https://127.0.0.1:9444/?next=other", "https://127.0.0.1:9444/#fragment"] {
            await server.advertise(address)
            let found = await discover.change(from: Self.session, fallback: nil, discover: true)
            XCTAssertNil(found)
        }
        await server.advertise(Self.new)
        await server.refuseDiscovery(302)
        let redirected = await discover.change(from: Self.session, fallback: nil, discover: true)
        XCTAssertNil(redirected)
        let requests = await server.requests
        XCTAssertEqual(requests.count, 6)
        XCTAssertTrue(requests.allSatisfy { $0.value(forHTTPHeaderField: "Authorization") == nil })
    }

    func testWhoamiRedirectBadCertificateAndOfflineKeepTheOldRoute() async {
        let server = Server()
        let discover = HomeserverDiscovery { try await server.respond($0) }
        await server.setStatus(old: 200, new: 307)
        let redirected = await discover.change(from: Self.session, fallback: nil, discover: true)
        XCTAssertNil(redirected)
        for error in [URLError.Code.serverCertificateUntrusted, .notConnectedToInternet] {
            await server.failNewConnection(error)
            let found = await discover.change(from: Self.session, fallback: nil, discover: true)
            XCTAssertNil(found)
        }
        let requests = await server.requests
        XCTAssertEqual(requests.count, 6)
    }

    func testFallbackRequiresTheOldAddressToProveTheSameIdentity() async {
        let server = Server()
        let discover = HomeserverDiscovery { try await server.respond($0) }
        var moved = Self.session
        moved.homeserverUrl = Self.new
        await server.setStatus(old: 200, new: 503)
        let fallback = await discover.change(from: moved, fallback: Self.old, discover: false)
        XCTAssertEqual(fallback, .init(address: Self.old, fallback: nil))
        await server.setStatus(old: 200, new: 200)
        let persistentSyncFailure = await discover.change(from: moved, fallback: Self.old, discover: false, syncKeepsFailing: true)
        XCTAssertEqual(persistentSyncFailure, fallback)
        await server.setStatus(old: 503, new: 503)
        let offline = await discover.change(from: moved, fallback: Self.old, discover: false)
        XCTAssertNil(offline)
    }

    func testAReopenedRecordSeesEitherCompleteRouteAndRetainsTheStore() throws {
        let old = StoredSession(session: Self.session, store: "stored-keys-and-drafts", searchKey: "test-index-key", storeLocation: .group)
        let next = old.moving(to: .init(address: Self.new, fallback: Self.old))
        let disk = try JSONEncoder().encode(old)
        // Simulate exiting before publication, then reopening the last record.
        var reopened = try JSONDecoder().decode(StoredSession.self, from: disk)
        XCTAssertEqual(reopened, old)
        reopened.pushkey = "registered-during-discovery"
        XCTAssertTrue(reopened.publishHomeserver(next, replacing: old))
        reopened = try JSONDecoder().decode(StoredSession.self, from: JSONEncoder().encode(reopened))
        XCTAssertEqual(reopened.session, next.session)
        XCTAssertEqual(reopened.fallbackHomeserver, Self.old)
        XCTAssertEqual(reopened.store, old.store)
        XCTAssertEqual(reopened.searchKey, old.searchKey)
        XCTAssertEqual(reopened.pushkey, "registered-during-discovery")
        XCTAssertEqual(reopened.storeLocation, .group)
        XCTAssertFalse(reopened.usesSameRoute(as: old))
        let rollback = reopened.moving(to: .init(address: Self.old, fallback: nil))
        XCTAssertFalse(rollback.usesSameRoute(as: old))
    }

    func testAnInProgressTokenRefreshPreventsAStalePublication() {
        let old = StoredSession(session: Self.session, store: "local-store")
        let next = old.moving(to: .init(address: Self.new, fallback: Self.old))
        var current = old
        current.session.accessToken = "refreshed-synthetic-token"
        XCTAssertFalse(current.publishHomeserver(next, replacing: old))
        XCTAssertEqual(current.session.homeserverUrl, Self.old)
        XCTAssertEqual(current.session.accessToken, "refreshed-synthetic-token")
    }

    @MainActor func testSendsWaitDuringPublicationAndContinueOnTheNewRoute() async {
        let gate = HomeserverHandoff()
        let (events, event) = AsyncStream<String>.makeStream()
        let (proceed, publication) = AsyncStream<Void>.makeStream()
        var seen = events.makeAsyncIterator()
        await gate.enter()
        let move = Task { @MainActor in
            await gate.whenIdle {
                event.yield("publishing")
                for await _ in proceed { break }
                event.yield("published")
            }
        }
        gate.leave()
        let publishing = await seen.next()
        XCTAssertEqual(publishing, "publishing")
        let send = Task { @MainActor in
            event.yield("send waiting")
            await gate.enter()
            event.yield("send dispatched")
            gate.leave()
        }
        let waiting = await seen.next()
        XCTAssertEqual(waiting, "send waiting")
        publication.yield(())
        let published = await seen.next()
        let dispatched = await seen.next()
        XCTAssertEqual(published, "published")
        XCTAssertEqual(dispatched, "send dispatched")
        await move.value
        await send.value
    }
}
