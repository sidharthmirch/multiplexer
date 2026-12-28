@testable import MatrixCore
import MatrixRustSDK
import XCTest

/// A reaction, edit or delete the server refuses must not hold the chat's later messages, and a refused edit
/// keeps its text until it is taken back. Two test
/// users: the room's power levels refuse the second one's reactions and deletions, and the server
/// refuses any event over its size limit.
final class RefusedChangeTests: XCTestCase {
    func testAMessageGoesAfterARefusedReaction() async throws {
        let (owner, member, roomId) = try await chat("Multiplexer refused reaction test")
        let mine = try await sent(member, roomId)
        try await member.toggleReaction(roomId: roomId, messageId: mine.id, key: "👍")
        try await assertNextMessageArrives(from: member, to: owner, roomId)
    }

    func testAMessageGoesAfterARefusedDelete() async throws {
        let (owner, member, roomId) = try await chat("Multiplexer refused delete test")
        let mine = try await sent(member, roomId)
        try await member.delete(roomId: roomId, messageId: mine.id)
        try await assertNextMessageArrives(from: member, to: owner, roomId)
    }

    func testAMessageGoesAfterARefusedEdit() async throws {
        let (owner, member, roomId) = try await chat("Multiplexer refused edit test")
        let mine = try await sent(member, roomId)
        let text = String(repeating: "a", count: 70_000)
        try await member.edit(roomId: roomId, messageId: mine.id, text: text)
        var refused: RefusedEdit?
        let deadline = Date().addingTimeInterval(20)
        while refused == nil, Date() < deadline {
            try await Task.sleep(nanoseconds: 300_000_000)
            refused = try await member.opening(roomId: roomId, limit: 20).refusedEdit
        }
        let edit = try XCTUnwrap(refused, "the refused edit was not given back")
        XCTAssertEqual(edit.text, text)
        try await member.withdrawRefusedEdit(roomId: roomId, messageId: edit.messageId)
        try await assertNextMessageArrives(from: member, to: owner, roomId)
        let after = try await member.opening(roomId: roomId, limit: 20)
        XCTAssertNil(after.refusedEdit)
        XCTAssertEqual(after.messages.first { $0.eventId == mine.eventId }?.body, mine.body)
    }

    func testANewerEditReplacesARefusedOne() async throws {
        let (owner, member, roomId) = try await chat("Multiplexer replaced edit test")
        let mine = try await sent(member, roomId)
        try await member.edit(roomId: roomId, messageId: mine.id, text: String(repeating: "a", count: 70_000))
        var refused: RefusedEdit?
        let deadline = Date().addingTimeInterval(20)
        while refused == nil, Date() < deadline {
            try await Task.sleep(nanoseconds: 300_000_000)
            refused = try await member.opening(roomId: roomId, limit: 20).refusedEdit
        }
        _ = try XCTUnwrap(refused, "the refused edit was not given back")
        let text = "Shorter \(UUID().uuidString)"
        try await member.edit(roomId: roomId, messageId: mine.id, text: text)
        var arrived = false
        let second = Date().addingTimeInterval(20)
        while !arrived, Date() < second {
            try await Task.sleep(nanoseconds: 300_000_000)
            arrived = try await owner.messages(roomId: roomId, limit: 20).contains { $0.eventId == mine.eventId && $0.body == text }
        }
        XCTAssertTrue(arrived, "the newer edit did not go out in 20 s")
        let after = try await member.opening(roomId: roomId, limit: 20)
        XCTAssertNil(after.refusedEdit)
    }

