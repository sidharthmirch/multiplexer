import Foundation

/// conservative number matching: exact digits and north american national forms.
enum PhoneNumber {
    /// the number's digits, and whether they begin with a country code ("+" or "00").
    static func parse(_ text: String) -> (digits: String, international: Bool) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let digits = trimmed.filter(\.isASCII).filter(\.isNumber)
        if trimmed.hasPrefix("+") { return (digits, true) }
        if digits.hasPrefix("00") { return (String(digits.dropFirst(2)), true) }
        return (digits, false)
    }

    /// the fewest digits accepted as a full phone number.
    static let shortest = 7

    /// full numbers match exactly; ten-digit national numbers also match their +1 form.
    static func same(_ a: String, _ b: String) -> Bool {
        let (x, y) = (parse(a), parse(b))
        if x.international && y.international { return x.digits.count >= shortest && x.digits == y.digits }
        if x.digits == y.digits { return x.digits.count >= shortest }
        // ten-digit north american national numbers have an unambiguous country code.
        let national = x.international ? y : x
        let global = x.international ? x : y
        return global.international && !national.international && national.digits.count == 10
            && global.digits == "1" + national.digits
    }

    /// where an index files a number: its last 7 digits; nil for a shorter one.
    static func key(_ text: String) -> String? {
        let digits = parse(text).digits
        return digits.count >= shortest ? String(digits.suffix(shortest)) : nil
    }

    /// text that is only a phone number: digits with spaces, "+", "-", ".", "(" and ")", and at
    /// least `least` digits.
    static func looksLikeNumber(_ text: String, least: Int = 4) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.allSatisfy({ $0.isASCII && ($0.isNumber || " +-.()".contains($0)) }) else { return false }
        return trimmed.filter(\.isNumber).count >= least
    }

    /// the number the bridges resolve: "+" and its digits when it has a country code; else its
    /// digits as the address book has them.
    static func dialable(_ text: String) -> String {
        let (digits, international) = parse(text)
        return international ? "+" + digits : text.filter(\.isASCII).filter(\.isNumber)
    }

    /// A number in a WhatsApp or Signal ghost ID or similarly named Matrix room alias.
    static func inBridgeIdentifier(_ identifier: String) -> String? {
        guard identifier.first == "@" || identifier.first == "#",
              let colon = identifier.firstIndex(of: ":") else { return nil }
        let local = identifier.dropFirst().prefix(upTo: colon)
        guard let prefix = ["whatsapp_", "signal_"].first(where: { local.hasPrefix($0) }) else { return nil }
        let digits = local.dropFirst(prefix.count)
        guard (8...15).contains(digits.count), digits.allSatisfy({ $0.isASCII && $0.isNumber }) else { return nil }
        return "+" + digits
    }
}
