@testable import MatrixCore
import XCTest

/// Suggest merges: pure, no account, no server (`scripts/matrix-core-pure.test.ts` runs it offline).
final class MergeSuggestionsTests: XCTestCase {
    func testMergeActionsSkipDepartedRoomsInStoredOrder() {
        let merge = ChatMerge(id: "m", name: "", rooms: ["!c", "!b", "!a"], defaultRoom: "!b")
        XCTAssertEqual(merge.joinedRooms(loading: false) { $0 != "!b" }, ["!c", "!a"])
        XCTAssertEqual(merge.joinedRooms(loading: false) { _ in false }, [])
    }

    func testMergeActionsKeepARoomThatIsStillLoading() {
        let merge = ChatMerge(id: "m", name: "", rooms: ["!c", "!b", "!a"], defaultRoom: "!b")
        let known: (String) -> Bool? = { ["!c": true, "!a": false][$0] }
        XCTAssertEqual(merge.joinedRooms(loading: true, known), ["!c", "!b"], "a left room stays out")
        XCTAssertEqual(merge.joinedRooms(loading: false, known), ["!c"], "an unknown room was left before this device")
    }

    private func chat(_ id: String, _ network: String, _ phones: [String], last: UInt64 = 1, name: String = "Ana") -> RoomSummary {
        var c = RoomSummary(id: id, name: name, isDirect: true, lastMessage: "hi", lastSenderName: name, lastIsOwn: false, lastTimestamp: last)
        c.network = network
        c.isOneToOne = true
        c.phones = phones
        return c
    }

    func testWhatsAppAndSignalWithTheSameNumberAreOneSuggestion() {
        let found = MergeSuggestions.suggest([chat("!wa", "whatsapp", ["+14155550101"], last: 5, name: "Ana W"),
                                              chat("!sg", "signal", ["+14155550101"], last: 9, name: "Ana S")])
        XCTAssertEqual(found, [MergeSuggestion(name: "Ana S", defaultRoom: "!sg", rooms: ["!sg", "!wa"])])
    }

    func testANationalNumberMatchesItsPlusOneForm() {
        XCTAssertEqual(MergeSuggestions.suggest([chat("!a", "whatsapp", ["+14155550101"]), chat("!b", "signal", ["4155550101"])]).count, 1)
    }

    func testDifferentCountriesSharingTheLastSevenDigitsAreNotOffered() {
        XCTAssertEqual(MergeSuggestions.suggest([chat("!a", "whatsapp", ["+14155550101"]), chat("!b", "signal", ["+445550101"])]), [])
        XCTAssertEqual(MergeSuggestions.suggest([chat("!a", "whatsapp", ["+14155550101"]), chat("!b", "signal", ["+494155550101"])]), [])
    }

    func testTwoChatsOnOneNetworkAreNotOffered() {
        XCTAssertEqual(MergeSuggestions.suggest([chat("!a", "whatsapp", ["+14155550101"]), chat("!b", "whatsapp", ["+14155550101"])]), [])
    }

    func testGroupsHiddenMergedAndFoldedChatsAreLeftOut() {
        var group = chat("!g", "signal", ["+14155550101"]); group.isOneToOne = false
        var hidden = chat("!h", "signal", ["+14155550101"]); hidden.isHidden = true
        var merged = chat("!m", "signal", ["+14155550101"]); merged.mergeId = "m"
        var folded = chat("!f", "signal", ["+14155550101"]); folded.foldedInto = "m"
        let noNumber = chat("!n", "signal", [])
        let base = chat("!a", "whatsapp", ["+14155550101"])
        for other in [group, hidden, merged, folded, noNumber] {
            XCTAssertEqual(MergeSuggestions.suggest([base, other]), [], other.id)
        }
        // the same two chats are offered when none of those marks is there.
        XCTAssertEqual(MergeSuggestions.suggest([base, chat("!ok", "signal", ["+14155550101"])]).count, 1)
    }

    func testThreeNetworksAreOneSuggestionNewestFirst() {
        let found = MergeSuggestions.suggest([chat("!wa", "whatsapp", ["+14155550101"], last: 3), chat("!tg", "telegram", ["+14155550101"], last: 7),
                                              chat("!sg", "signal", ["4155550101"], last: 5)])
        XCTAssertEqual(found.count, 1)
        XCTAssertEqual(found[0].rooms, ["!tg", "!sg", "!wa"])
        XCTAssertEqual(found[0].defaultRoom, "!tg")
    }

    func testSeveralPeopleAreOrderedByTheirNewestMessage() {
        let rooms = [chat("!a1", "whatsapp", ["+14155550101"], last: 2), chat("!a2", "signal", ["+14155550101"], last: 3),
                     chat("!b1", "whatsapp", ["+14155550202"], last: 8), chat("!b2", "signal", ["+14155550202"], last: 4)]
        XCTAssertEqual(MergeSuggestions.suggest(rooms).map(\.defaultRoom), ["!b1", "!a2"])
    }

    func testEqualTimesFallBackToTheDefaultRoomAndNoMessagesComeLast() {
        func pair(_ id: String, _ number: String, _ last: UInt64) -> [RoomSummary] {
            [chat(id + "1", "whatsapp", [number], last: last), chat(id + "2", "signal", [number], last: 0)]
        }
        let rooms = pair("!d", "+14155550101", 0) + pair("!c", "+14155550102", 6) + pair("!a", "+14155550103", 0)
            + pair("!e", "+14155550104", .max) + pair("!b", "+14155550105", 6)
        for _ in 0..<5 {
            XCTAssertEqual(MergeSuggestions.suggest(rooms.shuffled()).map(\.defaultRoom), ["!e1", "!b1", "!c1", "!a1", "!d1"])
        }
    }

    func testARoomListedTwiceCountsAtItsNewest() {
        // "!x" is the default of both groups: each sorts by its newest copy, before "!m".
        let rooms = [chat("!x", "whatsapp", ["+14155550101"], last: 9), chat("!p", "signal", ["+14155550101"], last: 1),
                     chat("!m", "whatsapp", ["+14155550102"], last: 5), chat("!n", "signal", ["+14155550102"], last: 1),
                     chat("!x", "whatsapp", ["+14155550103"], last: 3), chat("!q", "signal", ["+14155550103"], last: 1)]
        XCTAssertEqual(MergeSuggestions.suggest(rooms).map(\.defaultRoom), ["!x", "!x", "!m"])
    }

    func testTheOrderDoesNotDependOnTheInputOrder() {
        // equal times: the room ids settle the order.
        let rooms = [chat("!c", "telegram", ["+14155550101"], last: 4), chat("!a", "whatsapp", ["+14155550101"], last: 4),
                     chat("!b", "signal", ["+14155550101"], last: 4), chat("!x", "whatsapp", ["+14155550202"], last: 4),
                     chat("!y", "signal", ["+14155550202"], last: 4)]
        let first = MergeSuggestions.suggest(rooms)
        for _ in 0..<5 { XCTAssertEqual(MergeSuggestions.suggest(rooms.shuffled()), first) }
        XCTAssertEqual(first.map(\.rooms), [["!a", "!b", "!c"], ["!x", "!y"]])
    }
}
