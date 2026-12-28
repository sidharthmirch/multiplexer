@testable import MatrixCore
import XCTest

/// What a real `Message` costs of the chat's answer. It needs the SDK's bindings, so the offline
/// run, which has a row of its own (MessageWindowTests), leaves it out. No server.
final class MessageBytesTests: XCTestCase {
    /// Your own message carries its text twice: `editText` costs as much of the answer as `body`.
    func testTheTextAnEditStartsFromIsWithinTheBudget() throws {
        let all = (0..<20).map { index -> Message in
            var message = Message(id: "m\(index)", sender: "@me:example.org", senderName: "Me", body: "", timestamp: 0,
                                  isOwn: true, sendState: .sent)
            message.editText = String(repeating: "x", count: 56_000)
            return message
        }
        let rows = MessageWindow.trim(all).rows
        XCTAssertLessThan(rows.count, all.count)
        XCTAssertEqual(rows.last, all.last)
        let answer = try JSONSerialization.data(withJSONObject: rows.map { ["body": $0.body, "editText": $0.editText] })
        XCTAssertLessThanOrEqual(answer.count, MessageWindow.byteLimit)
    }
}
