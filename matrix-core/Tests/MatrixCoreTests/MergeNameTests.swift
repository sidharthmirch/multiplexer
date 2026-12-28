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
