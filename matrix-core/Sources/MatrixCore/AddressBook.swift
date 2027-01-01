import Foundation

// the phone's contacts, linked to chats. the app reads the address book (matrixcore never asks
// the contacts framework) and hands it over as plain values. a bridge's contact list
// (`_matrix/provision/v3/contacts`) links each phone number to the bridge's user and its direct
// chat: a whatsapp chat's other person has a hidden id ("lid-…") with no phone number in it, so
// the number links only through the bridge.

/// a person from the phone's address book.
public struct BookContact: Equatable, Sendable {
    public var id: String
    public var name: String
    /// the numbers as the address book keeps them, in any format.
    public var phones: [String]
    public var emails: [String]

    public init(id: String, name: String, phones: [String], emails: [String] = []) {
        self.id = id
        self.name = name
        self.phones = phones
        self.emails = emails
    }
}

/// how much of the phone's address book the app may read.
public enum ContactsAccess: Sendable {
    case none, limited, full

    /// whether a book read with this access must go before the next read, which can fail: the person now shares
    /// fewer cards, or changed which ones. with full access a change takes no card out of reach.
    public func mustForgetBook(now: ContactsAccess, contactsChanged: Bool) -> Bool {
        now == .none || (now == .limited && (self == .full || contactsChanged))
    }
}

/// a person the search found who has no chat in the list: from the address book, from a
/// bridge's contact list, or the phone number typed. choosing one starts a chat
/// through the app's existing network chooser.
public struct FoundPerson: Equatable, Sendable {
    /// "book:<id>", "bridge:<user id>" (scoped to a login in compose) or "number:<digits>".
    public var id: String
    public var name: String
    public var accountId: String = ""
    public var identifier: String = ""
    /// what the row shows under the name: the number.
    public var detail: String
    /// the network its chat is on or would start on ("whatsapp"); "" when no bridge knows it.
    public var network: String
    /// its chat, when the bridge has one this account has not joined or has hidden; "" for none.
    public var room: String
    /// the numbers to start a chat with, the bridge's (international) first.
    public var phones: [String]
    public var dialablePhone: String { phones.first.map(PhoneNumber.dialable) ?? "" }
}

/// a person on a bridged network, from the bridge's contact list.
struct BridgePerson: Equatable, Sendable {
    var userId: String
    var identifier: String = ""
    var name: String
    var network: String
    var accountId: String
    var login = ""
    /// its numbers as `tel:` identifiers give them ("+14155550101").
    var phones: [String]
    /// its direct chat; "" for none.
    var room: String
}

/// the address book and the bridges' contacts, for one account.
final class ContactBook: @unchecked Sendable {
    /// how long a bridge's contact list is kept before it is asked again.
    static let freshness: TimeInterval = 600
    private let lock = NSLock()
    /// nil while the app has not connected the address book (settings' switch off).
    private var book: [BookContact]?
    private var people: [BridgePerson] = []
    private var peopleAt: Date?
    private var retryAfter: Date?
    private var fetching = false
    private var identityRevision = 0

    func set(_ contacts: [BookContact]?) {
        lock.withLock {
            if book != contacts { identityRevision += 1 }
            book = contacts

        }
    }

    func snapshot() -> (book: [BookContact], people: [BridgePerson])? {
        lock.withLock { (book ?? [], people) }
    }

    func identitySnapshot() -> (index: PersonEndpoints, revision: Int) {
        let (cards, bridge, revision) = lock.withLock { (book ?? [], people, identityRevision) }
        return (PersonEndpoints(book: cards, people: bridge), revision)
    }

    func confirmIdentity<T>(_ revision: Int, _ work: () throws -> T) throws -> T {
        try lock.withLock {
            guard identityRevision == revision else { throw PersonLinkError.changed }
            return try work()
        }
    }

    /// whether the bridges' lists should be asked again; marks the asking begun.
    func startFetch(force: Bool) -> Bool {
        lock.withLock {
            guard !fetching else { return false }
            if !force, let retryAfter, Date() < retryAfter { return false }
            if !force, let at = peopleAt, Date().timeIntervalSince(at) < Self.freshness { return false }
            fetching = true
            return true
        }
    }

