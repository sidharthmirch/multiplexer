@testable import MatrixCore
import Network
import XCTest

/// MatrixCore's own restore and sign-in on the SDK's client builder, against a server on this machine.
final class OfflineRestoreTests: XCTestCase {
    private func store() -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("mux-restore-\(UUID().uuidString)")
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    func testASavedSessionOpensWithoutTheNetwork() async throws {
        // nothing listens here.
        let saved = SavedSession(userId: "@a:home.test", deviceId: "D", homeserverUrl: "http://127.0.0.1:1",
                                 accessToken: "t", nativeSlidingSync: true)
        let account = try await MatrixAccount.restore(saved, storeDirectory: store())
        XCTAssertTrue(try account.savedSession().nativeSlidingSync, "the restored session lost its sync")
    }

    func testASignInStillChecksTheServer() async throws {
        do {
            _ = try await MatrixAccount.signIn(homeserver: "http://127.0.0.1:1", user: "a", password: "p", deviceName: "d",
                                               storeDirectory: store())
            XCTFail("a sign-in did not check the server")
        } catch is SignInError {}

        let server = try LoginServer()
        defer { server.stop() }
        let port = try await server.port()
        let account = try await MatrixAccount.signIn(homeserver: "http://127.0.0.1:\(port)", user: "a", password: "p",
                                                     deviceName: "d", storeDirectory: store())
        XCTAssertTrue(try account.savedSession().nativeSlidingSync, "the sign-in did not ask the server for its sync")
    }
}

/// Just enough of a homeserver to sign in to: its versions, its login, and nothing else.
final class LoginServer: @unchecked Sendable {
    struct Response {
        var status = "200 OK"
        var body = "{}"
        var headers = ""
    }
    private let listener: NWListener
    private let queue = DispatchQueue(label: "login-server")

    init(route: @escaping @Sendable (String, String) -> Response? = { _, _ in nil }) throws {
        listener = try NWListener(using: .tcp, on: .any)
        listener.newConnectionHandler = { [queue] connection in
            connection.start(queue: queue)
            Self.serve(connection, Data(), route: route)
        }
        listener.start(queue: queue)
    }

    func port() async throws -> UInt16 {
        for _ in 0..<200 {
            if let port = listener.port?.rawValue, port != 0 { return port }
            try await Task.sleep(nanoseconds: 5_000_000)
        }
        throw URLError(.cannotConnectToHost)
    }

    func stop() { listener.cancel() }

    private static func serve(_ connection: NWConnection, _ read: Data,
                              route: @escaping @Sendable (String, String) -> Response?) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65536) { data, _, done, error in
            let request = read + (data ?? Data())
            let text = String(decoding: request, as: UTF8.self)
            guard let end = text.range(of: "\r\n\r\n") else {
                if done || error != nil { return connection.cancel() }
                return serve(connection, request, route: route)
            }
            let head = text[..<end.lowerBound].lowercased()
            let length = head.components(separatedBy: "content-length:").dropFirst().first
                .flatMap { Int($0.prefix { $0 != "\r" }.trimmingCharacters(in: .whitespaces)) } ?? 0
            if text[end.upperBound...].utf8.count < length { return serve(connection, request, route: route) }
            let path = text.split(separator: " ").dropFirst().first.map(String.init) ?? ""
            var status = "200 OK", body = "{}"
            if path.contains("/versions") {
                body = #"{"versions":["v1.11"],"unstable_features":{"org.matrix.simplified_msc3575":true}}"#
            } else if path.contains("/login") {
                body = head.hasPrefix("post")
                    ? #"{"user_id":"@a:home.test","access_token":"t","device_id":"D"}"#
                    : #"{"flows":[{"type":"m.login.password"}]}"#
            } else {
                status = "404 Not Found"
                body = #"{"errcode":"M_UNRECOGNIZED","error":"no"}"#
            }
            let reply = route(path, String(text[end.upperBound...])) ?? Response(status: status, body: body)
            let response = "HTTP/1.1 \(reply.status)\r\nContent-Type: application/json\r\nContent-Length: \(reply.body.utf8.count)\r\n\(reply.headers)Connection: close\r\n\r\n\(reply.body)"
            connection.send(content: Data(response.utf8), completion: .contentProcessed { _ in connection.cancel() })
        }
    }
}
