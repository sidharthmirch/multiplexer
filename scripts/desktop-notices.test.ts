import { expect, test } from 'bun:test';
import { mkdtempSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join, resolve } from 'node:path';

// runs the app's actual DesktopNotices.swift; its requests pass through JSON, as Exact's do.
test('native marks tell each message as new once, across asks, accounts and late snapshots', () => {
  const root = resolve(import.meta.dir, '..');
  const directory = mkdtempSync(join(tmpdir(), 'mux-desktop-notices-'));
  try {
    writeFileSync(join(directory, 'Fixture.swift'), `
import Foundation

let now = 1_800_000_000_000.0
extension DesktopNotices {
    /// The rooms whose message is new, or nil at the account's startup; mentions seen before, by room.
    func ask(_ user: String, _ rooms: [(String, Double, Int)]) -> (new: [String]?, mentions: [Int]) {
        let data = try! JSONSerialization.data(withJSONObject: rooms.map { ["id": $0.0, "time": now + $0.1, "mentions": $0.2] })
        let answer = see(userId: user, now: now, rooms: try! JSONSerialization.jsonObject(with: data) as! [[String: Any]])
        precondition(JSONSerialization.isValidJSONObject(answer))
        let before = answer["rooms"] as! [[String: Any]]
        precondition(before.count == rooms.count)
        let new = zip(rooms, before).filter { now + $0.1 > $1["time"] as! Double }.map(\\.0.0)
        return (answer["startup"] as! Bool ? nil : new, before.map { $0["mentions"] as! Int })
    }
    func turn(_ user: String, enabled: Bool = true, granted: Bool = true) -> (Int, Int) {
        let turn = begin(userId: user, enabled: enabled, granted: granted)
        return (turn["revision"] as! Int, turn["delivery"] as! Int)
    }
}
func same<T: Equatable>(_ a: T, _ b: T, line: UInt = #line) { precondition(a == b, "\\(a) is not \\(b)", line: line) }

@main struct Regression {
    static func main() {
        let notices = DesktopNotices()
        same(notices.ask("me", [("a", -1000, 2)]).new, nil)
        // history that loads after startup is old; a room first seen with a later message is new.
        same(notices.ask("me", [("a", -1000, 2), ("old", -5, 0), ("b", 100, 0)]).new, ["b"])
        same(notices.ask("me", [("b", 100, 0), ("a", 100, 3)]).new, ["a"])
        same(notices.ask("me", [("a", 100, 0)]).mentions, [3])
        same(notices.ask("me", [("a", 100, 0)]).mentions, [0])
        // a room that left, or an older snapshot that comes late, replays nothing.
        same(notices.ask("me", []).new, [])
        same(notices.ask("me", [("a", 50, 0)]).new, [])
        same(notices.ask("me", [("a", 100, 0), ("b", 101, 0)]).new, ["b"])
        // another account, and the same one after a sign-out, start silent.
        same(notices.ask("other", [("a", 900, 0)]).new, nil)
        same(notices.ask("other", [("a", 901, 0)]).new, ["a"])
        _ = notices.turn("")
        same(notices.ask("other", [("a", 950, 0)]).new, nil)

        // each ask is the newest; only other settings or another account stop a delivery.
        let turns = DesktopNotices()
        let first = turns.turn("me"), again = turns.turn("me")
        precondition(again.0 > first.0 && again.1 == first.1)
        same(turns.current["revision"] as? Int, again.0)
        var last = again.1
        for change in [turns.turn("me", enabled: false), turns.turn("me", granted: false), turns.turn("other"), turns.turn("")] {
            precondition(change.1 > last)
            last = change.1
        }
        same(turns.current["delivery"] as? Int, last)
    }
}
`);
    const binary = join(directory, 'regression');
    const compile = Bun.spawnSync(['xcrun', 'swiftc', '-parse-as-library',
      join(root, 'apps/multiplexer/modules/apple/DesktopNotices.swift'), join(directory, 'Fixture.swift'), '-o', binary]);
    expect(compile.stderr.toString()).toBe('');
    expect(compile.exitCode).toBe(0);
    const run = Bun.spawnSync([binary], { timeout: 20_000 });
    expect(run.stderr.toString().split('\n')[0]).toBe('');
    expect(run.exitCode).toBe(0);
  } finally { rmSync(directory, { recursive: true, force: true }); }
}, 60_000);
