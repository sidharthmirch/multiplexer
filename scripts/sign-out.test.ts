import { expect, test } from 'bun:test';
import { mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join, resolve } from 'node:path';

const apple = resolve(import.meta.dir, '../apps/multiplexer/modules/apple');
function member(file: string, from: string) {
  const source = readFileSync(join(apple, file), 'utf8');
  const start = source.indexOf(from), end = source.indexOf('\n    }\n', start);
  if (start < 0 || end < 0) throw new Error('Missing Swift member ' + from);
  return source.slice(start, end + 7);
}
/** Compiles the Swift program and runs it: a failed precondition fails the test. */
function run(program: string) {
  const directory = mkdtempSync(join(tmpdir(), 'mux-sign-out-'));
  try {
    const fixture = join(directory, 'Fixture.swift'), binary = join(directory, 'check');
    writeFileSync(fixture, program.replaceAll('#if os(iOS)', '#if true'));
    const compile = Bun.spawnSync(['swiftc', '-parse-as-library', fixture, '-o', binary]);
    if (compile.exitCode !== 0) throw new Error(compile.stderr.toString());
    const check = Bun.spawnSync([binary, directory]);
    expect(check.exitCode, check.stderr.toString()).toBe(0);
  } finally { rmSync(directory, { recursive: true, force: true }); }
}

// the module's own signOut, on a stand-in account, Keychain and notification centre.
test('signing out clears delivered notifications and the badge, also without the server', () => {
  run(`
import Foundation
struct ExactNativeRefusal: Error { init(_ text: String) {} }
enum Problem: Error { case offline }
final class SessionKeychain {
    var value: String?
    func read() throws -> String? { value }
    func write(_ stored: String) throws { value = stored }
    func delete() throws { value = nil }
}
final class UNUserNotificationCenter {
    static let shared = UNUserNotificationCenter()
    static func current() -> UNUserNotificationCenter { shared }
    var delivered = ["Maya: a private line"], badge = 3
    func removeAllDeliveredNotifications() { delivered = [] }
    func setBadgeCount(_ count: Int) { badge = count }
}
enum ForegroundChat { static func show(_ chat: Int?, in center: UNUserNotificationCenter) {} }
enum ChatNotifications {
${member('ChatNotifications.swift', '    @MainActor static func clearAll()')}
}
struct MatrixAccount { let online: Bool; func signOut() async throws { if !online { throw Problem.offline } } }
struct Downloads { func reset() {} }
@MainActor final class Matrix {
    let keychain = SessionKeychain(), pending = SessionKeychain(), downloads = Downloads(), online: Bool
    let directory: URL, media: URL, files: URL
    var conversationRevision = 0, typing: Int?, shownThumbnails: [String: String] = [:], account: MatrixAccount?
    init(online: Bool, root: URL) {
        self.online = online
        (directory, media, files) = (root.appendingPathComponent("store"), root.appendingPathComponent("media"), root.appendingPathComponent("files"))
        keychain.value = "first"
    }
    func stored() throws -> (session: String, directory: URL)? { keychain.value.map { ($0, directory) } }
    func signedIn() async throws -> MatrixAccount { MatrixAccount(online: online) }
    func deletePusher(_ account: MatrixAccount, _ stored: String?) async {}
    func signOutPending() {}
${member('Matrix.swift', '    @MainActor private func signOut()').replace('private ', '')}
}
@main struct Check {
    @MainActor static func main() async throws {
        let root = URL(fileURLWithPath: CommandLine.arguments[1]), center = UNUserNotificationCenter.shared
        for online in [true, false] {
            (center.delivered, center.badge) = (["Maya: a private line"], 3)
            try await Matrix(online: online, root: root).signOut()
            precondition(center.delivered.isEmpty, "a signed-out account's notifications stayed")
            precondition(center.badge == 0, "a signed-out account's unread count stayed on the icon")
        }
    }
}
`);
}, 60_000);

// the sdk of an account signed out since can still save a refreshed token.
test('a session save only replaces the session of the same account and device', () => {
  run(`
import Foundation
struct SavedSession: Equatable { var userId: String; var deviceId: String; var accessToken: String }
struct StoredSession { var session: SavedSession }
struct SessionStorage { var load: () -> SavedSession?; var save: (SavedSession) -> Void }
final class SessionKeychain {
    var value: StoredSession?
    func read() throws -> StoredSession? { value }
    func write(_ stored: StoredSession) throws { value = stored }
}
struct Matrix {
    let keychain = SessionKeychain()
${member('Matrix.swift', '    private var sessionStorage').replace('private ', '')}
}
@main struct Check {
    static func main() {
        let matrix = Matrix(), save = matrix.sessionStorage.save
        matrix.keychain.value = StoredSession(session: SavedSession(userId: "@a", deviceId: "A", accessToken: "first"))
        save(SavedSession(userId: "@a", deviceId: "A", accessToken: "refreshed"))
        precondition(matrix.keychain.value?.session.accessToken == "refreshed", "a refreshed token was dropped")
        let next = SavedSession(userId: "@b", deviceId: "B", accessToken: "next")
        matrix.keychain.value = StoredSession(session: next)
        save(SavedSession(userId: "@a", deviceId: "A", accessToken: "late"))
        precondition(matrix.keychain.value?.session == next, "a late save replaced the next account's session")
        matrix.keychain.value?.session.userId = "@a"
        save(SavedSession(userId: "@a", deviceId: "A", accessToken: "late"))
        precondition(matrix.keychain.value?.session.accessToken == "next", "a late save replaced the same account's newer device")
    }
}
`);
}, 60_000);
