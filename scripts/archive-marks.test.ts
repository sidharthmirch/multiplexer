import { expect, test } from 'bun:test';
import { mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';

const source = (name: string) => readFileSync(join(import.meta.dir, '../matrix-core/Sources/MatrixCore', name + '.swift'), 'utf8');
function between(text: string, from: string, to: string): string {
  const start = text.indexOf(from), end = text.indexOf(to, start);
  if (start < 0 || end < 0) throw new Error('Missing Swift section ' + from);
  return text.slice(start, end);
}

// an edit moves a chat's latest event time forward until the message behind it is looked up.
test('an edit whose lookup has not answered drops no archive or delete mark', () => {
  const directory = mkdtempSync(join(tmpdir(), 'mux-marks-'));
  try {
    const fixture = join(directory, 'Fixture.swift');
    // the lines of the account's room read that time a chat whose latest event is not yet looked up.
    const timing = between(source('MatrixAccount'), 'let request = NewestMessages.Request(id: summary.id, raw: timestamp)', 'unknown.append(request)');
    writeFileSync(fixture, `
import Foundation
public struct MergedRoom: Equatable, Sendable {}
${source('RoomSummary')}
${source('NewestMessages').split('extension MatrixAccount')[0]}
${between(source('ChatActions'), 'extension RoomSummary {\n    /// Archived until', '#if !MATRIX_CORE_PURE_TESTS')}
func read(_ newestMessages: NewestMessages, at timestamp: UInt64) -> RoomSummary {
    var summary = RoomSummary(id: "!a", name: "", isDirect: true, lastMessage: "edited", lastSenderName: "", lastIsOwn: false, lastTimestamp: timestamp)
    ${timing}
    return summary
}
@main struct Check {
    static func main() async {
        let marks = ChatMarks(archived: ["!a": 100], hidden: ["!a": 100])
        func kept(_ room: RoomSummary) -> Bool {
            var after = marks
            after.dropReturned([room])
            var shown = [room]
            return !marks.apply(to: &shown) && after == marks
        }
        // nothing looked up yet, and a lookup that failed.
        let cold = NewestMessages(file: nil)
        precondition(kept(read(cold, at: 200)), "an edit's time dropped the mark")
        await withCheckedContinuation { done in
            cold.ask([.init(id: "!a", raw: 200)], fetch: { _ in nil }, done: {})
            Task { try? await Task.sleep(nanoseconds: 200_000_000); done.resume() }
        }
        precondition(kept(read(cold, at: 200)), "a failed lookup dropped the mark")
        // the lookup answers with a message newer than the mark: the chat came back, and its mark goes.
        let answered = NewestMessages(file: nil)
        await withCheckedContinuation { done in
            answered.ask([.init(id: "!a", raw: 200)],
                         fetch: { _ in .init(eventId: "e", timestamp: 150, sender: "s", senderName: "s", isOwn: false, preview: "new") },
                         done: { done.resume() })
        }
        // a further edit holds that time, which is the message's own.
        var after = marks
        let held = read(answered, at: 300)
        after.dropReturned([held])
        precondition(held.lastTimestamp == 150 && after.archived.isEmpty && after.hidden.isEmpty, "a returned chat kept its mark")
    }
}
`);
    const binary = join(directory, 'check');
    const compile = Bun.spawnSync(['swiftc', '-parse-as-library', '-D', 'MATRIX_CORE_PURE_TESTS', fixture, '-o', binary]);
    if (compile.exitCode !== 0) throw new Error(compile.stderr.toString());
    const run = Bun.spawnSync([binary], { timeout: 20_000 });
    expect(run.exitCode, run.stderr.toString()).toBe(0);
  } finally { rmSync(directory, { recursive: true, force: true }); }
}, 60_000);
