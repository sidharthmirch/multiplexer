import Foundation
import MatrixRustSDK

#if !MATRIX_CORE_PURE_TESTS
/// A chat read on this device: what the store counted unread then, its newest message and the account's receipt.
struct ReadHere {
    let unread: Int, mentions: Int, newest: UInt64, receipt: String
    var lastArrival: UInt64 = 0
    var arrivals = 0

    /// What is unread of the store's counts beside what was read; nil once the store knows of the read.
    mutating func left(count: Int, mentions: Int, newest: UInt64, receipt: String) -> (Int, Int)? {
        let isNewer = newest > self.newest
        // the count went down, or the receipt moved and as many new messages came as were read.
        if count < unread || (receipt != self.receipt && isNewer) { return nil }
        // The count may already exclude the opening messages before the receipt moves.
        // Count each advancing incoming preview once. The store's count still caps the result.
        if isNewer && newest > lastArrival {
            lastArrival = newest
            arrivals += 1
        }
        return (max(count - unread, arrivals), max(0, mentions - self.mentions))
    }
}

extension MatrixAccount {
    /// Sends the newest receipt and clears the SDK's separate manual unread flag.
    public func markRead(roomId: String, timeout: TimeInterval = 30) async throws {
        try await submitReadWrite(roomId, .read, timeout: timeout)
    }

    public func setMarkedUnread(roomId: String, _ unread: Bool, timeout: TimeInterval = 30) async throws {
        try await submitReadWrite(roomId, .flag(unread), timeout: timeout)
    }

    func submitReadWrite(_ id: String, _ choice: ReadWrites.Choice, timeout: TimeInterval,
                         waitForServer: Bool = true) async throws {
        try await readWrites.submit(id, choice, timeout: timeout, waitForServer: waitForServer, room: { [weak self] timeout in
            guard let self else { throw CancellationError() }
            return try await self.room(id, timeout: timeout)
        }, snapshot: { [weak self] room in
            guard let self else { throw CancellationError() }
            let info = try await room.roomInfo()
            return ReadHere(unread: Int(info.numUnreadMessages), mentions: Int(info.numUnreadMentions),
                            newest: await self.newestTimestamp(room), receipt: await self.ownReceipt(room))
        }, observeFlag: { [weak self] listener in
            try? self?.client.observeRoomAccountDataEvent(roomId: id, eventType: .markedUnread, listener: listener)
        }, changed: { [weak self] in self?.notify(.rooms) })
    }
}

/// One worker, one waiting choice and one display state per room.
final class ReadWrites: @unchecked Sendable {
    enum Choice {
        case read, flag(Bool)

        var marked: Bool {
            if case .flag(let value) = self { return value }
            return false
        }
    }

    private struct Request {
        let choice: Choice
        let timeout: TimeInterval
        let done: CheckedContinuation<Void, Error>?
    }

    // Accessed only under the queue lock.
    private final class Entry: @unchecked Sendable {
        var worker: Task<Void, Never>?
        var wait: Task<Void, Error>?
        var notBefore: ContinuousClock.Instant?
        var delay: TimeInterval = 0.25
        var queued: Request?
        var active: Choice?
        var preparingRead = false
        var sendingRead: ReadHere?
        var acceptedRead: ReadHere?
        var acceptedFlag: Bool?
        var flagWatch: TaskHandle?
        var sawActiveFlag = false

        func resetRetry() {
            notBefore = nil
            delay = 0.25
        }
    }

    private let lock = NSLock()
    private var rooms: [String: Entry] = [:]
    private var stopped = false

