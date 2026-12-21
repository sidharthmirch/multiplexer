import { expect, test } from 'bun:test';
import { mkdtempSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';

function checkSwift(sources: string[], code: string) {
  const scratch = mkdtempSync(join(tmpdir(), 'mux-pictures-'));
  try {
    const fixture = join(scratch, 'Fixture.swift');
    writeFileSync(fixture, code);
    const exe = join(scratch, 'check');
    const files = sources.map(name => join(import.meta.dir, '../apps/multiplexer/modules/apple', name + '.swift'));
    for (const cmd of [['swiftc', ...files, fixture, '-o', exe], [exe]]) {
      const result = Bun.spawnSync(cmd, { stderr: 'pipe' });
      expect(result.exitCode, result.stderr.toString()).toBe(0);
    }
  } finally {
    rmSync(scratch, { recursive: true, force: true });
  }
}

test('a picture that arrives wakes every waiter of its one fetch', () => {
  checkSwift(['FileFetches'], `import Foundation
@main struct Check {
    @MainActor static func main() async throws {
        let fetches = FileFetches()
        var count = 0, woken: [Set<String>] = []
        var release: CheckedContinuation<Void, Never>?
        func ask(_ topic: String) {
            fetches.ask("avatar", topic: topic, fetch: { @MainActor in
                count += 1
                await withCheckedContinuation { release = $0 }
            }, arrived: { woken.append($0) })
        }
        // both wait while the one fetch is on its way, and a repeat adds nothing.
        ask("rooms/pictures")
        while release == nil { await Task.yield() }
        ask("search")
        ask("rooms/pictures")
        precondition(count == 1 && woken.isEmpty)
        release!.resume()
        while woken.isEmpty { await Task.yield() }
        precondition(count == 1 && woken == [["rooms/pictures", "search"]])

        // a failed fetch wakes nobody and is not tried again until its failure is forgotten.
        var attempts = 0
        func fail() async throws {
            fetches.ask("missing", topic: "search", fetch: { @MainActor in
                attempts += 1
                throw CocoaError(.fileNoSuchFile)
            }, arrived: { woken.append($0) })
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        try await fail()
        try await fail()
        precondition(attempts == 1 && woken.count == 1)
        fetches.forgetFailures()
        try await fail()
        precondition(attempts == 2 && woken.count == 1)

        let topics: Set = ["rooms", "rooms/pictures", "info:!room/members", "info:!room/media", "info:!room"]
        precondition(FileFetches.uncovered(topics).sorted() == ["info:!room", "rooms"])
        precondition(FileFetches.uncovered(["rooms/pictures"]) == ["rooms/pictures"])
    }
}
`);
}, 60_000);