    /// the bridges' lists asked; false when nothing changed.
    @discardableResult
    func finishFetch(_ found: BridgePeople?) -> Bool {
        lock.withLock {
            fetching = false
            guard let found else { retryAfter = Date().addingTimeInterval(30); return false }
            retryAfter = nil
            peopleAt = Date()
            let retained = people.filter { !found.refreshed.contains($0.accountId) && (!found.complete || found.known.contains($0.accountId)) }
            let combined = found.people + retained
            let changed = combined != people
            people = combined
            if changed { identityRevision += 1 }
            return changed
        }
    }

    // mark: linking

    /// the name and numbers each direct chat's person has in the address book: by the bridge's
    /// direct chat, by the chat's other person, or by a number in that person's user id
    /// ("@whatsapp_14155550101:server"). a whatsapp contact named with an international number
    /// can also match by that number. a contact without an address book match keeps the bridge's name.
    static func link(_ rooms: [RoomSummary], book: [BookContact], people: [BridgePerson]) -> [String: (name: String, phones: [String])] {
        let index = BookIndex(book)
        let byRoom = Dictionary(grouping: people.filter { !$0.room.isEmpty }, by: \.room)
        let byUser = Dictionary(grouping: people, by: \.userId)
        func matches(_ records: [BridgePerson], fromName: Bool = false) -> [(contact: BookContact, phones: [String])] {
            records.flatMap { person in
                let numbers = fromName ? internationalNumberName(person).map { [$0] } ?? [] : person.phones
                return numbers.compactMap { phone in index.contact(phone).map { ($0, person.phones) } }
            }
        }
        var linked: [String: (name: String, phones: [String])] = [:]
        lazy var verified = ContactIdentityIndex(book)
        for room in rooms where room.isOneToOne || byRoom[room.id] != nil {
            if room.network == "imessage" {
                guard !room.hasExplicitIMessageRoomName, let handle = room.verifiedIMessageHandle else { continue }
                let phones = handle.phone.map { [$0] } ?? []
                let name: String?
                switch verified.match(phones: phones, emails: handle.email.map { [$0] } ?? []) {
                case .matched(let match): name = RoomName.visible(match.contact.name)
                case .ambiguous: name = nil
                case .unmatched: name = RoomName.visible(handle.phone.flatMap { index.contact($0)?.name })
                }
                if let name { linked[room.id] = (name, phones) }
                continue
            }
            let exact = inFixedOrder(byRoom[room.id] ?? [])
            let counterpart = room.counterpart.isEmpty ? [] : inFixedOrder(byUser[room.counterpart] ?? [])
            let exactMatches = matches(exact)
            var candidates = exactMatches.isEmpty ? matches(counterpart) : exactMatches
            if candidates.isEmpty {
                let number = PhoneNumber.inBridgeIdentifier(room.counterpart)
                if let number, let name = RoomName.visible(index.contact(number)?.name) {
                    linked[room.id] = (name, [number])
                    continue
                }
                let exactNameMatches = matches(exact, fromName: true)
                candidates = exactNameMatches.isEmpty ? matches(counterpart, fromName: true) : exactNameMatches
            }
            // two cards can be one person's: their names decide.
            if let first = candidates.first, let name = RoomName.visible(first.contact.name),
               candidates.allSatisfy({ $0.contact.name == name }) {
                linked[room.id] = (name, first.phones)
            } else if let person = (exact + counterpart).first(where: { RoomName.visible($0.name) != nil }) {
                linked[room.id] = (person.name, person.phones)
            }
        }
        return linked
    }

    /// one chat's records by their bridge login: the logins answer in any order, and the chat keeps its name.
    private static func inFixedOrder(_ records: [BridgePerson]) -> [BridgePerson] {
        guard records.count > 1 else { return records }
        func key(_ person: BridgePerson) -> [String] {
            [person.accountId, person.userId, person.identifier, person.name, person.room] + person.phones
        }
        return records.sorted { key($0).lexicographicallyPrecedes(key($1)) }
    }

