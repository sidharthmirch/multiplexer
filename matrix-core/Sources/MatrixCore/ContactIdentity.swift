import Foundation

/// Strong contact identity, separate from the best-effort names already shown in the inbox.
struct ContactIdentityIndex {
    struct Match {
        enum Reason { case phone, email, phoneAndEmail }
        let contact: BookContact
        let reason: Reason
    }

    enum Result { case unmatched, ambiguous, matched(Match) }

    private let cards: [String: BookContact]
    private var byPhone: [String: Set<String>] = [:]
    private var byEmail: [String: Set<String>] = [:]

    init(_ book: [BookContact]) {
        cards = Dictionary(book.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        for card in book {
            for number in card.phones.compactMap(Self.phone) { byPhone[number, default: []].insert(card.id) }
            for email in card.emails.compactMap(Self.email) { byEmail[email, default: []].insert(card.id) }
        }
    }

    func match(phones: [String], emails: [String] = []) -> Result {
        let phoneCards = phones.compactMap(Self.phone).compactMap { byPhone[$0] }
        let emailCards = emails.compactMap(Self.email).compactMap { byEmail[$0] }
        let ids = (phoneCards + emailCards).reduce(into: Set<String>()) { $0.formUnion($1) }
        guard ids.count <= 1 else { return .ambiguous }
        guard let id = ids.first, let card = cards[id] else { return .unmatched }
        return .matched(Match(contact: card, reason: phoneCards.isEmpty ? .email : emailCards.isEmpty ? .phone : .phoneAndEmail))
    }

    private static func phone(_ raw: String) -> String? {
        let value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let (digits, international) = PhoneNumber.parse(value)
        guard international, (8...15).contains(digits.count), digits.first != "0",
              !value.dropFirst().contains("+"), PhoneNumber.looksLikeNumber(value, least: 8) else { return nil }
        return digits
    }

    /// Exact dot-atom email. Only the domain is case-insensitive.
    static func email(_ raw: String) -> String? {
        let value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let parts = value.split(separator: "@", omittingEmptySubsequences: false)
        guard value.utf8.count <= 254, parts.count == 2, parts[0].utf8.count <= 64 else { return nil }
        let atoms = parts[0].split(separator: ".", omittingEmptySubsequences: false)
        guard atoms.allSatisfy({ atom in
            !atom.isEmpty && atom.utf8.allSatisfy { alphanumeric($0) || "!#$%&'*+-/=?^_`{|}~".utf8.contains($0) }
        }) else { return nil }
        let domain = parts[1].split(separator: ".", omittingEmptySubsequences: false)
        guard domain.count >= 2, domain.allSatisfy({ label in
            (1...63).contains(label.utf8.count) && label.first != "-" && label.last != "-"
              && label.utf8.allSatisfy { alphanumeric($0) || $0 == 45 }
        }) else { return nil }
        return String(parts[0]) + "@" + parts[1].lowercased()
    }

    private static func alphanumeric(_ byte: UInt8) -> Bool {
        (48...57).contains(byte) || (65...90).contains(byte) || (97...122).contains(byte)
    }
}
