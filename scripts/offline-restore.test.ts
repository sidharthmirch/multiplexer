import { expect, test } from 'bun:test';
import { mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';

// MatrixCore's own restore, signIn and builder, on a client builder that asks the server what the sdk's asks.
test('a saved session opens without the network, and a sign-in still checks the server', () => {
  const source = readFileSync(join(import.meta.dir, '../matrix-core/Sources/MatrixCore/MatrixAccount.swift'), 'utf8');
  function section(from: string, to: string) {
    const start = source.indexOf(from), end = source.indexOf(to, start);
    if (start < 0 || end < 0) throw new Error('Missing Swift section ' + from);
    return source.slice(start, end);
  }
  const directory = mkdtempSync(join(tmpdir(), 'mux-restore-'));
  try {
    const fixture = join(directory, 'Fixture.swift');
    writeFileSync(fixture, `
import Foundation
enum Version { case none, native, discoverNative }
enum Lock { case multiProcess(holderName: String) }
enum Strategy { case afterDecryptionFailure }
struct Offline: Error {}
struct SdkSession { var native = true }
struct SavedSession { var homeserverUrl = "https://example.org", accessToken = "", sdkSession = SdkSession() }
struct SessionStorage { static func memory(_ saved: SavedSession? = nil) -> SessionStorage { SessionStorage() }
    func load() -> SavedSession? { nil }; func save(_ saved: SavedSession) {} }
struct SessionBridge { init(_ storage: SessionStorage) {} }
enum SearchIndex { static func directory(in store: URL) -> URL { store.appendingPathComponent("search") } }
enum MatrixPush { static let appLock = "app", extensionLock = "notifications" }
struct SignInError: Error { init(_ error: Error) {} }
final class Client {
    var native: Bool
    init(native: Bool) { self.native = native }
    // the sdk takes the version from the session.
    func restoreSession(session: SdkSession) async throws { native = session.native }
    func login(username: String, password: String, initialDeviceName: String, deviceId: String?) async throws {}
}
final class ClientBuilder {
    static var online = false
    private var version = Version.none
    func sessionPaths(dataPath: String, cachePath: String) -> Self { self }
    func slidingSyncVersionBuilder(versionBuilder: Version) -> Self { version = versionBuilder; return self }
    func setSessionDelegate(sessionDelegate: SessionBridge) -> Self { self }
    func crossProcessLockConfig(crossProcessLockConfig: Lock) -> Self { self }
    func withSearchIndexStore(path: String, key: String?) -> Self { self }
    func enableAutomaticBackPagination(enableAutomaticBackPagination: Bool) -> Self { self }
    func backupDownloadStrategy(backupDownloadStrategy: Strategy) -> Self { self }
    func systemIsMemoryConstrained() -> Self { self }
    func homeserverUrl(url: String) -> Self { self }
    func serverNameOrHomeserverUrl(serverNameOrUrl: String) -> Self { self }
    func build() async throws -> Client {
        if version == .discoverNative && !Self.online { throw Offline() }
        return Client(native: version != .none)
    }
}
final class MatrixAccount {
    static let multithreadedRuntime = true
    enum Role { case app(searchIndexKey: String?), notifications }
    let client: Client
    init(client: Client, storeDirectory: URL) { self.client = client }
    func savedSession() throws -> SavedSession { SavedSession() }
    ${section('public static func signIn(', '/// Signs in again with a session')}
    ${section('public static func restore(', '/// Signs a session out on the server')}
    ${section('static func builder(', '\n    }\n')}
    }
}
@main struct Check {
    static func main() async throws {
        let store = URL(fileURLWithPath: CommandLine.arguments[1])
        let account = try await MatrixAccount.restore(SavedSession(), storeDirectory: store)
        precondition(account.client.native, "the restored session lost its sync")
        do { _ = try await MatrixAccount.signIn(homeserver: "example.org", user: "", password: "", deviceName: "", storeDirectory: store)
             fatalError("a sign-in did not check the server") } catch is SignInError {}
        ClientBuilder.online = true
        let signedIn = try await MatrixAccount.signIn(homeserver: "example.org", user: "", password: "", deviceName: "", storeDirectory: store)
        precondition(signedIn.client.native)
    }
}
`);
    const binary = join(directory, 'check');
    const compile = Bun.spawnSync(['swiftc', '-parse-as-library', fixture, '-o', binary]);
    if (compile.exitCode !== 0) throw new Error(compile.stderr.toString());
    const run = Bun.spawnSync([binary, join(directory, 'store')]);
    expect(run.exitCode, run.stderr.toString()).toBe(0);
  } finally { rmSync(directory, { recursive: true, force: true }); }
}, 60_000);
