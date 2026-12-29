@testable import MatrixCore
import MatrixRustSDK
import XCTest

/// An unnamed merge: "" in account data, and its default chat's name in the list. The account's own
/// `merge`, on a fake client and server.
final class MergeNameTests: XCTestCase {
    private var server: FakeHomeserverState { .shared }

    override class func setUp() { URLProtocol.registerClass(FakeHomeserver.self) }
    override class func tearDown() { URLProtocol.unregisterClass(FakeHomeserver.self) }

    func testAMergeWithoutANameIsStoredAsEmpty() async throws {
        server.reset()
        let client = FakeClient()
        client.services = [FakeSyncService(.ready)]
        client.knownRooms = [FakeRoom("!a"), FakeRoom("!b")]
        let account = try fakeAccount(client, in: self)
        try await account.merge(rooms: ["!a", "!b"], name: "", defaultRoom: "!a")
        let content = try XCTUnwrap(server.events[MergeStore.type])
        XCTAssert(content.contains(#""name":"""#), content)
        try? await account.signOut()
        server.reset()
    }

    private func chat(_ id: String, _ name: String, at time: UInt64, fromContacts: Bool) -> RoomSummary {
        var room = RoomSummary(id: id, name: name, isDirect: true, lastMessage: "hi", lastSenderName: "", lastIsOwn: false, lastTimestamp: time)
        room.roomName = fromContacts ? "Room " + id : name
        room.nameBeforeContacts = fromContacts ? room.roomName : nil
        return room
    }

    // the sheet saves no name for one it filled in itself. what the account's data then holds, and shows.
    func testAnUnnamedMergeKeepsItsDefaultChatsNameAsOthersGetNewer() throws {
        let merge = ChatMerge(id: "m", name: "", rooms: ["a", "b", "c"], defaultRoom: "b")
        let read = try XCTUnwrap(MergeStore.merges(json: MergeStore.json([merge])).first)
        XCTAssertEqual(read.name, "")
        for newest: UInt64 in [1, 30] {
            let rows = [chat("a", "Ana", at: newest, fromContacts: false), chat("b", "Bea Contact", at: 10, fromContacts: true),
                        chat("c", "Cleo", at: 5, fromContacts: false)]
            let row = try XCTUnwrap(MergeStore.fold(rows, [read]).first { $0.id == read.chatId })
            XCTAssertEqual(row.name, "Bea Contact", "the name moved with activity at \(newest)")
            XCTAssertEqual(row.roomName, "Bea Contact")
            XCTAssertEqual(row.nameBeforeContacts, "Room b", "the contact's name must be kept off the disk")
        }
    }

    func testAnUnnamedMergeKeepsNoContactMarkerFromAnotherChat() throws {
        let merge = ChatMerge(id: "m", name: "", rooms: ["a", "b"], defaultRoom: "b")
        let rows = [chat("a", "Ana Contact", at: 30, fromContacts: true), chat("b", "Bea", at: 10, fromContacts: false)]
        let row = try XCTUnwrap(MergeStore.fold(rows, [merge]).first { $0.id == merge.chatId })
        XCTAssertEqual(row.name, "Bea")
        XCTAssertNil(row.nameBeforeContacts)
    }

    func testAnUnnamedMergeWithoutItsDefaultChatTakesTheNewestActiveOnes() throws {
        let merge = ChatMerge(id: "m", name: "", rooms: ["a", "b", "gone"], defaultRoom: "gone")
        var deleted = chat("a", "Ana", at: 40, fromContacts: false)
        deleted.isHidden = true
        let rows = [deleted, chat("b", "Bea Contact", at: 10, fromContacts: true), chat("c", "Cleo", at: 50, fromContacts: false)]
        for absent in [merge, ChatMerge(id: "m", name: "", rooms: ["a", "b"], defaultRoom: "a")] {
            let row = try XCTUnwrap(MergeStore.fold(rows, [absent]).first { $0.id == absent.chatId })
            XCTAssertEqual(row.name, "Bea Contact", "default \(absent.defaultRoom) is missing or deleted")
            XCTAssertEqual(row.nameBeforeContacts, "Room b")
        }
    }
}
