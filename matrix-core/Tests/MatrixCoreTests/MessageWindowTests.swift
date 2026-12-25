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

    func testMissingHistoryTailRefillsFromPinnedStart() {
        var cursor = MessageWindow.Cursor()
        var all = rows(900)
        cursor.older(all, before: 100, count: 20)
        let history = cursor.page(all, atStart: true)
        XCTAssertFalse(history.atEnd)
        all.removeAll { $0 == history.messages.last }
        let page = cursor.page(all, atStart: true)
        XCTAssertEqual(page.messages, Array(all[80..<480]))
        XCTAssertFalse(page.atEnd)
    }

    func testExactlyTheRowLimitIsUntouched() {
        let all = rows(400)
        let result = MessageWindow.trim(all)
        XCTAssertEqual(result.rows.count, 400)
        XCTAssertFalse(result.capped)
    }

    func testOneByteOverTheLimitKeepsExactlyThreeQuarters() {
        var all = rows(4, body: "")
        for i in all.indices {
            all[i].body = String(repeating: "x", count: MessageWindow.byteLimit / 4 - all[i].windowBytes)
        }
        var cursor = MessageWindow.Cursor()
        XCTAssertEqual(cursor.page(all, atStart: true).messages, all)
        all[0].body += "x"
        XCTAssertEqual(cursor.page(all, atStart: true).messages, Array(all.dropFirst()))
        all[0].body = ""
        XCTAssertEqual(cursor.page(all, atStart: true).messages, Array(all.dropFirst()))
    }

    func testOneRowOverTheLimitTrimsAndSlidingBackRestoresTheSameHistoryPage() {
        let all = rows(401)
        var cursor = MessageWindow.Cursor()
        XCTAssertEqual(cursor.page(all, atStart: true).messages, Array(all.suffix(300)))
        cursor.older(all, before: 101, count: 101)
        XCTAssertEqual(cursor.page(all, atStart: true).messages, Array(all.prefix(400)))
        cursor.newer(all, count: 1)
        XCTAssertEqual(cursor.page(all, atStart: true).messages, Array(all.suffix(400)))
        XCTAssertTrue(cursor.atEnd)
        cursor.older(all, before: 1, count: 1)
        XCTAssertEqual(cursor.page(all, atStart: true).messages, Array(all.prefix(400)))
        XCTAssertFalse(cursor.atEnd)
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
        XCTAssertEqual(MessageWindow.firstUnread("m1700", in: window.rows), "m1700")
        XCTAssertNil(MessageWindow.firstUnread("m100", in: window.rows))
        XCTAssertNil(MessageWindow.firstUnread(nil, in: window.rows))
        XCTAssertEqual(MessageWindow.firstUnread("m100", in: all), "m100")
    }

    private func checkSliding(_ all: [Row]) throws {
        var cursor = MessageWindow.Cursor()
        var page = cursor.page(all, atStart: true)
        XCTAssertTrue(page.atEnd)
        XCTAssertFalse(page.atStart)
        XCTAssertEqual(page.messages.last, all.last)
        var top = try XCTUnwrap(all.firstIndex(of: XCTUnwrap(page.messages.first)))
        while top > 0 {
            cursor.older(all, before: top, count: 20)
            page = cursor.page(all, atStart: true)
            let next = try XCTUnwrap(all.firstIndex(of: XCTUnwrap(page.messages.first)))
            guard next < top else { return XCTFail("No progress at \(top)") }
            XCTAssertTrue(page.messages.contains(all[top - 1]))
            XCTAssertLessThanOrEqual(page.messages.count, 400)
            XCTAssertLessThanOrEqual(page.messages.reduce(0) { $0 + $1.windowBytes }, 800_000)
            XCTAssertEqual(page.atStart, next == 0)
            top = next
        }
        XCTAssertTrue(page.atStart)
        XCTAssertFalse(page.atEnd)
        XCTAssertEqual(cursor.page(all + rows(1, from: all.count), atStart: true).messages, page.messages)
        cursor = MessageWindow.Cursor()
        let latest = cursor.page(all, atStart: true)
        XCTAssertTrue(latest.atEnd)
        XCTAssertFalse(latest.atStart)
        XCTAssertEqual(latest.messages.last, all.last)
    }

    func testSlideToStartAndReturn() throws { try checkSliding(rows(1_800)) }

    func testHeavyPagesDoNotSkipRows() throws {
        try checkSliding(rows(100, body: String(repeating: "x", count: 60_000)))
    }

    /// Back to index 0, then forward one step at a time until the window is live again.
    private func checkReturn(_ all: [Row], count: Int = 50, file: StaticString = #filePath, line: UInt = #line) throws {
        var cursor = MessageWindow.Cursor()
        var page = cursor.page(all, atStart: true)
        while !page.atStart {
            let top = try XCTUnwrap(all.firstIndex(of: XCTUnwrap(page.messages.first)))
            cursor.older(all, before: top, count: 20)
            page = cursor.page(all, atStart: true)
        }
        XCTAssertFalse(page.atEnd, file: file, line: line)
        var bottom = try XCTUnwrap(all.firstIndex(of: XCTUnwrap(page.messages.last)))
        var seen = bottom
        while !page.atEnd {
            cursor.newer(all, count: count)
            page = cursor.page(all, atStart: true)
            let top = try XCTUnwrap(all.firstIndex(of: XCTUnwrap(page.messages.first)))
            let next = try XCTUnwrap(all.firstIndex(of: XCTUnwrap(page.messages.last)))
            guard next > bottom else { return XCTFail("No progress at \(bottom)", file: file, line: line) }
            // no row is skipped: the page starts at or before the first one not yet shown.
            XCTAssertLessThanOrEqual(top, seen + 1, file: file, line: line)
            XCTAssertEqual(page.messages, Array(all[top...next]), file: file, line: line)
            XCTAssertLessThanOrEqual(page.messages.count, 400, file: file, line: line)
            XCTAssertLessThanOrEqual(page.messages.reduce(0) { $0 + $1.windowBytes }, 800_000, file: file, line: line)
            XCTAssertEqual(page.atEnd, next == all.count - 1, file: file, line: line)
            XCTAssertEqual(page.atStart, top == 0, file: file, line: line)
            bottom = next
            seen = next
        }
        XCTAssertTrue(cursor.atEnd, file: file, line: line)
        XCTAssertEqual(page.messages.last, all.last, file: file, line: line)
        // live again: the next arrival is in the page.
        let longer = all + rows(1, from: all.count)
        let live = cursor.page(longer, atStart: true)
        XCTAssertTrue(live.atEnd, file: file, line: line)
        XCTAssertEqual(live.messages.last, longer.last, file: file, line: line)
        XCTAssertLessThanOrEqual(live.messages.count, 400, file: file, line: line)
        XCTAssertLessThanOrEqual(live.messages.reduce(0) { $0 + $1.windowBytes }, 800_000, file: file, line: line)
    }

    func testReturnFromStartReachesTheNewestOf450() throws { try checkReturn(rows(450)) }

    func testReturnFromStartReachesTheNewestOf1800() throws { try checkReturn(rows(1_800)) }

    func testHeavyRowsReturnWithoutSkipping() throws {
        try checkReturn(rows(100, body: String(repeating: "x", count: 60_000)))
    }

    func testNewerKeepsThePreviousBottom() {
        let all = rows(1_800)
        var cursor = MessageWindow.Cursor()
        cursor.older(all, before: 100, count: 20)
        XCTAssertEqual(cursor.page(all, atStart: true).messages, Array(all[80..<480]))
        cursor.newer(all, count: 50)
        XCTAssertEqual(cursor.page(all, atStart: true).messages, Array(all[130..<530]))
    }

    func testNewerTakesArrivalsWhileDetached() {
        var all = rows(450)
        var cursor = MessageWindow.Cursor()
        cursor.older(all, before: 20, count: 20)
        XCTAssertEqual(cursor.page(all, atStart: true).messages.last, all[399])
        all += rows(30, from: 450)
        XCTAssertEqual(cursor.page(all, atStart: true).messages.last, all[399])
        cursor.newer(all, count: 50)
        XCTAssertEqual(cursor.page(all, atStart: true).messages.last, all[449])
        XCTAssertFalse(cursor.atEnd)
        cursor.newer(all, count: 50)
        XCTAssertEqual(cursor.page(all, atStart: true).messages, Array(all[80...]))
        XCTAssertTrue(cursor.atEnd)
    }

    func testNewerInALiveWindowDoesNothing() {
        let all = rows(1_800)
        var cursor = MessageWindow.Cursor()
        let live = cursor.page(all, atStart: true)
        cursor.newer(all, count: 50)
        XCTAssertEqual(cursor.page(all, atStart: true).messages, live.messages)
        XCTAssertTrue(cursor.atEnd)
    }

    func testNewerPastAHugeMessageStillMoves() {
        let huge = Row(id: "huge", body: String(repeating: "x", count: 900_000))
        let all = rows(5) + [huge] + rows(3, from: 6)
        var cursor = MessageWindow.Cursor()
        cursor.jump(all, target: 5, context: 5)
        XCTAssertEqual(cursor.page(all, atStart: true).messages, [huge])
        cursor.newer(all, count: 50)
        XCTAssertEqual(cursor.page(all, atStart: true).messages, [all[6]])
        cursor.newer(all, count: 50)
        XCTAssertEqual(cursor.page(all, atStart: true).messages, Array(all[6...]))
        XCTAssertTrue(cursor.atEnd)
    }

    func testJumpWithinAndBeyondLiveWindow() {
        let all = rows(1_800)
        var cursor = MessageWindow.Cursor()
        cursor.jump(all, target: 1_450, context: 10)
        XCTAssertEqual(cursor.page(all, atStart: true).messages, Array(all[1440...]))
        cursor.jump(all, target: 1_700, context: 10)
        XCTAssertEqual(cursor.first, "m1440")
        cursor.jump(all, target: 799, context: 5)
        let page = cursor.page(all, atStart: true)
        XCTAssertFalse(page.atEnd)
        XCTAssertEqual(page.messages, Array(all[599..<999]))
        XCTAssertLessThanOrEqual(page.messages.reduce(0) { $0 + $1.windowBytes }, 800_000)
        XCTAssertEqual(cursor.page(all + rows(1, from: 1800), atStart: true).messages, page.messages)
    }

    func testHugeTargetStaysAlone() {
        let huge = Row(id: "huge", body: String(repeating: "x", count: 900_000))
        let all = rows(5) + [huge] + rows(3, from: 6)
        var cursor = MessageWindow.Cursor()
        cursor.jump(all, target: 5, context: 5)
        XCTAssertEqual(cursor.page(all, atStart: true).messages, [huge])
        cursor.older(all, before: 6, count: 20)
        XCTAssertEqual(cursor.page(all, atStart: true).messages, [huge])
    }

    func testEscapedBodiesFitTheWireBudget() throws {
        let all = rows(30, body: String(repeating: "\u{1}\"\\", count: 10_000))
        var cursor = MessageWindow.Cursor()
        let live = cursor.page(all, atStart: true)
        let top = try XCTUnwrap(all.firstIndex(of: XCTUnwrap(live.messages.first)))
        cursor.older(all, before: top, count: 20)
        let older = cursor.page(all, atStart: true)
        for page in [live, older] {
            let data = try JSONEncoder().encode(page.messages.map { ["id": $0.id, "body": $0.body] })
            XCTAssertLessThanOrEqual(data.count, 800_000)
        }
    }

    func testTheEstimateCoversTheSerializedRow() {
        // a typical row's dictionary is about 660 bytes; the estimate is not under it.
        XCTAssertGreaterThanOrEqual(Row(id: "$abc:example.org", body: "hi").windowBytes, 663)
    }
}
