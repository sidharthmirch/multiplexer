import { expect, test } from 'bun:test';
import { mkdtempSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join, resolve } from 'node:path';

// runs the app's actual ScreenVisits.swift, which outlives the JS realms that ask it.
test('native visits go to the newest messages once each and know a chat\'s newest load', () => {
  const directory = mkdtempSync(join(tmpdir(), 'mux-screen-visits-'));
  try {
    writeFileSync(join(directory, 'Fixture.swift'), `
import Foundation

@main struct Regression {
    @MainActor static func main() {
        let visits = ScreenVisits()
        // a chat stays one visit until its screen shows another chat, or none.
        let first = visits.show("a", on: "thread")
        precondition(first.opening && !visits.show("a", on: "thread").opening)
        precondition(visits.show("a", on: "thread").visit == first.visit)

        // two loads at once both ask for the newest messages, and only the first goes there; an ask that
        // failed took nothing, so the next load asks again.
        let one = visits.load("a", on: "thread", visit: first.visit), two = visits.load("a", on: "thread", visit: first.visit)
        precondition(one.latest && two.latest)
        precondition(!visits.isNewest(one.load, of: "a") && visits.isNewest(two.load, of: "a"))
        precondition(visits.takeLatest(first.visit) && !visits.takeLatest(first.visit))
        precondition(!visits.load("a", on: "thread", visit: first.visit).latest)
        // the reader's own ask always goes there.
        precondition(visits.takeLatest(nil) && visits.takeLatest(nil))

        // a preview of the chat on screen keeps the reader's place, also once that chat has closed.
        let peek = visits.show("a", on: "peek")
        precondition(peek.opening && !visits.load("a", on: "peek", visit: peek.visit).latest)
        precondition(visits.show("", on: "thread") == (0, false))
        precondition(!visits.isShown(first.visit, on: "thread") && visits.isShown(peek.visit, on: "peek"))
        precondition(!visits.load("a", on: "peek", visit: peek.visit).latest)
        // a preview of another chat goes to its newest.
        let other = visits.show("b", on: "peek")
        precondition(visits.load("b", on: "peek", visit: other.visit).latest)

        // a, b and a again quickly: the last is a visit of its own, and the loads of a room are its own.
        let a = visits.show("a", on: "thread"), load = visits.load("a", on: "thread", visit: a.visit)
        let b = visits.show("b", on: "thread")
        _ = visits.load("b", on: "thread", visit: b.visit)
        let again = visits.show("a", on: "thread")
        precondition(again.opening && again.visit != a.visit && !visits.isShown(a.visit, on: "thread"))
        precondition(visits.isNewest(load.load, of: "a"))
        precondition(visits.takeLatest(again.visit))

        // the chat list's saved copy shows once a session.
        precondition(visits.showInbox() && !visits.showInbox())

        // another session opens its chats anew, and no load of the old one is its newest.
        let old = visits.load("a", on: "thread", visit: again.visit)
        visits.end()
        precondition(visits.showInbox() && !visits.showInbox())
        let new = visits.show("a", on: "thread")
        precondition(new.opening && !visits.isNewest(old.load, of: "a"))
        let live = visits.load("a", on: "thread", visit: new.visit)
        precondition(live.latest && live.load != old.load && !visits.isNewest(old.load, of: "a"))
    }
}
`);
    const binary = join(directory, 'check');
    const compile = Bun.spawnSync(['swiftc', '-swift-version', '5', '-parse-as-library', join(directory, 'Fixture.swift'),
      resolve(import.meta.dir, '../apps/multiplexer/modules/apple/ScreenVisits.swift'), '-o', binary]);
    if (compile.exitCode !== 0) throw new Error(compile.stderr.toString());
    const run = Bun.spawnSync([binary]);
    expect(run.exitCode, run.stderr.toString()).toBe(0);
  } finally { rmSync(directory, { recursive: true, force: true }); }
}, 60_000);
