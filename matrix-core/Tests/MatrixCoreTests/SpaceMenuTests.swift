@testable import MatrixCore
import MatrixRustSDK
import XCTest

/// The space menu's ownership and membership methods against an in-memory space graph.
final class SpaceMenuTests: XCTestCase {
    override class func setUp() { URLProtocol.registerClass(FakeHomeserver.self) }
    override class func tearDown() { URLProtocol.unregisterClass(FakeHomeserver.self) }

    func testOnlyAnEditableSpaceThisAccountMadeIsItsOwn() async throws {
        FakeHomeserverState.shared.reset()
        let me = "@a:home.test"
        for (creators, editable, mine) in [([me], true, true), (["@other:x"], true, false), (nil, true, false), ([me], false, false)] {
            let client = FakeClient()
            client.knownRooms = [SpaceFake("s", creators: creators)]
            client.spaces = SpaceGraph(editable: editable ? ["s"] : [])
            let account = try fakeAccount(client, in: self)
            let spaces = await account.communities(among: [])
            XCTAssertEqual(spaces.map(\.id), ["s"])
            XCTAssertEqual(spaces.map(\.isMine), [mine], "\(creators ?? []) \(editable)")
            XCTAssertEqual(Inbox(chats: [], listed: [], pinned: []).counts(of: spaces).map(\.isMine), [mine], "lost in counting")
        }
    }

    func testRemovingAMergedChatSkipsNestedLinksAndReportsAPartialWrite() async throws {
        FakeHomeserverState.shared.reset()
        let client = FakeClient()
        client.services = [FakeSyncService(.ready)]
        client.knownRooms = ["a", "b", "nested", "direct"].map { FakeRoom($0) }
        client.store[MergeStore.type] = MergeStore.json([ChatMerge(id: "x", name: "", rooms: ["a", "nested", "b"], defaultRoom: "a")])
        let graph = SpaceGraph(editable: ["s"])
        client.spaces = graph
        let account = try fakeAccount(client, in: self)

        let chats = try await account.spaceChats(spaceId: "s")
        XCTAssertEqual(chats.map(\.id).sorted(), ["direct", "merge:x"])

        let changes = FakeChanges()
        account.onChange { if case .rooms = $0 { changes.count += 1 } }
        do {
            try await account.removeFromSpace(chatId: "merge:x", spaceId: "s")
            XCTFail("failure swallowed")
        } catch is SpaceRefused {}
        XCTAssertEqual(graph.removed, ["a"])
        XCTAssertEqual(changes.count, 1, "the part that was written is not shown")
    }
}

private final class FakeChanges: @unchecked Sendable {
    @FakeLocked var count = 0
}

private struct SpaceRefused: Error {}

/// "nested" is in a space inside "s"; every other chat is in "s" itself. "b" cannot be taken out.
private final class SpaceGraph: SpaceService, @unchecked Sendable {
    private let editable: [String]
    @FakeLocked var removed: [String] = []
    init(editable: [String]) {
        self.editable = editable
        super.init(noHandle: .init())
    }
    required init(unsafeFromHandle handle: UInt64) { fatalError() }
    override func topLevelJoinedSpaces() async -> [SpaceRoom] { [] }
    override func editableSpaces() async -> [SpaceRoom] {
        editable.map {
            SpaceRoom(roomId: $0, canonicalAlias: nil, displayName: $0, rawName: nil, topic: nil, avatarUrl: nil, roomType: .space,
                      numJoinedMembers: 1, joinRule: nil, worldReadable: nil, guestCanJoin: false, isDirect: nil,
                      childrenCount: 0, state: .joined, heroes: nil, via: [], isDm: nil)
        }
    }
    override func joinedParentIdsOfChild(childId: String) async throws -> [String] {
        childId == "nested" ? ["subspace"] : ["s"]
    }
    override func removeChildFromSpace(childId: String, spaceId: String) async throws {
        if childId == "b" { throw SpaceRefused() }
        removed.append(childId)
    }
}

private final class SpaceFake: FakeRoom, @unchecked Sendable {
    private let creators: [String]?
    init(_ id: String, creators: [String]?) {
        self.creators = creators
        super.init(id)
    }
    required init(unsafeFromHandle handle: UInt64) { fatalError() }
    override func isSpace() -> Bool { true }
    override func roomInfo() async throws -> RoomInfo {
        var info = fakeRoomInfo(roomId)
        info.creators = creators
        // a space with service members is no bridge's own, so its members are not read.
        info.serviceMembers = ["@whatsappbot:home.test"]
        return info
    }
}