    func submit(_ id: String, _ choice: Choice, timeout: TimeInterval, waitForServer: Bool = true,
                room: @escaping @Sendable (TimeInterval) async throws -> Room,
                snapshot: @escaping @Sendable (Room) async throws -> ReadHere,
                observeFlag: @escaping @Sendable (RoomAccountDataListener) -> TaskHandle?,
                changed: @escaping @Sendable () -> Void) async throws {
        try await withCheckedThrowingContinuation { (done: CheckedContinuation<Void, Error>) in
            let accepted = lock.withLock {
                guard !stopped, !Task.isCancelled else { return false }
                let entry = rooms[id] ?? Entry()
                rooms[id] = entry
                entry.queued?.done?.resume()
                entry.queued = Request(choice: choice, timeout: timeout, done: waitForServer ? done : nil)
                entry.wait?.cancel()
                if entry.worker == nil {
                    entry.worker = Task {
                        await self.run(id, entry, room: room, snapshot: snapshot, observeFlag: observeFlag, changed: changed)
                    }
                }
                return true
            }
            if accepted {
                changed()
                if !waitForServer { done.resume() }
            } else {
                done.resume(throwing: CancellationError())
            }
        }
    }

    private func run(_ id: String, _ entry: Entry, room: (TimeInterval) async throws -> Room,
                     snapshot: (Room) async throws -> ReadHere,
                     observeFlag: (RoomAccountDataListener) -> TaskHandle?, changed: @escaping @Sendable () -> Void) async {
        while let request = lock.withLock({ () -> Request? in
            guard let next = entry.queued, !stopped else {
                entry.worker = nil
                prune(id, entry)
                return nil
            }
            entry.active = next.choice
            entry.sawActiveFlag = false
            if case .read = next.choice { entry.preparingRead = true }
            entry.queued = nil
            return next
        }) {
            var result: Result<Void, Error> = .success(())
            do {
                let target = try await room(request.timeout)
                if lock.withLock({ !stopped && entry.flagWatch == nil }) {
                    let watch = observeFlag(FlagChanged { [weak self, weak entry] marked in
                        guard let self, let entry else { return }
                        self.flagSynced(id, entry, marked: marked)
                        changed()
                    })
                    lock.withLock {
                        if stopped { watch?.cancel() } else { entry.flagWatch = watch }
                    }
                }
                try await write(request.choice, to: target, entry: entry, snapshot: snapshot)
            } catch {
                result = .failure(error)
            }
            lock.withLock {
                entry.active = nil
                entry.preparingRead = false
                entry.sendingRead = nil
                if stopped { result = .failure(CancellationError()) }
            }
            changed()
            request.done?.resume(with: result)
        }
    }

    private func write(_ choice: Choice, to room: Room, entry: Entry,
                       snapshot: (Room) async throws -> ReadHere) async throws {
        guard await waitToRetry(entry) else { return }
        // The pinned SDK skips a flag write if RoomInfo already has the requested value.
        // This also applies to the implicit flag clear in its unthreaded markAsRead.
        let marked = choice.marked
        // Sync can coalesce the previous flag with a remote change. Still send the receipt.
        let waitForFlagUntil = ContinuousClock.now + .seconds(3)
        while ContinuousClock.now < waitForFlagUntil, isCurrent(entry),
              let previous = lock.withLock({ entry.acceptedFlag }), previous != marked {
            if try await room.roomInfo().isMarkedUnread == previous {
                lock.withLock { entry.acceptedFlag = nil }
            } else {
                await pause(entry, for: .milliseconds(250))
            }
        }

        switch choice {
        case .read:
            guard isCurrent(entry) else { return }
            let before = try await snapshot(room)
            guard lock.withLock({
                guard !stopped, entry.queued == nil else { return false }
                entry.sendingRead = before
                entry.preparingRead = false
                return true
            }) else { return }
            if try await retry(entry, { try await room.markAsRead(receiptType: .read) }) {
                // The SDK's live timeline clears the flag as part of this call, even with no receipt to send.
                lock.withLock {
                    entry.acceptedRead = entry.sendingRead
                    entry.sendingRead = nil
                }
                await acceptFlag(false, in: room, entry: entry)
            }
        case .flag(let value):
            if try await retry(entry, { try await room.setUnreadFlag(newValue: value) }) {
                await acceptFlag(value, in: room, entry: entry)
            }
        }
    }

