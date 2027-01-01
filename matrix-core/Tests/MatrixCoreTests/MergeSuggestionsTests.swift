@testable import MatrixCore
import XCTest

/// Pure contact identity and grouping checks. No account or server.
final class MergeSuggestionsTests: XCTestCase {
    func testMergeActionsSkipDepartedRoomsInStoredOrder() {
        let merge = ChatMerge(id: "m", name: "", rooms: ["!c", "!b", "!a"], defaultRoom: "!b")
        XCTAssertEqual(merge.joinedRooms(loading: false) { $0 != "!b" }, ["!c", "!a"])
        XCTAssertEqual(merge.joinedRooms(loading: false) { _ in false }, [])
    }

    func testMergeActionsKeepARoomThatIsStillLoading() {
        let merge = ChatMerge(id: "m", name: "", rooms: ["!c", "!b", "!a"], defaultRoom: "!b")
        let known: (String) -> Bool? = { ["!c": true, "!a": false][$0] }
        XCTAssertEqual(merge.joinedRooms(loading: true, known), ["!c", "!b"])
        XCTAssertEqual(merge.joinedRooms(loading: false, known), ["!c"])
    }

    private let first = "+14155550101"
    private let second = "+14155550102"

    private func chat(_ id: String, _ network: String, last: UInt64 = 1) -> RoomSummary {
        var room = RoomSummary(id: id, name: "Profile Name", isDirect: true, lastMessage: "",
                               lastSenderName: "", lastIsOwn: false, lastTimestamp: last, network: network)
        room.isOneToOne = true
        room.isKindKnown = true
        room.bridgedContactKind = .direct
        room.counterpart = "@\(network)_fixture:example.test"
        return room
    }

    private func person(_ room: RoomSummary, phones: [String], login: String = "one") -> BridgePerson {
        BridgePerson(userId: room.counterpart, name: "Profile Name", network: room.network,
                     accountId: room.network + login, login: login, phones: phones, room: room.id)
    }

    private func candidates(_ rooms: [RoomSummary], book: [BookContact], people: [BridgePerson]) -> [MergeSuggestions.Candidate] {
        let index = PersonEndpoints(book: book, people: people)
        return rooms.compactMap { room in
            guard let endpoint = index.endpoint(for: room),
                  case .matched(let match) = endpoint.contact else { return nil }
            return .init(room: room, key: endpoint.identity.network + ":" + endpoint.identity.login + ":" + endpoint.identity.peer,
                         contact: match.contact)
        }
    }

    func testDifferentNumbersOnOneCardJoinAcrossNetworks() {
        let wa = chat("!wa", "whatsapp", last: 5)
        let sg = chat("!sg", "signal", last: 9)
        let book = [BookContact(id: "card-a", name: "Local Name", phones: [first, second])]
        let records = [person(wa, phones: [first]), person(sg, phones: [second])]
        let found = MergeSuggestions.groups(candidates([wa, sg], book: book, people: records), state: .init())
        XCTAssertEqual(found, [MergeSuggestion(name: "Local Name", defaultRoom: "!sg", rooms: ["!sg", "!wa"])])
    }

    func testCardIdentityNeverUsesSameNameOrSuffixOrTransitiveEvidence() {
        let wa = chat("!wa", "whatsapp")
        let sg = chat("!sg", "signal")
        let tg = chat("!tg", "telegram")
        let book = [BookContact(id: "a", name: "Same", phones: [first]), BookContact(id: "b", name: "Same", phones: [second])]
        let records = [person(wa, phones: [first]), person(sg, phones: [first, second]), person(tg, phones: [second])]
        let matches = candidates([wa, sg, tg], book: book, people: records)
        XCTAssertEqual(matches.map(\.room.id), ["!wa", "!tg"])
        XCTAssertTrue(MergeSuggestions.groups(matches, state: .init()).isEmpty)
        XCTAssertTrue(candidates([wa], book: [BookContact(id: "national", name: "Same", phones: ["4155550101"])], people: records).isEmpty)
        let shared = book + [BookContact(id: "c", name: "Same", phones: ["0014155550101"])]
        XCTAssertTrue(candidates([wa], book: shared, people: records).isEmpty)
    }

    func testAUniqueEmailOnlyCardFindsAVerifiedHandleAndMatchesItsSecondRoom() throws {
        var im = chat("!im", "imessage")
        im.counterpart = "@imessage__alex+work=40_example.test:example.test"
        let bot = "@imessagebot:example.test"
        let direct = try XCTUnwrap(IMessageDirect(bot: bot, ownUserId: "@owner:example.test",
            activeMembers: 3, others: [bot: "Bridge", im.counterpart: "Profile Name"]))
        let emailOnly = BookContact(id: "email", name: "Alex", phones: [], emails: [" Alex+work@example.test "])
        XCTAssertTrue(candidates([im], book: [emailOnly], people: []).isEmpty)
        im.verifiedIMessage = direct
        XCTAssertEqual(candidates([im], book: [emailOnly], people: []).map(\.contact.id), ["email"])
        let duplicate = BookContact(id: "another", name: "Alex", phones: [], emails: ["Alex+work@EXAMPLE.TEST"])
        XCTAssertTrue(candidates([im], book: [emailOnly, duplicate], people: []).isEmpty)

        let wa = chat("!wa", "whatsapp")
        let combined = BookContact(id: "email", name: "Alex", phones: [first], emails: emailOnly.emails)
        let matches = candidates([wa, im], book: [combined], people: [person(wa, phones: [first])])
        XCTAssertEqual(MergeSuggestions.groups(matches, state: .init()).first?.rooms, ["!im", "!wa"])
    }

