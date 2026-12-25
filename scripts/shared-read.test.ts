import { expect, test } from 'bun:test';
import { mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';

const core = join(import.meta.dir, '../matrix-core/Sources/MatrixCore');
const account = readFileSync(join(core, 'MatrixAccount.swift'), 'utf8');
const rooms = account.match(/^    public func rooms\(timeout:[\s\S]*?^    \}/m)?.[0];
const stored = account.match(/^    func storedRooms\(\)[\s\S]*?^    \}/m)?.[0];
const shared = account.match(/^    private let roomsRead = .*$/m)?.[0];
if (!rooms || !stored || !shared) throw new Error('missing the rooms read');

test('lists that ask together share one read of the rooms, and none gets an older one', () => {
  const dir = mkdtempSync(join(tmpdir(), 'mux-shared-read-'));
  try {
    const fixture = join(dir, 'Fixture.swift');
    const binary = join(dir, 'check');
    writeFileSync(fixture, `
import Foundation
func check(_ ok: Bool, _ what: String, line: Int = #line) {
    if !ok { FileHandle.standardError.write(Data("line \\(line): \\(what)\\n".utf8)); exit(1) }
}
struct RoomSummary: Equatable { var version: Int }
struct Offline: Error {}
/// What a read sees: it takes the state piece by piece, so a change during it can be missed.
final class World: @unchecked Sendable {
    let lock = NSLock()
    private var version = 0, active = 0
    private(set) var reads = 0, most = 0
    func change() { lock.withLock { version += 1 } }
    var now: Int { lock.withLock { version } }
    var begun: Int { lock.withLock { reads } }
    func read(for seconds: Double) async -> [RoomSummary] {
        let seen = lock.withLock { reads += 1; active += 1; most = max(most, active); return version }
        if seconds > 0 { try? await Task.sleep(nanoseconds: UInt64(seconds * 1e9)) }
        lock.withLock { active -= 1 }
        return [RoomSummary(version: seen)]
    }
    func counts() -> (reads: Int, most: Int) { lock.withLock { defer { (reads, most) = (0, 0) }; return (reads, most) } }
}
final class MatrixAccount: @unchecked Sendable {
    let world = World(), length: Double
    var offline = false
    init(length: Double) { self.length = length }
${shared}
    private let lock = NSLock()
    private var signingOut = false
    func signOut() { lock.withLock { signingOut = true } }
    func startSync(timeout: TimeInterval) async throws {
        if offline { throw Offline() }
        if lock.withLock({ signingOut }) { throw CancellationError() }
    }
    private func readRooms() async -> [RoomSummary] { await world.read(for: length) }
${rooms}
${stored}
}

@main struct Check {
    static func main() async throws {
        let account = MatrixAccount(length: 0.1), world = account.world
        // one change makes several lists ask at once. a long gathering keeps a busy machine from splitting them.
        let gathered = SharedRead<[RoomSummary]>(gather: 0.3)
        let together = await withTaskGroup(of: [RoomSummary].self) { group in
            for _ in 0..<8 { group.addTask { await gathered.value { await world.read(for: 0) } } }
            return await group.reduce(into: []) { $0.append($1) }
        }
        check(together == Array(repeating: [RoomSummary(version: 0)], count: 8), "each caller has the rooms")
        check(world.counts().reads == 1, "one read for callers at the same time")

        // a change after the read began: those who ask then share exactly one more, and see it.
        async let first = account.rooms()
        while world.begun == 0 { try await Task.sleep(nanoseconds: 1_000_000) }
        world.change()
        async let second = account.rooms()
        async let third = account.rooms()
        let (before, after, also) = try await (first, second, third)
        check(before[0].version == 0 && after[0].version == 1 && also[0].version == 1, "a change during a read is in the next one")
        let counts = world.counts()
        check((2...3).contains(counts.reads) && counts.most == 1, "one more read, after the first")

        // a list that cannot sync says so and reads nothing; the next one is not held by it.
        account.offline = true
        do { _ = try await account.rooms(); check(false, "offline did not throw") } catch is Offline {}
        account.offline = false
        check(world.counts().reads == 0, "no read offline")
        check(try await account.rooms()[0].version == 1, "a read after a failure")

        // a cancelled caller neither ends nor spoils the read that others share.
        let cancelled = Task { try await account.rooms() }
        cancelled.cancel()
        check(try await account.rooms()[0].version == 1, "a read beside a cancelled caller")
        _ = try await cancelled.value

        // signing out while a caller waits for the next read: that read never begins, and the caller
        // hears of a cancellation, not of an inbox without chats.
        let leaving = MatrixAccount(length: 0.3)
        let running = Task { try await leaving.rooms() }
        while leaving.world.begun == 0 { try await Task.sleep(nanoseconds: 1_000_000) }
        let queued = (0..<3).map { _ in Task { try await leaving.rooms() } }
        try await Task.sleep(nanoseconds: 100_000_000)
        leaving.signOut()
        for caller in queued + [running] {
            do { let rooms = try await caller.value; check(false, "\\(rooms.count) rooms after sign-out, \\(leaving.world.begun) reads") } catch is CancellationError {}
        }
        check(leaving.world.begun == 1, "a read began after sign-out")

        // a read that hangs on the server holds the next one a moment, not for good.
        let shared = SharedRead<Int>(patience: 0.1)
        let slow = Task { await shared.value { try? await Task.sleep(nanoseconds: 1_500_000_000); return 1 } }
        try await Task.sleep(nanoseconds: 50_000_000)
        let start = Date()
        check(await shared.value { 2 } == 2 && Date().timeIntervalSince(start) < 1, "a hanging read held the next one")
        check(await shared.value { 3 } == 3, "a read after the one that passed")
        check(await slow.value == 1, "the slow read still answers")
        check(await shared.value { 4 } == 4, "a read after the slow one ended")

        // many callers and changes at random times: every answer holds what was true at its asking.
        for length in [0, 0.002] {
            let account = MatrixAccount(length: length), world = account.world
            _ = world.counts()
            try await withThrowingTaskGroup(of: Void.self) { group in
                for caller in 0..<40 {
                    group.addTask {
                        for step in 0..<60 {
                            if (caller + step) % 3 == 0 { world.change() }
                            let asked = world.now
                            let answer = try await account.rooms()[0].version
                            check(answer >= asked, "an answer from before it was asked for")
                            if (caller * step) % 7 == 0 { try await Task.sleep(nanoseconds: UInt64((caller * 37 + step * 11) % 9) * 1_000_000) }
                        }
                    }
                }
                try await group.waitForAll()
            }
            let counts = world.counts()
            check(counts.most == 1 && counts.reads < 40 * 60 / 4, "\\(counts) for 2400 callers")
        }
        print("ok")
    }
}
`);
    const build = Bun.spawnSync(['swiftc', '-O', '-swift-version', '5', '-parse-as-library', fixture, join(core, 'SharedRead.swift'), '-o', binary]);
    if (build.exitCode !== 0) throw new Error(build.stderr.toString());
    const run = Bun.spawnSync([binary], { timeout: 50_000 });
    expect(run.stdout.toString() + run.stderr.toString()).toBe('ok\n');
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
}, 120_000);
