import Foundation
@testable import MatrixCore
import XCTest

/// Run against Tests/Fixtures/send-queue-proxy.py and the loopback synthetic Synapse.
final class SendQueueRecoveryTests: XCTestCase {
    private var proxy: URL {
        get throws {
            guard let port = ProcessInfo.processInfo.environment["MUX_SEND_PROXY_PORT"].flatMap(UInt16.init) else {
                throw XCTSkip("Start the loopback send queue proxy and set MUX_SEND_PROXY_PORT.")
            }
            return URL(string: "http://127.0.0.1:\(port)")!
        }
    }

    func testEditsAndTextDrainAfterServerError() async throws {
        let (account, room, _) = try await openRoom()
        try await account.sendAndWait(roomId: room, text: "original one")
        try await account.sendAndWait(roomId: room, text: "original two")
        let originals = try await account.messages(roomId: room, limit: 20)
        let first = try XCTUnwrap(originals.first { $0.body == "original one" })
        let second = try XCTUnwrap(originals.first { $0.body == "original two" })

        _ = try await control("event/500")
        try await account.edit(roomId: room, messageId: first.id, text: "edited one")
        try await account.edit(roomId: room, messageId: second.id, text: "edited two")
        try await account.send(roomId: room, text: "ordinary text")
        try await waitForPausedQueue(account, room)
        _ = try await control("pass")
        try await expectDelivery(account, room, ["edited one", "edited two", "ordinary text"])
    }

