import { expect, test } from 'bun:test';
import { mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';

test('indexed message search retries a failed query and reuses a successful answer', () => {
  const matrix = readFileSync(join(import.meta.dir, '../apps/multiplexer/modules/apple/Matrix.swift'), 'utf8');
  const cache = matrix.match(/@MainActor private var indexedSearch:[\s\S]+?\n(?=    private var)/)?.[0];
  const search = matrix.match(/@MainActor private func indexedMessages\([\s\S]+?\n    }/)?.[0];
  expect(cache).toBeDefined();
  expect(search).toBeDefined();

  const directory = mkdtempSync(join(tmpdir(), 'mux-indexed-search-'));
  try {
    const source = join(directory, 'Check.swift');
    const binary = join(directory, 'check');
    writeFileSync(source, `
enum SearchKind { case images }
struct FoundMessage: Equatable {}
enum SearchFailure: Error { case unavailable }

@MainActor final class MatrixAccount {
    private(set) var attempts = 0
    func roomsForSearch() async throws -> [String] { [] }

    func searchMessages(_ query: String, using rooms: [String]) async throws -> (messages: [FoundMessage], links: [FoundMessage]) {
        attempts += 1
        if attempts == 1 { throw SearchFailure.unavailable }
        return ([FoundMessage()], [])
    }

    func searchMessages(kind: SearchKind, _ query: String, using rooms: [String]) async throws -> [FoundMessage] {
        try await searchMessages(query, using: rooms).messages
    }
}

@main @MainActor final class Check {
    ${cache}
    ${search}

    static func main() async throws {
        let check = Check(), account = MatrixAccount()
        do {
            _ = try await check.indexedMessages(account, visit: 2, query: "same query", kind: nil)
            fatalError("the first search must fail")
        } catch SearchFailure.unavailable {}
        let retried = try await check.indexedMessages(account, visit: 2, query: "same query", kind: nil)
        let reused = try await check.indexedMessages(account, visit: 2, query: "same query", kind: nil)
        precondition(retried.messages == [FoundMessage()] && reused.messages == retried.messages)
        precondition(account.attempts == 2)
    }
}
`);
    const compile = Bun.spawnSync(['swiftc', '-parse-as-library', '-module-cache-path', join(directory, 'modules'), source, '-o', binary]);
    expect(compile.exitCode, compile.stderr.toString()).toBe(0);
    const run = Bun.spawnSync([binary]);
    expect(run.exitCode, run.stderr.toString()).toBe(0);
  } finally {
    rmSync(directory, { recursive: true, force: true });
  }
}, 60_000);
