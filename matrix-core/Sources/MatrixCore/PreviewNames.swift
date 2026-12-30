import Foundation
#if canImport(MatrixRustSDK)
import MatrixRustSDK
#endif

/// The names of preview senders that a row shows by their id, as neither the latest event nor the store has a name.
/// Asking the sdk for one makes it read all of the chat's members from the server, so none is asked for
/// while the list is still coming in; the rows show the names when they are found.
final class PreviewNames: @unchecked Sendable {
    struct Member: Hashable {
        let room: String
        let user: String
    }

    /// At most this many chats' members are read at once, and a failed read is tried again after this long.
    static let width = 4
    var retry: Duration = .seconds(60)
    private let lock = NSLock()
    /// Found names; "" for a member without one.
    private var names: [Member: String] = [:]
    private var asked: Set<Member> = []
    private var failed: [Member: ContinuousClock.Instant] = [:]
    private var _waits = false
    private var running: [UUID: Task<Void, Never>] = [:]
    private var stopped = false

    func name(_ member: Member) -> String? { lock.withLock { names[member] } }
    /// Names were wanted before the list had settled.
    var waits: Bool { lock.withLock { _waits } }

    /// `fetch` answers nil for a failure. `done` runs when names were found.
    func ask(_ members: [Member], settled: Bool, fetch: @escaping @Sendable (Member) async -> String?, done: @escaping @Sendable () -> Void) {
        lock.withLock {
            guard !stopped, !members.isEmpty else { return }
            _waits = !settled
            guard settled else { return }
            let todo = members.filter { member in
                if let at = failed[member], .now - at < retry { return false }
                return names[member] == nil && asked.insert(member).inserted
            }
            guard !todo.isEmpty else { return }
            let id = UUID()
            running[id] = Task.detached(priority: .utility) { [weak self] in
                var found = false
                await withTaskGroup(of: (Member, String?).self) { group in
                    var next = todo.makeIterator()
                    func scheduleNext() {
                        guard let self else { return }
                        self.lock.withLock {
                            guard !self.stopped, !Task.isCancelled, let member = next.next() else { return }
                            _ = group.addTaskUnlessCancelled { [weak self] in
                                guard !Task.isCancelled, self?.isStopped == false else { return (member, nil) }
                                return (member, await fetch(member))
                            }
                        }
                    }
                    for _ in 0..<Self.width { scheduleNext() }
                    for await (member, name) in group {
                        self?.store(name, for: member)
                        if name?.isEmpty == false { found = true }
                        scheduleNext()
                    }
                }
                guard let self else { return }
                defer { self.lock.withLock { self.running[id] = nil } }
                if found, !Task.isCancelled, !self.isStopped { done() }
            }
        }
    }

    private var isStopped: Bool { lock.withLock { stopped } }

    private func store(_ name: String?, for member: Member) {
        lock.withLock {
            guard !stopped, !Task.isCancelled else { return }
            asked.remove(member)
            names[member] = name
            failed[member] = name == nil ? .now : nil
        }
    }

    /// Stops the reads under way and waits for them to end; none starts after.
    func stop() async {
        let tasks = lock.withLock { () -> [Task<Void, Never>] in
            stopped = true
            _waits = false
            return Array(running.values)
        }
        for task in tasks { task.cancel() }
        for task in tasks { await task.value }
    }
}

extension Room {
    /// A member's name in the store, without a request; nil when the store has none.
    func storedMemberName(_ userId: String) async -> String? {
        guard let members = try? await membersNoSync() else { return nil }
        while let chunk = members.nextChunk(chunkSize: 100) {
            if let member = chunk.first(where: { $0.userId == userId }) { return member.displayName.flatMap { $0.isEmpty ? nil : $0 } }
        }
        return nil
    }
}