    func testDismissalIsPairwiseAndUndoRestoresTheGroup() {
        let rooms = [chat("!wa", "whatsapp", last: 8), chat("!sg", "signal", last: 5), chat("!tg", "telegram", last: 2)]
        let book = [BookContact(id: "a", name: "Local Name", phones: [first])]
        let matches = candidates(rooms, book: book, people: rooms.map { person($0, phones: [first]) })
        let keys = matches.prefix(2).map(\.key)
        var state = PersonLinkState()
        state.keepSeparate(keys, dismissed: true)
        XCTAssertEqual(MergeSuggestions.groups(matches, state: state).first?.rooms, ["!wa", "!tg"])
        XCTAssertEqual(MergeSuggestions.groups(matches, state: state, dismissed: true).first?.rooms, ["!wa", "!sg"])
        state.keepSeparate(keys, dismissed: false)
        XCTAssertEqual(MergeSuggestions.groups(matches, state: state).first?.rooms, ["!wa", "!sg", "!tg"])
    }

    func testWrongLoginAliasHiddenAndUnverifiedRoomsDoNotSupplyEvidence() {
        var wa = chat("!wa", "whatsapp", last: 5)
        let sg = chat("!sg", "signal")
        let alias = chat("!alias", "whatsapp")
        let book = [BookContact(id: "a", name: "Local Name", phones: [first])]
        let records = [person(wa, phones: [first]), person(alias, phones: [first]), person(sg, phones: [first])]
        let matches = candidates([wa, sg, alias], book: book, people: records)
        XCTAssertEqual(MergeSuggestions.groups(matches, state: .init()).first?.rooms, ["!wa", "!sg"])
        wa.receiver = "unexpected-login"
        XCTAssertTrue(candidates([wa], book: book, people: records).isEmpty)
        wa.receiver = ""
        wa.isNumberHidden = true
        XCTAssertTrue(candidates([wa], book: book, people: records).isEmpty)
        let index = PersonEndpoints(book: book, people: records)
        XCTAssertNotNil(index.endpoint(for: wa, includeHidden: true))
        wa.isNumberHidden = false
        wa.bridgedContactKind = .group
        XCTAssertTrue(candidates([wa], book: book, people: records).isEmpty)
    }

    func testLocalRecordsRoundTripAndRejectAReassignedRoom() throws {
        let a = PersonLinkState.Member(endpoint: "opaque-a", room: "!a:example.test")
        let b = PersonLinkState.Member(endpoint: "opaque-b", room: "!b:example.test")
        var first = PersonLinkState()
        let link = try first.link([a, b])
        first.keepSeparate(["opaque-c", "opaque-d"], dismissed: true)
        let data = try JSONEncoder().encode(first)
        var restored = try JSONDecoder().decode(PersonLinkState.self, from: data)
        XCTAssertEqual(restored, first)
        XCTAssertEqual(try restored.link([b, a]).id, link.id)
        XCTAssertThrowsError(try restored.link([.init(endpoint: a.endpoint, room: "!replacement:example.test"), b]))
        XCTAssertThrowsError(try restored.link([a, .init(endpoint: "opaque-e", room: "!e:example.test")]))
        restored.unlink(link.id)
        XCTAssertTrue(restored.links.isEmpty)
        XCTAssertTrue(restored.isDismissed("opaque-d", "opaque-c"))
    }

    func testOnlyTheDomainFoldsAndNoProviderAliasRulesApply() {
        XCTAssertEqual(ContactIdentityIndex.email("  Alex+tag@EXAMPLE.TEST  "), "Alex+tag@example.test")
        XCTAssertNotEqual(ContactIdentityIndex.email("Alex@example.test"), ContactIdentityIndex.email("alex@example.test"))
        XCTAssertNotEqual(ContactIdentityIndex.email("a.lex@example.test"), ContactIdentityIndex.email("alex@example.test"))
        for invalid in ["Alex", "a..b@example.test", "Alex@-example.test", "Alex@example", "Alex@exam ple.test", "Alex@example.test@some.test"] {
            XCTAssertNil(ContactIdentityIndex.email(invalid), invalid)
        }
    }

    func testRetryReusesTheMergeWithoutTakingAChatFromAnExistingMerge() throws {
        let a = PersonLinkState.Member(endpoint: "opaque-a", room: "!a:example.test")
        let b = PersonLinkState.Member(endpoint: "opaque-b", room: "!b:example.test")
        var state = PersonLinkState()
        let link = try state.link([a, b])
        var merges: [ChatMerge] = []
        try MergeStore.addLinked(link, defaultRoom: b.room, to: &merges)
        try MergeStore.addLinked(link, defaultRoom: a.room, to: &merges)
        XCTAssertEqual(merges, [ChatMerge(id: link.id, name: "", rooms: [a.room, b.room], defaultRoom: b.room)])

        let existing = ChatMerge(id: "existing", name: "Chosen title", rooms: [a.room, "!c:example.test"], defaultRoom: a.room)
        merges = [existing]
        XCTAssertThrowsError(try MergeStore.addLinked(link, defaultRoom: b.room, to: &merges))
        XCTAssertEqual(merges, [existing])
        XCTAssertEqual(state.links, [link])
    }
}