    private func acceptFlag(_ value: Bool, in room: Room, entry: Entry) async {
        lock.withLock { entry.acceptedFlag = stopped || entry.sawActiveFlag ? nil : value }
        // The store may have caught up before the write returned, or the SDK may have skipped a no-op.
        if (try? await room.roomInfo())?.isMarkedUnread == value {
            lock.withLock { entry.acceptedFlag = nil }
        }
    }

    private func flagSynced(_ id: String, _ entry: Entry, marked: Bool) {
        lock.withLock {
            guard !stopped, rooms[id] === entry else { return }
            if entry.active?.marked == marked { entry.sawActiveFlag = true }
            // Sync can coalesce our acknowledged write and a subsequent change from another device.
            entry.acceptedFlag = nil
            prune(id, entry)
        }
    }

    private func isCurrent(_ entry: Entry) -> Bool { lock.withLock { !stopped && entry.queued == nil } }

    private func waitToRetry(_ entry: Entry) async -> Bool {
        while isCurrent(entry) {
            guard let deadline = lock.withLock({ entry.notBefore }) else { return true }
            let remaining = ContinuousClock.now.duration(to: deadline)
            if remaining <= .zero { return true }
            await pause(entry, for: remaining)
        }
        return false
    }

    private func retry(_ entry: Entry, _ send: () async throws -> Void) async throws -> Bool {
        while await waitToRetry(entry) {
            do {
                try await send()
                lock.withLock { entry.resetRetry() }
                return true
            } catch {
                guard let after = Self.retryAfter(error) else {
                    lock.withLock { entry.resetRetry() }
                    throw error
                }
                // A transient failure can hide a landed flag write. If a newer choice replaces
                // it before sync, the SDK can skip the opposite flag against its stale store.
                lock.withLock {
                    guard !stopped else { return }
                    entry.notBefore = ContinuousClock.now + .seconds(max(entry.delay, after))
                    entry.delay = min(entry.delay * 2, 30)
                }
            }
        }
        return false
    }

    private func pause(_ entry: Entry, for duration: Duration) async {
        let wait = lock.withLock { () -> Task<Void, Error>? in
            guard !stopped, entry.queued == nil else { return nil }
            let wait = Task { try await Task.sleep(for: duration) }
            entry.wait = wait
            return wait
        }
        _ = await wait?.result
        lock.withLock { entry.wait = nil }
    }

    /// The pinned FFI puts the HTTP status in the Rust error details, including for non-JSON replies.
    /// An unknown status on a transport error is not evidence of refusal.
    private static func retryAfter(_ error: Error) -> TimeInterval? {
        switch error {
        case ClientError.MatrixApi(.limitExceeded(let ms), _, _, _):
            return Double(ms ?? 0) / 1_000
        case ClientError.MatrixApi(let kind, _, _, let details):
            if let status = status(in: details) { return refuses(status) ? nil : 0 }
            switch kind {
            case .badStatus(let status, _): return status.map { refuses(Int($0)) } == true ? nil : 0
            case .unknown, .connectionFailed, .connectionTimeout: return 0
            default: return nil
            }
        case ClientError.Generic(_, let details):
            guard let status = status(in: details) else { return 0 }
            if status == 429 { return rateLimitDelay(in: details) }
            return refuses(status) ? nil : 0
        case let error as URLError:
            return error.code == .cancelled ? nil : 0
        default:
            return nil
        }
    }

    private static func status(in details: String?) -> Int? {
        guard let details, let range = details.range(of: #"(?<=status_code: )[0-9]{3}\b"#, options: .regularExpression) else {
            return nil
        }
        return Int(details[range])
    }

