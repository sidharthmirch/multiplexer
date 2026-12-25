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

    func testArchivedAndHiddenMembersPutMergeInArchive() {
        let merge = ChatMerge(id: "pair", name: "", rooms: ["a", "b"], defaultRoom: "b")
        var rooms = MergeStore.fold([room("a", at: 11), room("b", at: 12)], [merge])
        _ = ChatMarks(archived: ["a": 11], hidden: ["b": 12]).apply(to: &rooms)
        XCTAssertTrue(rooms[0].isArchived)
        XCTAssertFalse(rooms[0].isHidden)
    }

    func testArchivedOrHiddenLeadDoesNotHideVisibleMember() {
        let merge = ChatMerge(id: "pair", name: "", rooms: ["a", "b"], defaultRoom: "a")
        var rooms = MergeStore.fold([room("a", at: 11), room("b", at: 12, muted: true)], [merge])
        let marks = ChatMarks(archived: ["a": 10, "b": 10], hidden: ["b": 12])
        _ = marks.apply(to: &rooms)
        XCTAssertEqual(rooms[0].id, merge.chatId)
        XCTAssertFalse(rooms[0].isArchived)
        XCTAssertFalse(rooms[0].isHidden)
        XCTAssertFalse(rooms[0].isMuted)
        XCTAssertTrue(rooms[2].isArchived)
        XCTAssertTrue(rooms[2].isHidden)
        _ = ChatMarks(archived: ["a": 11, "b": 12], hidden: ["a": 11, "b": 12]).apply(to: &rooms)
        XCTAssertTrue(rooms[0].isArchived)
        XCTAssertTrue(rooms[0].isHidden)
    }

    func testReplyOnDefaultRoomAnswersOnlyOlderRemindersInMerge() {
        let merge = ChatMerge(id: "pair", name: "", rooms: ["a", "b"], defaultRoom: "b")
        var rooms = MergeStore.fold([room("a", at: 13), room("b", at: 12, own: true), room("c", at: 10)], [merge])
        let reminders = [
            "a": Reminder(roomId: "a", at: 20, setAt: 11),
            "b": Reminder(roomId: "b", at: 30, setAt: 12),
            "c": Reminder(roomId: "c", at: 40, setAt: 11),
        ]
        XCTAssertEqual(ReminderStore.apply(reminders, to: &rooms), ["a"])
        XCTAssertEqual(rooms[0].reminderAt, 30)
        XCTAssertNil(rooms[1].reminderAt)
        XCTAssertEqual(rooms[2].reminderAt, 30)
        XCTAssertEqual(rooms[3].reminderAt, 40)
    }
}
