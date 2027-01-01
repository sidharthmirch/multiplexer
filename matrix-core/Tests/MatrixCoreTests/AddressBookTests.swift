import XCTest
@testable import MatrixCore

final class AddressBookTests: XCTestCase {
    func testBridgeContactWithoutMatrixGhostOrPhoneKeepsItsIdentity() throws {
        let source = ConversationSource(base: URL(string: "https://example.org/bridge")!, login: "test", account: ConversationAccount(id: "account", name: "Test", network: "whatsapp"))
        let resolved = try JSONDecoder().decode(ConversationResolved.self, from: Data(#"{"id":"lid-123","name":"Alex"}"#.utf8))
        let person = try XCTUnwrap(resolved.person(source: source))
        let result = ContactBook.find("Alex", book: [], people: [person], chats: []).people
        XCTAssertEqual(result.first?.accountId, "account")
        XCTAssertEqual(result.first?.identifier, "lid-123")
    }
    func testPartialBridgeRefreshKeepsFailedSourcesAndSurvivesBookChange() {
        let cache = ContactBook()
        let first = BridgePerson(userId: "a", name: "Alex", network: "whatsapp", accountId: "a", phones: [], room: "")
        let second = BridgePerson(userId: "b", name: "Blair", network: "signal", accountId: "b", phones: [], room: "")
        XCTAssertTrue(cache.startFetch(force: true))
        cache.set([])
        cache.finishFetch(BridgePeople(people: [first, second], refreshed: ["a", "b"], known: ["a", "b"], complete: true))
        XCTAssertEqual(cache.snapshot()?.people.count, 2)
        XCTAssertTrue(cache.startFetch(force: true))
        cache.finishFetch(BridgePeople(people: [], refreshed: ["a"], known: ["a", "b"], complete: true))
        XCTAssertEqual(cache.snapshot()?.people, [second])
        XCTAssertTrue(cache.startFetch(force: true))
        cache.finishFetch(BridgePeople(people: [], refreshed: [], known: [], complete: true))
        XCTAssertEqual(cache.snapshot()?.people, [])
    }
    // a read that fails later keeps the book, so what the person no longer shares must go before it.
    func testTheBookGoesOnceFewerContactsAreShared() {
        for (before, now, changed, goes) in [(ContactsAccess.full, ContactsAccess.limited, false, true), (.full, .limited, true, true),
                                             (.limited, .limited, true, true), (.limited, .none, false, true), (.full, .none, false, true),
                                             (.limited, .limited, false, false), (.limited, .full, true, false),
                                             (.full, .full, true, false), (.full, .full, false, false)] {
            XCTAssertEqual(before.mustForgetBook(now: now, contactsChanged: changed), goes, "\(before) to \(now), changed \(changed)")
        }
    }

    func testASelectionChangeInvalidatesAnInFlightIdentityRead() throws {
        let book = ContactBook()
        let a = BookContact(id: "a", name: "First", phones: [], emails: ["One@example.test"])
        let b = BookContact(id: "b", name: "Second", phones: [], emails: ["Two@example.test"])
        book.set([a, b])
        let before = book.identitySnapshot()
        XCTAssertEqual(before.index.card(forEmail: "Two@EXAMPLE.TEST"), b.id)
        book.set([a])
        let after = book.identitySnapshot()
        XCTAssertThrowsError(try book.confirmIdentity(before.revision) { XCTFail("stale data reached the caller") })
        XCTAssertNil(try book.confirmIdentity(after.revision) { after.index.card(forEmail: "Two@example.test") })
        book.set(nil)
        XCTAssertThrowsError(try book.confirmIdentity(after.revision) { XCTFail("revoked data reached the caller") })
        XCTAssertNil(book.identitySnapshot().index.card(forEmail: "One@example.test"))
    }
    func testNumbersDoNotMergeDifferentCountriesOrShortSuffixes() {
        XCTAssertTrue(PhoneNumber.same("+1 (415) 555-0101", "4155550101"))
        XCTAssertTrue(PhoneNumber.same("00441555550101", "+441555550101"))
        XCTAssertFalse(PhoneNumber.same("+14155550101", "+444155550101"))
        XCTAssertFalse(PhoneNumber.same("5550101", "+14155550101"))
        XCTAssertFalse(PhoneNumber.same("+9613123456", "+13123456"))
    }
    func testSearchOfSecondNumberKeepsThatNumber() {
        let book = [BookContact(id: "a", name: "Alex", phones: ["+14155550101", "+14155550202"])]
        let found = ContactBook.find("5550202", book: book, people: [], chats: []).people
        XCTAssertEqual(found.count, 1)
        XCTAssertEqual(found.first?.phones, ["+14155550202"])
    }
    func testDuplicateCardsWithTheSameVisibleNameRenameAChat() {
        let room = directChat("!test", counterpart: "@whatsapp_lid-14155550101:example.org")
        let person = bridgePerson(room, account: "a", exact: true, phones: ["+14155550101"])
        let book = [BookContact(id: "a", name: "Alex", phones: ["+14155550101"]),
                    BookContact(id: "b", name: "Alex", phones: ["(415) 555-0101"])]

        XCTAssertEqual(ContactBook.link([room], book: book, people: [person])[room.id]?.name, "Alex")
    }

    func testDuplicateCardsWithDifferentNamesKeepTheBridgeName() {
        let room = directChat("!test", counterpart: "@whatsapp_lid-14155550101:example.org")
        let person = bridgePerson(room, account: "a", exact: true, phones: ["+14155550101"])
        let book = [BookContact(id: "a", name: "Alex", phones: ["+14155550101"]),
                    BookContact(id: "b", name: "Blair", phones: ["(415) 555-0101"])]

        XCTAssertNil(BookIndex(book).contact("+14155550101"))
        XCTAssertEqual(ContactBook.link([room], book: book, people: [person])[room.id]?.name, "Profile Name")
    }
    func testFindsContactsWithoutChatsByNameOrFormattedNumber() {
        let book = [BookContact(id: "a", name: "Amélie Test", phones: ["+1 (415) 555-0101"])]
        XCTAssertEqual(ContactBook.find("amelie", book: book, people: [], chats: []).people.first?.name, "Amélie Test")
        XCTAssertEqual(ContactBook.find("415 555", book: book, people: [], chats: []).people.count, 1)
    }
    func testExistingChatKeepsBridgeAliasAndUnsavedNumberSearchable() {
        var room = RoomSummary(id: "!test", name: "Saved Name", isDirect: true, lastMessage: "", lastSenderName: "", lastIsOwn: false, lastTimestamp: 0)
        room.roomName = "Profile Name"
        room.phones = ["+14155550101"]
        XCTAssertEqual(MatrixAccount.chatsNamed("profile", in: [room]).map(\.id), ["!test"])
        XCTAssertEqual(MatrixAccount.chatsNamed("(415) 555", in: [room]).map(\.id), ["!test"])
        room.isHidden = true
        XCTAssertTrue(MatrixAccount.chatsNamed("profile", in: [room]).isEmpty)
    }
    func testBridgeLinksLidChatAndDeduplicatesPeopleResult() {
        var room = RoomSummary(id: "!test", name: "Profile Name", isDirect: true, lastMessage: "", lastSenderName: "", lastIsOwn: false, lastTimestamp: 0)
        room.isOneToOne = true
        room.counterpart = "@whatsapp_lid-123:example.org"
        let person = BridgePerson(userId: room.counterpart, name: "Profile Name", network: "whatsapp", accountId: "test", phones: ["+14155550101"], room: room.id)
        let book = [BookContact(id: "a", name: "Saved Name", phones: ["+14155550101"])]
        XCTAssertEqual(ContactBook.link([room], book: book, people: [person])[room.id]?.name, "Saved Name")
        let found = ContactBook.find("Saved", book: book, people: [person], chats: [room])
        XCTAssertEqual(found.chatIds, [room.id])
        XCTAssertTrue(found.people.isEmpty)
        let multiple = [BookContact(id: "a", name: "Saved Name", phones: ["+14155550101", "+14155550202"])]
        let choices = ContactBook.find("Saved", book: multiple, people: [person], chats: [room])
        XCTAssertEqual(choices.chatIds, [room.id])
        XCTAssertEqual(choices.people.flatMap(\.phones), ["+14155550202"])
        XCTAssertEqual(ContactBook.find("Profile", book: [], people: [person], chats: [room]).chatIds, [room.id])
    }

    func testCounterpartMatchesAcrossBridgeLoginsInEitherOrder() {
        let room = directChat("!test", counterpart: "@whatsapp_lid-14155550101:example.org")
        let unmatched = bridgePerson(room, account: "a", phones: ["+14155550199"])
        let matched = bridgePerson(room, account: "b", phones: ["+14155550101"])
        let book = [BookContact(id: "a", name: "Saved Name", phones: matched.phones)]

        for people in [[unmatched, matched], [matched, unmatched]] {
            let link = ContactBook.link([room], book: book, people: people)[room.id]
            XCTAssertEqual(link?.name, "Saved Name")
            XCTAssertEqual(link?.phones, matched.phones)
        }
    }

    func testExactRoomMatchesAcrossBridgeLoginsInEitherOrder() {
        let room = directChat("!test", counterpart: "@whatsapp_lid-14155550101:example.org")
        let unmatched = bridgePerson(room, account: "a", exact: true, phones: [])
        let matched = bridgePerson(room, account: "b", exact: true, phones: ["+14155550101"])
        let book = [BookContact(id: "a", name: "Saved Name", phones: matched.phones)]

        for people in [[unmatched, matched], [matched, unmatched]] {
            let link = ContactBook.link([room], book: book, people: people)[room.id]
            XCTAssertEqual(link?.name, "Saved Name")
            XCTAssertEqual(link?.phones, matched.phones)
        }
    }

    func testPhoneLessExactRecordFallsBackToNumericCounterpart() {
        let room = directChat("!test", counterpart: "@whatsapp_14155550101:example.org")
        let exact = bridgePerson(room, account: "a", exact: true, phones: [])
        let book = [BookContact(id: "a", name: "Saved Name", phones: ["+14155550101"])]

        let link = ContactBook.link([room], book: book, people: [exact])[room.id]
        XCTAssertEqual(link?.name, "Saved Name")
        XCTAssertEqual(link?.phones, book[0].phones)
    }

    func testConflictingCounterpartRecordsKeepTheBridgeNameInEitherOrder() {
        let room = directChat("!test", counterpart: "@whatsapp_14155550101:example.org")
        let first = bridgePerson(room, account: "a", phones: ["+14155550101"])
        let second = bridgePerson(room, account: "b", phones: ["+14155550102"])
        let book = [BookContact(id: "a", name: "Alex", phones: first.phones),
                    BookContact(id: "b", name: "Blair", phones: second.phones)]

        for people in [[first, second], [second, first]] {
            XCTAssertEqual(ContactBook.link([room], book: book, people: people)[room.id]?.name, "Profile Name")
        }
    }

    func testTwoCardsWithOneNameAcrossRecordsNameTheChatInEitherOrder() {
        let room = directChat("!test", counterpart: "@whatsapp_lid-123:example.org")
        let first = bridgePerson(room, account: "a", phones: ["+14155550101"])
        let second = bridgePerson(room, account: "b", phones: ["+14155550102"])
        let book = [BookContact(id: "a", name: "Alex", phones: first.phones),
                    BookContact(id: "b", name: "Alex", phones: second.phones)]

        for (people, cards) in [([first, second], book), ([second, first], book.reversed())] {
            let link = ContactBook.link([room], book: cards, people: people)[room.id]
            XCTAssertEqual(link?.name, "Alex")
            XCTAssertEqual(link?.phones, first.phones)
        }
        // a card with no visible name agrees with none.
        let blank = [book[0], BookContact(id: "b", name: "\u{200E}", phones: second.phones)]
        for people in [[first, second], [second, first]] {
            XCTAssertEqual(ContactBook.link([room], book: blank, people: people)[room.id]?.name, "Profile Name")
        }
    }

    func testTheBridgeNameIsTheSameInAnyOrderAndNeverBlank() {
        let room = directChat("!test", counterpart: "@whatsapp_lid-123:example.org")
        let records = [bridgePerson(room, account: "a", exact: true, phones: [], name: " "),
                       bridgePerson(room, account: "b", exact: true, phones: ["+14155550102"], name: "Blair"),
                       bridgePerson(room, account: "c", exact: true, phones: ["+14155550103"], name: "Casey"),
                       bridgePerson(room, account: "0", phones: ["+14155550104"], name: "Not of this chat")]

        for start in records.indices {
            let link = ContactBook.link([room], book: [], people: Array(records[start...] + records[..<start]))[room.id]
            XCTAssertEqual(link?.name, "Blair")
            XCTAssertEqual(link?.phones, ["+14155550102"])
        }
    }

    func testExactDirectChatsKeepTheirOwnMatches() {
        let firstRoom = directChat("!first", counterpart: "@whatsapp_lid-14155550101:example.org")
        let secondRoom = directChat("!second", counterpart: firstRoom.counterpart)
        let first = bridgePerson(firstRoom, account: "a", exact: true, phones: ["+14155550101"])
        let second = bridgePerson(secondRoom, account: "b", exact: true, phones: ["+14155550102"])
        let book = [BookContact(id: "a", name: "Alex", phones: first.phones),
                    BookContact(id: "b", name: "Blair", phones: second.phones)]

        for people in [[first, second], [second, first]] {
            let links = ContactBook.link([firstRoom, secondRoom], book: book, people: people)
            XCTAssertEqual(links[firstRoom.id]?.name, "Alex")
            XCTAssertEqual(links[secondRoom.id]?.name, "Blair")
        }
    }

    func testLidDigitsAreNeverUsedAsPhoneNumbers() {
        let room = directChat("!test", counterpart: "@whatsapp_lid-14155550101:example.org")
        let exact = bridgePerson(room, account: "a", exact: true, phones: [])
        let book = [BookContact(id: "a", name: "Saved Name", phones: ["+14155550101"])]

        let link = ContactBook.link([room], book: book, people: [exact])[room.id]
        XCTAssertEqual(link?.name, "Profile Name")
        XCTAssertEqual(link?.phones, [])
        XCTAssertNil(ContactBook.link([room], book: book, people: [])[room.id])
    }

    func testInternationalBridgeNamesMatchWithoutPhoneIdentifiers() {
        let room = directChat("!test", counterpart: "@whatsapp_lid-123:example.org")
        let book = [BookContact(id: "a", name: "Saved Name", phones: ["+14155550101"])]

        for name in ["+1 415 555 0101", "+14155550101", "+1 (415) 555.0101"] {
            let person = bridgePerson(room, account: "a", exact: true, phones: [], name: name)
            let link = ContactBook.link([room], book: book, people: [person])[room.id]
            XCTAssertEqual(link?.name, "Saved Name", name)
            XCTAssertEqual(link?.phones, [])
        }
    }

    func testInternationalBridgeNameMatchesAcrossLoginsInEitherOrder() {
        let room = directChat("!test", counterpart: "@whatsapp_lid-123:example.org")
        let ordinary = bridgePerson(room, account: "a", exact: true, phones: [])
        let numbered = bridgePerson(room, account: "b", phones: [], name: "+1 415 555 0101")
        let book = [BookContact(id: "a", name: "Saved Name", phones: ["+14155550101"])]

        for people in [[ordinary, numbered], [numbered, ordinary]] {
            XCTAssertEqual(ContactBook.link([room], book: book, people: people)[room.id]?.name, "Saved Name")
        }
    }

    func testInvalidInternationalBridgeNamesKeepTheBridgeName() {
        let room = directChat("!test", counterpart: "@whatsapp_lid-14155550101:example.org")
        let cases = [("14155550101", "+14155550101"), ("00414155550101", "+414155550101"),
                     ("+5550101", "+5550101"), ("+1415555010100000", "+1415555010100000"),
                     ("Call +1 415 555 0101", "+14155550101"), ("+1 415 555 0101 ext 2", "+141555501012"),
                     ("+1+4155550101", "+14155550101"), ("lid-14155550101", "+14155550101")]

        for (name, number) in cases {
            let book = [BookContact(id: "a", name: "Saved Name", phones: [number])]
            let person = bridgePerson(room, account: "a", exact: true, phones: [], name: name)
            XCTAssertEqual(ContactBook.link([room], book: book, people: [person])[room.id]?.name, name)
        }
    }

    func testConflictingInternationalBridgeNamesKeepTheBridgeNameInEitherOrder() {
        let room = directChat("!test", counterpart: "@whatsapp_lid-123:example.org")
        let first = bridgePerson(room, account: "a", phones: [], name: "+1 415 555 0101")
        let second = bridgePerson(room, account: "b", phones: [], name: "+14155550102")
        let book = [BookContact(id: "a", name: "Alex", phones: ["+14155550101"]),
                    BookContact(id: "b", name: "Blair", phones: ["+14155550102"])]

        for people in [[first, second], [second, first]] {
            XCTAssertEqual(ContactBook.link([room], book: book, people: people)[room.id]?.name, first.name)
        }
    }

    func testBridgeNameLookupKeepsExistingPhoneMatchingPriority() {
        let room = directChat("!test", counterpart: "@whatsapp_14155550101:example.org")
        let exact = bridgePerson(room, account: "a", exact: true, phones: [], name: "+14155550102")
        let counterpart = bridgePerson(room, account: "b", phones: ["+14155550103"])
        let book = [BookContact(id: "a", name: "Alex", phones: ["+14155550101"]),
                    BookContact(id: "b", name: "Blair", phones: ["+14155550102"]),
                    BookContact(id: "c", name: "Casey", phones: ["+14155550103"])]

        XCTAssertEqual(ContactBook.link([room], book: book, people: [exact])[room.id]?.name, "Alex")
        XCTAssertEqual(ContactBook.link([room], book: book, people: [exact, counterpart])[room.id]?.name, "Casey")
    }

    private func directChat(_ id: String, counterpart: String) -> RoomSummary {
        var room = RoomSummary(id: id, name: "Profile Name", isDirect: true, lastMessage: "", lastSenderName: "", lastIsOwn: false, lastTimestamp: 0)
        room.isOneToOne = true
        room.counterpart = counterpart
        return room
    }

    private func bridgePerson(_ room: RoomSummary, account: String, exact: Bool = false, phones: [String], name: String = "Profile Name") -> BridgePerson {
        BridgePerson(userId: room.counterpart, name: name, network: "whatsapp", accountId: account,
                     phones: phones, room: exact ? room.id : "")
    }
}
