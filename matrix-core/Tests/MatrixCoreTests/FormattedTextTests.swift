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
    func testStructuredLinkKeepsItsLabelAndDecodedHref() {
        let html = #"<p>Read <a href="&#9; HTTPS://a.example/b?x=1&amp;y=2 &#127;"><b>the &amp; post</b></a> now.</p>"#
        let spans = FormattedText.structured(html: html)
        XCTAssertEqual(spans.map(\.kind), [.text, .link, .text])
        XCTAssertEqual(spans.map(\.text).joined(), "Read the & post now.")
        XCTAssertEqual(spans.first(where: { $0.kind == .link })?.href, "HTTPS://a.example/b?x=1&y=2")
    }
    func testStructuredLinkLeavesThePlainProjectionAlone() {
        let html = #"<a href="https://a.example/b">the post</a>"#
        XCTAssertEqual(FormattedText.structured(html: html).map(\.text).joined(), "the post")
        XCTAssertEqual(FormattedText.plain(html: html), "the post (https://a.example/b)")
    }
    func testStructuredRejectsDisallowedSchemesAndMissingWebHosts() {
        for href in ["&#x6A;avascript:alert(1)", "data:text/plain,x", "file:///x", "vbscript:x", "blob:x",
                     "about:blank", "matrix:u/a", "custom:x", "https://", "//a.example", "ht&#9;tps://a.example"] {
            let html = #"<a title="Example" href="\#(href)" data-href="https://a.example/">https://label.example</a>"#
            let spans = FormattedText.structured(html: html)
            XCTAssertEqual(spans.map(\.kind), [.literal], href)
            XCTAssertEqual(spans.map(\.text), ["https://label.example"], href)
            XCTAssertEqual(spans.map(\.href), [""], href)
        }
    }
    func testStructuredKeepsMailAndPhoneAnchors() {
        let html = #"<a href="MAILTO:help@a.example">Mail</a> <a href="tel:+12125550123">Call</a>"#
        let links = FormattedText.structured(html: html).filter { $0.kind == .link }
        XCTAssertEqual(links.map(\.text), ["Mail", "Call"])
        XCTAssertEqual(links.map(\.href), ["MAILTO:help@a.example", "tel:+12125550123"])
    }
    func testStructuredMatrixMentionsStayLiteral() {
        let html = #"<a href="https://matrix.to/#/@alice:company.com">@alice:company.com</a> <a href="&#9; HTTPS://MATRIX.TO/#/@bob:company.com &#127;">www.company.com</a>"#
        let spans = FormattedText.structured(html: html)
        XCTAssertEqual(spans.map(\.kind), [.literal, .text, .literal])
        XCTAssertEqual(spans.map(\.text), ["@alice:company.com", " ", "www.company.com"])
        XCTAssertTrue(spans.allSatisfy { $0.href.isEmpty })
    }
    func testMentionResolvesByIDAndUsesNotificationMetadataForOwnHighlight() {
        let html = #"👋 <a href="https://matrix.to/#/%40alice%3Aexample.org?via=example.org">@15550100199</a> <a href="https://matrix.to/#/@bob:example.org">@member</a>"#
        let alice = "@alice:example.org"
        let spans = FormattedText.structured(html: html, me: alice, mentionedUsers: [alice]) { id in
            id == alice ? "Ali\u{202E}ce\n" : nil
        }
        XCTAssertEqual(spans.map(\.kind), [.text, .mentionOwn, .text, .mention])
        XCTAssertEqual(spans.map(\.text).joined(), "👋 @Alice @member")
        XCTAssertTrue(spans.allSatisfy { $0.href.isEmpty })
        XCTAssertEqual(FormattedText.structured(html: html, me: alice).map(\.kind), [.text, .mention, .text, .mention])
    }
    func testRoomMentionSkipsCodeAndAddressFragments() {
        let html = "@room (<code>@room</code>) https://example.org/@room @room.example @room@example.org <pre>@room</pre> @room!"
        let spans = FormattedText.structured(html: html, me: "@alice:example.org", mentionsRoom: true)
        XCTAssertEqual(spans.filter { $0.kind == .roomMention }.map(\.text), ["@room", "@room"])
        XCTAssertEqual(FormattedText.structured(html: html).filter { $0.kind == .roomMention }.count, 0)
    }
    func testMatrixRoomLinksAndInvalidUserPillsDoNotBecomeMentions() {
        for path in ["#/!room:example.org", "#/@alice:example.org/$event", "#/@alice:example.org%2Fextra", "#/@alice%20bob:example.org"] {
            let html = #"<a href="https://matrix.to/\#(path)">placeholder</a>"#
            let spans = FormattedText.structured(html: html, me: "@alice:example.org") { _ in
                XCTFail("Unexpected member lookup for \(path)")
                return nil
            }
            XCTAssertEqual(spans.map(\.kind), [.literal], path)
        }
    }
    func testStructuredReturnsNoSpansForEmptyLabelsAndReplyOnlyHtml() {
        XCTAssertTrue(FormattedText.structured(html: #"<a href="javascript:x"></a>"#).isEmpty)
        XCTAssertTrue(FormattedText.structured(html: "<mx-reply>old</mx-reply>").isEmpty)
        XCTAssertTrue(FormattedText.structured(html: #"<mx-reply><a href="https://a.example">old</a></mx-reply>"#).isEmpty)
    }
    func testAnchorInsideAnAttributeDoesNotShiftTheVisibleLink() {
        let html = #"<span title="<a href='https://a.example'>hidden</a>"></span><a href="https://b.example">Visible</a>"#
        let spans = FormattedText.structured(html: html)
        XCTAssertEqual(spans.map(\.kind), [.link])
        XCTAssertEqual(spans.map(\.text), ["Visible"])
        XCTAssertEqual(spans.map(\.href), ["https://b.example"])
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
    func testBlocksHeadingsAndCaseKeepTheirLines() {
        XCTAssertEqual(FormattedText.plain(html: "<H1 class='x'>A</H1><DIV>b<BR/>c</DIV><p></p><p></p><blockquote>d</blockquote><table><tr><td>e</td></tr></table>"),
                       "A\n\nb\nc\n\nd\n\ne")
        XCTAssertEqual(FormattedText.plain(html: "a <br> b<br><br><br><br>c"), "a\nb\n\nc")
    }
    func testEntitiesAreReadOnceAndUnknownOnesStay() {
        XCTAssertEqual(FormattedText.plain(html: "&amp;lt; &LT;b&gt; &quot;&apos;&#39; &#x1F600; &#XE9; &nope; &#xD800; &"), "&lt; <b> \"'' 😀 é &nope; &#xD800; &")
    }
    func testSeveralCodeBlocksKeepTheirOrderAndText() {
        XCTAssertEqual(FormattedText.plain(html: "<pre>a  &lt;b&gt;\n\n\n\nc</pre>mid<PRE class=\"x\">\td</PRE>\u{E000}7\u{E001}"), "a  <b>\n\n\n\nc\nmid\n\td")
    }
    func testAMailLinkIsItsAddressAndALinkWithoutTextIsItsHref() {
        XCTAssertEqual(FormattedText.plain(html: "<a href='mailto:a@b.example'>a@b.example</a> <a class=\"x\" href=\"https://a.example/?b&amp;c\"></a>"),
                       "a@b.example https://a.example/?b&c")
    }
    // an edit starts from this text: a list's own numbers must not become dots.
    func testANumberedListKeepsItsNumbers() {
        XCTAssertEqual(FormattedText.plain(html: "<ol>\n<li>a</li>\n<li>b</li>\n</ol>\n<p>and</p>\n"), "1. a\n2. b\n\nand")
        XCTAssertEqual(FormattedText.plain(html: "<ol start=\"2024\"><li>was great</li></ol>"), "2024. was great")
        XCTAssertEqual(FormattedText.plain(html: "<ol><li>a<ul><li>x</li></ul></li><li>b</li></ol><ul><li>y</li></ul>"), "1. a\n• x\n\n2. b\n\n• y")
    }
    // words Markdown would take for an html tag or a link's definition go as they were typed.
    func testTypedWordsMarkdownWouldDropAreFound() {
        for text in ["Use <name> here", "Dear <Sid>,", "<!-- a --> b", "</b>", "hi\n[Ann]: yes",
                     "- [Ann]: yes", "* [Ann]: yes", "+ [Ann]: yes", "1. [Ann]: yes", "2) [Ann]: yes", "> - [Ann]: yes",
                     "notes:\n  -  [Ann]: yes"] {
            XCTAssertTrue(FormattedText.losesWords(markdown: text), text)
        }
        for text in ["", "I <3 you", "a < b and c > d", "x<5", "**bold**", "[a link](https://a.example)", "see [1]: ok",
                     "- [x] done", "- [a link](https://a.example): notes", "1. see [1]: ok", "-[1]: ok",
                     "```\nlet a = [1: 2]\n- item\n```", "`[a]` - [b]: c"] {
            XCTAssertFalse(FormattedText.losesWords(markdown: text), text)
        }
    }
    // the patterns are shared: many threads at once must read the same text.
    func testManyThreadsReadTheSameText() {
        let html = #"<mx-reply>q</mx-reply><p>a &amp; <b>b</b></p><pre>x  y</pre><ul><li><a href="https://a.example/b">c</a></li></ul>"#
        let expected = "a & b\n\nx  y\n\n• c (https://a.example/b)"
        let lock = NSLock()
        var wrong = 0
        DispatchQueue.concurrentPerform(iterations: 500) { _ in
            if FormattedText.plain(html: html) != expected { lock.withLock { wrong += 1 } }
        }
        XCTAssertEqual(wrong, 0)
    }
    // a caption with no html, and no caption at all.
    func testACaptionWithoutHtmlIsAsWrittenAndNoCaptionIsEmpty() {
        XCTAssertEqual(FormattedText.caption("a photo", html: nil), "a photo")
        XCTAssertEqual(FormattedText.caption(nil, html: nil), "")
    }
}
