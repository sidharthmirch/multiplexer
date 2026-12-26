// one gate per message kind: a voice attachment cannot delay a text send.
actor SendGate {
    private var busy = false
    private var waiting: [CheckedContinuation<Void, Never>] = []

    func acquire() async {
        if busy { await withCheckedContinuation { waiting.append($0) } }
        else { busy = true }
    }

    func release() {
        if waiting.isEmpty { busy = false }
        else { waiting.removeFirst().resume() }
    }
}

// the sdk reports local transactions on its listener, separately from the send call.
// the timeline lock protects both the reservations and the mappings below.
struct SendEchoes {
    enum Kind { case text, voice }

    final class Reservation {
        fileprivate let kind: Kind
        fileprivate let presentationId: String
        fileprivate(set) var itemId: String?

        fileprivate init(_ kind: Kind, presentationId: String) {
            self.kind = kind
            self.presentationId = presentationId
        }
    }

    private var pending: [Kind: [Reservation]] = [:]
    private var transactions: [String: String] = [:]
    private var items: [String: String] = [:]
    private var events: [String: String] = [:]

    mutating func reserve(_ kind: Kind, presentationId: String) -> Reservation {
        let reservation = Reservation(kind, presentationId: presentationId)
        pending[kind, default: []].append(reservation)
        return reservation
    }

    mutating func cancel(_ reservation: Reservation) {
        pending[reservation.kind]?.removeAll { $0 === reservation }
    }

    // no reservation: the transaction names the item, also after a relaunch.
    mutating func recordLocal(_ kind: Kind?, item: String, transaction: String) {
        // a retry or a replacement item with the same transaction consumes no new reservation.
        if transactions[transaction] == nil {
            var id = transaction
            if let kind, let reservation = pending[kind]?.first {
                pending[kind]?.removeFirst()
                reservation.itemId = item
                if !reservation.presentationId.isEmpty { id = reservation.presentationId }
            }
            transactions[transaction] = id
        }
        items[item] = transactions[transaction]
    }

    mutating func recordEvent(item: String, event: String) {
        if let id = items[item] { events[event] = id }
    }

    func presentationId(item: String, event: String) -> String {
        items[item] ?? events[event] ?? ""
    }
}
