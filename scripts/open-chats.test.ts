import { expect, test } from 'bun:test';
import { execFileSync } from 'node:child_process';
import { mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';

const source = readFileSync(join(import.meta.dir, '../matrix-core/Sources/MatrixCore/MatrixAccount.swift'), 'utf8');
function slice(from: string, to: string) {
  const start = source.indexOf(from), end = source.indexOf(to, start);
  if (start < 0 || end < 0) throw new Error(`Missing Swift slice from ${from} to ${to}`);
  return source.slice(start, end);
}

test('a chat is opened once, is read without waiting, and is let go when it fails, is closed or signs out', () => {
  const dir = mkdtempSync(join(tmpdir(), 'mux-open-chats-'));
  try {
    const fixture = join(dir, 'Fixture.swift'), binary = join(dir, 'check');
    writeFileSync(fixture, `
import Foundation
struct Failed: Error {}
struct TaskHandle {}
struct Preview { let isDelivered = true }
final class Names { func membersLoaded() {} }
final class TimelineItems {
    var deliveries = 0, serviceMembers: Set<String> = [], since = 0
    var channelSenders: () -> Bool = { false }, onRefused: (Int, Int) -> Void = { _, _ in }, onChange: () -> Void = {}
    let names = Names()
    init(me: String) {}
    func newestForPreview() -> Preview? { Preview() }
}
final class Timeline {
    func abortSend(itemId: Int, target: Int) async throws {}
    func addListener(listener: TimelineItems) async -> TaskHandle { TaskHandle() }
    func fetchMembers() async {}
}
final class LiveTimeline: @unchecked Sendable {
    let timeline: Timeline, items: TimelineItems
    var statusHandle: TaskHandle?
    init(timeline: Timeline, items: TimelineItems, handle: TaskHandle) { (self.timeline, self.items) = (timeline, items) }
    func pageBack(until: Int, quiet: TimeInterval) async throws {}
    func show(last: Int) {}
    func startFill(to: Int, done: @escaping () -> Void) {}
}
enum RoomNetwork { static func channelSenders(serviceMembers: [String], isDirect: Bool, groupPortal: Bool) -> Bool { false } }
// one opening of the chat, which ends when the test says so.
final class Room: @unchecked Sendable {
    struct Info { let serviceMembers: [String] = [] }
    private let gate = AsyncStream.makeStream(of: Bool.self)
    func finish(_ opens: Bool) { gate.continuation.yield(opens) }
    func timeline() async throws -> Timeline {
        for await opens in gate.stream { if opens { return Timeline() } else { throw Failed() } }
        throw Failed()
    }
    func roomInfo() async throws -> Info { Info() }
    func isDirect() async -> Bool { false }
}
final class MatrixAccount: @unchecked Sendable {
    struct Client { func userId() throws -> String { "" } }
    struct Marks { let cleared = [String: Int]() }
    struct Kinds { enum Kind { case group }; func kind(_ id: String) -> Kind { .group } }
    enum Change { case room(String), rooms }
    let client = Client(), roomKinds = Kinds(), deliveries = 0
    private let lock = NSLock()
    private var made: [Room] = [], shown: [Bool] = []
    var changeHandler: Int?, infoStates = Info()
    struct Info { func forgetAll() {} }
    var roomEntries: Int?, roomOrder: Int?, syncStart: Int?, sync: Int?
    ${slice('/// One live timeline for each chat', 'private let roomsRead')}
    ${slice('public func closeMessages(', "/// A room's messages, oldest first")}
    ${slice('func closeOpenedForTests()', "/// The chat's live timeline to send in")}
    ${slice('private func openTimeline(', 'public func showLatest(')}
    func signOut() {
        ${slice('let sync = lock.withLock {', 'sync?.connection.cancel()')}
        _ = sync
    }
    func room(_ id: String, timeout: TimeInterval) async throws -> Room {
        let room = Room()
        lock.withLock { made.append(room) }
        return room
    }
    // the list is told of a kept delivery as the chat opens: it must find the chat ready.
    func notify(_ change: Change) { if case .rooms = change { let ready = readyTimeline("a") != nil; lock.withLock { shown.append(ready) } } }
    var toldReady: [Bool] { lock.withLock { shown } }
    func chatMarks() async -> Marks { Marks() }
    func watchDeliveries(_ room: Room, roomId: String) -> TaskHandle { TaskHandle() }
    func open() -> Task<LiveTimeline, Error> { Task { try await self.liveTimeline("a", limit: 20, timeout: 1) } }
    /// the chat's opening number \`n\`, once it runs.
    func opening(_ n: Int) async -> Room {
        while true {
            if let room = lock.withLock({ made.count >= n ? made[n - 1] : nil }) { return room }
            await Task.yield()
        }
    }
    var openings: Int { lock.withLock { made.count } }
}
func fails(_ task: Task<LiveTimeline, Error>) async -> Bool { do { _ = try await task.value; return false } catch { return true } }
@main struct Check {
    static func main() async throws {
        // two callers share one opening, and a reader has an answer at once: none until it ends.
        let account = MatrixAccount()
        let first = account.open(), room = await account.opening(1), second = account.open()
        precondition(account.readyTimeline("a") == nil && account.openRoomIds() == ["a"])
        try await Task.sleep(nanoseconds: 50_000_000)
        room.finish(true)
        let live = try await first.value, same = try await second.value, later = try await account.open().value
        precondition(live === same && live === later && account.readyTimeline("a") === live)
        precondition(account.openings == 1 && account.toldReady == [true])
        // closed, it is gone at once, and the next caller opens it anew.
        account.closeMessages(roomId: "a")
        precondition(account.readyTimeline("a") == nil && account.openRoomIds() == [])
        let again = account.open()
        await account.opening(2).finish(true)
        let anew = try await again.value
        precondition(anew !== live && account.readyTimeline("a") === anew)
        // so does a sign-out.
        account.signOut()
        precondition(account.readyTimeline("a") == nil && account.openRoomIds() == [])

        // both callers of an opening that fails hear of it, and the next one tries again.
        let flaky = MatrixAccount()
        let one = flaky.open(), failing = await flaky.opening(1), two = flaky.open()
        try await Task.sleep(nanoseconds: 50_000_000)
        failing.finish(false)
        let failures = [await fails(one), await fails(two)]
        precondition(failures == [true, true] && flaky.openings == 1)
        precondition(flaky.readyTimeline("a") == nil && flaky.openRoomIds() == [])
        let retried = flaky.open()
        await flaky.opening(2).finish(true)
        let opened = try await retried.value
        precondition(flaky.readyTimeline("a") === opened)

        // a chat closed while it opens and opened again: the old opening still answers its own caller.
        let quick = MatrixAccount()
        let old = quick.open(), slow = await quick.opening(1)
        quick.closeMessages(roomId: "a")
        let new = quick.open(), fresh = await quick.opening(2)
        slow.finish(true)
        let stale = try await old.value
        fresh.finish(true)
        let current = try await new.value, next = try await quick.open().value
        precondition(stale !== current && next === current && quick.readyTimeline("a") === current && quick.openings == 2)

        // an opening that ends after its chat was let go changes nothing for the ones after it.
        for (opens, signsOut) in [(true, false), (false, false), (true, true), (false, true)] {
            let account = MatrixAccount()
            let old = account.open(), slow = await account.opening(1)
            if signsOut { account.signOut() } else { account.closeMessages(roomId: "a") }
            var current: LiveTimeline?
            if !signsOut {
                let new = account.open()
                await account.opening(2).finish(true)
                current = try await new.value
            }
            slow.finish(opens)
            let failed = await fails(old)
            precondition(failed != opens && account.readyTimeline("a") === current)
            precondition(account.openRoomIds() == (signsOut ? [] : ["a"]))
        }
        print("ok")
    }
}
`);
    execFileSync('xcrun', ['swiftc', '-swift-version', '5', '-parse-as-library', fixture, '-o', binary], { stdio: 'pipe' });
    expect(execFileSync(binary, { encoding: 'utf8', timeout: 20_000 })).toBe('ok\n');
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
}, 120_000);
