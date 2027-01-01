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
        XCTAssertNil(ContactBook.link([room], book: [contact], people: [])[room.id])
        room.verifiedIMessage = IMessageDirect(bot: IMessageFixture.bot, ownUserId: "@test1:home.test",
            activeMembers: 3, others: [IMessageFixture.bot: "Bridge Bot", room.counterpart: "Alex Test"])
        XCTAssertEqual(ContactBook.link([room], book: [contact], people: [])[room.id]?.name, "Alex Test")
        XCTAssertEqual(ContactBook.link([room], book: [contact], people: [])[room.id]?.phones, [phone])
        XCTAssertNil(ContactBook.link([room], book: [], people: [])[room.id])
        room.network = "matrix"
        XCTAssertNil(ContactBook.link([room], book: [contact], people: [])[room.id])
    }

    func testVerifiedEmailNamesTheChatAndSearchFindsItWithTheExactLocalPart() throws {
        let user = "@imessage__alex+chat=40_example.test:home.test"
        var room = RoomSummary(id: "!email:home.test", name: "Profile", isDirect: true, lastMessage: "",
                               lastSenderName: "", lastIsOwn: false, lastTimestamp: 0, network: "imessage")
        room.isOneToOne = true
        room.isKindKnown = true
        room.counterpart = user
        room.verifiedIMessage = IMessageDirect(bot: IMessageFixture.bot, ownUserId: "@test1:home.test",
            activeMembers: 3, others: [IMessageFixture.bot: "Bridge Bot", user: "Profile"])
        let account = try fakeAccount(FakeClient(), in: self)
        let contact = BookContact(id: "email-only", name: "Local Name", phones: [], emails: ["Alex+chat@example.test"])
        account.contactBook.set([contact])
        XCTAssertEqual(ContactBook.link([room], book: [contact], people: [])[room.id]?.name, "Local Name")
        XCTAssertEqual(account.people("Alex+chat@EXAMPLE.TEST", in: [room]).chats.map(\.id), [room.id])
        room.hasExplicitIMessageRoomName = true
        XCTAssertNil(ContactBook.link([room], book: [contact], people: [])[room.id])
        for address in ["alex+chat@example.test", "Alex@example.test", "Someone@example.test"] {
            let found = account.people(address, in: [room])
            XCTAssertTrue(found.chats.isEmpty)
            XCTAssertTrue(found.people.isEmpty)
        }
        account.contactBook.set(nil)
        XCTAssertTrue(account.people("Alex+chat@example.test", in: [room]).chats.isEmpty)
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

    func testPushUsesTheCachedBridgeIdentityWithAndWithoutFunctionalMembers() async {
        let id = "!push:home.test"
        let bot = IMessageFixture.bot
        let kinds = RoomKinds(file: nil)
        kinds.remember(id, BridgedChat(events: [bridgeEvent()]))
        for functional in [[], [bot]] {
            let room = IMessageFixture(id, functional: functional, directInvite: false)
            let item = pushItem(sender: IMessageFixture.contact, serviceMembers: functional, senderName: "Alex Test")
            let shown = await MatrixPush.preview(item, roomId: id, eventId: "$event", ownUserId: "@test1:home.test",
                                                 customName: nil, kinds: kinds) { room }
            XCTAssertTrue(shown.isDirect)
            XCTAssertEqual(shown.network, "imessage")
            XCTAssertEqual(shown.otherRecipientCount, 0)
            XCTAssertEqual(shown.chatName, "Alex Test")
            XCTAssertEqual(shown.senderName, "Alex Test")
            XCTAssertEqual(shown.senderId, IMessageFixture.contact)
        }
    }

    func testPushUsesTheContactHandleAndDoesNotPresentBotNoticesAsPeople() async {
        let id = "!push:home.test"
        let bot = IMessageFixture.bot
        let kinds = RoomKinds(file: nil)
        kinds.remember(id, BridgedChat(events: [bridgeEvent()]))
        for (contact, label) in [
            ("@imessage_14155550123:home.test", "+14155550123"),
            ("@imessage_alex=40example.test:home.test", "alex@example.test"),
        ] {
            let room = PushFixture(id, heroes: [bot, contact])
            let item = pushItem(sender: contact)
            let shown = await MatrixPush.preview(item, roomId: id, eventId: "$event", ownUserId: "@test1:home.test",
                                                 customName: nil, kinds: kinds) { room }
            XCTAssertTrue(shown.isDirect)
            XCTAssertEqual(shown.chatName, label)
            XCTAssertEqual(shown.senderName, label)
            let notice = pushItem(sender: bot, senderName: "Bridge Bot")
            let service = await MatrixPush.preview(notice, roomId: id, eventId: "$event", ownUserId: "@test1:home.test",
                                                   customName: "Saved Test Name", kinds: kinds) { room }
            XCTAssertTrue(service.isDirect)
            XCTAssertEqual(service.chatName, "Saved Test Name")
            XCTAssertEqual(service.senderName, "")
            XCTAssertEqual(service.senderAvatarUrl, "")
        }
    }

    func testPushPreservesGroupsAndRoomsWithoutVerifiedBotMembership() async {
        let id = "!push:home.test"
        let bot = IMessageFixture.bot
        let contact = IMessageFixture.contact
        let kinds = RoomKinds(file: nil)
        let verified = BridgedChat(events: [bridgeEvent()])
        let group = BridgedChat(events: [bridgeEvent(group: true)])
        for (cached, heroes, count) in [
            (nil as BridgedChat?, [bot, contact], 3 as UInt64),
            (group, [bot, contact], 3),
            (verified, ["@another:home.test", contact], 3),
            (verified, [bot, contact, "@another:home.test"], 4),
        ] {
            let room = PushFixture(id, heroes: heroes, count: count)
            if let cached { kinds.remember(id, cached) }
            let item = pushItem(sender: contact, count: count, senderName: "Alex Test", title: "Test Group")
            let shown = await MatrixPush.preview(item, roomId: id, eventId: "$event", ownUserId: "@test1:home.test",
                                                 customName: nil, kinds: kinds) { room }
            XCTAssertFalse(shown.isDirect)
            XCTAssertEqual(shown.chatName, "Test Group")
            XCTAssertEqual(shown.senderName, "Alex Test")
            XCTAssertEqual(shown.network, "matrix")
            XCTAssertEqual(shown.otherRecipientCount, Int(count - 2))
        }
        kinds.remember(id, group)
        let groupRoom = PushFixture(id, heroes: [bot, contact])
        let item = pushItem(sender: bot, senderName: "Bridge Bot", title: "Test Group")
        let shown = await MatrixPush.preview(item, roomId: id, eventId: "$event", ownUserId: "@test1:home.test",
                                             customName: nil, kinds: kinds) { groupRoom }
        XCTAssertFalse(shown.isDirect)
        XCTAssertEqual(shown.chatName, "Test Group")
        XCTAssertEqual(shown.senderName, "Bridge Bot")
        XCTAssertEqual(shown.senderAvatarUrl, "mxc://home.test/profile")
        XCTAssertEqual(shown.otherRecipientCount, 1)
    }

    private func pushItem(sender: String, serviceMembers: [String] = [], count: UInt64 = 3,
                          senderName: String? = nil, title: String = "Bridge Bot and Alex Test") -> NotificationItem {
        return NotificationItem(event: .timeline(event: PushFixtureEvent(sender)), rawEvent: "",
            senderInfo: NotificationSenderInfo(displayName: senderName, avatarUrl: "mxc://home.test/profile", isNameAmbiguous: false),
            roomInfo: NotificationRoomInfo(displayName: title, avatarUrl: nil, canonicalAlias: nil, topic: nil, joinRule: nil,
                joinedMembersCount: count, activeServiceMembersCount: 0, serviceMembers: serviceMembers,
                isEncrypted: nil, isDirect: false, isSpace: false, isDm: false),
            isNoisy: true, hasMention: false, threadId: nil, actions: nil)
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

private final class PushFixture: FakeRoom, @unchecked Sendable {
    let ids: [String]
    let count: UInt64

    init(_ id: String, heroes: [String], count: UInt64 = 3) {
        ids = heroes
        self.count = count
        super.init(id)
    }

    required init(unsafeFromHandle handle: UInt64) { fatalError() }

    override func roomInfo() async throws -> RoomInfo {
        var info = fakeRoomInfo(roomId, heroes: ids)
        info.activeMembersCount = count
        info.joinedMembersCount = count
        return info
    }
}

private final class PushFixtureEvent: TimelineEvent, @unchecked Sendable {
    let sender: String

    init(_ sender: String) {
        self.sender = sender
        super.init(noHandle: .init())
    }

    required init(unsafeFromHandle handle: UInt64) { fatalError() }
    override func senderId() -> String { sender }
    override func timestamp() -> Timestamp { 1_000 }
    override func content() throws -> TimelineEventContent { throw URLError(.cannotDecodeContentData) }
}