    private static func internationalNumberName(_ person: BridgePerson) -> String? {
        guard person.network == "whatsapp" else { return nil }
        let name = person.name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard name.hasPrefix("+"), !name.dropFirst().contains("+"),
              PhoneNumber.looksLikeNumber(name, least: 8) else { return nil }
        let digits = PhoneNumber.parse(name).digits
        return digits.count <= 15 ? "+" + digits : nil
    }

    // mark: searching

    /// the people `text` finds, by any part of a name or of a number: the address book's, then
    /// the bridges' without an address book entry; a person whose chat is in `chats` is that chat
    /// (`chatids`), not a person. a number typed that no one has is a person of its own, to start
    /// a chat with. `limit` people at most. it stops early when its task is cancelled.
    static func find(_ text: String, book: [BookContact], people: [BridgePerson], chats: [RoomSummary],
                     limit: Int = 8, forConversation: Bool = false, exactPhone: Bool = false) -> (people: [FoundPerson], chatIds: [String]) {
        let whole = SearchIndex.fold(text).trimmingCharacters(in: .whitespacesAndNewlines)
        let words = whole.split(whereSeparator: \.isWhitespace).map(String.init)
        guard !words.isEmpty else { return ([], []) }
        let number = PhoneNumber.looksLikeNumber(text) ? PhoneNumber.parse(text).digits : nil
        func named(_ name: String) -> Int? {
            if exactPhone { return nil }
            let folded = SearchIndex.fold(name)
            guard words.allSatisfy(folded.contains) else { return nil }
            let nameWords = folded.split { !$0.isLetter && !$0.isNumber }
            return folded.hasPrefix(whole) ? 0 : (words.allSatisfy { w in nameWords.contains { $0.hasPrefix(w) } } ? 1 : 2)
        }
        func dialed(_ phones: [String]) -> Bool {
            guard let number else { return false }
            return phones.contains { PhoneNumber.same($0, text) || (!exactPhone && PhoneNumber.parse($0).digits.contains(number)) }
        }
        let visible = Dictionary(chats.filter { !$0.isHidden }.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let byUser = Dictionary(chats.filter { !$0.counterpart.isEmpty && !$0.isHidden }.map { ($0.counterpart, $0.id) },
                                uniquingKeysWith: { first, _ in first })
        // built only once someone matches: most text typed finds no one.
        lazy var peopleByPhone = PhoneIndex(people.map { ($0.phones, $0) })
        lazy var chatsByPhone = PhoneIndex(chats.filter { !$0.isHidden }.map { ($0.phones, $0.id) })
        func chat(of person: BridgePerson?) -> String? {
            guard let person else { return nil }
            if !person.room.isEmpty, visible[person.room] != nil { return person.room }
            return forConversation ? nil : byUser[person.userId]
        }
        var ranked: [(rank: Int, at: Int, person: FoundPerson)] = []
        var chatIds: [String] = []
        var seenChats = Set<String>()
        func include(_ room: String) {
            let merge = visible[room]?.isNumberHidden == false ? visible[room]?.foldedInto.map { MergeStore.prefix + $0 } : nil
            let id = merge.flatMap { visible[$0] == nil ? nil : $0 } ?? room
            if seenChats.insert(id).inserted { chatIds.append(id) }
        }
        func endpoint(_ person: BridgePerson) -> String {
            forConversation ? person.accountId + "|" + person.userId : person.userId
        }
        func foundBridge(_ person: BridgePerson, named name: String) -> FoundPerson {
            FoundPerson(id: "bridge:" + endpoint(person), name: name, accountId: person.accountId,
                        identifier: person.identifier.isEmpty ? person.userId : person.identifier,
                        detail: person.phones.first ?? "", network: person.network, room: person.room, phones: person.phones)
        }
        var taken = Set<String>()
        for (i, contact) in book.enumerated() {
            if Task.isCancelled { return ([], []) }
            guard let rank = named(contact.name) ?? (dialed(contact.phones) ? 1 : nil) else { continue }
            let phones = forConversation ? contact.phones.filter { PhoneNumber.looksLikeNumber($0, least: PhoneNumber.shortest) } : contact.phones
            let matchingPhones = number == nil ? phones : phones.filter { dialed([$0]) }
            for (slot, phone) in (matchingPhones.isEmpty ? [""] : matchingPhones).enumerated() {
                let matches = peopleByPhone.matches(phone)
                if forConversation {
                    let phoneRooms = chatsByPhone.matches(phone)
                    for room in matches.compactMap({ chat(of: $0) }) + phoneRooms { include(room) }
                    for person in matches where taken.insert(endpoint(person)).inserted && chat(of: person) == nil {
                        ranked.append((rank, i, foundBridge(person, named: contact.name)))
                    }
                    if !phoneRooms.isEmpty || !matches.isEmpty { continue }
                }
                let bridged = matches.first
                if let bridged { taken.insert(bridged.userId) }
                if let room = chat(of: bridged) ?? chatsByPhone.matches(phone).first {
                    include(room)
                    continue
                }
                ranked.append((rank, i, FoundPerson(id: "book:" + contact.id + ":" + String(slot), name: contact.name,
                    detail: phone, network: bridged?.network ?? "", room: bridged?.room ?? "",
                    phones: phone.isEmpty ? [] : [phone])))
            }
        }
        for (i, bridged) in people.enumerated() where !taken.contains(endpoint(bridged)) {
            if Task.isCancelled { return ([], []) }
            let addressMatch = forConversation && (bridged.identifier == text || bridged.userId == text)
            guard let rank = named(bridged.name) ?? (addressMatch ? 0 : dialed(bridged.phones) ? 1 : nil) else { continue }
            if let room = chat(of: bridged) {
                include(room)
                continue
            }
            ranked.append((rank, book.count + i, foundBridge(bridged, named: bridged.name)))
        }
        var found = ranked.sorted { ($0.rank, $0.at) < ($1.rank, $1.at) }.map(\.person)
        // a whole number no one has: start a chat with it.
        if let number, number.count >= PhoneNumber.shortest, chatIds.isEmpty, found.isEmpty {
            let typed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            found.insert(FoundPerson(id: "number:" + PhoneNumber.dialable(typed), name: typed, detail: "", network: "",
                                     room: "", phones: [PhoneNumber.dialable(typed)]), at: 0)
        }
        return (Array(found.prefix(limit)), chatIds)
    }
}

/// values filed by their numbers' last 7 digits, which two numbers that are the same always share.
struct PhoneIndex<Value> {
    private var byKey: [String: [(phone: String, value: Value)]] = [:]

