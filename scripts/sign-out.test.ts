import { expect, test } from 'bun:test';
import { mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join, resolve } from 'node:path';

// the module's own signOut, on a stand-in account, Keychain and notification centre.
test('signing out leaves nothing of the account on the phone, also without the server', () => {
  const root = resolve(import.meta.dir, '..');
  function member(file: string, from: string) {
    const source = readFileSync(join(root, 'apps/multiplexer/modules/apple', file), 'utf8');
    const start = source.indexOf(from), end = source.indexOf('\n    }\n', start);
    if (start < 0 || end < 0) throw new Error('Missing Swift member ' + from);
    return source.slice(start, end + 7);
  }
  const directory = mkdtempSync(join(tmpdir(), 'mux-sign-out-'));
  try {
    const fixture = join(directory, 'Fixture.swift');
    writeFileSync(fixture, `
import Foundation
struct StoredSession: Equatable { var name: String }
struct ExactNativeRefusal: Error { init(_ text: String) {} }
enum Problem: Error { case offline }
final class SessionKeychain {
    var value: StoredSession?
    func read() throws -> StoredSession? { value }
    func write(_ stored: StoredSession) throws { value = stored }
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
final class MatrixAccount { let online: Bool; init(_ online: Bool) { self.online = online }
    func signOut() async throws { if !online { throw Problem.offline } } }
final class ThreadWarming { var ended = false; func end() { ended = true } }
final class ScreenVisits { var ended = false; func end() { ended = true } }
@MainActor final class Matrix {
    let warming = ThreadWarming(), visits = ScreenVisits()
    let keychain = SessionKeychain(), pending = SessionKeychain(), online: Bool
    let directory: URL, media: URL, files: URL
    var available = true, conversationRevision = 0, typing: Int?, shownThumbnails = ["a": "b"]
    var indexedSearch: (task: Task<Void, Never>?, visit: Int)?
    var searches: [String: (visit: Int, cancel: () -> Void)] = [:]
    var account: Task<MatrixAccount, Error>?
    init(online: Bool, root: URL) throws {
        self.online = online
        (directory, media, files) = (root.appendingPathComponent("store"), root.appendingPathComponent("media"), root.appendingPathComponent("files"))
        for folder in [directory, media, files] { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
        keychain.value = StoredSession(name: "first")
        UNUserNotificationCenter.shared.delivered = ["Maya: a private line"]
        UNUserNotificationCenter.shared.badge = 3
    }
    func stored() throws -> (session: StoredSession, directory: URL)? { available ? keychain.value.map { ($0, directory) } : nil }
    func signedIn() async throws -> MatrixAccount { MatrixAccount(online) }
    func deletePusher(_ account: MatrixAccount, _ stored: StoredSession?) async {}
    func signOutPending() {}
${member('Matrix.swift', '    @MainActor private func signOut()').replace('private ', '')}
}
@main struct Check {
    @MainActor static func main() async throws {
        let root = URL(fileURLWithPath: CommandLine.arguments[1]), center = UNUserNotificationCenter.shared
        for online in [true, false] {
            let matrix = try Matrix(online: online, root: root)
            var stopped = false
            matrix.searches["people"] = (1, { stopped = true })
            try await matrix.signOut()
            precondition(stopped && matrix.searches.isEmpty, "a signed-out account's search ran on")
            precondition(matrix.warming.ended, "a signed-out account's chats went on warming")
            precondition(matrix.visits.ended, "a signed-out account's screens stayed open")
            precondition(center.delivered.isEmpty, "a signed-out account's notifications stayed")
            precondition(center.badge == 0, "a signed-out account's unread count stayed on the icon")
            for folder in [matrix.directory, matrix.media, matrix.files] { precondition(!FileManager.default.fileExists(atPath: folder.path)) }
            precondition(matrix.keychain.value == nil && matrix.pending.value == (online ? nil : StoredSession(name: "first")))
        }
        let refused = try Matrix(online: true, root: root)
        refused.available = false
        do { try await refused.signOut(); fatalError("signed out without the store") } catch is ExactNativeRefusal {}
        precondition(center.badge == 3 && !center.delivered.isEmpty, "a refused sign-out cleared the account's notifications")
    }
}
`.replaceAll('#if os(iOS)', '#if true'));
    const binary = join(directory, 'check');
    const compile = Bun.spawnSync(['swiftc', '-parse-as-library', fixture, '-o', binary]);
    if (compile.exitCode !== 0) throw new Error(compile.stderr.toString());
    const run = Bun.spawnSync([binary, directory]);
    expect(run.exitCode, run.stderr.toString()).toBe(0);
  } finally { rmSync(directory, { recursive: true, force: true }); }
}, 60_000);
