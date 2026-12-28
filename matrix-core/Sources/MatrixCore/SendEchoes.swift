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
        fileprivate let body: String
        fileprivate let presentationId: String
        fileprivate(set) var itemId: String?

        fileprivate init(_ kind: Kind, body: String, presentationId: String) {
            self.kind = kind
            self.body = body
            self.presentationId = presentationId
        }
    }

    private var pending: [Reservation] = []
    private var transactions: [String: String] = [:]
    private var items: [String: String] = [:]
    private var events: [String: String] = [:]
    // the sdk's own transaction of each item seen unsent, and of its event once it has one.
    private var itemTransactions: [String: String] = [:]
    private var eventTransactions: [String: String] = [:]

    mutating func reserve(_ kind: Kind, body: String, presentationId: String) -> Reservation {
        let reservation = Reservation(kind, body: body, presentationId: presentationId)
        pending.append(reservation)
        return reservation
    }

    mutating func cancel(_ reservation: Reservation) {
        pending.removeAll { $0 === reservation }
    }

    // no reservation: the transaction names the item, also after a relaunch.
    mutating func recordLocal(_ kind: Kind?, body: String, item: String, transaction: String) {
        // a retry or a replacement item with the same transaction consumes no new reservation.
        if transactions[transaction] == nil {
            var id = transaction
            // the sdk can drop an accepted send's echo, so order alone names the wrong message.
            // a reply's echo leaves out the quoted lines its text starts with.
            if let index = pending.firstIndex(where: { $0.kind == kind && $0.body == body })
                ?? pending.firstIndex(where: { $0.kind == kind && $0.body.hasSuffix(body) }) {
                let reservation = pending.remove(at: index)
                reservation.itemId = item
                if !reservation.presentationId.isEmpty { id = reservation.presentationId }
            }
            transactions[transaction] = id
        }
        items[item] = transactions[transaction]
        itemTransactions[item] = transaction
    }

    mutating func recordEvent(item: String, event: String) {
        if let id = items[item] { events[event] = id }
        if let transaction = itemTransactions[item] { eventTransactions[event] = transaction }
    }

    func presentationId(item: String, event: String) -> String {
        items[item] ?? events[event] ?? ""
    }

    func transactionId(item: String, event: String) -> String {
        itemTransactions[item] ?? eventTransactions[event] ?? ""
    }
}