    init(_ items: [(phones: [String], value: Value)]) {
        for item in items {
            for phone in item.phones {
                if let key = PhoneNumber.key(phone) { byKey[key, default: []].append((phone, item.value)) }
            }
        }
    }

    /// the values with `phone`, in the order given; one with it twice is there twice.
    func matches(_ phone: String) -> [Value] {
        guard let key = PhoneNumber.key(phone) else { return [] }
        return (byKey[key] ?? []).filter { PhoneNumber.same($0.phone, phone) }.map(\.value)
    }
}

/// the address book by number.
struct BookIndex {
    private let byPhone: PhoneIndex<BookContact>

    init(_ book: [BookContact]) { byPhone = PhoneIndex(book.map { ($0.phones, $0) }) }

    /// the contact with `phone`, when one card has it or the cards agree on a visible name.
    func contact(_ phone: String) -> BookContact? {
        let matches = byPhone.matches(phone)
        guard let first = matches.first else { return nil }
        if matches.allSatisfy({ $0.id == first.id }) { return first }
        guard let name = RoomName.visible(first.name), matches.allSatisfy({ $0.name == name }) else { return nil }
        return first
    }
}

#if !MATRIX_CORE_PURE_TESTS
extension ConversationResolved {
    /// the bridge's contact as a person with numbers; nil for one with no user on matrix.
    func person(source: ConversationSource) -> BridgePerson? {
        let user = mxid.flatMap { $0.isEmpty ? nil : $0 } ?? source.account.id + ":" + id
        let phones = (identifiers ?? []).compactMap { $0.hasPrefix("tel:") ? String($0.dropFirst(4)) : nil }
        return BridgePerson(userId: user, identifier: mxid ?? id, name: name ?? "", network: source.account.network, accountId: source.account.id, login: source.login,
                            phones: phones, room: dm_room_mxid ?? "")
    }
}
#endif

struct BridgePeople {
    var people: [BridgePerson]
    var refreshed: Set<String>
    var known: Set<String>
    var complete: Bool
}

#if !MATRIX_CORE_PURE_TESTS
extension ConversationHTTP {
    /// every bridge login's contact list with numbers. a bridge without a list (501, 404) adds no
    /// one; nil when every login failed, so the people known before are kept.
    func people() async -> BridgePeople? {
        struct Contacts: Decodable { var contacts: [ConversationResolved] }
        let listing = await sources()
        guard listing.problem.isEmpty || !listing.items.isEmpty else { return nil }
        let sources = listing.items
        var found: [BridgePerson] = []
        var failed = 0
        var refreshed = Set<String>()
        for source in sources {
            do {
                found += try decode(Contacts.self, await bridge(source, "contacts")).contacts.compactMap { $0.person(source: source) }
                refreshed.insert(source.account.id)
            }
            catch ConversationError.http(let status) where status == 404 || status == 501 { refreshed.insert(source.account.id) }
            catch { failed += 1 }
        }
        return !sources.isEmpty && failed == sources.count ? nil : BridgePeople(people: found, refreshed: refreshed, known: Set(sources.map { $0.account.id }), complete: listing.problem.isEmpty)
    }
}

extension MatrixAccount {
    /// connects the phone's address book (nil disconnects it): direct chats with a contact show
    /// the contact's name, and search finds contacts. the book stays in memory only.
    public func setAddressBook(_ contacts: [BookContact]?) {
        contactBook.set(contacts)
        invalidateContactSearchRooms()
        notify(.rooms)
        refreshPeople()
    }

