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
        let wanted = BridgedChat(kind: .direct, receiver: "11111111234", limits: RoomLimits(edit: 900))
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
}
