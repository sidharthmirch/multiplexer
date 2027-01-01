@testable import MatrixCore
import MatrixRustSDK
import XCTest

final class IMessageDirectTests: XCTestCase {
    override class func setUp() { URLProtocol.registerClass(FakeHomeserver.self) }
    override class func tearDown() { URLProtocol.unregisterClass(FakeHomeserver.self) }

    func testInboxUsesVerifiedIMessageCounterpartWithAndWithoutFunctionalMembers() async throws {
        FakeHomeserverState.shared.reset()
        let client = FakeClient()
        let rooms = [
            IMessageFixture("!with:home.test", functional: [IMessageFixture.bot], directInvite: false),
            IMessageFixture("!without:home.test", functional: [], directInvite: false),
            IMessageFixture("!unverified:home.test", functional: [], directInvite: false),
            IMessageFixture("!mismatch:home.test", functional: [], directInvite: false),
            IMessageFixture("!signal:home.test", functional: ["@signalbot:home.test"], directInvite: true,
                            other: "@signalbot:home.test", title: "Signal Test"),
            IMessageFixture("!imessagegroup:home.test", functional: [IMessageFixture.bot], directInvite: false,
                            title: "iMessage Group Test"),
            IMessageFixture("!matrixgroup:home.test", functional: [], directInvite: false,
                            title: "Matrix Group Test"),
            IMessageFixture("!larger:home.test", functional: [], directInvite: false,
                            activeMembers: 4, title: "Larger Group Test"),
        ]
        client.knownRooms = rooms
        let account = try fakeAccount(client, in: self)
        addTeardownBlock { await account.roomKinds.stop() }
        let read = expectation(description: "inbox resolves the bridge state")
        read.assertForOverFulfill = false
        account.onChange { if case .rooms = $0 { read.fulfill() } }
        let dm = bridgeEvent()
        FakeHomeserverState.shared.events["sync"] = String(decoding: try JSONSerialization.data(withJSONObject: [
            "rooms": [
                rooms[0].roomId: ["required_state": [dm]],
                rooms[1].roomId: ["required_state": [dm]],
                rooms[2].roomId: ["required_state": []],
                rooms[3].roomId: ["required_state": [bridgeEvent(bot: "@another_bot:home.test")]],
                rooms[5].roomId: ["required_state": [bridgeEvent(group: true)]],
                rooms[6].roomId: ["required_state": []],
            ],
        ]), as: UTF8.self)
        // An existing cache entry predates verification and must be read again.
        account.roomKinds.remember(rooms[0].roomId, BridgedChat(kind: .group, limits: RoomLimits()))
        account.roomKinds.remember(rooms[7].roomId, BridgedChat(events: [dm]))

        let unresolved = try await account.storedRooms()
        XCTAssertEqual(unresolved.first { $0.id == rooms[1].roomId }?.name, "Bridge Bot and Alex Test")
        XCTAssertEqual(unresolved.first { $0.id == rooms[1].roomId }?.isOneToOne, false)
        await fulfillment(of: [read], timeout: 5)
        let result = try await account.storedRooms()
        let summaries = Dictionary(uniqueKeysWithValues: result.map { ($0.id, $0) })
        for room in rooms.prefix(2) {
            let row = try XCTUnwrap(summaries[room.roomId])
            XCTAssertEqual(row.name, "Alex Test")
            XCTAssertEqual(row.network, "imessage")
            XCTAssertEqual(row.counterpart, IMessageFixture.contact)
            XCTAssertTrue(row.isDirect)
            XCTAssertTrue(row.isKindKnown)
            XCTAssertTrue(row.passes(.people))
            XCTAssertFalse(row.passes(.groups))
        }
        let dmIDs = Set(rooms.prefix(2).map(\.roomId))
        XCTAssertTrue(dmIDs.isSubset(of: Set(MatrixAccount.chatsNamed("Alex Test", in: result).map(\.id))))
        XCTAssertTrue(dmIDs.isDisjoint(with: MatrixAccount.chatsNamed("Bridge Bot", in: result).map(\.id)))
        for room in [rooms[2], rooms[3], rooms[5], rooms[6], rooms[7]] {
            let row = try XCTUnwrap(summaries[room.roomId])
            XCTAssertEqual(row.name, room.displayName())
            XCTAssertEqual(row.network, "matrix")
            XCTAssertEqual(row.counterpart, "")
            XCTAssertTrue(row.passes(.groups))
        }
        let signal = try XCTUnwrap(summaries[rooms[4].roomId])
        XCTAssertEqual(signal.name, "Signal Test")
        XCTAssertEqual(signal.network, "signal")
        XCTAssertEqual(signal.counterpart, IMessageFixture.contact)
        XCTAssertTrue(signal.passes(.people))
    }

    func testRequiresAnExactBridgeIdentityAndPositiveDMState() {
        let bot = IMessageFixture.bot
        let valid = bridgeEvent()
        XCTAssertEqual(BridgedChat(events: [valid]).iMessageBot, bot)
        XCTAssertEqual(BridgedChat(events: [bridgeEvent(type: "uk.half-shot.bridge",
            sender: IMessageFixture.ghost)]).iMessageBot, bot)
        XCTAssertEqual(BridgedChat(events: [bridgeEvent(protocolId: "imessagego", dmType: "dm", includeGUID: false)]).iMessageBot, bot)
        for events in [
            [],
            [bridgeEvent(sender: "@test2:home.test")],
            [bridgeEvent(group: true, dmType: "dm")],
            [bridgeEvent(dmType: "group_dm")],
            [bridgeEvent(protocolId: "imessage-sms")],
            [bridgeEvent(includeGUID: false)],
            [valid, bridgeEvent(bot: "@another_bot:home.test", type: "uk.half-shot.bridge")],
        ] {
            XCTAssertEqual(BridgedChat(events: events).iMessageBot, "")
        }
    }

