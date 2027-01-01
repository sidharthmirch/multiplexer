import Foundation
#if canImport(MatrixRustSDK)
import MatrixRustSDK
#endif

/// One part of a formatted timeline body. Literal text is an anchor label that stays inert.
public struct MessageTextSpan: Equatable, Sendable {
    public enum Kind: String, Sendable { case text, link, literal, mention, mentionOwn, roomMention }

    public let kind: Kind
    public let text: String
    public let href: String
    var mentionUserID: String? = nil
}

/// A bridge's HTML body supplies visible text, line breaks, lists and anchor labels. The plain
/// projection also spells out destinations when needed by callers that cannot display a link.
enum FormattedText {
    static func plain(_ body: String, _ formatted: FormattedBody?) -> String {
        guard let formatted, case .html = formatted.format else { return body }
        let text = plain(html: formatted.body)
        return text.isEmpty ? body : text
    }

    /// a photo's, video's, file's or audio's caption as the chat shows it: from its html caption when
    /// it has one, as a text's body; "" when it has none.
    static func caption(_ caption: String?, _ formatted: FormattedBody?) -> String {
        guard let formatted, case .html = formatted.format else { return caption ?? "" }
        return self.caption(caption, html: formatted.body)
    }

    /// a caption from its plain text and its html, when it has one.
    static func caption(_ caption: String?, html: String?) -> String {
        guard let caption else { return "" }
        guard let html else { return caption }
        let text = plain(html: html)
        return text.isEmpty ? caption : text
    }

    /// the reply fallback quotes the answered message; the bubble shows its own quote.
    static func withoutReplyFallback(_ html: String) -> String { replace(html, Pattern.reply) { _ in "" } }

    static func plain(html: String) -> String {
        render(html: html, anchors: Pattern.link) { match in
            let href = decode(match[1]), text = decode(strip(match[2]))
            if href.hasPrefix("https://matrix.to/") || text.isEmpty || text == href || "mailto:" + text == href
                || href.hasSuffix(text) && text.contains(".")
                // an address shown without its query, as Instagram's bridge writes a post's link.
                || href.hasPrefix(text) && text.contains("://") { return text.isEmpty ? href : text }
            return "\(text) (\(href))"
        }
    }

    /// Timeline text with its original anchor boundaries, including rejected anchors whose labels
    /// must stay inert when the app detects bare URLs in the surrounding text.
    static func structured(html: String, me: String = "", mentionedUsers: Set<String> = [],
                           mentionsRoom: Bool = false, memberName: (String) -> String? = { _ in nil }) -> [MessageTextSpan] {
        if !mentionsRoom && html.range(of: "<a", options: .caseInsensitive) == nil {
            return textSpans(plain(html: html), mentionsRoom: false)
        }
        // Keep anchors and code out of the plain renderer's markup and whitespace passes.
        let marker = "\u{E002}\(UUID().uuidString):"
        var anchors: [MessageTextSpan] = []
        func stash(_ span: MessageTextSpan) -> String {
            anchors.append(span)
            return "\(marker)\(anchors.count - 1)\u{E003}"
        }
        let text = render(html: html, anchors: Pattern.structuredInline, codeText: { code in
            mentionsRoom ? stash(MessageTextSpan(kind: .literal, text: code, href: "")) : code
        }) { match in
            if !match[0].lowercased().hasPrefix("<a") {
                let code = decode(strip(match[3]))
                return stash(MessageTextSpan(kind: mentionsRoom ? .literal : .text, text: code, href: ""))
            }
            let label = decode(strip(match[2]))
            guard let href = anchorHref(match[1]), let safe = allowedHref(href) else {
                return label.isEmpty ? "" : stash(MessageTextSpan(kind: .literal, text: label, href: ""))
            }
            if let address = URLComponents(string: safe), address.host?.lowercased() == "matrix.to" {
                if !me.isEmpty, let userId = mentionedUser(address),
                   match[2].range(of: "<a", options: .caseInsensitive) == nil {
                    return stash(MessageTextSpan(kind: userId == me && mentionedUsers.contains(userId) ? .mentionOwn : .mention,
                                                 text: mentionLabel(userId, name: memberName(userId), fallback: label),
                                                 href: "", mentionUserID: userId))
                }
                return stash(MessageTextSpan(kind: .literal, text: label.isEmpty ? safe : label, href: ""))
            }
            return stash(MessageTextSpan(kind: .link, text: label.isEmpty ? safe : label, href: safe))
        }
        var spans: [MessageTextSpan] = []
        for (i, part) in text.components(separatedBy: marker).enumerated() {
            var words = part
            if i > 0, let end = part.range(of: "\u{E003}", options: .literal),
               let index = Int(part[..<end.lowerBound]), anchors.indices.contains(index) {
                // A marker inside an attribute can disappear with its tag. Its index keeps the
                // remaining markers paired with their own label and destination.
                spans.append(anchors[index])
                words = String(part[end.upperBound...])
            }
            spans.append(contentsOf: textSpans(words, mentionsRoom: mentionsRoom))
        }
        return spans
    }

