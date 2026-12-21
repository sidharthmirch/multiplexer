import { expect, test } from 'bun:test';
import { execFileSync } from 'node:child_process';
import { mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';

const core = join(import.meta.dir, '../matrix-core/Sources/MatrixCore');
const source = readFileSync(join(core, 'MatrixAccount.swift'), 'utf8');
function slice(from: string, to: string) {
  const start = source.indexOf(from);
  const end = source.indexOf(to, start);
  if (start < 0 || end < 0) throw new Error(`Missing Swift slice from ${from} to ${to}`);
  return source.slice(start, end);
}

test('a full chat converts once per settled opening plus the unread lookup', () => {
  const dir = mkdtempSync(join(tmpdir(), 'mux-opening-'));
  try {
    const fixture = join(dir, 'Fixture.swift');
    const binary = join(dir, 'check');
    writeFileSync(fixture, `
import Foundation
${readFileSync(join(core, 'RoomKinds.swift'), 'utf8').split('extension MatrixAccount')[0]}
public struct RoomSummary {}
public struct Message: Sendable, WindowRow {
    let id: String
    public var windowId: String { id }
    public var windowBytes: Int { MessageWindow.bytes(texts: [id]) }
}
struct Timeline {
    func fetchDetailsForEvent(eventId: String) async throws {}
}
struct TaskHandle {}
final class TimelineItems {
    var since = 0, resetCount = 0, reads = 0, snapshots = 0
    let names = 0, reachesCut = false
    var rows = (1...21).map { Message(id: String($0)) }
    func newestForPreview() -> Message? { rows.last }
    func missingQuotes() -> [String] { [] }
    func messages() -> [Message] { reads += 1; return rows }
    func snapshot() -> (messages: [Message], resets: Int, reachesCut: Bool) {
        snapshots += 1
        return (rows, resetCount, reachesCut)
    }
    func report() {
        print(reads, snapshots)
        reads = 0
        snapshots = 0
    }
}
${slice('final class LiveTimeline:', '    /// Pages back until the timeline holds at least')}
    func pageBack(until: Int, quiet: TimeInterval) async throws { fatalError("already full") }
}
public final class MatrixAccount: @unchecked Sendable {
    let roomKinds = RoomKinds(file: nil)
    func openingFeatures(roomId: String) async -> BridgedChat? { nil }
    let items = TimelineItems()
    var ready: LiveTimeline?
    var unread = false, revealOlder = false
    enum Change { case room(String) }
    func notify(_ change: Change) {}
    struct Marks { let cleared = [String: Int]() }
    func chatMarks() async -> Marks { Marks() }
    func lookUpNames(_ room: String, _ names: Int) {}
    func liveTimeline(_ roomId: String, limit: Int, timeout: TimeInterval) async throws -> LiveTimeline {
        if let ready { return ready }
        let live = LiveTimeline(timeline: Timeline(), items: items, handle: TaskHandle())
        ${slice('let opened = Date()\n        while items.', '// from here on, a change is news')}
        ready = live
        ${slice('live.startFill(to: limit)', 'return live')}
        return live
    }
    // Like firstUnread, check the visible messages only when the room has unread messages.
    func firstUnread(roomId: String, pageBack: Bool = true, timeout: TimeInterval) async throws -> String? {
        guard unread, let live = ready else { return nil }
        if revealOlder {
            live.show(last: 21)
            return live.shown(limit: 20).first?.id
        }
        return live.shown(limit: 20).last?.id
    }
    ${slice('public func messages(roomId:', '/// Set by the tests')}
    ${slice('public func isAtStart(', '/// Puts a text message')}
}
@main struct Check {
    static func main() async throws {
        let account = MatrixAccount()
        for pass in 0...2 {
            account.unread = pass == 2
            account.items.rows[20] = Message(id: "latest-" + String(pass))
            let result = try await account.opening(roomId: "room", limit: 20)
            precondition(!result.settling && !result.atStart && result.messages.count == 20)
            precondition(result.messages.last?.id == account.items.rows.last?.id)
            precondition(result.firstUnread == (account.unread ? result.messages.last?.id : nil))
            account.items.report()
        }
        // An unread lookup can move firstShown. The final page must include that change.
        account.revealOlder = true
        let older = try await account.opening(roomId: "room", limit: 20)
        precondition(older.firstUnread == "1" && older.messages.first?.id == "1")
    }
}
`);
    execFileSync('swiftc', ['-D', 'MATRIX_CORE_PURE_TESTS', fixture, join(core, 'ChatOpening.swift'), join(core, 'MessageWindow.swift'), '-o', binary]);
    const counts = execFileSync(binary, { encoding: 'utf8', timeout: 5000 }).trim().split('\n');
    // messages() and snapshot() calls, separately, for first, settled and unread opens.
    expect(counts).toEqual(['2 1', '0 1', '1 1']);
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
}, 60000);