    // markAsRead wraps HTTP errors in the timeline error, so UniFFI returns its Rust details.
    private static func rateLimitDelay(in details: String?) -> TimeInterval {
        guard let details else { return 0 }
        if let match = details.firstMatch(of: #/retry_after: Some\(Delay\(([0-9]+(?:\.[0-9]+)?)(ns|µs|ms|s)\)\)/#),
           let duration = Double(match.1) {
            let scale: [Substring: Double] = ["ns": 1e-9, "µs": 1e-6, "ms": 1e-3, "s": 1]
            return duration * (scale[match.2] ?? 1)
        }
        if let match = details.firstMatch(of: #/retry_after: Some\(DateTime\(SystemTime \{ tv_sec: ([0-9]+), tv_nsec: ([0-9]+) \}\)\)/#),
           let seconds = Double(match.1), let nanoseconds = Double(match.2) {
            return max(0, seconds + nanoseconds / 1e9 - Date().timeIntervalSince1970)
        }
        return 0
    }

    private static func refuses(_ status: Int) -> Bool { (400..<500).contains(status) && status != 429 }

    func needsReceipt(_ id: String) -> Bool {
        lock.withLock { rooms[id]?.sendingRead != nil || rooms[id]?.acceptedRead != nil }
    }

    func fill(_ row: inout RoomSummary, receipt: String?) {
        lock.withLock {
            guard !stopped, let entry = rooms[row.id] else { return }
            // A matching sync consumes the acknowledged choice. Later syncs stand on their own.
            if entry.acceptedFlag == row.isMarkedUnread { entry.acceptedFlag = nil }
            let choice = entry.queued?.choice ?? entry.active
            row.isMarkedUnread = choice?.marked ?? entry.acceptedFlag ?? row.isMarkedUnread
            let waitingRead: Bool
            if case .read? = entry.queued?.choice { waitingRead = true }
            else { waitingRead = entry.queued == nil && entry.preparingRead }
            if waitingRead {
                (row.unreadCount, row.unreadMentions) = (0, 0)
            } else if let receipt {
                let newest = row.lastIsOwn || row.lastMessage.isEmpty || row.lastMessage == "Message deleted" ? 0 : row.lastTimestamp
                let count = row.unreadCount, mentions = row.unreadMentions
                for key in [\Entry.acceptedRead, \Entry.sendingRead] {
                    guard var read = entry[keyPath: key] else { continue }
                    if let (unread, mentions) = read.left(count: count, mentions: mentions, newest: newest, receipt: receipt) {
                        entry[keyPath: key] = read
                        row.unreadCount = min(row.unreadCount, unread)
                        row.unreadMentions = min(row.unreadMentions, mentions)
                    } else {
                        entry[keyPath: key] = nil
                    }
                }
            }
            prune(row.id, entry)
        }
    }

    private func prune(_ id: String, _ entry: Entry) {
        guard entry.worker == nil, entry.acceptedFlag == nil || stopped else { return }
        entry.flagWatch?.cancel()
        entry.flagWatch = nil
        if stopped || entry.acceptedRead == nil { rooms[id] = nil }
    }

    /// Close admission synchronously. Let SDK calls already under way return before logout.
    @discardableResult
    func cancel() -> [Task<Void, Never>] {
        lock.withLock {
            stopped = true
            var workers: [Task<Void, Never>] = []
            for entry in rooms.values {
                entry.queued?.done?.resume(throwing: CancellationError())
                entry.queued = nil
                entry.wait?.cancel()
                entry.worker?.cancel()
                entry.resetRetry()
                entry.flagWatch?.cancel()
                entry.flagWatch = nil
                entry.acceptedFlag = nil
                entry.acceptedRead = nil
                if let worker = entry.worker { workers.append(worker) }
            }
            rooms = rooms.filter { $0.value.worker != nil }
            return workers
        }
    }
}

private final class FlagChanged: RoomAccountDataListener, Sendable {
    let changed: @Sendable (Bool) -> Void

    init(_ changed: @escaping @Sendable (Bool) -> Void) { self.changed = changed }

    func onChange(event: RoomAccountDataEvent, roomId: String) {
        if case .markedUnread(let unread) = event { changed(unread) }
    }
}
#endif
