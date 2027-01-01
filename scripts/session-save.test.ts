import { expect, test } from 'bun:test';
import { mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';

const read = (path: string) => readFileSync(join(import.meta.dir, '..', path), 'utf8').replace(/\r\n/g, '\n');
/** From a line's start to the first line after it that is `end` at the same indentation. */
function block(source: string, from: string, end: string): string {
  const at = source.indexOf(from);
  if (at < 0) throw new Error('Missing Swift block ' + from);
  const start = source.lastIndexOf('\n', at) + 1, indent = source.slice(start, start + source.slice(start).search(/\S/));
  const stop = source.indexOf(`\n${indent}${end}\n`, at);
  if (stop < 0) throw new Error('Missing Swift block ' + from);
  return source.slice(start, stop + indent.length + end.length + 2);
}

// the module's Keychain item on stand-in storage, with MatrixCore's own save.
const keychainSource = read('matrix-core/Sources/MatrixCore/SessionKeychain.swift');
const keychain = () => `
import Foundation
struct SavedSession: Equatable {
    var userId: String; var deviceId: String; var accessToken: String
    var refreshToken: String?; var oauthData: String?
}
struct StoredSession {
    var session: SavedSession; var store: String; var searchKey: String? = nil; var storeLocation: Location? = nil
    var homeserverRevision: UUID?
    func usesSameRoute(as other: StoredSession) -> Bool { store == other.store && homeserverRevision == other.homeserverRevision }
}
enum Location { case data }
struct SessionStorage { var load: () -> SavedSession?; var save: (SavedSession) -> Void }
final class SessionKeychain {
    var value: StoredSession?
    func read() throws -> StoredSession? { value }
    func write(_ stored: StoredSession) throws { value = stored }
    func update(_ change: (inout StoredSession) throws -> Bool) throws -> Bool {
        guard var current = value, try change(&current) else { return false }
        value = current
        return true
    }
${block(keychainSource, 'public func save(_ session', '}')}
${block(keychainSource, 'func storage(store:', '}')}
}
`;

// an account signed out since must not replace the next one's session, nor bring its own back.
const lateSaves = `
        func saved(_ user: String, _ device: String, _ token: String) -> SavedSession {
            SavedSession(userId: user, deviceId: device, accessToken: token)
        }
        item.value = StoredSession(session: saved("@a", "A", "first"), store: "one")
        storage.save(saved("@a", "A", "refreshed"))
        precondition(item.value?.session.accessToken == "refreshed", "a refreshed token was dropped")
        for next in [saved("@b", "B", "next"), saved("@a", "B", "next"), saved("@b", "A", "next")] {
            item.value = StoredSession(session: next, store: "two")
            storage.save(saved("@a", "A", "late"))
            precondition(item.value?.session == next, "a late save replaced another session")
        }
        item.value = nil
        storage.save(saved("@a", "A", "late"))
        precondition(item.value == nil, "a late save brought a signed-out session back")
`;

function run(program: string, input = '') {
  const directory = mkdtempSync(join(tmpdir(), 'mux-session-save-'));
  try {
    const fixture = join(directory, 'Fixture.swift'), binary = join(directory, 'check');
    writeFileSync(fixture, program);
    const compile = Bun.spawnSync(['swiftc', '-parse-as-library', fixture, '-o', binary]);
    if (compile.exitCode !== 0) throw new Error(compile.stderr.toString());
    const check = Bun.spawnSync([binary], { stdin: Buffer.from(input) });
    expect(check.exitCode, check.stderr.toString()).toBe(0);
  } finally { rmSync(directory, { recursive: true, force: true }); }
}

test('the notification extension saves a token only over its own store and route revision', () => {
  run(`${keychain()}
@main struct Check {
    static func main() {
        let item = SessionKeychain()
        let storage = item.storage(store: "one", revision: nil)
${lateSaves}
        let moved = saved("@a", "A", "other-route-token")
        item.value = StoredSession(session: moved, store: "one", homeserverRevision: UUID())
        storage.save(saved("@a", "A", "late-old-route-token"))
        precondition(item.value?.session == moved && storage.load() == nil, "an old client reused a moved session")
    }
}
`);
}, 60_000);

// each mx command is a new sync that ends with its answer: with the newest chats only, an older one is never found.
test('mx waits for more than the newest chats', () => {
  run(`${keychain()}
struct Failure: Error { init(_ text: String) {} }
enum Place {
    static let keychain = SessionKeychain()
    static func store(_ name: String) -> URL { FileManager.default.temporaryDirectory }
}
final class MatrixAccount {
    var waits = false
    static func restore(_ saved: SavedSession, storeDirectory: URL, searchIndexKey: String?, sessionStorage: SessionStorage) async throws -> MatrixAccount { MatrixAccount() }
    func waitForMoreChats() { waits = true }
}
let sessionStorage = SessionStorage(load: { nil }, save: { _ in })
${block(read('cli/Sources/mx/main.swift'), 'func signedIn()', '}')}
@main struct Check {
    static func main() async throws {
        Place.keychain.value = StoredSession(session: SavedSession(userId: "@a", deviceId: "A", accessToken: "t"), store: "one")
        let (account, _) = try await signedIn()
        precondition(account.waits, "mx answers with the newest chats only")
    }
}
`);
}, 60_000);

test('mx keeps its first sign-in, then saves a token only over that session', () => {
  const main = read('cli/Sources/mx/main.swift');
  run(`${keychain()}
struct Failure: Error { init(_ text: String) {} }
let usage = ""
enum SearchIndex { static func newKey() -> String { "key" } }
enum Place {
    static let keychain = SessionKeychain()
    static func store(_ name: String) -> URL { URL(fileURLWithPath: "/nonexistent/" + name) }
}
struct MatrixAccount {
    static func signIn(homeserver: String, user: String, password: String, deviceName: String, storeDirectory: URL,
                       searchIndexKey: String, sessionStorage: SessionStorage) async throws -> MatrixAccount {
        let account = MatrixAccount()
        // the sdk saves while it signs in, before anything is kept.
        sessionStorage.save(try account.savedSession())
        return account
    }
    func savedSession() throws -> SavedSession { SavedSession(userId: "@a", deviceId: "A", accessToken: "signed-in") }
    func signOut() async throws {}
}
${block(main, 'let sessionStorage = SessionStorage(', '})')}
${block(main, 'func login(', '}')}
@main struct Check {
    static func main() async throws {
        try await login(["@a:example.invalid", "--password-stdin"])
        let item = Place.keychain, storage = sessionStorage
        precondition(item.value?.session.accessToken == "signed-in", "a first sign-in kept nothing")
${lateSaves}
    }
}
`, 'password\n');
}, 60_000);
