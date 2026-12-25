import Foundation

/// A formatted message's html as the Markdown that sends it again, for its edit. Only what Markdown says the
/// same way: bold, italic, struck out, code, links, lists, quotes, headings and lines. Anything else (a table,
/// a colour, a picture, marks Markdown would read differently) is nil, never a guess.
enum EditableText {
    static func markdown(html: String) -> String? {
        guard var parser = Parser(FormattedText.withoutReplyFallback(html)), let nodes = parser.children(of: nil),
              parser.atEnd, let blocks = blocks(nodes), !blocks.isEmpty else { return nil }
        let text = blocks.map(\.text).joined(separator: "\n\n")
        return FormattedText.losesWords(markdown: text) ? nil : text
    }

    // MARK: html

    private indirect enum Node {
        case text(String)
        case element(String, attribute: String, [Node])
    }

    private struct Parser {
        private enum Token { case text(String), open(String, String), close(String) }
        private var tokens: [Token] = []
        private var next = 0
        var atEnd: Bool { next == tokens.count }

        private static let tag = try? NSRegularExpression(pattern: #"<(/?)([a-zA-Z][a-zA-Z0-9]*)((?:\s+[a-zA-Z-]+\s*=\s*(?:"[^"<>]*"|'[^'<>]*'))*)\s*/?>"#)
        private static let attribute = try? NSRegularExpression(pattern: #"([a-zA-Z-]+)\s*=\s*(?:"([^"]*)"|'([^']*)')"#)
        private static let names = ["b": "strong", "i": "em", "s": "del", "strike": "del"]
        private static let known: Set = ["strong", "em", "del", "code", "a", "br", "p", "ul", "ol", "li", "pre", "blockquote", "h1", "h2", "h3", "h4", "h5", "h6", "hr"]
        // the one attribute an element may have: Markdown writes no other.
        private static let attributes = ["a": "href", "ol": "start", "code": "class"]

        init?(_ html: String) {
            guard let tag = Self.tag, let attribute = Self.attribute else { return nil }
            let source = html as NSString
            var last = 0
            func text(to end: Int) -> Bool {
                let raw = source.substring(with: NSRange(location: last, length: end - last))
                if !raw.isEmpty { tokens.append(.text(raw)) }
                return !raw.contains("<")
            }
            for match in tag.matches(in: html, range: NSRange(location: 0, length: source.length)) {
                guard text(to: match.range.location) else { return nil }
                last = match.range.location + match.range.length
                let written = source.substring(with: match.range(at: 2)).lowercased()
                let name = Self.names[written] ?? written
                guard Self.known.contains(name) else { return nil }
                let all = source.substring(with: match.range(at: 3))
                let found = attribute.matches(in: all, range: NSRange(location: 0, length: (all as NSString).length))
                var value = ""
                if let only = found.first {
                    guard found.count == 1, (all as NSString).substring(with: only.range(at: 1)).lowercased() == Self.attributes[name] else { return nil }
                    let group = only.range(at: 2).location == NSNotFound ? 3 : 2
                    value = FormattedText.decode((all as NSString).substring(with: only.range(at: group)))
                }
                tokens.append(match.range(at: 1).length > 0 ? .close(name) : .open(name, value))
            }
            guard text(to: source.length) else { return nil }
        }

        /// what is in an element up to its end, or in the whole message; nil when the tags do not match.
        mutating func children(of parent: String?) -> [Node]? {
            var nodes: [Node] = []
            while next < tokens.count {
                let token = tokens[next]
                next += 1
                switch token {
                case .text(let text): nodes.append(.text(text))
                case .open(let name, let value):
                    if name == "br" || name == "hr" { nodes.append(.element(name, attribute: value, [])); continue }
                    guard let inside = children(of: name) else { return nil }
                    nodes.append(.element(name, attribute: value, inside))
                case .close(let name): return name == parent ? nodes : nil
                }
            }
            return parent == nil ? nodes : nil
        }
    }

    // MARK: blocks

    private struct Block {
        enum Kind { case loose, paragraph, list(ordered: Bool, start: Int), other }
        var kind: Kind
        var text: String
    }

    /// `loose` is text outside a `<p>`, as a short message or a list's item has it.
    private static func blocks(_ nodes: [Node]) -> [Block]? {
        var blocks: [Block] = [], line: [Node] = []
        func endLine() -> Bool {
            defer { line = [] }
            if line.allSatisfy({ if case .text(let text) = $0 { return isBlank(text) } else { return false } }) { return true }
            guard let text = paragraph(line) else { return false }
            blocks.append(Block(kind: .loose, text: text))
            return true
        }
        for node in nodes {
            guard case .element(let name, let value, let inside) = node, !["strong", "em", "del", "code", "a", "br"].contains(name) else {
                line.append(node)
                continue
            }
            guard endLine() else { return nil }
            switch name {
            case "p":
                guard let text = paragraph(inside) else { return nil }
                blocks.append(Block(kind: .paragraph, text: text))
            case "ul", "ol":
                let start = value.isEmpty ? 1 : Int(value) ?? -1
                guard (0...99_999_999).contains(start), let text = list(inside, from: name == "ol" ? start : nil) else { return nil }
                // two lists of one kind in a row would become one.
                if case .list(let ordered, _)? = blocks.last?.kind, ordered == (name == "ol") { return nil }
                blocks.append(Block(kind: .list(ordered: name == "ol", start: start), text: text))
            case "blockquote":
                guard let quoted = self.blocks(inside), !quoted.isEmpty else { return nil }
                blocks.append(Block(kind: .other, text: prefixed(quoted.map(\.text).joined(separator: "\n\n"), first: "> ", rest: "> ", blank: ">")))
            case "pre":
                guard let text = codeBlock(inside) else { return nil }
                blocks.append(Block(kind: .other, text: text))
            case "hr": blocks.append(Block(kind: .other, text: "---"))
            case "h1", "h2", "h3", "h4", "h5", "h6":
                guard let text = paragraph(inside), !text.contains("\n"), !text.hasSuffix("#"), let level = Int(name.dropFirst()) else { return nil }
                blocks.append(Block(kind: .other, text: String(repeating: "#", count: level) + " " + text))
            default: return nil
            }
        }
        return endLine() ? blocks : nil
    }

    private static func list(_ nodes: [Node], from start: Int?) -> String? {
        var items: [[Block]] = []
        for node in nodes {
            if case .text(let text) = node, isBlank(text) { continue }
            guard case .element("li", _, let inside) = node, let blocks = blocks(inside), let first = blocks.first else { return nil }
            switch first.kind {
            case .loose, .paragraph: items.append(blocks)
            default: return nil
            }
        }
        guard !items.isEmpty else { return nil }
        // items of one line, with maybe a list under it, stay close together. a paragraph, or more, is spaced.
        let close = items.allSatisfy { blocks in
            guard blocks.count <= 2, case .loose = blocks[0].kind else { return false }
            guard blocks.count == 2 else { return true }
            guard case .list(let ordered, let start) = blocks[1].kind else { return false }
            return !ordered || start == 1
        }
        return items.enumerated().map { index, blocks in
            let mark = start.map { "\($0 + index). " } ?? "- "
            return prefixed(blocks.map(\.text).joined(separator: close ? "\n" : "\n\n"), first: mark, rest: String(repeating: " ", count: mark.count), blank: "")
        }.joined(separator: close ? "\n" : "\n\n")
    }

    private static func prefixed(_ text: String, first: String, rest: String, blank: String) -> String {
        text.components(separatedBy: "\n").enumerated().map { $0 == 0 ? first + $1 : ($1.isEmpty ? blank : rest + $1) }.joined(separator: "\n")
    }

    private static func codeBlock(_ nodes: [Node]) -> String? {
        var nodes = nodes, language = ""
        if nodes.count == 1, case .element("code", let kind, let inside) = nodes[0] {
            guard kind.isEmpty || matches(kind, #"^language-[A-Za-z0-9+#._-]+$"#) else { return nil }
            language = String(kind.dropFirst("language-".count))
            nodes = inside
        }
        guard nodes.count == 1, case .text(let raw) = nodes[0] else { return nil }
        var text = FormattedText.decode(raw)
        if text.hasSuffix("\n") { text.removeLast() }
        guard !text.isEmpty, !text.contains("\r") else { return nil }
        let fence = String(repeating: "`", count: max(3, longestTicks(text) + 1))
        return "\(fence)\(language)\n\(text)\n\(fence)"
    }

    // MARK: a paragraph

    private enum Piece {
        case text(String), code(String), lineBreak, open(String), close(String)
        // a link's brackets.
        case mark(String)

        var written: String {
            switch self {
            case .text(let text), .code(let text), .open(let text), .close(let text), .mark(let text): return text
            case .lineBreak: return "\n"
            }
        }
    }

    private static func paragraph(_ nodes: [Node]) -> String? {
        guard var pieces = pieces(nodes, inside: []) else { return nil }
        // html shows no space at a line's ends.
        for i in pieces.indices {
            guard case .text(var text) = pieces[i] else { continue }
            if i == 0 || isBreak(pieces[i - 1]) { text = String(text.drop { $0 == " " }) }
            if i == pieces.count - 1 || isBreak(pieces[i + 1]) { while text.last == " " { text.removeLast() } }
            pieces[i] = .text(text)
        }
        pieces.removeAll { $0.written.isEmpty }
        guard let first = pieces.first, let last = pieces.last, !isBreak(first), !isBreak(last), marksHold(pieces) else { return nil }
        let lines = pieces.map(\.written).joined().components(separatedBy: "\n")
        // an empty line would start a new paragraph.
        guard !lines.contains(where: isBlank) else { return nil }
        return lines.map(startingAsText).joined(separator: "\n")
    }

    private static func pieces(_ nodes: [Node], inside: [String]) -> [Piece]? {
        var pieces: [Piece] = []
        for node in nodes {
            switch node {
            case .text(let raw):
                let text = FormattedText.decode(spaced(raw))
                guard !text.contains(where: \.isNewline) else { return nil }
                pieces.append(.text(escaped(text)))
            case .element("br", _, _): pieces.append(.lineBreak)
            case .element("code", let kind, let nodes):
                guard kind.isEmpty, nodes.count == 1, case .text(let raw) = nodes[0] else { return nil }
                let text = FormattedText.decode(spaced(raw))
                guard !isBlank(text), !text.contains(where: \.isNewline) else { return nil }
                let ticks = String(repeating: "`", count: longestTicks(text) + 1)
                let pad = text.hasPrefix("`") || text.hasSuffix("`") || text.hasPrefix(" ") && text.hasSuffix(" ") ? " " : ""
                pieces.append(.code(ticks + pad + text + pad + ticks))
            case .element(let name, let href, let nodes):
                guard !inside.contains(name), let within = self.pieces(nodes, inside: inside + [name]), !within.isEmpty else { return nil }
                switch name {
                case "strong", "del":
                    let mark = name == "strong" ? "**" : "~~"
                    pieces += [.open(mark)] + within + [.close(mark)]
                case "em":
                    // beside bold's stars its own star would be read as theirs.
                    let bold = inside.contains("strong") || within.contains { if case .open("**") = $0 { return true } else { return false } }
                    pieces += [.open(bold ? "_" : "*")] + within + [.close(bold ? "_" : "*")]
                case "a":
                    guard matches(href, #"^[!-~]+$"#), !matches(href, #"[<>\\]|&[#A-Za-z0-9]+;"#) else { return nil }
                    // an address is a link in every app.
                    if case .text(let raw)? = nodes.first, nodes.count == 1, FormattedText.decode(raw) == href, matches(href, #"^https?://"#) {
                        pieces += within
                    } else {
                        let address = href.replacingOccurrences(of: "(", with: "\\(").replacingOccurrences(of: ")", with: "\\)")
                        pieces += [.mark("[")] + within + [.mark("](\(address))")]
                    }
                default: return nil
                }
            }
        }
        return pieces
    }

    /// Whether Markdown reads each mark where it is as the start or the end it is meant to be.
    private static func marksHold(_ pieces: [Piece]) -> Bool {
        for (i, piece) in pieces.enumerated() {
            let before = i == 0 ? nil : pieces[i - 1].written.unicodeScalars.last
            let after = i == pieces.count - 1 ? nil : pieces[i + 1].written.unicodeScalars.first
            let written = piece.written.unicodeScalars
            switch piece {
            case .open(let mark):
                guard let after, !isSpace(after), before != written.first, after != written.first else { return false }
                guard isWord(after) || endsWord(before), mark != "_" || endsWord(before) else { return false }
            case .close(let mark):
                guard let before, !isSpace(before), before != written.first, after != written.first else { return false }
                guard isWord(before) || endsWord(after), mark != "_" || endsWord(after) else { return false }
            case .code:
                if before == "`" || after == "`" { return false }
            case .mark("["):
                // `![` starts a picture.
                if before == "!" { return false }
            case .text, .lineBreak, .mark: break
            }
        }
        return true
    }

    /// letters are surely words, and only ascii marks surely are not: a character in neither fits no rule.
    private static func isWord(_ c: Unicode.Scalar) -> Bool { CharacterSet.alphanumerics.contains(c) }
    private static func isSpace(_ c: Unicode.Scalar) -> Bool { CharacterSet.whitespacesAndNewlines.contains(c) }
    private static func endsWord(_ c: Unicode.Scalar?) -> Bool {
        guard let c else { return true }
        return isSpace(c) || c.isASCII && !isWord(c)
    }

    private static func isBreak(_ piece: Piece) -> Bool { if case .lineBreak = piece { return true } else { return false } }
    private static func isBlank(_ text: String) -> Bool { text.unicodeScalars.allSatisfy(isSpace) }
    private static func spaced(_ html: String) -> String { html.replacingOccurrences(of: "[ \\t\\r\\n]+", with: " ", options: .regularExpression) }
    private static func matches(_ text: String, _ pattern: String) -> Bool { text.range(of: pattern, options: .regularExpression) != nil }
    private static func longestTicks(_ text: String) -> Int { text.split { $0 != "`" }.map(\.count).max() ?? 0 }

    /// text that Markdown reads as it is. a `_` inside a word, as in a file's name, needs nothing.
    private static func escaped(_ text: String) -> String {
        text.replacingOccurrences(of: #"[\\`*~\[\]]|(?<![A-Za-z0-9])_|_(?![A-Za-z0-9])|&(?=#?[A-Za-z0-9]+;)"#, with: #"\\$0"#, options: .regularExpression)
    }

    /// a line whose first characters would start a list, a quote, a heading, a table's rule or a line across.
    private static func startingAsText(_ line: String) -> String {
        if let number = line.range(of: #"^[0-9]{1,9}(?=[.)](?: |$))"#, options: .regularExpression) {
            return line[number] + "\\" + line[number.upperBound...]
        }
        return matches(line, #"^(?:#{1,6}(?: |$)|>|[-+](?: |$)|[-=|: ]+$)"#) ? "\\" + line : line
    }
}
