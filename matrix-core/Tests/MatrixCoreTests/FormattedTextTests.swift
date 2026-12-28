import XCTest
@testable import MatrixCore

/// a bridged message's html body becomes the bubble's plain text, without the plain body's marks.
final class FormattedTextTests: XCTestCase {
    func testABridgedLinkAndBoldReadAsTheirText() {
        let html = #"<strong>Look</strong> at <a href="https://instagram.com/p/x">https://instagram.com/p/x</a>"#
        XCTAssertEqual(FormattedText.plain(html: html), "Look at https://instagram.com/p/x")
    }
    func testALinkWithOtherTextKeepsItsAddress() {
        XCTAssertEqual(FormattedText.plain(html: #"<a href="https://a.example/b">the post</a>"#), "the post (https://a.example/b)")
    }
    func testAMentionIsItsNameAndTheReplyFallbackGoes() {
        let html = #"<mx-reply><blockquote>old</blockquote></mx-reply><a href="https://matrix.to/#/@a:b.c">Ann</a> hi"#
        XCTAssertEqual(FormattedText.plain(html: html), "Ann hi")
    }
    func testLinesListsAndEntities() {
        XCTAssertEqual(FormattedText.plain(html: "a<br>b<ul><li>c</li><li>d &amp; e</li></ul>&#1605;&#x631;"), "a\nb\n• c\n• d & e\nمر")
    }

    // the shape of an Instagram post shared in a chat, as its bridge writes it: an image whose caption
    // is the post's bold title, then a paragraph with the post's link, shown without its query. The
    // plain caption is `**title**\n[address](address?query)`.
    func testASharedPostsCaptionIsItsTitleThenItsLinkOnce() {
        let html = #"<strong>someone . . . A title …</strong><p><a href="https://www.instagram.com/p/AbC/?is_sponsored=false&amp;x=1">https://www.instagram.com/p/AbC/</a></p>"#
        XCTAssertEqual(FormattedText.caption("**someone . . . A title …**\n[https://www.instagram.com/p/AbC/](https://www.instagram.com/p/AbC/?is_sponsored=false&x=1)",
                                             html: html),
                       "someone . . . A title …\nhttps://www.instagram.com/p/AbC/")
    }
    func testASharedPostWithNoTitleIsItsLink() {
        let html = #"<p><a href="https://www.instagram.com/reel/XyZ/?a=b">https://www.instagram.com/reel/XyZ/</a></p>"#
        XCTAssertEqual(FormattedText.plain(html: html), "https://www.instagram.com/reel/XyZ/")
    }
    // the html's own line breaks are spaces, as html shows them.
    func testLineBreaksInTheHtmlSourceAreSpaces() {
        XCTAssertEqual(FormattedText.plain(html: "<strong>a .\n.\n.\n#tag</strong>"), "a . . . #tag")
    }
    func testACodeBlockKeepsItsLinesAndSpaces() {
        XCTAssertEqual(FormattedText.plain(html: "see<pre><code>if a {\n    b()\n}</code></pre>done"), "see\nif a {\n    b()\n}\ndone")
    }
    // a caption with no html, and no caption at all.
    func testACaptionWithoutHtmlIsAsWrittenAndNoCaptionIsEmpty() {
        XCTAssertEqual(FormattedText.caption("a photo", html: nil), "a photo")
        XCTAssertEqual(FormattedText.caption(nil, html: nil), "")
    }
    // words Markdown would take for an html tag or a link's definition go as they were typed.
    func testTypedWordsMarkdownWouldDropAreFound() {
        for text in ["Use <name> here", "Dear <Sid>,", "<!-- a --> b", "</b>", "hi\n[Ann]: yes",
                     "- [Ann]: yes", "2) [Ann]: yes", "> - [Ann]: yes"] {
            XCTAssertTrue(FormattedText.losesWords(markdown: text), text)
        }
        for text in ["", "I <3 you", "a < b and c > d", "x<5", "**bold**", "[a link](https://a.example)", "see [1]: ok",
                     "- [x] done", "- [a link](https://a.example): notes", "-[1]: ok"] {
            XCTAssertFalse(FormattedText.losesWords(markdown: text), text)
        }
    }
    // a tag or a definition that does lose words, also behind code, escapes or a list in a list.
    func testLostWordsAreFoundBesideLiteralText() {
        for text in ["a<b and c>d", "`code` <name>", "```\nx\n```\n<name>", "<https://a.example> <name>",
                     "**bold** <name>", #"\`<name>\`"#, #"\\<name>"#, "press <b> now",
                     "- - [Ann]: yes", "1. - [Ann]: yes", "- a\n\n    - [Ann]: yes", #"[a\]b]: yes"#,
                     String(repeating: "-  ", count: 200) + "[Ann]: yes"] {
            XCTAssertTrue(FormattedText.losesWords(markdown: text), text)
        }
    }
    // code, addresses, escapes and html meant as formatting keep their Markdown.
    func testLiteralTextAndDeliberateHtmlKeepTheirMarkdown() {
        for text in ["```\n<tag>\n```", "~~~html\n<tag>\n~~~\n**bold**", "```\n<tag>", "> ```\n> <tag>\n> ```",
                     "```\n[Ann]: yes\n```", "see `<tag>` here", "``a ` <tag>``", "a<b", "if a<b && c",
                     "<https://example.com>", "<ann@example.com>", #"\<x>"#, #"\<x\>"#, #"[Ann\]: yes"#,
                     "**bold**", "<b>bold</b>", "H<sub>2</sub>O", "one<br>two",
                     ##"<span data-mx-color="#ff0000">red <em>x</em></span>"##] {
            XCTAssertFalse(FormattedText.losesWords(markdown: text), text)
        }
    }
    // one case each: indented code, a known tag pair, an address as a link's destination.
    func testIndentedCodeKeepsItsMarkdown() {
        for text in ["    <tag>", "see:\n\n    <tag>\n\n    <more>\n**bold**", "\t<tag>"] {
            XCTAssertFalse(FormattedText.losesWords(markdown: text), text)
        }
        // not code: it goes on a paragraph, or belongs to a list.
        for text in ["see\n    <name>", "- a\n\n    <name>", "- a\nb\n\n    <name>", "    ```\n\n<name>"] {
            XCTAssertTrue(FormattedText.losesWords(markdown: text), text)
        }
    }
    func testAKeyTagPairKeepsItsMarkdown() {
        XCTAssertFalse(FormattedText.losesWords(markdown: "press <kbd>Esc</kbd>"))
    }
    func testAnAngleBracketedDestinationKeepsItsMarkdown() {
        for text in ["[x](<foo>)", "![x](<my photo.png> \"a title\")"] {
            XCTAssertFalse(FormattedText.losesWords(markdown: text), text)
        }
        for text in ["x](<foo>)", "[<name>](<foo>)", "[x](a) <foo>"] {
            XCTAssertTrue(FormattedText.losesWords(markdown: text), text)
        }
    }
    func testATagThatOnlyStartsLikeAnImageIsFound() {
        for text in ["<img-placeholder>", "a <br-ish> b"] {
            XCTAssertTrue(FormattedText.losesWords(markdown: text), text)
        }
    }
}
