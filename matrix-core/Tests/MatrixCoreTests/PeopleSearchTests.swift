@testable import MatrixCore
import XCTest

/// people search by number: pure, no account, no server (`scripts/matrix-core-pure.test.ts` runs it offline).
final class PeopleSearchTests: XCTestCase {
    func testFoldedMatchesShowOneMergedChat() {
        var a = chat("Alex A", ["+14155550101"])
        var b = chat("Alex B")
        a.foldedInto = "m"
        b.foldedInto = "m"
        let chats = [a, b, chat("merge:m")]
        XCTAssertTrue(MatrixAccount.chatsNamed("Alex", in: chats).isEmpty)
        let found = ContactBook.find("Alex", book: [contact("a", a.phones)],
                                     people: [person("@b", [], room: b.id, name: "Alex")], chats: chats)
        XCTAssertEqual(found.chatIds, ["merge:m"])
    }

    func testIndexedSearchAfterChatReappears() {
        let cleared: [String: UInt64] = ["!a": 10]
        let times: [UInt64] = [9, 10, 11]
        XCTAssertEqual(times.filter { MatrixAccount.searchable(chat("!a"), at: $0, cleared: cleared) }, [11])
        XCTAssertEqual(times.filter { MatrixAccount.searchable(chat("!b"), at: $0, cleared: cleared) }, times)
        XCTAssertFalse(MatrixAccount.searchable(chat("!a", hidden: true), at: 11, cleared: cleared))
    }

    func testRecentSearchFoldsOldRoomIdsInVisitOrder() {
        let merge = ChatMerge(id: "m", name: "Alex", rooms: ["!a", "!b"], defaultRoom: "!a")
        let chats = MergeStore.fold([chat("!a"), chat("!b"), chat("!c"), chat("!hidden", hidden: true)], [merge])
        let recent = MatrixAccount.recentChats(["!b", "!gone", "!c", "!hidden", "!a", merge.chatId], in: chats)
        XCTAssertEqual(recent.map(\.id), [merge.chatId, "!c"])
        XCTAssertEqual(recent.first?.opensRoom, "!a")
    }

    private func chat(_ id: String, _ phones: [String] = [], hidden: Bool = false) -> RoomSummary {
        var c = RoomSummary(id: id, name: id, isDirect: true, lastMessage: "", lastSenderName: "", lastIsOwn: false, lastTimestamp: 0)
        c.phones = phones
        c.isHidden = hidden
        return c
    }
    private func person(_ id: String, _ phones: [String], room: String = "", name: String = "Bridge") -> BridgePerson {
        BridgePerson(userId: id, name: name, network: "whatsapp", accountId: "test", phones: phones, room: room)
    }
    private func contact(_ id: String, _ phones: [String], name: String = "Alex") -> BookContact {
        BookContact(id: id, name: name, phones: phones)
    }

    /// the index files by key and confirms with `same`: a pair that is the same must share its key.
    func testNumbersThatAreTheSameShareAKey() {
        let forms = ["+14155550101", "14155550101", "4155550101", "0014155550101", "(415) 555-0101", "5550101", "+5550101",
                     "+445550101", "555010", "", "+", "00", "call me", " +1 415 555 0101 ", "٤١٥٥٥٥٠١٠١"]
        for a in forms {
            for b in forms {
                let index = PhoneIndex([([a], a)])
                XCTAssertEqual(index.matches(b), PhoneNumber.same(a, b) ? [a] : [], "\(a) and \(b)")
            }
        }
    }

    func testAContactFindsItsChatInNationalAndInternationalForms() {
        for (saved, inChat) in [("(415) 555-0101", "+14155550101"), ("+14155550101", "4155550101"), ("0014155550101", "+14155550101")] {
            let found = ContactBook.find("alex", book: [contact("a", [saved])], people: [], chats: [chat("!a", [inChat])])
            XCTAssertEqual(found.chatIds, ["!a"], saved)
            XCTAssertTrue(found.people.isEmpty, saved)
        }
    }

    func testTheSameLastSevenDigitsAloneIsNotAMatch() {
        let found = ContactBook.find("alex", book: [contact("a", ["+14155550101"])], people: [person("@b", ["+445550101"], room: "!b")],
                                     chats: [chat("!b"), chat("!c", ["+494155550101"])])
        XCTAssertEqual(found.chatIds, [])
        XCTAssertEqual(found.people.map(\.id), ["book:a:0"])
        XCTAssertEqual(found.people.map(\.network), [""])
    }

