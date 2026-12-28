@testable import MatrixCore
import MatrixRustSDK
import XCTest

/// Lists that ask together share one read of the rooms, and none gets an older one. On a fake SDK.
final class SharedReadTests: XCTestCase {
    // one change makes several lists ask at once. a long gathering keeps a busy machine from splitting them.
    func testCallersAtTheSameTimeShareOneRead() async {
        let world = World()
        let gathered = SharedRead<Int>(gather: 0.3)
        let together = await withTaskGroup(of: Int.self) { group in
            for _ in 0..<8 { group.addTask { await gathered.value { await world.read(for: 0) } } }
            return await group.reduce(into: []) { $0.append($1) }
        }
        XCTAssertEqual(together, Array(repeating: 0, count: 8), "each caller has the rooms")
        XCTAssertEqual(world.counts().reads, 1, "one read for callers at the same time")
    }

    // a change after the read began: those who ask then share exactly one more, and see it.
    func testAChangeDuringAReadIsInTheNextOneAndACancelledCallerSpoilsNothing() async throws {
        let (account, world) = try account(length: 0.1)
        async let first = account.rooms()
        try await begun(world)
        world.change()
        async let second = account.rooms()
        async let third = account.rooms()
        let (before, after, also) = try await (first, second, third)
        XCTAssertEqual([before, after, also].map { $0.first?.unreadCount }, [0, 1, 1], "a change during a read is in the next one")
        let counts = world.counts()
        XCTAssertTrue((2...3).contains(counts.reads), "one more read, after the first: \(counts)")
        XCTAssertEqual(counts.most, 1)

        // a cancelled caller neither ends nor spoils the read that others share.
        let cancelled = Task { try await account.rooms() }
        cancelled.cancel()
        let beside = try await account.rooms()
        XCTAssertEqual(beside.first?.unreadCount, 1, "a read beside a cancelled caller")
        _ = try await cancelled.value
    }

    // a list that cannot sync says so and reads nothing; the next one is not held by it.
    func testAListThatCannotSyncReadsNothingAndHoldsNoLaterOne() async throws {
        let (account, world) = try account(length: 0.1, syncs: [.listFailure, .ready])
        world.change()
        do {
            _ = try await account.rooms()
            XCTFail("offline did not throw")
        } catch is FakeListFailed {}
        XCTAssertEqual(world.counts().reads, 0, "no read offline")
        let rooms = try await account.rooms()
        XCTAssertEqual(rooms.first?.unreadCount, 1, "a read after a failure")
    }

    // signing out while a caller waits for the next read: that read never begins, and the caller
    // hears of a cancellation, not of an inbox without chats.
    func testASignOutBeginsNoReadAndCancelsTheCallersWaiting() async throws {
        let (leaving, world) = try account(length: 0.3)
        let running = Task { try await leaving.rooms() }
        try await begun(world)
        let queued = (0..<3).map { _ in Task { try await leaving.rooms() } }
        try await Task.sleep(nanoseconds: 100_000_000)
        try await leaving.signOut()
        for caller in queued + [running] {
            do {
                let rooms = try await caller.value
                XCTFail("\(rooms.count) rooms after sign-out, \(world.begun) reads")
            } catch is CancellationError {}
        }
        XCTAssertEqual(world.begun, 1, "a read began after sign-out")
    }

    // a read that hangs on the server holds the next one a moment, not for good.
    func testAHangingReadHoldsTheNextOneOnlyAMoment() async throws {
        let shared = SharedRead<Int>(patience: 0.1)
        let slow = Task { await shared.value { try? await Task.sleep(nanoseconds: 1_500_000_000); return 1 } }
        try await Task.sleep(nanoseconds: 50_000_000)
        let start = Date()
        let next = await shared.value { 2 }
        XCTAssertEqual(next, 2)
        XCTAssertLessThan(Date().timeIntervalSince(start), 1, "a hanging read held the next one")
        let after = await shared.value { 3 }
        XCTAssertEqual(after, 3, "a read after the one that passed")
        let answer = await slow.value
        XCTAssertEqual(answer, 1, "the slow read still answers")
        let last = await shared.value { 4 }
        XCTAssertEqual(last, 4, "a read after the slow one ended")
    }

    // many callers and changes at random times: every answer holds what was true at its asking.
    func testEveryAnswerHoldsWhatWasTrueAtItsAsking() async throws {
        for length in [0, 0.002] {
            let (account, world) = try account(length: length)
            try await withThrowingTaskGroup(of: Void.self) { group in
                for caller in 0..<40 {
                    group.addTask {
                        for step in 0..<60 {
                            if (caller + step) % 3 == 0 { world.change() }
                            let asked = world.now
                            let answer = try await account.rooms().first?.unreadCount ?? -1
                            XCTAssertGreaterThanOrEqual(answer, asked, "an answer from before it was asked for")
                            if (caller * step) % 7 == 0 { try await Task.sleep(nanoseconds: UInt64((caller * 37 + step * 11) % 9) * 1_000_000) }
                        }
                    }
                }
                try await group.waitForAll()
            }
            let counts = world.counts()
            XCTAssertEqual(counts.most, 1)
            XCTAssertLessThan(counts.reads, 40 * 60 / 4, "\(counts) for 2400 callers")
        }
    }

    /// An account whose one room takes `length` seconds to read; its unread count is the world's version.
    private func account(length: Double, syncs: [FakeSyncOutcome] = [.ready]) throws -> (MatrixAccount, World) {
        let world = World(), client = FakeClient()
        client.knownRooms = [WorldRoom(world, length: length)]
        client.services = syncs.map(FakeSyncService.init)
        return (try fakeAccount(client, in: self), world)
    }

    private func begun(_ world: World) async throws {
        try await waitFor(5, "the first read") { world.begun > 0 }
    }
}

/// What a read sees: it takes the state piece by piece, so a change during it can be missed.
private final class World: @unchecked Sendable {
    private let lock = NSLock()
    private var version = 0, active = 0, reads = 0, most = 0
    func change() { lock.withLock { version += 1 } }
    var now: Int { lock.withLock { version } }
    var begun: Int { lock.withLock { reads } }
    func read(for seconds: Double) async -> Int {
        let seen = lock.withLock { reads += 1; active += 1; most = max(most, active); return version }
        if seconds > 0 { try? await Task.sleep(nanoseconds: UInt64(seconds * 1e9)) }
        lock.withLock { active -= 1 }
        return seen
    }
    func counts() -> (reads: Int, most: Int) { lock.withLock { (reads, most) } }
}

private final class WorldRoom: FakeRoom, @unchecked Sendable {
    private let world: World, length: Double
    init(_ world: World, length: Double) {
        (self.world, self.length) = (world, length)
        super.init("!w")
    }
    required init(unsafeFromHandle handle: UInt64) { fatalError() }
    override func roomInfo() async throws -> RoomInfo {
        var info = fakeRoomInfo(roomId)
        info.numUnreadMessages = UInt64(await world.read(for: length))
        return info
    }
}
