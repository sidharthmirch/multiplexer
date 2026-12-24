import Foundation

enum NumberMask {
    // Match digit groups with optional country prefix, parentheses, spaces, dots or hyphens.
    private static let phone = try! NSRegularExpression(
        pattern: #"\+?(?:\([0-9]+\)|[0-9]+)(?:[ \t.-]*(?:\([0-9]+\)|[0-9]+))*"#)

    static func suffixes(_ numbers: [String]) -> [String: String] {
        let unique = Set(numbers).sorted()
        var masks: [String: String] = [:]
        for (index, number) in unique.enumerated() {
            var length = 4
            while length < number.count && unique.contains(where: { $0 != number && $0.hasSuffix(number.suffix(length)) }) {
                length += 1
            }
            masks[number] = length < number.count ? "··\(number.suffix(length))" : "#\(index + 1)"
        }
        return masks
    }

    static func phoneNumbers(in text: String) -> [String] {
        matches(in: text).map(\.number)
    }

    static func mask(_ text: String, using masks: [String: String]) -> String {
        let masked = NSMutableString(string: text)
        for (range, number) in matches(in: text).reversed() {
            masked.replaceCharacters(in: range, with: masks[number] ?? "··\(number.suffix(4))")
        }
        return masked as String
    }

    static func exposesKnownNumber(_ text: String, numbers: [String]) -> Bool {
        let digits = asciiDigits(text)
        return numbers.contains { digits.contains($0) || (digits.count >= 7 && $0.contains(digits)) }
    }

    private static func matches(in text: String) -> [(range: NSRange, number: String)] {
        let source = text as NSString
        return phone.matches(in: text, range: NSRange(location: 0, length: source.length)).compactMap { match in
            let number = asciiDigits(source.substring(with: match.range))
            return number.count >= 7 ? (match.range, number) : nil
        }
    }

    private static func asciiDigits(_ text: String) -> String {
        text.filter { $0.isASCII && $0.isNumber }
    }
}
