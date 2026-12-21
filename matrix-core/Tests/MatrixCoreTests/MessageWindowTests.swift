@testable import MatrixCore
import XCTest

/// MessageWindow bounds the chat's answer (Exact's `native.later` caps it at 1 MiB). No SDK, no server.
final class MessageWindowTests: XCTestCase {
    struct Row: WindowRow, Equatable {
        var id: String
        var body: String
        var windowId: String { id }
        var windowBytes: Int { MessageWindow.bytes(texts: [id, "@someone:example.org", "Someone", body]) }
    }

    private func rows(_ count: Int, body: String = "hello there", from start: Int = 0) -> [Row] {
        (start..<start + count).map { Row(id: "m\($0)", body: body) }
    }

    func testEmptyAndShortAreUntouched() {
        let empty = MessageWindow.trim([Row]())
        XCTAssertEqual(empty.rows, [])
        XCTAssertFalse(empty.capped)
        XCTAssertNil(empty.newFloor)
        let short = rows(25)
        let result = MessageWindow.trim(short)
        XCTAssertEqual(result.rows, short)
        XCTAssertFalse(result.capped)
        XCTAssertNil(result.newFloor)
    }

    func testExactlyTheRowLimitIsUntouched() {
        let all = rows(400)
        let result = MessageWindow.trim(all)
        XCTAssertEqual(result.rows.count, 400)
        XCTAssertFalse(result.capped)
    }

    func testManyMessagesCapToThreeQuartersAndKeepTheNewest() {
        let all = rows(1_800)
        let result = MessageWindow.trim(all)
        XCTAssertTrue(result.capped)
        XCTAssertEqual(result.rows.count, 300)
        XCTAssertEqual(result.rows.last, all.last)
        XCTAssertEqual(result.rows.first?.id, "m1500")
        XCTAssertEqual(result.newFloor, "m1500")
        XCTAssertEqual(result.rows, Array(all.suffix(300)))
        XCTAssertLessThanOrEqual(result.rows.reduce(0) { $0 + $1.windowBytes }, 800_000)
    }

    func testBytesCapEvenWhenTheRowCountIsInBudget() {
        let body = String(repeating: "x", count: 60_000)
        let all = rows(400, body: body)
        let result = MessageWindow.trim(all)
        XCTAssertTrue(result.capped)
        XCTAssertLessThan(result.rows.count, 400)
        XCTAssertGreaterThanOrEqual(result.rows.count, 1)
        XCTAssertLessThanOrEqual(result.rows.reduce(0) { $0 + $1.windowBytes }, 800_000)
        XCTAssertEqual(result.rows.last, all.last)
        XCTAssertEqual(result.newFloor, result.rows.first?.id)
    }

    func testAFloorHoldsWhileMessagesArrive() {
        var all = rows(1_800)
        let first = MessageWindow.trim(all)
        var floor = first.newFloor
        XCTAssertEqual(first.rows.count, 300)
        // one new message at 300 rows: the top does not move.
        all += rows(1, from: 1_800)
        let next = MessageWindow.trim(all, floorId: floor)
        XCTAssertTrue(next.capped)
        XCTAssertEqual(next.rows.count, 301)
        XCTAssertEqual(next.rows.first?.id, first.rows.first?.id)
        XCTAssertEqual(next.newFloor, floor)
        floor = next.newFloor
        // up to the row limit it still holds, and every new message is kept.
        all += rows(99, from: 1_801)
        let full = MessageWindow.trim(all, floorId: floor)
        XCTAssertEqual(full.rows.count, 400)
        XCTAssertEqual(full.newFloor, floor)
        XCTAssertEqual(full.rows.last?.id, "m1899")
        // past it, it trims down to 300 again.
        all += rows(1, from: 1_900)
        let again = MessageWindow.trim(all, floorId: full.newFloor)
        XCTAssertEqual(again.rows.count, 300)
        XCTAssertEqual(again.rows.last?.id, "m1900")
        XCTAssertEqual(again.newFloor, again.rows.first?.id)
    }

    func testAFloorThatIsGoneStartsTheWindowAgain() {
        let all = rows(50, from: 5_000)
        let result = MessageWindow.trim(all, floorId: "m1500")
        XCTAssertEqual(result.rows, all)
        XCTAssertFalse(result.capped)
        XCTAssertNil(result.newFloor)
    }

    func testASingleHugeMessageIsNeverDropped() {
        let huge = Row(id: "huge", body: String(repeating: "y", count: 900_000))
        let result = MessageWindow.trim([huge])
        XCTAssertEqual(result.rows, [huge])
        XCTAssertFalse(result.capped)
        let behind = MessageWindow.trim(rows(5) + [huge])
        XCTAssertEqual(behind.rows, [huge])
        XCTAssertTrue(behind.capped)
        XCTAssertEqual(behind.newFloor, "huge")
    }

    func testFirstUnreadInsideAndOlderThanTheWindow() {
        let all = rows(1_800)
        let window = MessageWindow.trim(all)
        XCTAssertEqual(MessageWindow.firstUnread("m1700", in: window.rows, capped: window.capped), "m1700")
        XCTAssertNil(MessageWindow.firstUnread("m100", in: window.rows, capped: window.capped))
        XCTAssertNil(MessageWindow.firstUnread(nil, in: window.rows, capped: window.capped))
        // uncapped: an answer's line is left to its owner.
        XCTAssertEqual(MessageWindow.firstUnread("m100", in: all, capped: false), "m100")
    }

    func testAJumpInsideTheBudgetMovesTheWindowTopToIt() {
        let all = rows(1_800)
        // the window holds m1500...m1799; a jump to m1450 (context 10) starts at m1440, within 400 rows.
        let window = MessageWindow.trim(all)
        let jump = MessageWindow.jump(all, start: 1_440, target: 1_450, floorId: window.newFloor)
        XCTAssertTrue(jump.fits)
        XCTAssertEqual(jump.floorId, "m1440")
        let shown = MessageWindow.trim(Array(all[1_440...]), floorId: jump.floorId)
        XCTAssertTrue(shown.rows.contains { $0.id == "m1450" })
        XCTAssertEqual(shown.rows.first?.id, "m1440")
        XCTAssertEqual(shown.rows.last, all.last)
        // a target the window already keeps leaves its top alone.
        let kept = MessageWindow.jump(all, start: 1_690, target: 1_700, floorId: window.newFloor)
        XCTAssertTrue(kept.fits)
        XCTAssertEqual(kept.floorId, "m1500")
    }

    func testAJumpBeyondTheBudgetIsTooFarBack() {
        let all = rows(1_800)
        let window = MessageWindow.trim(all)
        // 600 rows back is more than the 300 the window trims to: it would be cut out.
        let far = MessageWindow.jump(all, start: 1_190, target: 1_200, floorId: window.newFloor)
        XCTAssertFalse(far.fits)
        XCTAssertEqual(far.floorId, window.newFloor)
        // the byte budget too: huge rows put a target in reach by count but not by size.
        let heavy = rows(400, body: String(repeating: "x", count: 60_000))
        let bytes = MessageWindow.jump(heavy, start: 0, target: 5, floorId: nil)
        XCTAssertFalse(bytes.fits)
    }

    func testTheEstimateCoversTheSerializedRow() {
        // a typical row's dictionary is about 660 bytes; the estimate is not under it.
        XCTAssertGreaterThanOrEqual(Row(id: "$abc:example.org", body: "hi").windowBytes, 663)
    }
}