    /// asks the bridges' contact lists again when they are older than 10 minutes (or `force`),
    /// in the background; the list hears of a change.
    func refreshPeople(force: Bool = false) {
        guard let saved = try? savedSession(), contactBook.startFetch(force: force) else { return }
        Task { [weak self] in
            let found = await ConversationHTTP(saved: saved).people()
            if self?.contactBook.finishFetch(found) == true { self?.notify(.rooms) }
        }
    }

    /// each direct chat named by the address book, with its person's numbers. a name the
    /// account gave the chat (`setcustomname`) still wins.
    func fillContactNames(_ rooms: inout [RoomSummary], custom: [String: String]) {
        guard let (book, people) = contactBook.snapshot() else { return }
        refreshPeople()
        let linked = ContactBook.link(rooms, book: book, people: people)
        for i in rooms.indices {
            guard let found = linked[rooms[i].id] else { continue }
            rooms[i].phonesBeforeContacts = rooms[i].phones
            rooms[i].phones = found.phones
            if custom[rooms[i].id] == nil {
                rooms[i].nameBeforeContacts = rooms[i].name
                rooms[i].name = found.name
            }
        }
    }

    /// the people `text` finds who have no chat in the list, and the chats of those who have one.
    public func people(_ text: String, in chats: [RoomSummary]) -> (people: [FoundPerson], chats: [RoomSummary]) {
        let byId = Dictionary(chats.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        if let rooms = roomsForContactEmail(text, in: chats) { return ([], rooms.compactMap { byId[$0] }) }
        let snapshot = contactBook.snapshot() ?? (book: [], people: [])
        let found = ContactBook.find(text, book: snapshot.book, people: snapshot.people, chats: chats)
        return (found.people, found.chatIds.compactMap { byId[$0] })
    }

}
#endif
