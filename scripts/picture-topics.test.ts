import { expect, test } from 'bun:test';
import { mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';

// kept between runs: a new cache per run compiles the system modules again.
const moduleCache = join(tmpdir(), 'mux-swift-module-cache');

test('shared picture downloads wake all readers once and base changes cover their pictures', () => {
  const matrix = readFileSync(join(import.meta.dir, '../apps/multiplexer/modules/apple/Matrix.swift'), 'utf8');
  function method(signature: string) {
    const start = matrix.indexOf(signature);
    expect(start).toBeGreaterThan(-1);
    const end = matrix.indexOf('\n    }', start);
    expect(end).toBeGreaterThan(start);
    return matrix.slice(start, end + 6);
  }
  const line = (start: string) => matrix.split('\n').find(l => l.trim().startsWith(start))!.trim();
  const directory = mkdtempSync(join(tmpdir(), 'mux-picture-topics-'));
  try {
    const source = join(directory, 'Check.swift');
    const binary = join(directory, 'check');
    writeFileSync(source, String.raw`
import Foundation

struct MediaOrigin {}

@MainActor final class Check {
    let media = URL(fileURLWithPath: CommandLine.arguments[1])
    var pictureTasks: [String: Task<Void, Never>] = [:]
    var waiting: [String: Set<String>] = [:]
    ${line('private var failedDownloads')}
    var later: TimeInterval = 0
    var clock: () -> Date { { Date().addingTimeInterval(self.later) } }
    var changedTopics: Set<String> = []
    var emitted: [String] = []
    var context: Check { self }
    var downloads: Check { self }
    var saved: [String] = []
    func downloaded(_ file: URL, origin: MediaOrigin?) { saved.append(file.lastPathComponent) }
    func changed(_ topic: String) { emitted.append(topic) }

    ${method('@MainActor func cached(_ name: String, topic: String,')}
    ${method('private func changed(topic: String)')}

    static func run() async throws {
        let shared = Check(), failed = Check(), batch = Check()
        var fetches = 0
        let members = "info:!group:example.org/members"
        for topic in ["rooms/pictures", members, "rooms/pictures"] {
            _ = shared.cached("avatar", topic: topic) { fetches += 1 }
            _ = failed.cached("missing", topic: topic) { throw CocoaError(.fileNoSuchFile) }
        }
        for topic in ["rooms", "rooms/pictures", members, "info:!group:example.org"] {
            batch.changed(topic: topic)
        }
        try await Task.sleep(nanoseconds: 500_000_000)
        precondition(fetches == 1 && shared.waiting.isEmpty && shared.saved == ["avatar"])
        precondition(shared.emitted.sorted() == [members, "rooms/pictures"])
        precondition(failed.emitted.isEmpty && failed.saved.isEmpty && failed.waiting.isEmpty)
        precondition(batch.emitted.sorted() == ["info:!group:example.org", "rooms"])
        // a failed download rests for a while, then the next ask fetches it again.
        var retries = 0
        _ = failed.cached("missing", topic: members) { retries += 1 }
        try await Task.sleep(nanoseconds: 100_000_000)
        precondition(retries == 0, "asked again during the rest")
        failed.later = 61
        _ = failed.cached("missing", topic: members) { retries += 1 }
        try await Task.sleep(nanoseconds: 500_000_000)
        precondition(retries == 1, "never asked again after the rest")
        precondition(failed.saved == ["missing"] && failed.emitted == [members] && failed.failedDownloads.isEmpty)
    }
}

@main struct Main {
    static func main() async throws { try await Check.run() }
}
`);
    const compile = Bun.spawnSync(['swiftc', '-parse-as-library', '-module-cache-path', moduleCache, source, '-o', binary]);
    expect(compile.exitCode, compile.stderr.toString()).toBe(0);
    const run = Bun.spawnSync([binary, directory]);
    expect(run.exitCode, run.stderr.toString()).toBe(0);
  } finally {
    rmSync(directory, { recursive: true, force: true });
  }
}, 60_000);
