@testable import MatrixCore
import XCTest

final class OpeningFeaturesTests: XCTestCase {
    /// A known bridged group's opening asks for the bridge's state alone, and reads the whole state
    /// (every member of it) only for a room that answer leaves out.
    func testOpeningReadsTheBridgeStateAloneAndAllOfItOnlyWhenLeftOut() async throws {
        URLProtocol.registerClass(FakeHomeserver.self)
        let server = FakeHomeserverState.shared
        server.reset()
        defer {
            URLProtocol.unregisterClass(FakeHomeserver.self)
            server.reset()
        }
        let account = try fakeAccount(FakeClient(), in: self)
        account.roomKinds.remember("!g:x", BridgedChat(kind: .group))
        let events = """
        [{"type":"m.bridge","state_key":"wa","content":{"com.beeper.room_type":"dm","channel":{"fi.mau.receiver":"11111111234"}}},
         {"type":"com.beeper.room_features","state_key":"wa","content":{"edit_max_age":900}}]
        """
        // This room's state confirms there is no iMessage bot. Nil is an unread cache field.
        let wanted = BridgedChat(kind: .direct, receiver: "11111111234", limits: RoomLimits(edit: 900), iMessageBot: "")
        // the whole state says otherwise here, to tell which answer was read.
        server.events["state"] = "[]"
        server.events["sync"] = #"{"rooms":{"!g:x":{"required_state":\#(events)}}}"#

        let filtered = await account.openingFeatures(roomId: "!g:x")
        XCTAssertEqual(filtered, wanted)
        XCTAssertEqual(server.reads, 1)

        server.events["sync"] = #"{"rooms":{}}"#
        server.events["state"] = events
        let leftOut = await account.openingFeatures(roomId: "!g:x")
        XCTAssertEqual(leftOut, wanted)
        XCTAssertEqual(server.reads, 3)
        try? await account.signOut()
    }

    /// The chat's layout reads its row's kind, so a lookup that changes it tells the list too.
    func testAnOpeningThatChangesAKindTellsTheListAndTheChat() async throws {
        URLProtocol.registerClass(FakeHomeserver.self)
        let server = FakeHomeserverState.shared
        server.reset()
        defer {
            URLProtocol.unregisterClass(FakeHomeserver.self)
            server.reset()
        }
        let room = FakeRoom("!g:x"), client = FakeClient()
        room.timelineFake = FakeChatTimeline([FakeItem("d", eventId: "$d", own: true)])
        client.knownRooms = [room]
        let account = try fakeAccount(client, in: self)
        account.roomKinds.remember("!g:x", BridgedChat(kind: .direct))
        server.events["sync"] = #"{"rooms":{"!g:x":{"required_state":[{"type":"m.bridge","state_key":"wa","content":{}}]}}}"#

        let list = expectation(description: "the list hears of the new kind")
        let chat = expectation(description: "the chat hears too")
        list.assertForOverFulfill = false
        chat.assertForOverFulfill = false
        account.onChange { [weak account] change in
            guard account?.roomKinds.kind("!g:x") == .group else { return }
            if case .rooms = change { list.fulfill() }
            if case .room("!g:x") = change { chat.fulfill() }
        }
        _ = try await account.opening(roomId: "!g:x", limit: 20)
        await fulfillment(of: [list, chat], timeout: 5)
        try? await account.signOut()
    }
}