    func testAContactWithSeveralNumbersKeepsThemInOrder() {
        let book = [contact("a", ["+14155550103", "+14155550101", "+14155550102", "+14155550104"])]
        let found = ContactBook.find("alex", book: book, people: [person("@b", ["+14155550102"], room: "!b")],
                                     chats: [chat("!a", ["+14155550199", "4155550101"]), chat("!b")])
        XCTAssertEqual(found.chatIds, ["!a", "!b"])
        XCTAssertEqual(found.people.map(\.id), ["book:a:0", "book:a:3"])
        XCTAssertEqual(found.people.map(\.detail), ["+14155550103", "+14155550104"])
    }

    func testTheFirstPersonAndTheFirstVisibleChatWithANumberWin() {
        let number = "+14155550101"
        let book = [contact("a", [number])]
        let byChat = ContactBook.find("alex", book: book, people: [],
                                      chats: [chat("!hidden", [number], hidden: true), chat("!first", ["4155550101"]), chat("!second", [number])])
        XCTAssertEqual(byChat.chatIds, ["!first"])
        // the bridge's chat wins over an earlier chat with the number.
        let byPerson = ContactBook.find("alex", book: book, people: [person("@x", ["4155550101"], room: "!x"), person("@y", [number], room: "!y")],
                                        chats: [chat("!first", [number]), chat("!y"), chat("!x")])
        XCTAssertEqual(byPerson.chatIds, ["!x"])
        // the first person has no chat in the list: the second is not asked, and the chat with the number is.
        let without = ContactBook.find("alex", book: book, people: [person("@x", [number]), person("@y", [number], room: "!y")],
                                       chats: [chat("!y"), chat("!first", [number])])
        XCTAssertEqual(without.chatIds, ["!first"])
    }

    func testAChatIsFoundOnceInTheOrderItWasReached() {
        let book = [contact("a", ["+14155550102", "4155550102"]), contact("b", ["+14155550101"]), contact("c", ["+14155550102"])]
        let found = ContactBook.find("alex", book: book, people: [person("@d", [], room: "!1", name: "Alex D"), person("@e", [], room: "!3", name: "Alex E")],
                                     chats: [chat("!1", ["+14155550101"]), chat("!2", ["+14155550102"]), chat("!3")])
        XCTAssertEqual(found.chatIds, ["!2", "!1", "!3"])
        XCTAssertTrue(found.people.isEmpty)
    }

    func testEmptyAndNonPhoneEntriesMatchNoOne() {
        let odd = ["", "call me", "555010", "+"]
        let book = [contact("none", []), contact("odd", odd)]
        let found = ContactBook.find("alex", book: book, people: [person("@odd", odd, room: "!p")], chats: [chat("!p"), chat("!odd", odd)])
        XCTAssertEqual(found.chatIds, [])
        XCTAssertEqual(found.people.map(\.id), ["book:none:0", "book:odd:0", "book:odd:1", "book:odd:2", "book:odd:3"])
        XCTAssertEqual(found.people.map(\.phones), [[], [], ["call me"], ["555010"], ["+"]])
    }

    func testACancelledSearchStopsBeforeItReadsEveryone() async {
        let number = "+14155550101"
        let book = [contact("a", [number])], people = [person("@b", ["+14155550102"], name: "Alex B")]
        for (book, people) in [(book, []), ([], people)] {
            let found = await Task {
                withUnsafeCurrentTask { $0?.cancel() }
                return ContactBook.find("alex", book: book, people: people, chats: [])
            }.value
            XCTAssertEqual(found.people, [])
        }
    }

    func testAPersonInTheAddressBookIsNotAlsoABridgePerson() {
        let found = ContactBook.find("alex", book: [contact("a", ["4155550101"])],
                                     people: [person("@a", ["+14155550101"], name: "Alex A"), person("@b", ["+14155550102"], name: "Alex B")], chats: [])
        XCTAssertEqual(found.people.map(\.id), ["book:a:0", "bridge:@b"])
        XCTAssertEqual(found.people.map(\.network), ["whatsapp", "whatsapp"])
    }

    func testAContactIsFoundByNumberOnlyWhenOnePersonHasIt() {
        let index = BookIndex([contact("a", ["+14155550101", "4155550101"]), contact("b", ["+14155550102"]), contact("c", ["4155550102"], name: "Alexa")])
        XCTAssertEqual(index.contact("4155550101")?.id, "a")
        XCTAssertNil(index.contact("+14155550102"))
        XCTAssertNil(index.contact("+445550101"))
        XCTAssertNil(index.contact("0101"))
    }
}
