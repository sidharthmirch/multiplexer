import Foundation

/// A route to an existing DM. Values are verified from the portal and kept native.
struct PersonEndpoint: Hashable, Sendable {
    let network: String
    let login: String
    let peer: String
}

struct PersonEndpoints {
    struct Endpoint {
        let identity: PersonEndpoint
        let contact: ContactIdentityIndex.Result
    }

    private let index: ContactIdentityIndex
    private let byRoom: [String: [BridgePerson]]
    private let byUser: [String: [BridgePerson]]

    init(book: [BookContact], people: [BridgePerson]) {
        index = ContactIdentityIndex(book)
        byRoom = Dictionary(grouping: people.filter { !$0.room.isEmpty }, by: \.room)
        byUser = Dictionary(grouping: people, by: \.userId)
    }

    static func eligible(_ room: RoomSummary) -> Bool {
        isDirectRoute(room) && !room.isHidden && !room.isNumberHidden
    }

    private static func isDirectRoute(_ room: RoomSummary) -> Bool {
        room.isOneToOne && room.isKindKnown && room.mergeId == nil
    }

    func card(forEmail email: String) -> String? {
        if case .matched(let match) = index.match(phones: [], emails: [email]) { return match.contact.id }
        return nil
    }

    func endpoint(for room: RoomSummary, includeHidden: Bool = false) -> Endpoint? {
        guard (includeHidden ? Self.isDirectRoute(room) : Self.eligible(room)),
              room.counterpart.hasPrefix("@"), room.counterpart.contains(":") else { return nil }
        if room.network == "imessage" {
            guard let verified = room.verifiedIMessage, verified.counterpart == room.counterpart else { return nil }
            let handle = verified.handle
            return Endpoint(identity: PersonEndpoint(network: room.network, login: verified.bot, peer: room.counterpart),
                            contact: index.match(phones: handle?.phone.map { [$0] } ?? [], emails: handle?.email.map { [$0] } ?? []))
        }
        if room.network == "matrix" {
            guard room.isDirect else { return nil }
            return Endpoint(identity: PersonEndpoint(network: room.network, login: "matrix", peer: room.counterpart),
                            contact: .unmatched)
        }
        guard room.bridgedContactKind != .group else { return nil }
        let exact = (byRoom[room.id] ?? []).filter { $0.network == room.network }
        let peer = (byUser[room.counterpart] ?? []).filter { $0.network == room.network }
        let hasWhatsAppLogin = room.network == "whatsapp" && !room.receiver.isEmpty
        let scoped = hasWhatsAppLogin ? exact.filter { $0.login == room.receiver } : exact
        let receiverPeers = hasWhatsAppLogin && room.bridgedContactKind == .direct ? peer.filter { $0.login == room.receiver } : []
        let anchors = scoped.isEmpty ? receiverPeers : scoped
        let logins = Set(anchors.map(\.accountId))
        guard logins.count == 1, let login = logins.first, !login.isEmpty,
              anchors.allSatisfy({ $0.userId == room.counterpart }) else { return nil }
        let records = anchors + peer.filter { $0.accountId == login }
        var phones = records.flatMap(\.phones)
        if room.counterpart.hasPrefix("@\(room.network)_"), let phone = PhoneNumber.inBridgeIdentifier(room.counterpart) {
            phones.append(phone)
        }
        return Endpoint(identity: PersonEndpoint(network: room.network, login: login, peer: room.counterpart),
                        contact: index.match(phones: phones))
    }
}
