@testable import MatrixCore
import XCTest

final class InboxStateTests: XCTestCase {
    private func room(_ id: String, at time: UInt64, muted: Bool = false, own: Bool = false) -> RoomSummary {
        var room = RoomSummary(id: id, name: id, isDirect: true, lastMessage: "", lastSenderName: "",
                               lastIsOwn: own, lastTimestamp: time)
        room.isMuted = muted
        return room
    }

    func testReturnedChatStaysInInboxAfterMuting() {
        var marks = ChatMarks(archived: ["a": 10])
        var rooms = [room("a", at: 11)]
        if marks.apply(to: &rooms) { marks.dropReturned(rooms) }
        rooms[0].isMuted = true
        _ = marks.apply(to: &rooms)
        XCTAssertFalse(rooms[0].isArchived)

        marks = ChatMarks(archived: ["a": 10])
        XCTAssertFalse(marks.apply(to: &rooms))
        XCTAssertTrue(rooms[0].isArchived)
        rooms[0].lastIsOwn = true
        XCTAssertTrue(marks.apply(to: &rooms))
        XCTAssertFalse(rooms[0].isArchived)
    }
}
