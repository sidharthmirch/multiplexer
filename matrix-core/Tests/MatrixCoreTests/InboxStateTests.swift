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

    func testOnlyListedMembersDriveMergeActivity() {
        let merge = ChatMerge(id: "m", name: "", rooms: ["h", "a", "v"], defaultRoom: "h", alwaysReplyOnDefault: true)
        var chats = [room("h", at: 40), room("a", at: 30), room("other", at: 20), room("v", at: 10, muted: true, own: true)]
        chats[0].unreadCount = 5
        chats[0].unreadMentions = 1
        chats[0].isMarkedUnread = true
        chats[1].unreadCount = 2
        chats[3].lastMessage = "visible"
        _ = ChatMarks(archived: ["a": 30], hidden: ["h": 40]).apply(to: &chats)
        XCTAssertEqual(MergeStore.listedMembers(chats.filter { merge.rooms.contains($0.id) }).map(\.id), ["v"])
        let folded = MergeStore.fold(chats, [merge])
        XCTAssertEqual(folded.filter { $0.foldedInto == nil }.map(\.id), ["other", merge.chatId])
        let row = folded.first { $0.id == merge.chatId }!
        XCTAssertEqual(row.lastMessage, "visible")
        XCTAssertEqual(row.lastTimestamp, 10)
        XCTAssertEqual(row.opensRoom, "v")
        XCTAssertTrue(row.isMuted)
        XCTAssertEqual(row.unreadCount, 0)
        XCTAssertEqual(row.unreadMentions, 0)
        XCTAssertFalse(row.isMarkedUnread)
        XCTAssertEqual(row.mergeRooms.map(\.id), merge.rooms)
        XCTAssertEqual(row.mergeDefault, "h")
        XCTAssertTrue(row.mergeAlways)
        chats[3].isArchived = true
        let archive = MergeStore.fold(chats, [merge]).first { $0.id == merge.chatId }!
        XCTAssertEqual(archive.opensRoom, "a")
        XCTAssertEqual(archive.unreadCount, 2)
    }

    /// A merged chat opens on the network with the newest unread message, else where it did.
    func testAMergeOpensItsNewestUnreadMember() {
        let merge = ChatMerge(id: "m", name: "", rooms: ["a", "b", "c"], defaultRoom: "c")
        func opens(_ unread: [Int], own: Bool = false, marked: [String] = [], archived: String = "") -> String {
            var chats = [room("a", at: 10), room("b", at: 20), room("c", at: 30, own: own)]
            for i in chats.indices {
                chats[i].unreadCount = unread[i]
                chats[i].isMarkedUnread = marked.contains(chats[i].id)
                chats[i].isArchived = chats[i].id == archived
            }
            return MergeStore.fold(chats, [merge]).first { $0.id == merge.chatId }!.opensRoom
        }
        XCTAssertEqual(opens([1, 0, 0]), "a", "the only unread one, though another is newer")
        XCTAssertEqual(opens([5, 1, 0], own: true), "b", "the newest of the unread ones")
        XCTAssertEqual(opens([1, 1, 1]), "c")
        XCTAssertEqual(opens([1, 1, 0], archived: "b"), "a", "one the row does not count")
        XCTAssertEqual(opens([0, 0, 0]), "c")
        XCTAssertEqual(opens([0, 0, 0], own: true), "c")
        XCTAssertEqual(opens([0, 0, 0], marked: ["a"]), "a", "marked unread by hand")
        XCTAssertEqual(opens([1, 0, 0], marked: ["b"]), "a", "a message before a mark")
        XCTAssertEqual(opens([0, 0, 0], own: true, marked: ["a", "b", "c"]), "c", "all marked: where it did")
    }

    func testMergeShowsAsOneChatWhileItsOtherMemberLoads() {
        let merge = ChatMerge(id: "pair", name: "Ana", rooms: ["a", "b"], defaultRoom: "b")
        let loading = MergeStore.fold([room("a", at: 13), room("c", at: 10)], [merge], loading: true)
        XCTAssertEqual(loading.filter { $0.foldedInto == nil }.map(\.id), [merge.chatId, "c"])
        XCTAssertEqual(loading.first?.name, "Ana")
        XCTAssertEqual(loading.first?.opensRoom, "a", "the default room is not here yet")
        let left = MergeStore.fold([room("a", at: 13), room("c", at: 10)], [merge])
        XCTAssertEqual(left.map(\.id), ["a", "c"])
        XCTAssertTrue(left.allSatisfy { $0.foldedInto == nil }, "a member that was left ends the merge")
    }

    func testLowPriorityMemberNeverTakesMergeOutOfInbox() {
        let merge = ChatMerge(id: "pair", name: "", rooms: ["a", "b"], defaultRoom: "a")
        var chats = [room("a", at: 12), room("b", at: 11)]
        chats[0].isLowPriority = true
        chats[0].unreadCount = 5
        chats[1].unreadCount = 1
        let row = MergeStore.fold(chats, [merge]).first { $0.id == merge.chatId }!
        XCTAssertFalse(row.isLowPriority || row.isArchived)
        XCTAssertEqual(row.unreadCount, 1)
        XCTAssertEqual(row.opensRoom, "b")
        chats[1].isArchived = true
        let low = MergeStore.fold(chats, [merge]).first { $0.id == merge.chatId }!
        XCTAssertTrue(low.isLowPriority && !low.isArchived)
        XCTAssertEqual(low.unreadCount, 5)
    }

    func testArchivedAndHiddenMembersPutMergeInArchive() {
        let merge = ChatMerge(id: "pair", name: "", rooms: ["a", "b"], defaultRoom: "b")
        var rooms = [room("b", at: 12), room("a", at: 11)]
        _ = ChatMarks(archived: ["a": 11], hidden: ["b": 12]).apply(to: &rooms)
        let row = MergeStore.fold(rooms, [merge]).first { $0.id == merge.chatId }!
        XCTAssertTrue(row.isArchived)
        XCTAssertFalse(row.isHidden)
    }

    func testArchivedOrHiddenLeadDoesNotHideVisibleMember() {
        let merge = ChatMerge(id: "pair", name: "", rooms: ["a", "b"], defaultRoom: "a")
        var chats = [room("a", at: 11), room("b", at: 12, muted: true)]
        let marks = ChatMarks(archived: ["a": 10, "b": 10], hidden: ["b": 12])
        _ = marks.apply(to: &chats)
        let rooms = MergeStore.fold(chats, [merge])
        XCTAssertEqual(rooms[0].id, merge.chatId)
        XCTAssertFalse(rooms[0].isArchived)
        XCTAssertFalse(rooms[0].isHidden)
        XCTAssertFalse(rooms[0].isMuted)
        XCTAssertTrue(rooms[2].isArchived)
        XCTAssertTrue(rooms[2].isHidden)
        _ = ChatMarks(archived: ["a": 11, "b": 12], hidden: ["a": 11, "b": 12]).apply(to: &chats)
        let hidden = MergeStore.fold(chats, [merge]).first { $0.id == merge.chatId }!
        XCTAssertTrue(hidden.isArchived)
        XCTAssertTrue(hidden.isHidden)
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
