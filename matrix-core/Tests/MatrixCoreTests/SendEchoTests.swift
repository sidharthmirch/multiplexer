@testable import MatrixCore
import XCTest

final class SendEchoTests: XCTestCase {
    func testVoiceAndTextCanArriveInEitherOrder() {
        var echoes = SendEchoes()
        let text = echoes.reserve(.text, body: "same", presentationId: "draft")
        let voice = echoes.reserve(.voice, body: "same", presentationId: "recording")
        XCTAssertFalse(echoes.recordLocal(.voice, body: "same", item: "1", transaction: "v"))
        XCTAssertEqual(voice.itemId, "1")
        XCTAssertNil(text.itemId)
        XCTAssertTrue(echoes.recordLocal(.text, body: "same", item: "2", transaction: "t"))
        XCTAssertEqual(text.itemId, "2")
        XCTAssertEqual(echoes.presentationId(item: "1", event: ""), "recording")
        XCTAssertEqual(echoes.presentationId(item: "2", event: ""), "draft")
    }

    func testLateAndRepeatedTransactionsDoNotStealTheNextReservation() {
        var echoes = SendEchoes()
        let first = echoes.reserve(.voice, body: "same", presentationId: "first")
        let second = echoes.reserve(.voice, body: "same", presentationId: "second")
        echoes.recordLocal(.voice, body: "same", item: "1", transaction: "a")
        echoes.recordLocal(.voice, body: "same", item: "2", transaction: "a")
        XCTAssertEqual(first.itemId, "1")
        XCTAssertNil(second.itemId)
        echoes.recordEvent(item: "2", event: "$a")
        XCTAssertEqual(echoes.presentationId(item: "3", event: "$a"), "first")
        echoes.recordLocal(.voice, body: "same", item: "4", transaction: "b")
        XCTAssertEqual(second.itemId, "4")
        XCTAssertEqual(echoes.presentationId(item: "4", event: ""), "second")
    }

    func testRefusedSendAndReplayedUntrackedTransactionLeaveNoClaim() {
        var echoes = SendEchoes()
        echoes.recordLocal(.voice, body: "same", item: "1", transaction: "old")
        let refused = echoes.reserve(.voice, body: "same", presentationId: "refused")
        echoes.cancel(refused)
        let next = echoes.reserve(.voice, body: "same", presentationId: "next")
        echoes.recordLocal(.voice, body: "same", item: "1", transaction: "old")
        XCTAssertNil(next.itemId)
        XCTAssertEqual(echoes.presentationId(item: "1", event: ""), "old")
        echoes.recordLocal(.voice, body: "same", item: "2", transaction: "new")
        XCTAssertEqual(next.itemId, "2")
        XCTAssertEqual(echoes.presentationId(item: "2", event: ""), "next")
    }

    func testALostEchoLosesItsSlotToNoShorterText() {
        var echoes = SendEchoes()
        let lost = echoes.reserve(.text, body: "all ok", presentationId: "lost")
        let next = echoes.reserve(.text, body: "ok", presentationId: "next")
        echoes.recordLocal(.text, body: "ok", item: "1", transaction: "a")
        XCTAssertNil(lost.itemId)
        XCTAssertEqual(next.itemId, "1")
        XCTAssertEqual(echoes.presentationId(item: "1", event: ""), "next")
        // a reply's echo has no exact match: it still takes the slot whose text ends with it.
        let reply = echoes.reserve(.text, body: "> quoted\n\nyes", presentationId: "reply")
        echoes.recordLocal(.text, body: "yes", item: "2", transaction: "b")
        XCTAssertEqual(reply.itemId, "2")
    }

    func testAMessageKeepsItsTransactionBesideItsPresentationId() {
        var echoes = SendEchoes()
        _ = echoes.reserve(.text, body: "same", presentationId: "send-1")
        XCTAssertTrue(echoes.recordLocal(.text, body: "same", item: "1", transaction: "a"))
        XCTAssertFalse(echoes.recordLocal(.text, body: "same", item: "2", transaction: "b"))
        XCTAssertEqual(echoes.transactionId(presentationId: "send-1"), "a")
        XCTAssertEqual(echoes.transactionId(presentationId: "b"), "b")
        echoes.recordEvent(item: "1", event: "$a")
        XCTAssertEqual(echoes.transactionId(presentationId: echoes.presentationId(item: "3", event: "$a")), "a")
        XCTAssertEqual(echoes.transactionId(presentationId: ""), "")
    }
}
