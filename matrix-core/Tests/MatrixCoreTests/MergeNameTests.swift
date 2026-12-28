@testable import MatrixCore
import MatrixRustSDK
import XCTest

/// A merge's name goes into account data, so a name that only the device's address book gave a chat
/// must not be stored. The account's own `merge`, on a fake client and server.
final class MergeNameTests: XCTestCase {
    /// A one-to-one chat with a phone number, and the name the room has on matrix.
    private final class NumberRoom: FakeRoom, @unchecked Sendable {
        private let matrixName: String
        init(_ roomId: String, _ matrixName: String, number: String) {
            self.matrixName = matrixName
            super.init(roomId)
            heroes = ["@whatsapp_" + number + ":home.test"]
        }
        required init(unsafeFromHandle handle: UInt64) { fatalError() }
        override func displayName() -> String? { matrixName }
    }

    private var server: FakeHomeserverState { .shared }
    private var client: FakeClient!
    private var account: MatrixAccount!

    override class func setUp() { URLProtocol.registerClass(FakeHomeserver.self) }
    override class func tearDown() { URLProtocol.unregisterClass(FakeHomeserver.self) }

    override func setUp() async throws {
        server.reset()
        client = FakeClient()
        client.services = [FakeSyncService(.ready)]
        client.knownRooms = [NumberRoom("!a", "Room A", number: "14155550101"), NumberRoom("!b", "Room B", number: "14155550102"),
                             NumberRoom("!c", "Room C", number: "14155550103")]
        account = try fakeAccount(client, in: self)
        account.contactBook.set([BookContact(id: "1", name: "Ana Secret", phones: ["+14155550101"]),
                                 BookContact(id: "2", name: "Bea Secret", phones: ["+14155550102"]),
                                 BookContact(id: "3", name: "Cleo Secret", phones: ["+14155550103"])])
    }

    override func tearDown() async throws {
        try? await account.signOut()
        (account, client) = (nil, nil)
        server.reset()
    }

    /// Merges `!a` and `!b` under `name`, and answers the name written to the account's data.
    private func stored(_ name: String) async throws -> String {
        server.events[MergeStore.type] = nil
        account.mergeStates.wrote(nil)
        try await account.merge(rooms: ["!a", "!b"], name: name, defaultRoom: "!a")
        return try XCTUnwrap(MergeStore.merges(json: server.events[MergeStore.type]).first).name
    }

    func testAMembersContactNameIsNotStored() async throws {
        let shown = try await account.rooms()
        XCTAssertEqual(shown.first { $0.id == "!a" }?.name, "Ana Secret", "the sheet prefills from this row")
        for name in ["Ana Secret", "  Bea Secret \n", "ana SECRET"] {
            let kept = try await stored(name)
            XCTAssertEqual(kept, "", "\(name.debugDescription) reached account data")
            XCTAssertFalse(server.events[MergeStore.type]!.localizedCaseInsensitiveContains("secret"))
        }
        let merged = try await account.rooms().first { $0.mergeId != nil }
        XCTAssert(["Ana Secret", "Bea Secret"].contains(merged?.name), "an unnamed merge shows its lead's contact name")
    }

    // the sheet keeps a prefilled name after its chat is unpicked.
    func testAnUnpickedChatsContactNameIsNotStored() async throws {
        let kept = try await stored("Cleo Secret")
        XCTAssertEqual(kept, "")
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

    // the sheet can hold a name from before the address book changed or was turned off.
    func testAContactNameShownBeforeTheAddressBookChangedIsNotStored() async throws {
        _ = try await account.rooms()
        account.contactBook.set([BookContact(id: "1", name: "Ana Renamed", phones: ["+14155550101"])])
        _ = try await account.rooms()
        for name in ["Ana Secret", "Bea Secret", "Ana Renamed"] {
            let kept = try await stored(name)
            XCTAssertEqual(kept, "", "\(name) reached account data")
        }
        account.contactBook.set(nil)
        _ = try await account.rooms()
        let kept = try await stored("Ana Secret")
        XCTAssertEqual(kept, "")
    }

    func testAContactNameShownForAChatThatIsGoneIsNotStored() async throws {
        _ = try await account.rooms()
        client.knownRooms.removeLast()
        _ = try await account.rooms()
        let kept = try await stored("Cleo Secret")
        XCTAssertEqual(kept, "")
    }

    // the same name spelled with other code points, padded in the address book or in the field.
    func testAContactNameInAnotherUnicodeFormIsNotStored() async throws {
        account.contactBook.set([BookContact(id: "1", name: " Zo\u{00EB} Secret ", phones: ["+14155550101"])])
        let kept = try await stored("\tZOE\u{0308} SECRET\u{00A0}")
        XCTAssertEqual(kept, "")
    }

    func testATypedNameIsStored() async throws {
        for name in ["Family", "Ana", "Ana Secret and Bea", "Room A"] {
            let kept = try await stored("  " + name + " ")
            XCTAssertEqual(kept, name)
        }
    }

    // a name the server already has for a member is the person's to choose, a contact's or not.
    func testAContactNameThatIsAMembersMatrixNameIsStored() async throws {
        client.knownRooms[1] = NumberRoom("!b", "Ana Secret", number: "14155550102")
        let kept = try await stored("Ana Secret")
        XCTAssertEqual(kept, "Ana Secret")
    }

    func testAContactNameThatIsAMembersOwnNameForTheChatIsStored() async throws {
        client.store[CustomNames.type] = CustomNames.json(["!b": "Ana Secret"])
        let kept = try await stored("Ana Secret")
        XCTAssertEqual(kept, "Ana Secret")
    }
}
