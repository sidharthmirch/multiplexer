import { expect, test } from 'bun:test';
import { mkdtempSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join, resolve } from 'node:path';

// runs the app's actual ThreadWarming.swift against timelines whose waits the fixture holds.
test('native warming keeps each chat once, yields to screens and closes what left the list', () => {
  const root = resolve(import.meta.dir, '..');
  const directory = mkdtempSync(join(tmpdir(), 'mux-thread-warming-'));
  try {
    writeFileSync(join(directory, 'Fixture.swift'), `
import Foundation

@MainActor final class Account {
    let warming = ThreadWarming()
    var asked: [String] = [], disk: [String: String] = [:], open: Set<String> = [], unread: Set<String> = [], offline: Set<String> = []
    var closed: [String] = []
    var held: Set<String> = [], gates: [String: CheckedContinuation<Void, Never>] = [:]
    var restore: CheckedContinuation<Void, Never>?, holdsRestore = false

    func load(_ room: String) async throws -> String? {
        asked.append(room)
        open.insert(room)
        if held.contains(room) { await withCheckedContinuation { gates[room] = $0 } }
        if offline.contains(room) { open.remove(room); throw URLError(.notConnectedToInternet) }
        return unread.contains(room) ? nil : "warm " + room
    }
    func warm(_ rooms: String...) async {
        try! await warming.warm(rooms) {
            if holdsRestore { await withCheckedContinuation { restore = $0 } }
            return ThreadWarming.Source(isKept: { room in await Task.yield(); return self.disk[room] != nil },
                isOpen: { self.open.contains($0) }, load: { try await self.load($0) }, keep: { self.disk[$0] = $1 },
                close: { self.closed.append($0); self.open.remove($0) })
        }
    }
    func start(_ rooms: String...) -> Task<Void, Never> {
        Task { switch rooms.count { case 1: await self.warm(rooms[0]); default: await self.warm(rooms[0], rooms[1]) } }
    }
    func waits(on room: String) async { while gates[room] == nil { await Task.yield() } }
    func release(_ room: String) { held.remove(room); gates.removeValue(forKey: room)!.resume() }
}
func same<T: Equatable>(_ a: T, _ b: T, line: UInt = #line) { precondition(a == b, "\\(a) is not \\(b)", line: line) }

@main struct Regression {
    @MainActor static func main() async {
        // one failure stops nothing, and a new order asks only for what is not ready yet. An unread chat
        // keeps no copy, but its open timeline is ready.
        let list = Account()
        list.offline = ["broken"]; list.unread = ["unread"]
        await list.warm("a", "broken", "unread", "b")
        same(list.asked, ["a", "broken", "unread", "b"])
        same(list.disk.keys.sorted(), ["a", "b"])
        await list.warm("b", "unread", "a", "broken", "c")
        same(list.asked, ["a", "broken", "unread", "b", "broken", "c"])

        // leaving the list for a chat closes nothing; a chat a screen used keeps its timeline.
        await list.warm()
        same(list.closed, [])
        list.warming.use("unread")
        await list.warm("c", "d")
        same(list.closed.sorted(), ["a", "b"])
        same(list.open, ["unread", "c", "d"])
        // however many chats pass through the list, only the list's own stay open.
        for i in 0..<200 { await list.warm("r\\(i)", "r\\(i + 1)") }
        same(list.open, ["unread", "r199", "r200"])

        // a newer list, or none, stops the older after the chat it waits for, whose answer is kept.
        for empty in [false, true] {
            let stopped = Account()
            stopped.held = ["a"]
            let older = stopped.start("a", "b")
            await stopped.waits(on: "a")
            if empty { await stopped.warm() } else { await stopped.warm("a", "c") }
            stopped.release("a")
            await older.value
            same(stopped.asked, empty ? ["a"] : ["a", "c"])
            same(stopped.disk["a"], "warm a")
        }

        // an older list whose account is still being restored does not outlive a newer one.
        let restoring = Account()
        restoring.holdsRestore = true
        let early = restoring.start("old")
        while restoring.restore == nil { await Task.yield() }
        restoring.holdsRestore = false
        await restoring.warm("new")
        restoring.restore!.resume()
        await early.value
        same(restoring.asked, ["new"])

        // a screen that asks while warming waits has the newer answer, and the timeline.
        let race = Account()
        race.held = ["a"]
        let warmingA = race.start("a")
        await race.waits(on: "a")
        race.warming.use("a")
        race.disk["a"] = "screen a"
        race.release("a")
        await warmingA.value
        same(race.disk["a"], "screen a")
        await race.warm("z")
        same(race.closed, [])
        // a chat its screens are loading is left alone until the last of them has its answer.
        race.warming.asked("b"); race.warming.asked("b"); race.warming.answered("b")
        await race.warm("b")
        same(race.asked, ["a", "z"])
        race.warming.answered("b")
        await race.warm("b")
        same(race.asked, ["a", "z", "b"])

        // sign-out keeps nothing of what was under way, and closes nothing in the next session.
        let session = Account()
        session.held = ["a"]
        let last = session.start("a", "b")
        await session.waits(on: "a")
        session.warming.end()
        session.release("a")
        await last.value
        same(session.asked, ["a"])
        same(session.disk, [:])
        session.open = []
        await session.warm("a")
        same(session.asked, ["a", "a"])
        same(session.closed, [])
    }
}
`);
    const binary = join(directory, 'regression');
    const compile = Bun.spawnSync(['xcrun', 'swiftc', '-parse-as-library',
      join(root, 'apps/multiplexer/modules/apple/ThreadWarming.swift'), join(directory, 'Fixture.swift'), '-o', binary]);
    expect(compile.stderr.toString()).toBe('');
    expect(compile.exitCode).toBe(0);
    const run = Bun.spawnSync([binary], { timeout: 20_000 });
    expect(run.stderr.toString().split('\n')[0]).toBe('');
    expect(run.exitCode).toBe(0);
  } finally { rmSync(directory, { recursive: true, force: true }); }
}, 60_000);