    private static func mentionedUser(_ address: URLComponents) -> String? {
        guard address.scheme?.lowercased() == "https", address.user == nil, address.password == nil,
              address.port == nil, address.path == "/", address.query == nil,
              let fragment = address.percentEncodedFragment, fragment.hasPrefix("/"),
              let id = fragment.dropFirst().split(separator: "?", maxSplits: 1, omittingEmptySubsequences: false).first?.removingPercentEncoding,
              Pattern.matrixUserID?.firstMatch(in: id, range: NSRange(id.startIndex..., in: id)) != nil else { return nil }
        return id
    }

    private static let directionControls = CharacterSet(charactersIn: "\u{061C}\u{200E}\u{200F}\u{202A}\u{202B}\u{202C}\u{202D}\u{202E}\u{2066}\u{2067}\u{2068}\u{2069}")

    private static func mentionLabel(_ userId: String, name: String?, fallback: String) -> String {
        let visibleName = name.flatMap { $0.isEmpty || $0 == userId ? nil : $0 } ?? fallback
        let clean = visibleName.unicodeScalars.reduce(into: "") { clean, scalar in
            if scalar.properties.generalCategory != .control && !CharacterSet.newlines.contains(scalar) && !directionControls.contains(scalar) {
                clean.unicodeScalars.append(scalar)
            }
        }.trimmingCharacters(in: .whitespacesAndNewlines)
        return clean.isEmpty ? userId : (clean.hasPrefix("@") ? clean : "@" + clean)
    }

