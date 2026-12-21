@testable import MatrixCore
import XCTest

/// Suggest merges: pure, no account, no server (`scripts/matrix-core-pure.test.ts` runs it offline).
final class MergeSuggestionsTests: XCTestCase {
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
