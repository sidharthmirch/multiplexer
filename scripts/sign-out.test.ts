import { expect, test } from 'bun:test';
import { mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join, resolve } from 'node:path';

const root = resolve(import.meta.dir, '..');
function member(file: string, from: string) {
  const source = readFileSync(join(root, 'apps/multiplexer/modules/apple', file), 'utf8');
  const start = source.indexOf(from), end = source.indexOf('\n    }\n', start);
  if (start < 0 || end < 0) throw new Error('Missing Swift member ' + from);
  return source.slice(start, end + 7);
}

function coreMember(file: string, from: string) {
  const source = readFileSync(join(root, 'matrix-core/Sources/MatrixCore', file + '.swift'), 'utf8');
  const start = source.indexOf(from), end = source.indexOf('\n    }\n', start);
  if (start < 0 || end < 0) throw new Error('Missing Swift member ' + from);
  return source.slice(start, end + 7);
}

// every item of a fake Keychain, by its slot.
const keychain = `
enum Locked: Error { case keychain }
final class SessionKeychain {
    static var all: [String: StoredSession] = [:]
    static var pending: [StoredSession] { all.filter { $0.key.hasPrefix("sign-out") }.sorted { $0.key < $1.key }.map(\\.value) }
    let service: String, slot: String
    var reads = 0, locked = false
    init(service: String, slot: String = "session") { (self.service, self.slot) = (service, slot) }
    var value: StoredSession? { get { Self.all[slot] } set { Self.all[slot] = newValue } }
    func read() throws -> StoredSession? { reads += 1; if locked { throw Locked.keychain }; return value }
    func write(_ stored: StoredSession) throws { value = stored }
    func delete() throws { value = nil }
    func items(prefix: String) throws -> [SessionKeychain] {
        Self.all.keys.filter { $0.hasPrefix(prefix) }.sorted().map { SessionKeychain(service: service, slot: $0) }
    }
}`;