    private static func textSpans(_ text: String, mentionsRoom: Bool) -> [MessageTextSpan] {
        guard !text.isEmpty else { return [] }
        guard mentionsRoom, text.contains("@room"), let pattern = Pattern.roomMention else {
            return [MessageTextSpan(kind: .text, text: text, href: "")]
        }
        var spans: [MessageTextSpan] = []
        var start = text.startIndex
        for match in pattern.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
            guard let range = Range(match.range, in: text) else { continue }
            if start < range.lowerBound {
                spans.append(MessageTextSpan(kind: .text, text: String(text[start..<range.lowerBound]), href: ""))
            }
            spans.append(MessageTextSpan(kind: .roomMention, text: "@room", href: ""))
            start = range.upperBound
        }
        if start < text.endIndex { spans.append(MessageTextSpan(kind: .text, text: String(text[start...]), href: "")) }
        return spans
    }

    private static let asciiSpaceAndControl = CharacterSet(charactersIn:
        (0...0x20).compactMap { Unicode.Scalar($0).map { String($0) } }.joined() + "\u{7F}")

    /// Read the first href attribute, skipping anything inside another attribute's quoted value.
    private static func anchorHref(_ attributes: String) -> String? {
        let text = attributes as NSString
        for match in Pattern.attribute?.matches(in: attributes, range: NSRange(location: 0, length: text.length)) ?? [] {
            guard text.substring(with: match.range(at: 1)).lowercased() == "href" else { continue }
            for index in 2...4 {
                let range = match.range(at: index)
                if range.location != NSNotFound { return decode(text.substring(with: range)) }
            }
            return nil
        }
        return nil
    }

    private static func allowedHref(_ decodedHref: String) -> String? {
        let href = decodedHref.trimmingCharacters(in: asciiSpaceAndControl)
        guard !href.unicodeScalars.contains(where: {
            $0.value < 0x20 || $0.value == 0x7F
        }), let colon = href.firstIndex(of: ":") else { return nil }
        switch href[..<colon].lowercased() {
        case "http", "https":
            guard href[href.index(after: colon)...].hasPrefix("//"), !href.contains("\\"),
                  let host = URLComponents(string: href)?.host, !host.isEmpty else { return nil }
            return href
        case "mailto", "tel":
            return href
        default:
            return nil
        }
    }

    private static func render(html: String, anchors: NSRegularExpression?, codeText: (String) -> String = { $0 },
                               anchor: ([String]) -> String) -> String {
        var s = withoutReplyFallback(html)
        // a code block keeps its own lines and spaces: set aside here, put back at the end.
        var code: [String] = []
        s = replace(s, Pattern.codeBlock) { m in
            code.append(codeText(decode(strip(m[1]))))
            return "<p>\u{E000}\(code.count - 1)\u{E001}</p>"
        }
        // as html is shown, a line break in its source is a space (Instagram's bridge writes a caption's
        // own line breaks into its bold title, which its plain body leaves out).
        s = replace(s, Pattern.spaces) { _ in " " }
        s = replace(s, anchors, with: anchor)
        s = replace(s, Pattern.lineBreak) { _ in "\n" }
        // an item's mark: a dot, or its number in the numbered list it is in (the last open one).
        var numbers: [Int?] = []
        s = replace(s, Pattern.list) { m in
            switch m[1].lowercased() {
            case "ol": numbers.append(Int(m[2]) ?? 1)
            case "ul": numbers.append(nil)
            case "li":
                guard let last = numbers.indices.last, let number = numbers[last] else { return "• " }
                numbers[last] = number &+ 1
                return "\(number). "
            default: _ = numbers.popLast()
            }
            return m[0]
        }
        // a paragraph or a block starts and ends its own line.
        s = replace(s, Pattern.blockStart) { _ in "\n" }
        s = replace(s, Pattern.blockEnd) { _ in "\n" }
        s = decode(strip(s))
        // a space at a line's ends goes, and no more than one empty line stays between two.
        s = replace(s, Pattern.lineEnds) { _ in "\n" }
        s = replace(s, Pattern.emptyLines) { _ in "\n\n" }
        s = replace(s, Pattern.codeMark) { m in Int(m[1]).flatMap { code.indices.contains($0) ? code[$0] : nil } ?? "" }
        return s.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// text typed here that Markdown would drop from the message: a word in angle brackets (`<name>`)
    /// passes as an html tag, and a line like `[Ann]: yes` defines a link.
    static func losesWords(markdown text: String) -> Bool {
        !text.isEmpty && Pattern.markdownDrops?.firstMatch(in: text, range: NSRange(location: 0, length: (text as NSString).length)) != nil
    }

    /// each pattern compiled once; an NSRegularExpression is immutable and safe on any thread.
    private enum Pattern {
        static let reply = regex(#"(?is)<mx-reply>.*?</mx-reply>"#)
        static let codeBlock = regex(#"(?is)<pre[^>]*>(.*?)</pre>"#)
        static let spaces = regex(#"[ \t\r\n]+"#)
        static let link = regex(#"(?is)<a\s[^>]*href\s*=\s*["']([^"']*)["'][^>]*>(.*?)</a>"#)
        static let structuredInline = regex(#"(?is)<a(?=[\s>])((?:[^"'<>]|"[^"]*"|'[^']*')*)>(.*?)</a\s*>|<code\b[^>]*>(.*?)</code\s*>"#)
        static let matrixUserID = regex(#"\A@[^:\s/#?\\\p{C}]+:[^\s/#?\\\p{C}]+\z"#)
        static let roomMention = regex(#"(?<![^\s(\[\{])@room(?=$|[\s)\]\}]|[,.!?;:](?![\p{L}\p{M}\p{N}_/]))"#)
        static let attribute = regex(#"([^\s="'<>/`]+)(?:\s*=\s*(?:"([^"]*)"|'([^']*)'|([^\s"'=<>`]+)))?"#)
        static let lineBreak = regex(#"(?i)<br\s*/?>"#)
        static let list = regex(#"(?i)<(/?[ou]l|li)\b(?:[^>]*\sstart\s*=\s*["']?([0-9]+))?[^>]*>"#)
        static let blockStart = regex(#"(?i)<(p|div|blockquote|h[1-6]|tr|ul|ol)(\s[^>]*)?>"#)
        static let blockEnd = regex(#"(?i)</(p|div|li|blockquote|h[1-6]|tr)>"#)
        static let lineEnds = regex(#" *\n *"#)
        static let emptyLines = regex(#"\n{3,}"#)
        static let codeMark = regex(#"\x{E000}([0-9]+)\x{E001}"#)
        static let markdownDrops = regex(#"<[A-Za-z/!?]|(?m)^[ >]*(?:(?:[-*+]|[0-9]+[.)]) +)?\[[^\]\n]+\]:"#)
        static let tag = regex(#"<[^>]+>"#)
        static let entity = regex(#"&(#[0-9]+|#[xX][0-9a-fA-F]+|[a-zA-Z]+);"#)

        private static func regex(_ pattern: String) -> NSRegularExpression? { try? NSRegularExpression(pattern: pattern) }
    }

    private static func strip(_ s: String) -> String { replace(s, Pattern.tag) { _ in "" } }

    static func decode(_ s: String) -> String {
        guard s.contains("&") else { return s }
        let named = ["amp": "&", "lt": "<", "gt": ">", "quot": "\"", "apos": "'", "nbsp": "\u{00A0}"]
        return replace(s, Pattern.entity) { m in
            let e = m[1]
            if e.hasPrefix("#x") || e.hasPrefix("#X") {
                return UInt32(e.dropFirst(2), radix: 16).flatMap(Unicode.Scalar.init).map { String(Character($0)) } ?? m[0]
            }
            if e.hasPrefix("#") { return UInt32(e.dropFirst()).flatMap(Unicode.Scalar.init).map { String(Character($0)) } ?? m[0] }
            return named[e.lowercased()] ?? m[0]
        }
    }

    /// each match of `pattern` replaced by what `with` makes of its groups (0 the whole match).
    private static func replace(_ s: String, _ pattern: NSRegularExpression?, with: ([String]) -> String) -> String {
        guard let pattern else { return s }
        let ns = s as NSString
        var out = "", last = 0
        for m in pattern.matches(in: s, range: NSRange(location: 0, length: ns.length)) {
            out += ns.substring(with: NSRange(location: last, length: m.range.location - last))
            let groups = (0..<m.numberOfRanges).map { i -> String in
                let r = m.range(at: i); return r.location == NSNotFound ? "" : ns.substring(with: r)
            }
            out += with(groups)
            last = m.range.location + m.range.length
        }
        return out + ns.substring(from: last)
    }
}

#if !MATRIX_CORE_PURE_TESTS
extension FormattedText {
    /// Best-effort names for inbox and push previews using only the members in the local store.
    static func mentionPreview(_ type: MessageType, me: String, room: () -> Room?) async -> String? {
        let formatted: FormattedBody?
        switch type {
        case .text(let c): formatted = c.formatted
        case .notice(let c): formatted = c.formatted
        case .emote(let c): formatted = c.formatted
        default: return nil
        }
        guard let formatted, case .html = formatted.format,
              formatted.body.range(of: "matrix.to/", options: .caseInsensitive) != nil else { return nil }
        let spans = structured(html: formatted.body, me: me)
        var ids = Set(spans.compactMap(\.mentionUserID))
        guard !ids.isEmpty, let room = room(), let members = try? await room.membersNoSync() else { return nil }
        var names: [String: String] = [:]
        while !ids.isEmpty, !Task.isCancelled, let chunk = members.nextChunk(chunkSize: 100) {
            for member in chunk where ids.remove(member.userId) != nil {
                if let name = member.displayName, !name.isEmpty, name != member.userId { names[member.userId] = name }
            }
        }
        guard !names.isEmpty else { return nil }
        return spans.map { span in
            guard let id = span.mentionUserID else { return span.text }
            return mentionLabel(id, name: names[id], fallback: span.text)
        }.joined()
    }

    /// Timeline bubbles carry structured links and mentions. Plain words are still used for writes.
    static func spans(_ type: MessageType, body: String, me: String, mentions: Mentions?,
                      memberName: (String) -> String?) -> [MessageTextSpan]? {
        let formatted: FormattedBody?
        switch type {
        case .text(let c): formatted = c.formatted
        case .notice(let c): formatted = c.formatted
        case .emote(let c): formatted = c.formatted
        case .image(let c) where c.caption != nil: formatted = c.formattedCaption
        case .video(let c) where c.caption != nil: formatted = c.formattedCaption
        case .file(let c) where c.caption != nil: formatted = c.formattedCaption
        case .audio(let c) where c.caption != nil: formatted = c.formattedCaption
        default: return nil
        }
        let room = mentions?.room == true
        let spans: [MessageTextSpan]
        if let formatted, case .html = formatted.format,
           formatted.body.range(of: "<a", options: .caseInsensitive) != nil || room {
            let rich = structured(html: formatted.body, me: me, mentionedUsers: Set(mentions?.userIds ?? []),
                                  mentionsRoom: room, memberName: memberName)
            spans = rich.isEmpty && room ? textSpans(body, mentionsRoom: true) : rich
        } else if room {
            spans = textSpans(body, mentionsRoom: true)
        } else {
            return nil
        }
        return spans.isEmpty ? nil : spans
    }

    /// a message's own words as every screen shows them: a text's, notice's or emote's, and a photo's,
    /// video's, file's or audio's caption ("" without one), each from its html when it has one; nil for
    /// any other kind, which keeps its body.
    static func words(_ type: MessageType) -> String? {
        switch type {
        case .text(let c): return plain(c.body, c.formatted)
        case .notice(let c): return plain(c.body, c.formatted)
        case .emote(let c): return plain(c.body, c.formatted)
        case .image(let c): return caption(c.caption, c.formattedCaption)
        case .video(let c): return caption(c.caption, c.formattedCaption)
        case .file(let c): return caption(c.caption, c.formattedCaption)
        case .audio(let c): return caption(c.caption, c.formattedCaption)
        default: return nil
        }
    }
}
#endif