    func testPhotoUploadRecoversAfterRateLimit() async throws {
        let (account, room, folder) = try await openRoom()
        let photo = folder.appendingPathComponent("photo.png")
        let bytes = try XCTUnwrap(Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+jB1sAAAAASUVORK5CYII="))
        try bytes.write(to: photo)
        _ = try await control("upload/429")
        try await account.sendAttachment(roomId: room, attachment: Attachment(
            file: photo, name: "photo.png", mimetype: "image/png", size: bytes.count, kind: .photo(width: 1, height: 1)
        ), caption: "photo caption")
        try await account.send(roomId: room, text: "after photo")
        try await waitForPausedQueue(account, room)
        _ = try await control("pass")

        try await expectDelivery(account, room, ["photo caption", "after photo"])
        let stats = try await control("stats")
        XCTAssertGreaterThanOrEqual(try XCTUnwrap(stats["recoveryMs"]), 3900)
    }

    func testTextBacksOffWhenTheServerKeepsFailing() async throws {
        let (account, room, _) = try await openRoom()
        _ = try await control("event/500")
        try await account.send(roomId: room, text: "first")
        let sdkRoom = try await account.room(room, timeout: 10)

        try await waitUntil { !sdkRoom.isSendQueueEnabled() }
        let firstPause = ContinuousClock.now
        try await account.send(roomId: room, text: "second")
        XCTAssertFalse(sdkRoom.isSendQueueEnabled(), "adding another message must respect the backoff")
        try await waitUntil { sdkRoom.isSendQueueEnabled() }
        XCTAssertGreaterThanOrEqual(firstPause.duration(to: .now), .milliseconds(4700))

        try await waitUntil { !sdkRoom.isSendQueueEnabled() }
        let secondPause = ContinuousClock.now
        _ = try await control("pass")
        try await waitUntil { sdkRoom.isSendQueueEnabled() }
        XCTAssertGreaterThanOrEqual(secondPause.duration(to: .now), .milliseconds(9700))
        try await expectDelivery(account, room, ["first", "second"])
    }

    func testRetryByHandDoesNotWaitForTheBackoff() async throws {
        let (account, room, _) = try await openRoom()
        _ = try await control("event/500")
        try await account.send(roomId: room, text: "retried by hand")
        try await waitForPausedQueue(account, room)
        let paused = ContinuousClock.now
        _ = try await control("pass")
        let messages = try await account.messages(roomId: room, limit: 20)
        let waiting = try XCTUnwrap(messages.first { $0.body == "retried by hand" })

        try await account.retry(roomId: room, messageId: waiting.id)
        try await waitUntil { try await serverBodies(account, room).contains("retried by hand") }
        XCTAssertLessThan(paused.duration(to: .now), .seconds(4), "the automatic retry comes after 5 s")
        try await expectDelivery(account, room, ["retried by hand"])
    }

    func testTextRecoversWhenConnectionReturns() async throws {
        let (account, room, _) = try await openRoom()
        _ = try await account.messages(roomId: room, limit: 20)
        _ = try await control("all/-1")
        try await account.send(roomId: room, text: "sent from offline")
        try await waitForPausedQueue(account, room)
        _ = try await control("pass")
        try await expectDelivery(account, room, ["sent from offline"])
    }

    func testForbiddenSendRemainsWedged() async throws {
        let (account, room, _) = try await openRoom()
        _ = try await control("event/403")
        try await account.send(roomId: room, text: "forbidden")
        try await waitUntil {
            try await account.messages(roomId: room, limit: 20).contains { $0.body == "forbidden" && $0.sendState == .failed }
        }
        let stats = try await control("pass")
        XCTAssertEqual(stats["rejected"], 1)
        try await Task.sleep(for: .seconds(6))
        let later = try await control("stats")
        XCTAssertNil(later["recoveryMs"], "a permanently refused send must never be retried automatically")
        let received = try await serverBodies(account, room)
        XCTAssertFalse(received.contains("forbidden"))
    }

    private func openRoom() async throws -> (MatrixAccount, String, URL) {
        let env = ProcessInfo.processInfo.environment
        let homeserver = try proxy.absoluteString
        guard let user = env["MUX_SEND_TEST_USER"], user.hasPrefix("@w19_"), user.hasSuffix(":mux.test"),
              let password = env["MUX_SEND_TEST_PASSWORD"] else {
            throw XCTSkip("Set the credentials of a fresh w19_ synthetic mux.test user.")
        }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        addTeardownBlock { try FileManager.default.removeItem(at: folder) }
        _ = try await control("pass")
        let account = try await MatrixAccount.signIn(homeserver: homeserver, user: user, password: password,
                                                     deviceName: "send queue test", storeDirectory: folder.appendingPathComponent("store"))
        addTeardownBlock {
            _ = try await self.control("pass")
            try await account.signOut()
        }
        XCTAssertEqual(URL(string: try account.savedSession().homeserverUrl)?.port, try proxy.port)
        _ = try await account.rooms()
        let room = try await account.createRoom(name: "send queue recovery")
        return (account, room, folder)
    }

    private func waitForPausedQueue(_ account: MatrixAccount, _ room: String) async throws {
        let sdkRoom = try await account.room(room, timeout: 10)
        try await waitUntil { !sdkRoom.isSendQueueEnabled() }
    }

    private func expectDelivery(_ account: MatrixAccount, _ room: String, _ expected: [String]) async throws {
        try await waitUntil {
            let received = try await serverBodies(account, room)
            return expected.allSatisfy { received.contains($0) }
        }
        let received = try await serverBodies(account, room)
        XCTAssertEqual(received.filter(expected.contains), expected)
        try await Task.sleep(for: .seconds(2))
        let settled = try await serverBodies(account, room)
        XCTAssertEqual(settled.filter(expected.contains), expected)
    }

    private func serverBodies(_ account: MatrixAccount, _ room: String) async throws -> [String] {
        let path = try proxy.appendingPathComponent("_matrix/client/v3/rooms").appendingPathComponent(room).appendingPathComponent("messages")
        var url = try XCTUnwrap(URLComponents(url: path, resolvingAgainstBaseURL: false))
        url.queryItems = [.init(name: "dir", value: "b"), .init(name: "limit", value: "20")]
        var request = URLRequest(url: try XCTUnwrap(url.url))
        let session = try account.savedSession()
        request.setValue("Bearer \(session.accessToken)", forHTTPHeaderField: "Authorization")
        let (data, response) = try await URLSession.shared.data(for: request)
        XCTAssertEqual((response as? HTTPURLResponse)?.statusCode, 200)
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let events = try XCTUnwrap(json["chunk"] as? [[String: Any]])
        return events.reversed().compactMap { event in
            guard let content = event["content"] as? [String: Any] else { return nil }
            let edited = content["m.new_content"] as? [String: Any]
            return (edited ?? content)["body"] as? String
        }
    }

    private func control(_ path: String) async throws -> [String: Int] {
        let (data, response) = try await URLSession.shared.data(from: proxy.appendingPathComponent("fixture").appendingPathComponent(path))
        XCTAssertEqual((response as? HTTPURLResponse)?.statusCode, 200)
        return try JSONDecoder().decode([String: Int].self, from: data)
    }

    private func waitUntil(_ ready: () async throws -> Bool, file: StaticString = #filePath, line: UInt = #line) async throws {
        let deadline = ContinuousClock.now + .seconds(20)
        while try await !ready() {
            guard ContinuousClock.now < deadline else {
                XCTFail("Timed out waiting for the send queue", file: file, line: line)
                throw CancellationError()
            }
            try await Task.sleep(for: .milliseconds(100))
        }
    }
}
