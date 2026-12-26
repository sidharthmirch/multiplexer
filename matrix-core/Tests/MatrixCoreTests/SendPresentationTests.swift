@testable import MatrixCore
import XCTest

final class SendPresentationTests: XCTestCase {
    func testIdenticalSendsKeepTheirPresentationIdentityThroughDelivery() async throws {
        let env = ProcessInfo.processInfo.environment
        guard let user = env["MATRIX_TEST_USER"], let password = env["MATRIX_TEST_PASSWORD"], !password.isEmpty else {
            throw XCTSkip("test credentials are not set")
        }
        let account = try await testAccount(env["MATRIX_TEST_HOMESERVER"] ?? "matrix.org", user, password)
        let rooms = try await account.rooms()
        let room = try XCTUnwrap(rooms.first { $0.name == "Multiplexer test" })
        // a new device's sync still catches up, which can replace the row of a send: these go once one has arrived.
        try await account.sendAndWait(roomId: room.id, text: "Before the identical sends")
        _ = try await opened(account, room.id) { !$0.settling }
        let text = "Presentation identity \(UUID().uuidString)"
        let firstToken = UUID().uuidString, secondToken = UUID().uuidString
        async let first = account.send(roomId: room.id, text: text, presentationId: firstToken)
        async let second = account.send(roomId: room.id, text: text, presentationId: secondToken)
        let (a, b) = try await (first, second)
        XCTAssertNotNil(a)
        XCTAssertNotNil(b)
        XCTAssertNotEqual(a, b)
        var messages = try await opened(account, room.id) { chat in [a, b].allSatisfy { id in chat.messages.contains { $0.presentationId == id } } }
        XCTAssertEqual([a, b], [firstToken, secondToken])
        XCTAssertTrue(messages.contains { $0.presentationId == a })
        XCTAssertTrue(messages.contains { $0.presentationId == b })
        messages = try await opened(account, room.id) { $0.messages.filter { $0.body == text && $0.sendState == .sent }.count == 2 }
        XCTAssertEqual(messages.filter { $0.body == text && $0.sendState == .sent }.count, 2)
        XCTAssertEqual(Set(messages.filter { $0.body == text }.map(\.presentationId)), Set([firstToken, secondToken]))
        try await account.signOut()
    }
}
