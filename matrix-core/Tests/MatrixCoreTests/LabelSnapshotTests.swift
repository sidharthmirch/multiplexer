@testable import MatrixCore
import XCTest

/// labels read from their records: pure, no account, no server (`scripts/matrix-core-pure.test.ts` runs it offline).
final class LabelSnapshotTests: XCTestCase {
    private func labels(_ legacy: [ChatLabel] = [], _ fields: [LabelStore.Field]) -> [ChatLabel] {
        let byType = Dictionary(fields.map { ($0.type, $0) }, uniquingKeysWith: { _, last in last })
        return LabelStore.Snapshot(legacy: .init(labels: legacy, revision: nil), fields: byType).labels
    }
    private func room(_ id: String, _ room: String, _ included: Bool = true) -> LabelStore.Field {
        LabelStore.Field(id: id, roomId: room, included: included)
    }

    func testAnOldLabelNoRoomFieldChangesKeepsItsRoomsAsWritten() {
        let old = ChatLabel(id: "old", name: "Old", roomIds: ["b", "a", "b"])
        XCTAssertEqual(labels([old], []), [old])
        XCTAssertEqual(labels([old], [.init(id: "old", name: "New"), room("other", "c")]),
                       [ChatLabel(id: "old", name: "New", roomIds: ["b", "a", "b"])])
    }

    func testAnyRoomFieldMakesAnOldLabelsRoomsSortedAndUnique() {
        let old = ChatLabel(id: "old", name: "Old", roomIds: ["c", "a", "c", "b"])
        XCTAssertEqual(labels([old], [room("old", "d")])[0].roomIds, ["a", "b", "c", "d"])
        XCTAssertEqual(labels([old], [room("old", "a")])[0].roomIds, ["a", "b", "c"])
        XCTAssertEqual(labels([old], [room("old", "c", false)])[0].roomIds, ["a", "b"])
        // removing a room it does not have still counts as a change.
        XCTAssertEqual(labels([old], [room("old", "z", false)])[0].roomIds, ["a", "b", "c"])
        XCTAssertEqual(labels([old], ["a", "b", "c"].map { room("old", $0, false) })[0].roomIds, [])
    }

    func testRoomsSortByTheirTextAndEachLabelKeepsItsOwn() {
        let ids = ["!b:x", "!a:x", "!B:x", "!10:x", "!9:x", "!é:x"]
        let found = labels([], [.init(id: "one", name: "One"), .init(id: "two", name: "Two")]
            + ids.map { room("one", $0) } + [room("two", "!a:x"), room("two", "!b:x", false)])
        XCTAssertEqual(found, [ChatLabel(id: "one", name: "One", roomIds: ["!10:x", "!9:x", "!B:x", "!a:x", "!b:x", "!é:x"]),
                               ChatLabel(id: "two", name: "Two", roomIds: ["!a:x"])])
    }

    func testRoomsOfAnUnknownOrDeletedLabelBringNoLabel() {
        let old = ChatLabel(id: "old", name: "Old", roomIds: ["a"])
        XCTAssertEqual(labels([], [room("unknown", "a")]), [])
        XCTAssertEqual(labels([old], [room("old", "b"), .init(id: "old", deleted: true)]), [])
    }

    func testARepeatedOldLabelIsItsLastAtTheFirstOnesPlace() {
        let found = labels([ChatLabel(id: "x", name: "First", roomIds: ["a"]), ChatLabel(id: "y", name: "Y", roomIds: []),
                            ChatLabel(id: "x", name: "Last", roomIds: ["c", "b"])],
                           [.init(id: "n2", name: "N2"), .init(id: "n1", name: "N1"), room("x", "a")])
        XCTAssertEqual(found.map(\.id), ["x", "y", "n1", "n2"])
        XCTAssertEqual(found[0], ChatLabel(id: "x", name: "Last", roomIds: ["a", "b", "c"]))
    }
}