    func testKeepsAnExplicitRoomNameOnAVerifiedDM() throws {
        let direct = try XCTUnwrap(IMessageDirect(bot: IMessageFixture.bot, ownUserId: "@test1:home.test",
            activeMembers: 3, others: [IMessageFixture.bot: "Bridge Bot", IMessageFixture.contact: "Alex Test"]))
        XCTAssertEqual(RoomName.display("Bridge Bot and Alex Test", roomId: "!room:home.test", oneToOne: true,
            counterpart: direct.counterpart, canonicalAlias: nil, iMessage: direct, rawName: "Explicit Test Name"),
            "Explicit Test Name")
    }

    func testNumberMatchesTheExistingAddressBookOnlyForAVerifiedIMessageRoom() {
        let phone = "+14155550123"
        let contact = BookContact(id: "alex", name: "Alex Test", phones: ["(415) 555-0123"])
        var room = RoomSummary(id: "!chat:home.test", name: phone, isDirect: true,
                               lastMessage: "", lastSenderName: "", lastIsOwn: false, lastTimestamp: 0,
                               network: "imessage")
        room.counterpart = "@imessage_14155550123:home.test"
        room.isOneToOne = true
        XCTAssertEqual(ContactBook.link([room], book: [contact], people: [])[room.id]?.name, "Alex Test")
        XCTAssertEqual(ContactBook.link([room], book: [contact], people: [])[room.id]?.phones, [phone])
        XCTAssertNil(ContactBook.link([room], book: [], people: [])[room.id])
        room.network = "matrix"
        XCTAssertNil(ContactBook.link([room], book: [contact], people: [])[room.id])
    }

    func testUnnamedContactUsesItsNumberOrDecodedEmail() async throws {
        let account = try fakeAccount(FakeClient(), in: self)
        let room = FakeRoom("!room:home.test")
        account.roomKinds.remember(room.roomId, BridgedChat(events: [bridgeEvent()]))
        for (local, label) in [("14155550123", "+14155550123"),
                               ("_alex__test=40example=2etest", "Alex_test@example.test")] {
            let id = "@imessage_\(local):home.test"
            var info = fakeRoomInfo(room.roomId, heroes: [IMessageFixture.bot, id])
            info.activeMembersCount = 3
            let resolved = await account.iMessageDirect(room, info: info, ownUserId: "@test1:home.test")
            let direct = try XCTUnwrap(resolved)
            XCTAssertEqual(RoomName.display("Bridge Bot and Alex Test", roomId: room.roomId,
                oneToOne: true, counterpart: id, canonicalAlias: nil, iMessage: direct), label)
        }
        XCTAssertNil(IMessageHandle("@imessage_a=40b=00:home.test"))
        XCTAssertNil(IMessageHandle("@imessage_1234:home.test"))
        XCTAssertNil(IMessageHandle("@imessage_alex=4:home.test"))
        XCTAssertNil(IMessageHandle("@signal_alex=40example.test:home.test"))
    }

    private func bridgeEvent(bot: String = IMessageFixture.bot, type: String = "m.bridge",
                             sender: String? = nil, protocolId: String = "imessage", group: Bool = false,
                             dmType: String? = nil, includeGUID: Bool = true) -> [String: Any] {
        var channel: [String: Any] = [:]
        if includeGUID { channel["fi.mau.imessage.guid"] = group ? "iMessage;+;group" : "iMessage;-;alex" }
        if group { channel["fi.mau.imessage.is_group"] = true }
        var content: [String: Any] = ["bridgebot": bot, "creator": IMessageFixture.ghost,
                                      "protocol": ["id": protocolId], "channel": channel]
        content["com.beeper.room_type.v2"] = dmType
        return ["type": type, "sender": sender ?? bot, "content": content]
    }
}

private final class IMessageFixture: FakeRoom, @unchecked Sendable {
    static let bot = "@imessagebot:home.test"
    static let contact = "@test2:home.test"
    static let ghost = "@imessage_alex:home.test"

    let functional: [String]
    let directInvite: Bool
    let other: String
    let activeMembers: UInt64
    let title: String

    init(_ id: String, functional: [String], directInvite: Bool, other: String = IMessageFixture.bot,
         activeMembers: UInt64 = 3, title: String = "Bridge Bot and Alex Test") {
        self.functional = functional
        self.directInvite = directInvite
        self.other = other
        self.activeMembers = activeMembers
        self.title = title
        super.init(id)
    }

    required init(unsafeFromHandle handle: UInt64) { fatalError() }

    override func isDirect() async -> Bool { directInvite }
    override func displayName() -> String? { title }

    override func membersNoSync() async throws -> RoomMembersIterator {
        FakeMembers([(other, "Bridge Bot"), (Self.contact, "Alex Test")].map { id, name in
            RoomMember(userId: id, displayName: name, avatarUrl: nil, status: nil, call: nil,
                       membership: .join, isNameAmbiguous: false, powerLevel: .value(value: 0),
                       isIgnored: false, suggestedRoleForPowerLevel: .user, membershipChangeReason: nil,
                       isServiceMember: functional.contains(id))
        })
    }

    override func roomInfo() async throws -> RoomInfo {
        let heroIDs = functional.contains(other) ? [Self.contact] : [other, Self.contact]
        var info = fakeRoomInfo(roomId, heroes: heroIDs)
        for index in info.heroes.indices {
            info.heroes[index].displayName = info.heroes[index].userId == Self.contact ? "Alex Test" : "Bridge Bot"
        }
        info.serviceMembers = functional
        info.isDirect = directInvite
        info.activeMembersCount = activeMembers
        info.joinedMembersCount = activeMembers
        return info
    }
}
