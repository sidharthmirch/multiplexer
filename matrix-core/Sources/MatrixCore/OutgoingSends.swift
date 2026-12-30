import Foundation
#if canImport(MatrixRustSDK)
import MatrixRustSDK
#endif

/// Asks the system for time in the background; `expired` runs when that time is up. The answer gives it back, and is
/// called once; nil when the system gives none.
public typealias BackgroundTime = @Sendable (_ expired: @escaping @Sendable () -> Void) -> (@Sendable () -> Void)?

/// Keeps the app running from the moment a message is sent until the server has it, so leaving right after does not
/// leave it on the device until the next open. All the sends share one stretch of background time, given back when
/// none is under way: each was accepted, refused for good or cancelled, the time is up, or the login is over. It
/// only watches: what is in the sdk's queue stays there, and goes out once.
final class OutgoingSends: @unchecked Sendable {
    private struct Queued: Hashable {
        let room: String, transaction: String
    }
    private let lock = NSLock()
    private var ask: BackgroundTime?
    /// The calls that put a message in a queue, by their chat, and the messages that wait in one.
    private var calls: [UUID: String] = [:]
    private var queued: Set<Queued> = []
    /// The last transactions that ended: a call can return after its message went out.
    private var ended: [Queued] = []
    /// The stretch of time held now, by number: what the system says of an earlier one says nothing of this one.
    private var held: Int?
    private var count = 0
    private var giveBack: (@Sendable () -> Void)?
    private var stopped = false

    func use(_ ask: @escaping BackgroundTime) { lock.withLock { self.ask = ask } }

    /// A call that sends a message starts. End it with `called`.
    func call(_ room: String) -> UUID {
        let call = UUID()
        let (number, ask) = lock.withLock { () -> (Int, BackgroundTime?) in
            guard !stopped else { return (0, nil) }
            calls[call] = room
            guard held == nil, let ask else { return (0, nil) }
            count += 1
            held = count
            return (count, ask)
        }
        guard let ask else { return call }
        // the system can say the time is up before it has answered.
        guard let giveBack = ask({ [weak self] in self?.end { $0.held == number } }) else {
            // none given: the next send asks again.
            end { $0.held == number }
            return call
        }
        let late = lock.withLock {
            guard held == number else { return true }
            self.giveBack = giveBack
            return false
        }
        if late { giveBack() }
        return call
    }

    /// The call is over; `transaction` is its message's, if the queue has it.
    func called(_ call: UUID, transaction: String?) {
        change {
            guard let room = $0.calls.removeValue(forKey: call), let transaction, !transaction.isEmpty else { return }
            $0.wait(for: Queued(room: room, transaction: transaction))
        }
    }

    func updated(_ room: String, _ update: RoomSendQueueUpdate) {
        switch update {
        case .newLocalEvent(let transaction):
            change { if $0.calls.values.contains(room) { $0.wait(for: Queued(room: room, transaction: transaction)) } }
        case .sentEvent(let transaction, _), .cancelledLocalEvent(let transaction), .sendError(let transaction, _, false):
            change {
                let done = Queued(room: room, transaction: transaction)
                $0.queued.remove(done)
                $0.ended = $0.ended.suffix(199) + [done]
            }
        default: break
        }
    }

    /// The login is over: nothing more is sent.
    func stop() {
        lock.withLock { stopped = true }
        end { _ in true }
    }

    private func wait(for message: Queued) {
        if held != nil, !ended.contains(message) { queued.insert(message) }
    }

    private func end(if applies: (OutgoingSends) -> Bool) {
        change { if applies($0) { ($0.calls, $0.queued) = ([:], []) } }
    }

    /// Makes a change, and gives the time back when no send is left.
    private func change(_ change: (OutgoingSends) -> Void) {
        let giveBack = lock.withLock { () -> (@Sendable () -> Void)? in
            change(self)
            guard held != nil, calls.isEmpty, queued.isEmpty else { return nil }
            held = nil
            defer { self.giveBack = nil }
            return self.giveBack
        }
        giveBack?()
    }

    deinit { giveBack?() }
}

extension MatrixAccount {
    /// How the app asks for time in the background, which each send holds until the server has the message.
    public func useBackgroundTime(_ ask: @escaping BackgroundTime) { outgoing.use(ask) }

    /// Runs a call that puts a message in a chat's queue and answers its id in the chat.
    func sending(_ roomId: String, _ send: () async throws -> String?) async throws -> String? {
        let call = outgoing.call(roomId)
        var id: String?
        defer { outgoing.called(call, transaction: id.flatMap { readyTimeline(roomId)?.items.transaction(of: $0) }) }
        id = try await send()
        return id
    }
}
