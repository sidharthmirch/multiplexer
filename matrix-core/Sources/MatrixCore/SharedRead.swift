import Foundation

/// One read of something slow, shared by the callers who ask for it at about the same time.
///
/// A caller joins a read only while it has not begun. One that is under way may have passed what
/// changed since, and not everything that changes says so, so its callers are only those who asked
/// before it began: an answer always holds what was true when it was asked for. All who ask during a
/// read share the next one, which begins when it ends: however many ask, at most one more read waits.
final class SharedRead<Value: Sendable>: @unchecked Sendable {
    /// How long a read waits for others who ask at the same time (one change makes several lists ask).
    private let gather: TimeInterval
    /// How long a read waits at most for the one before it, which can be held by a request to the server.
    private let patience: TimeInterval
    private let lock = NSLock()
    /// The read that has not begun, which a caller joins.
    private var next: Task<Value, Never>?
    private var count = 0
    /// The newest read that has begun and not ended.
    private var running: Int?
    /// What `next` waits on while another read runs.
    private var turn: (id: Int, begin: CheckedContinuation<Void, Never>)?

    init(gather: TimeInterval = 0.005, patience: TimeInterval = 1) {
        self.gather = gather
        self.patience = patience
    }

    func value(_ read: @escaping @Sendable () async -> Value) async -> Value {
        let task = lock.withLock { () -> Task<Value, Never> in
            if let next { return next }
            count += 1
            let id = count
            let task = Task {
                try? await Task.sleep(nanoseconds: UInt64(self.gather * 1_000_000_000))
                await self.waitForTurn(id)
                // from here on, a caller needs a read of its own.
                self.lock.withLock { (self.next, self.running) = (nil, id) }
                let value = await read()
                self.ended(id)
                return value
            }
            next = task
            return task
        }
        return await task.value
    }

    private func waitForTurn(_ id: Int) async {
        await withCheckedContinuation { begin in
            let waits = lock.withLock { () -> Bool in
                guard running != nil else { return false }
                turn = (id, begin)
                return true
            }
            guard waits else { return begin.resume() }
            Task {
                try? await Task.sleep(nanoseconds: UInt64(self.patience * 1_000_000_000))
                self.begin(id)
            }
        }
    }

    private func begin(_ id: Int?) {
        let begin = lock.withLock { () -> CheckedContinuation<Void, Never>? in
            guard let turn, id == nil || turn.id == id else { return nil }
            self.turn = nil
            return turn.begin
        }
        begin?.resume()
    }

    private func ended(_ id: Int) {
        // one that another passed, after `patience`, holds nobody.
        let last = lock.withLock { () -> Bool in
            guard running == id else { return false }
            running = nil
            return true
        }
        if last { begin(nil) }
    }
}
