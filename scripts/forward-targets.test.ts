import { expect, test } from 'bun:test';
import { mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join, resolve } from 'node:path';

// compile the app's actual message actions against a stub account: no sdk or network.
test('a forward one chat refuses still goes to the others and names only the refused one', () => {
  const source = readFileSync(resolve(import.meta.dir, '../apps/multiplexer/modules/apple/Matrix.swift'), 'utf8');
  const start = source.indexOf('    /// Edits or deletes your own message');
  const end = source.indexOf('    /// A chat as app.ts takes it', start);
  expect(start).toBeGreaterThan(-1);
  expect(end).toBeGreaterThan(start);
  const directory = mkdtempSync(join(tmpdir(), 'mux-forward-'));
  try {
    writeFileSync(join(directory, 'Regression.swift'), `
struct ExactNativeRefusal: Error { let message: String; init(_ message: String) { self.message = message } }
struct Refused: Error {}
@MainActor final class MatrixAccount {
    var sent: [String] = []
    func forward(roomId: String, messageId: String, to target: String) async throws {
        if target == "!refuses" { throw Refused() }
        sent.append(target)
    }
    func edit(roomId: String, messageId: String, text: String) async throws {}
    func delete(roomId: String, messageId: String) async throws {}
    func resetFrequentEmojis() async throws {}
}
@MainActor final class Matrix {
    let account = MatrixAccount()
    func signedIn() async throws -> MatrixAccount { account }
    func sendsReadReceipts(_ account: MatrixAccount) throws -> Bool { true }
    func forward(to targets: [String]) async throws {
        try await messageAction(["op": "forward", "roomId": "!a", "messageId": "$m", "to": targets])
    }
${source.slice(start, end)}}
@main struct Regression {
    @MainActor static func main() async throws {
        let refused = Matrix()
        do {
            try await refused.forward(to: ["!b", "!refuses", "!c"])
            fatalError("the refusal was lost")
        } catch let error as ExactNativeRefusal {
            precondition(error.message.contains("!refuses"), error.message)
            precondition(!error.message.contains("!b") && !error.message.contains("!c"), error.message)
        } catch {}
        precondition(refused.account.sent == ["!b", "!c"], "sent only to \\(refused.account.sent)")
        let accepted = Matrix()
        try await accepted.forward(to: ["!b", "!c"])
        precondition(accepted.account.sent == ["!b", "!c"])
        print("ok")
    }
}
`);
    const binary = join(directory, 'regression');
    const built = Bun.spawnSync(['xcrun', 'swiftc', '-swift-version', '6', '-parse-as-library',
      join(directory, 'Regression.swift'), '-o', binary]);
    expect(built.stderr.toString()).not.toContain('error:');
    expect(built.exitCode).toBe(0);
    const run = Bun.spawnSync([binary]);
    expect(run.stderr.toString()).toBe('');
    expect(run.stdout.toString()).toBe('ok\n');
  } finally {
    rmSync(directory, { recursive: true, force: true });
  }
}, 60_000);