// the module's own signOut, on a stand-in account, Keychain and notification centre.
test('signing out leaves nothing of the account on the phone, also without the server', () => {
  const directory = mkdtempSync(join(tmpdir(), 'mux-sign-out-'));
  try {
    const fixture = join(directory, 'Fixture.swift');
    writeFileSync(fixture, `
import Foundation
struct SavedSession: Equatable { var userId: String; var deviceId: String }
struct StoredSession: Equatable { var name: String
    var session: SavedSession { SavedSession(userId: "@\(name):x", deviceId: name) } }
struct ExactNativeRefusal: Error { init(_ text: String) {} }
enum Problem: Error { case offline }
${keychain}
final class UNUserNotificationCenter {
    static let shared = UNUserNotificationCenter()
    static func current() -> UNUserNotificationCenter { shared }
    var delivered = ["Maya: a private line"], badge = 3, pending = ["reminder: Maya"]
    func removeAllPendingNotificationRequests() { pending = [] }
    func removeAllDeliveredNotifications() { delivered = [] }
    func setBadgeCount(_ count: Int) { badge = count }
}
enum ForegroundChat { static func show(_ chat: Int?, in center: UNUserNotificationCenter) {} }
enum ChatNotifications {
${member('ChatNotifications.swift', '    @MainActor static func clearAll()')}
}
final class MatrixAccount { var avatars: MatrixAccount { self }; func stop() async {}
    let online: Bool; init(_ online: Bool) { self.online = online }
    func signOut() async throws { if !online { throw Problem.offline } } }
final class ThreadWarming { var ended = false; func end() { ended = true } }
final class ScreenVisits { var ended = false; func end() { ended = true } }
final class Downloads { var resets = 0; func reset() { resets += 1 } }
@MainActor final class Matrix {
    let warming = ThreadWarming(), visits = ScreenVisits(), downloads = Downloads()
    let keychain = SessionKeychain(service: "s"), online: Bool
    let directory: URL, media: URL, files: URL
    var available = true, knownStore = "first", conversationRevision = 0, signingOut = false, typing: Int?, shownThumbnails = ["a": "b"]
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
        UNUserNotificationCenter.shared.pending = ["reminder: Maya"]
    }
    func stored() throws -> (session: StoredSession, directory: URL)? { available ? keychain.value.map { ($0, directory) } : nil }
    func signedIn() async throws -> MatrixAccount { MatrixAccount(online) }
    func deletePusher(_ account: MatrixAccount, _ stored: StoredSession?) async {}
    func signOutPending() {}
${member('Matrix.swift', '    private func queueSignOut(')}
    var pictureTasks: [String: Task<Void, Never>] = [:], waiting = ["avatar": ["rooms"]], failedDownloads = ["avatar"]
${member('Matrix.swift', '    @MainActor private func resetPictures()')}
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
            precondition(matrix.waiting.isEmpty && matrix.failedDownloads.isEmpty && matrix.shownThumbnails.isEmpty)
            precondition(stopped && matrix.searches.isEmpty, "a signed-out account's search ran on")
            precondition(matrix.warming.ended, "a signed-out account's chats went on warming")
            precondition(matrix.visits.ended && matrix.knownStore.isEmpty, "a signed-out account's screens stayed open")
            precondition(matrix.downloads.resets == 1, "a signed-out account's media went on downloading")
            precondition(center.delivered.isEmpty, "a signed-out account's notifications stayed")
            precondition(center.badge == 0, "a signed-out account's unread count stayed on the icon")
            precondition(center.pending.isEmpty, "a signed-out account's waiting notifications stayed")
            for folder in [matrix.directory, matrix.media, matrix.files] { precondition(!FileManager.default.fileExists(atPath: folder.path)) }
            precondition(matrix.keychain.value == nil && SessionKeychain.pending == (online ? [] : [StoredSession(name: "first")]))
            SessionKeychain.all = [:]
        }
        let refused = try Matrix(online: true, root: root)
        refused.available = false
        do { try await refused.signOut(); fatalError("signed out without the store") } catch is ExactNativeRefusal {}
        precondition(center.badge == 3 && !center.delivered.isEmpty && !center.pending.isEmpty, "a refused sign-out cleared the account's notifications")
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

// the module's own background sign-out, with the server answering when the test says.
test('a slow background sign-out never drops one that came after it', () => {
  const directory = mkdtempSync(join(tmpdir(), 'mux-pending-sign-out-'));
  try {
    const fixture = join(directory, 'Fixture.swift');
    writeFileSync(fixture, `
import Foundation
struct SavedSession: Equatable { var userId: String; var deviceId: String }
struct StoredSession: Equatable { var session: SavedSession }
${keychain}
@MainActor enum MatrixAccount {
    static var asked: [String] = [], waiting: CheckedContinuation<Bool, Never>?
    static func signOutOnServer(_ session: SavedSession, scratchDirectory: URL) async -> Bool {
        asked.append(session.deviceId)
        return await withCheckedContinuation { waiting = $0 }
    }
    static func answer(_ forgotten: Bool) async { waiting?.resume(returning: forgotten); waiting = nil; await settle() }
}
func settle() async { for _ in 0..<20 { await Task.yield() } }
func moduleLog(_ line: String) {}
@MainActor final class Matrix {
    let keychain = SessionKeychain(service: "s"), context = Context()
    struct Context { let temporary = FileManager.default.temporaryDirectory }
    var signingOutPending = false
${member('Matrix.swift', '    private func queueSignOut(').replace('private ', '')}
${member('Matrix.swift', '    private func signOutPending()').replace('private ', '')}
}
func session(_ device: String) -> StoredSession { StoredSession(session: SavedSession(userId: "@a:x", deviceId: device)) }
@main struct Check {
    @MainActor static func main() async throws {
        for older in [true, false] {
            (SessionKeychain.all, MatrixAccount.asked) = ([:], [])
            // one kept by an earlier version of the app.
            try SessionKeychain(service: "s", slot: "sign-out").write(session("old"))
            let matrix = Matrix()
            matrix.signOutPending()
            await settle()
            precondition(MatrixAccount.asked == ["old"])
            try matrix.queueSignOut(session("new"))
            matrix.signOutPending()
            precondition(SessionKeychain.pending.map(\\.session.deviceId) == ["old", "new"], "a newer sign-out replaced the older")
            await MatrixAccount.answer(older)
            precondition(SessionKeychain.pending.map(\\.session.deviceId) == (older ? ["new"] : ["old", "new"]), "the older one's end dropped the newer")
            precondition(MatrixAccount.asked == ["old", "new"], "the newer one waited for another launch")
            // the server cannot be reached for it: it stays.
            await MatrixAccount.answer(false)
            precondition(SessionKeychain.pending.map(\\.session.deviceId) == (older ? ["new"] : ["old", "new"]))
            precondition(!matrix.signingOutPending && MatrixAccount.asked.count == 2)
        }
    }
}
`);
    const binary = join(directory, 'check');
    const compile = Bun.spawnSync(['swiftc', '-parse-as-library', fixture, '-o', binary]);
    if (compile.exitCode !== 0) throw new Error(compile.stderr.toString());
    const run = Bun.spawnSync([binary]);
    expect(run.exitCode, run.stderr.toString()).toBe(0);
  } finally { rmSync(directory, { recursive: true, force: true }); }
}, 60_000);

// app.ts asks for the store between batches of rows, in a JS realm that may know nothing of the session.
test('the store the module names is the session it keeps now, read from the Keychain once', () => {
  const directory = mkdtempSync(join(tmpdir(), 'mux-current-store-'));
  try {
    const fixture = join(directory, 'Fixture.swift');
    writeFileSync(fixture, `
import Foundation
struct SavedSession { var userId = "@a:x", deviceId = "A" }
struct StoredSession: Equatable { var store: String; var session: SavedSession { SavedSession() }
    static func == (a: Self, b: Self) -> Bool { a.store == b.store } }
enum Problem: Error { case locked }
${keychain}
struct SessionStore {
    enum Found { case available(StoredSession, URL), unavailable, missing }
    var found = "available"
    func prepare(_ stored: StoredSession, persist: (StoredSession) throws -> Void) throws -> Found {
        found == "available" ? .available(stored, URL(fileURLWithPath: "/")) : found == "missing" ? .missing : .unavailable
    }
}
final class Matrix {
    let keychain = SessionKeychain(service: "s")
    var sessionStore = SessionStore()
${member('Matrix.swift', '    private func stored()').replace('private ', '')}
${member('Matrix.swift', '    private func queueSignOut(')}
${member('Matrix.swift', '    private var knownStore')}
    var now: String { currentStore }
}
@main struct Check {
    static func main() throws {
        let matrix = Matrix()
        precondition(matrix.now == "")
        // locked before the first unlock, then a session: neither "none" is remembered.
        matrix.keychain.locked = true
        precondition(matrix.now == "")
        matrix.keychain.locked = false
        matrix.keychain.value = StoredSession(store: "first")
        matrix.keychain.reads = 0
        for _ in 0..<50 { precondition(matrix.now == "first") }
        precondition(matrix.keychain.reads == 1)
        // an unreachable store shows none of its copies, and shows them again once it is back.
        matrix.sessionStore.found = "unavailable"
        _ = try matrix.stored()
        precondition(matrix.now == "")
        matrix.sessionStore.found = "available"
        precondition(matrix.now == "first")
        // a store that is gone ends the session.
        matrix.sessionStore.found = "missing"
        _ = try matrix.stored()
        precondition(matrix.now == "" && matrix.keychain.value == nil && SessionKeychain.pending.map(\\.store) == ["first"])
    }
}
`);
    const binary = join(directory, 'check');
    const compile = Bun.spawnSync(['swiftc', '-parse-as-library', fixture, '-o', binary]);
    if (compile.exitCode !== 0) throw new Error(compile.stderr.toString());
    const run = Bun.spawnSync([binary]);
    expect(run.exitCode, run.stderr.toString()).toBe(0);
  } finally { rmSync(directory, { recursive: true, force: true }); }
}, 60_000);

// the sdk of an account signed out since can still save a refreshed token.
test('a session save only replaces the session of the same account and device', () => {
  const directory = mkdtempSync(join(tmpdir(), 'mux-session-owner-'));
  try {
    const fixture = join(directory, 'Fixture.swift');
    writeFileSync(fixture, `
import Foundation
struct SavedSession: Equatable { var userId: String; var deviceId: String; var accessToken: String }
struct StoredSession { var session: SavedSession; var store: String; var searchKey: String?; var storeLocation: Int? = nil }
struct SessionStorage { var load: () -> SavedSession?; var save: (SavedSession) -> Void }
struct ExactNativeRefusal: Error { init(_ text: String) {} }
enum SignInError: Error { case wrongPassword, serverNotFound, serverNotSupported, rateLimited, other }
enum SearchIndex { static func newKey() -> String { "key" } }
final class SessionKeychain {
    var value: StoredSession?
    func read() throws -> StoredSession? { value }
    func write(_ stored: StoredSession) throws { value = stored }
    func update(_ change: (inout StoredSession) throws -> Bool) throws -> Bool {
        guard var current = value, try change(&current) else { return false }
        value = current
        return true
    }
${coreMember('SessionKeychain', '    public func save(_ session')}
}
struct SessionStore { let newStoreLocation = 0; func directory(store: String, location: Int) -> URL? { URL(fileURLWithPath: "/nonexistent/" + store) } }
struct Visits { func end() {} }
struct MatrixAccount {
    static func signIn(homeserver: String, user: String, password: String, deviceName: String, storeDirectory: URL,
                       searchIndexKey: String, sessionStorage: SessionStorage) async throws -> MatrixAccount {
        let account = MatrixAccount()
        // the sdk saves while it signs in, before the app keeps anything.
        sessionStorage.save(try account.savedSession())
        return account
    }
    func savedSession() throws -> SavedSession { SavedSession(userId: "@a", deviceId: "A", accessToken: "first") }
    func signOut() async throws {}
}
@MainActor final class Matrix {
    let keychain = SessionKeychain(), sessionStore = SessionStore(), visits = Visits(), context = Context()
    struct Context { let agent = false }
    var account: Task<MatrixAccount, Error>?
    func resetPictures() {}
    func tellChanges(_ account: MatrixAccount) {}
    func logSearchIndex(_ account: MatrixAccount) {}
${member('Matrix.swift', '    private var sessionStorage').replace('private ', '')}
${member('Matrix.swift', '    @MainActor private func signIn(').replace('private ', '')}
}
@main struct Check {
    @MainActor static func main() async {
        let matrix = Matrix()
        let answer = await matrix.signIn(server: "s", user: "@a", password: "p")
        precondition(answer["ok"] as? Bool == true)
        precondition(matrix.keychain.value?.session.accessToken == "first", "a first sign-in kept nothing")
        let save = matrix.sessionStorage.save
        save(SavedSession(userId: "@a", deviceId: "A", accessToken: "refreshed"))
        precondition(matrix.keychain.value?.session.accessToken == "refreshed", "a refreshed token was dropped")
        let next = SavedSession(userId: "@b", deviceId: "B", accessToken: "next")
        matrix.keychain.value = StoredSession(session: next, store: "second")
        save(SavedSession(userId: "@a", deviceId: "A", accessToken: "late"))
        precondition(matrix.keychain.value?.session == next, "a late save replaced the next account's session")
        matrix.keychain.value?.session.userId = "@a"
        save(SavedSession(userId: "@a", deviceId: "A", accessToken: "late"))
        precondition(matrix.keychain.value?.session.accessToken == "next", "a late save replaced the same account's newer device")
        matrix.keychain.value = nil
        save(SavedSession(userId: "@a", deviceId: "A", accessToken: "late"))
        precondition(matrix.keychain.value == nil, "a late save brought a signed-out session back")
    }
}
`);
    const binary = join(directory, 'check');
    const compile = Bun.spawnSync(['swiftc', '-parse-as-library', fixture, '-o', binary]);
    if (compile.exitCode !== 0) throw new Error(compile.stderr.toString());
    const run = Bun.spawnSync([binary]);
    expect(run.exitCode, run.stderr.toString()).toBe(0);
  } finally { rmSync(directory, { recursive: true, force: true }); }
}, 60_000);

// sign-out waits on the server: a list asked or answered meanwhile must not fetch the leaving account's pictures.
test('nothing warms for an account that is signing out', () => {
  const directory = mkdtempSync(join(tmpdir(), 'mux-sign-out-warming-'));
  try {
    const fixture = join(directory, 'Fixture.swift');
    writeFileSync(fixture, `
import Foundation
struct StoredSession { var name = "first" }
struct ExactNativeRefusal: Error { init(_ text: String) {} }
final class SessionKeychain {
    var value: StoredSession? = StoredSession()
    func read() throws -> StoredSession? { value }
    func write(_ stored: StoredSession) throws { value = stored }
    func delete() throws { value = nil }
}
enum ChatNotifications { static func clearAll() {} }
struct ScreenVisits { func end() {} }
struct ChatOpening {}
@MainActor final class Gate {
    var held = false, waiter: CheckedContinuation<Void, Never>?
    func pass() async { if held { await withCheckedContinuation { waiter = $0 } } }
    func waits() async { while waiter == nil { await Task.yield() } }
    func release() { held = false; waiter?.resume(); waiter = nil }
}
@MainActor final class MatrixAccount {
    var avatars: MatrixAccount { self }
    func stop() async {}
    let loading = Gate(), leaving = Gate()
    var opened: [String] = []
    func signOut() async throws { await leaving.pass() }
    func openRoomIds() -> Set<String> { [] }
    func opening(roomId: String, limit: Int, early: Bool) async throws -> ChatOpening { opened.append(roomId); await loading.pass(); return ChatOpening() }
    func closeMessages(roomId: String) {}
}
final class Downloads { var resets = 0; func reset() { resets += 1 } }
@MainActor final class Matrix {
    let warming = ThreadWarming(), visits = ScreenVisits(), downloads = Downloads()
    let keychain = SessionKeychain(), snapshots = DispatchQueue(label: "snapshots")
    let signed = MatrixAccount(), restoring = Gate()
    let directory = URL(fileURLWithPath: "/nonexistent/store"), media = URL(fileURLWithPath: "/nonexistent/media"), files = URL(fileURLWithPath: "/nonexistent/files")
    var knownStore = "first", conversationRevision = 0, typing: Int?, signingOut = false
    var indexedSearch: (task: Task<Void, Never>?, visit: Int)?
    var searches: [String: (visit: Int, cancel: () -> Void)] = [:]
    var account: Task<MatrixAccount, Error>?
    /// each one starts the chat's picture downloads.
    var records: [String] = []
    func stored() throws -> (session: StoredSession, directory: URL)? { keychain.value.map { ($0, directory) } }
    func signedIn() async throws -> MatrixAccount { await restoring.pass(); return signed }
    func deletePusher(_ account: MatrixAccount, _ stored: StoredSession?) async {}
    func signOutPending() {}
    func queueSignOut(_ stored: StoredSession) throws {}
    func resetPictures() {}
    func threadRecord(_ account: MatrixAccount, roomId: String, _ opening: ChatOpening) -> [String: Any] { records.append(roomId); return [:] }
    nonisolated static func keepsMessages(in directory: URL, room: String) -> Bool { false }
    static func threadCopy(_ record: [String: Any]) throws -> String? { nil }
    nonisolated static func snapshot(in directory: URL, room: String, saving text: String?) throws -> String { "" }
${member('Matrix.swift', '    @MainActor private func warmThreads(').replace('private ', '')}
${member('Matrix.swift', '    @MainActor private func signOut()').replace('private ', '')}
    func warm() -> Task<Void, Never> { Task { try? await warmThreads(["roomIds": ["!a"]]) } }
}
@main struct Check {
    @MainActor static func main() async throws {
        // asked while the server is told to forget this device.
        let asked = Matrix()
        asked.signed.leaving.held = true
        let leaving = Task { try await asked.signOut() }
        await asked.signed.leaving.waits()
        await asked.warm().value
        precondition(asked.signed.opened.isEmpty && asked.records.isEmpty, "a list asked during sign-out warmed the leaving account")
        asked.signed.leaving.release()
        try await leaving.value
        // the next account's list warms again.
        asked.keychain.value = StoredSession()
        await asked.warm().value
        precondition(asked.records == ["!a"], "warming stayed off after sign-out")

        // asked before, while the account is still being restored or the chat still loading.
        for restoring in [true, false] {
            let matrix = Matrix()
            let gate = restoring ? matrix.restoring : matrix.signed.loading
            gate.held = true
            let warming = matrix.warm()
            await gate.waits()
            matrix.signed.leaving.held = true
            // sign-out's own restore is not held.
            gate.held = false
            let out = Task { try await matrix.signOut() }
            await matrix.signed.leaving.waits()
            gate.release()
            await warming.value
            precondition(matrix.records.isEmpty, "warming under way fetched pictures during sign-out")
            matrix.signed.leaving.release()
            try await out.value
        }
    }
}
`.replaceAll('#if os(iOS)', '#if true'));
    const binary = join(directory, 'check');
    const compile = Bun.spawnSync(['swiftc', '-parse-as-library',
      join(root, 'apps/multiplexer/modules/apple/ThreadWarming.swift'), fixture, '-o', binary]);
    if (compile.exitCode !== 0) throw new Error(compile.stderr.toString());
    const run = Bun.spawnSync([binary], { timeout: 20_000 });
    expect(run.exitCode, run.stderr.toString()).toBe(0);
  } finally { rmSync(directory, { recursive: true, force: true }); }
}, 60_000);
