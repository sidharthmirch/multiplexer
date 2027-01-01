@testable import MatrixCore
import XCTest

final class ArticlePreviewsTests: XCTestCase {
    func testOnlyReadsCurrentTextEventMetadata() {
        let original = #"""
            {"type":"m.room.message","content":{"msgtype":"m.text","com.beeper.linkpreviews":[
              {"matched_url":"https://example.org/a","og:url":"https://other.example/a",
               "og:title":"Title","og:description":"Summary","og:image":"mxc://example.org/image",
               "og:image:width":"279","og:image:height":147}]}}
            """#
        let preview = ArticlePreview.parse(original, edited: false).first
        XCTAssertEqual(preview?.matchedURL, "https://example.org/a")
        XCTAssertEqual(preview?.summary, "Summary")
        XCTAssertEqual(preview?.width, 279)
        XCTAssertEqual(preview?.height, 147)
        XCTAssertFalse(preview?.imageKey.isEmpty ?? true)
        XCTAssertTrue(ArticlePreview.parse(original, edited: true).isEmpty)
        XCTAssertTrue(ArticlePreview.parse(original.replacingOccurrences(of: "m.text", with: "m.notice"), edited: false).isEmpty)
        XCTAssertTrue(ArticlePreview.parse(original.replacingOccurrences(of: "m.room.message", with: "m.room.encrypted"), edited: false).isEmpty)
    }

    func testEditsUseNewContentAndNeverFallBackFromInvalidEncryption() {
        let edit = #"""
            {"type":"m.room.message","content":{"msgtype":"m.text","m.new_content":
              {"msgtype":"m.text","com.beeper.linkpreviews":[{"matched_url":"https://example.org/new",
               "og:title":"New","og:image":"mxc://example.org/image",
               "beeper:image:encryption":{"url":"mxc://example.org/wrong"}}]},
               "com.beeper.linkpreviews":[{"matched_url":"https://example.org/old","og:title":"Old"}]}}
            """#
        let preview = ArticlePreview.parse(edit, edited: true).first
        XCTAssertEqual(preview?.matchedURL, "https://example.org/new")
        XCTAssertEqual(preview?.imageKey, "")
    }
}