    func testAMessageThatCannotBeEditedKeepsItsRefusedEdit() async throws {
        let (_, member, roomId) = try await chat("Multiplexer kept refused edit test")
        let live = try await member.liveTimeline(roomId, limit: 20, timeout: 30)
        // an emote is the account's own, and `edit` does not take it.
        func emote(_ body: String) throws -> RoomMessageEventContentWithoutRelation {
            try messageEventContentNew(msgtype: .emote(content: .init(body: body, formatted: nil)))
        }
        let body = "waves \(UUID().uuidString)"
        _ = try await live.timeline.send(msg: emote(body))
        var sent: Message?
        let deadline = Date().addingTimeInterval(20)
        while sent == nil, Date() < deadline {
            try await Task.sleep(nanoseconds: 300_000_000)
            sent = try await member.messages(roomId: roomId, limit: 20).last { $0.body == body && $0.sendState == .sent }
        }
        let mine = try XCTUnwrap(sent, "the emote did not go out")
        let text = String(repeating: "a", count: 70_000)
        let event = try XCTUnwrap(live.items.event(of: mine.id))
        try await live.timeline.edit(eventOrTransactionId: event.eventOrTransactionId,
                                     newContent: .roomMessage(content: emote(text)))
        var refused: RefusedEdit?
        let second = Date().addingTimeInterval(20)
        while refused == nil, Date() < second {
            try await Task.sleep(nanoseconds: 300_000_000)
            refused = try await member.opening(roomId: roomId, limit: 20).refusedEdit
        }
        _ = try XCTUnwrap(refused, "the refused edit was not given back")
        do {
            try await member.edit(roomId: roomId, messageId: mine.id, text: "newer")
            XCTFail("an emote was edited")
        } catch MatrixCoreError.notEditable {}
        // a withdrawal reaches the chat as a diff, a moment after the call.
        try await Task.sleep(nanoseconds: 1_000_000_000)
        let after = try await member.opening(roomId: roomId, limit: 20)
        XCTAssertEqual(after.refusedEdit?.text, text)
        try await member.withdrawRefusedEdit(roomId: roomId, messageId: mine.id)
    }

    /// The first user's room of this name, made on the first run, with the second user in it.
    private func chat(_ name: String) async throws -> (MatrixAccount, MatrixAccount, String) {
        let env = ProcessInfo.processInfo.environment
        guard let user = env["MATRIX_TEST_USER"], let password = env["MATRIX_TEST_PASSWORD"], !password.isEmpty,
              let user2 = env["MATRIX_TEST_USER2"], let password2 = env["MATRIX_TEST_PASSWORD2"], !password2.isEmpty else {
            throw XCTSkip("two test users are needed (MATRIX_TEST_USER2 and MATRIX_TEST_PASSWORD2)")
        }
        let homeserver = env["MATRIX_TEST_HOMESERVER"] ?? "matrix.org"
        let owner = try await testAccount(homeserver, user, password)
        let member = try await testAccount(homeserver, user2, password2)
        var roomId = try await owner.rooms().first { $0.name == name }?.id
        if roomId == nil {
            let created = try await api("POST", ["createRoom"], [
                "name": name, "preset": "private_chat", "invite": [user2],
                "power_level_content_override": ["events": ["m.reaction": 50, "m.room.redaction": 50]],
            ], session: owner.savedSession())
            let id = try XCTUnwrap(created["room_id"] as? String, "createRoom: \(created)")
            _ = try await api("POST", ["join", id], [:], session: member.savedSession())
            roomId = id
        }
        let id = try XCTUnwrap(roomId), deadline = Date().addingTimeInterval(20)
        while try await !member.rooms().contains(where: { $0.id == id }), Date() < deadline {
            try await Task.sleep(nanoseconds: 300_000_000)
        }
        _ = try await owner.messages(roomId: id, limit: 20)
        _ = try await member.messages(roomId: id, limit: 20)
        return (owner, member, id)
    }

    private func sent(_ account: MatrixAccount, _ roomId: String) async throws -> Message {
        let text = "Change me \(UUID().uuidString)"
        try await account.sendAndWait(roomId: roomId, text: text)
        let messages = try await account.messages(roomId: roomId, limit: 20)
        return try XCTUnwrap(messages.last { $0.body == text })
    }

    private func assertNextMessageArrives(from member: MatrixAccount, to owner: MatrixAccount, _ roomId: String,
                                          line: UInt = #line) async throws {
        let text = "Still going \(UUID().uuidString)"
        try await member.send(roomId: roomId, text: text)
        let deadline = Date().addingTimeInterval(20)
        while Date() < deadline {
            if try await owner.messages(roomId: roomId, limit: 20).contains(where: { $0.body == text }) { return }
            try await Task.sleep(nanoseconds: 300_000_000)
        }
        XCTFail("the message after the refused change did not go out in 20 s", line: line)
    }

    private func api(_ method: String, _ path: [String], _ body: Any, session: SavedSession) async throws -> [String: Any] {
        var url = URL(string: session.homeserverUrl)!.appendingPathComponent("_matrix/client/v3")
        for part in path { url.appendPathComponent(part) }
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.setValue("Bearer \(session.accessToken)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, _) = try await URLSession.shared.data(for: request)
        return (try? JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]
    }
}
