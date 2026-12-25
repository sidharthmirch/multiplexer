import XCTest
@testable import MatrixCore

/// a formatted message's html becomes the Markdown that sends it again. The html is what the sdk writes for
/// each text, so a text typed here comes back as it was.
final class EditableTextTests: XCTestCase {
    func testWhatWasTypedHereComesBack() {
        for (html, markdown) in [
            ("<strong>bold3</strong>", "**bold3**"),
            ("a <em>b</em> <del>c</del> <code>d_e &lt;3</code>", "a *b* ~~c~~ `d_e <3`"),
            (#"<strong>a <em>b</em></strong> <a href="https://a.example/x_(y)?a=1&amp;b=2">docs</a>"#, #"**a _b_** [docs](https://a.example/x_\(y\)?a=1&b=2)"#),
            ("one<br />\n<strong>two</strong>", "one\n**two**"),
            ("<p>Buy:</p>\n<ul>\n<li>milk</li>\n<li><strong>eggs</strong>\n<ol>\n<li>big</li>\n</ol>\n</li>\n</ul>\n", "Buy:\n\n- milk\n- **eggs**\n  1. big"),
            ("<ol start=\"9\">\n<li>a</li>\n<li>b<br />\nc</li>\n</ol>\n", "9. a\n10. b\n    c"),
            ("<ul>\n<li>\n<p>a</p>\n<p>b</p>\n</li>\n<li>\n<p>c</p>\n</li>\n</ul>\n", "- a\n\n  b\n\n- c"),
            ("<pre><code class=\"language-swift\">if a {\n    b(&quot;*&quot;)\n}\n</code></pre>\n", "```swift\nif a {\n    b(\"*\")\n}\n```"),
            ("<h2>T</h2>\n<blockquote>\n<p>q</p>\n<p>r</p>\n</blockquote>\n<hr />\n", "## T\n\n> q\n>\n> r\n\n---"),
        ] { XCTAssertEqual(EditableText.markdown(html: html), markdown, html) }
    }
    // the reply's quote is no part of it, and a mention is a link.
    func testAReplyToSomeoneAndOtherAppsTags() {
        XCTAssertEqual(EditableText.markdown(html: #"<mx-reply><blockquote>old</blockquote></mx-reply><a href='https://matrix.to/#/@a:b.c'>Ann</a> <B>hi</B> <i>there</i>"#),
                       "[Ann](https://matrix.to/#/@a:b.c) **hi** *there*")
        XCTAssertEqual(EditableText.markdown(html: #"<a href="https://a.example/b">https://a.example/b</a>"#), "https://a.example/b")
    }
    // characters that only look like marks stay characters, and ordinary writing gains none.
    func testTextThatLooksLikeMarkdownStaysText() {
        XCTAssertEqual(EditableText.markdown(html: "<b>x</b> 2*3*4 _a_ [b] `c` ~d~ C:\\e &amp;amp;"), #"**x** 2\*3\*4 \_a\_ \[b\] \`c\` \~d\~ C:\\e \&amp;"#)
        XCTAssertEqual(EditableText.markdown(html: "<p>1. a</p><p># b</p><p>- c</p><p>&gt; d<br>---</p>"), "1\\. a\n\n\\# b\n\n\\- c\n\n\\> d\n\\---")
        XCTAssertEqual(EditableText.markdown(html: "<b>Hi!</b> It’s 5:30 (maybe) - ok? 1.5 kg, file_name.txt &amp; #1 <3 -2".replacingOccurrences(of: "<3", with: "&lt;3")),
                       "**Hi!** It’s 5:30 (maybe) - ok? 1.5 kg, file_name.txt & #1 <3 -2")
        XCTAssertEqual(EditableText.markdown(html: "<code>a `` b</code>"), "```a `` b```")
    }
    // never a guess: Markdown cannot say these, or would read its own marks another way.
    func testWhatMarkdownCannotSayIsRefused() {
        for html in ["", "<p></p>", "<u>a</u>", #"<span data-mx-color="red">a</span>"#, "<table><tr><td>a</td></tr></table>", #"<img src="mxc://a/b">"#,
                     "<div>a</div>", "<b>a.</b>b", "<b>a</b><b>b</b>", "<b>a </b>b", "<b>a", "a</b>", "<b>a<i>b</b></i>", "a < b <b>c</b>", "<p>a<br><br>b</p>",
                     "<ul><li>a</li></ul><ul><li>b</li></ul>", "<ul><li></li></ul>", "<pre><code>a <b>c</b></code></pre>", #"<a href="https://a.example" title="t">a</a>"#,
                     #"<a href="java script:x">a</a>"#, "<b>a &lt;name&gt;</b>", "wow!<a href=\"https://a.example\">a</a>"] {
            XCTAssertNil(EditableText.markdown(html: html), html)
        }
    }
}
