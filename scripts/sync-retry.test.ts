import { expect, test } from 'bun:test';
import { mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';

test('sync retries install live observers once and sign-out drains a pending start', () => {
  const source = readFileSync(join(import.meta.dir, '../matrix-core/Sources/MatrixCore/MatrixAccount.swift'), 'utf8');
  function section(from: string, to: string) {
    const start = source.indexOf(from);
    const end = source.indexOf(to, start);
    if (start < 0 || end < 0) throw new Error('Missing Swift section ' + from);
    return source.slice(start, end);
  }
  const directory = mkdtempSync(join(tmpdir(), 'mux-sync-'));
  try {
    const fixture = join(directory, 'Fixture.swift');
    writeFileSync(fixture, `
import Foundation
enum MatrixCoreError: Error { case timedOut(String), listFailed }
enum RoomListServiceState { case initial, running }
protocol RoomListServiceStateListener {}
${section('private func poll(', '/// The room list in the room list service')}
enum Filter { case any(filters: [Filter]), joined, invite }
final class RoomEntries {
    let changed: () -> Void
    init(_ changed: @escaping () -> Void) { self.changed = changed }
}
enum Outcome { case timeout, listFailure, ready }
final class SyncService {
    let outcome: Outcome
    init(_ outcome: Outcome) { self.outcome = outcome }
    var starts = 0, stops = 0, subscriptions = 0
    private var running = false
    private var canRecoverOnStart = false
    let started = AsyncStream<Void>.makeStream()
    private var stateListener: RoomListState?
    weak var listener: RoomEntries?
    func roomListService() -> SyncService { self }
    fileprivate func state(listener: RoomListState) -> SyncService { stateListener = listener; return self }
    func cancel() { stateListener = nil }
    func start() async {
        guard !running else { return }
        running = true
        starts += 1
        started.continuation.yield(())
        if outcome != .timeout || canRecoverOnStart { recover() }
    }
    func recover() { stateListener?.onUpdate(state: .running) }
    func failAfterTimeout() {
        precondition(running)
        running = false
        canRecoverOnStart = true
    }
    func stop() async { running = false; stops += 1 }
    func allRooms() async throws -> SyncService {
        if outcome == .listFailure { throw MatrixCoreError.listFailed }
        return self
    }
    func entriesWithDynamicAdapters(pageSize: Int, listener: RoomEntries) -> SyncService {
        subscriptions += 1
        self.listener = listener
        return self
    }
    func controller() -> SyncService { self }
    func setFilter(kind: Filter) -> Bool { true }
    func checkStopped(starts expectedStarts: Int = 1) {
        precondition(starts == expectedStarts && stops == 1 && stateListener == nil && listener == nil)
    }
}
final class Client {
    var services: [SyncService] = []
    var attempts = 0
    func syncService() -> Client { self }
    func finish() async throws -> SyncService {
        defer { attempts += 1 }
        return services[attempts]
    }
    func logout() async throws {}
}
final class AccountDataWatch {
    var starts = 0
    var update: (() -> Void)?
    static func values(_ client: Client) async -> [String: String] { [:] }
    func start(_ client: Client, initial: [String: String], changed: @escaping (Set<String>) -> Void) {
        starts += 1
        update = { changed(["bookmark"]) }
    }
    func start(_ account: MatrixAccount, changed: @escaping () -> Void) {
        starts += 1
        update = changed
    }
    func stop() { update = nil }
}
typealias PreviewReceiptWatch = AccountDataWatch
enum Change { case rooms }
final class MatrixAccount: @unchecked Sendable {
    let client = Client()
    let accountDataWatch = AccountDataWatch(), search = AccountDataWatch()
    let newestMessages = AccountDataWatch(), roomKinds = AccountDataWatch()
    var heldByTests = false, changes = 0
    var changeHandler: (() -> Void)?
    var timelines: [String:Int] = [:], readyTimelines: [String:Int] = [:]
    var roomEntries: SyncService?, roomOrder: RoomEntries?
    ${section('let receiptWatch = PreviewReceiptWatch()', 'private var changeHandler')}
    func closeOpenedForTests() { fatalError() }
    func startSearchBackfill() { search.starts += 1 }
    func notify(_ change: Change) { changes += 1 }
    func accountDataChanged(_ types: Set<String>) { changes += 1 }
    ${section('public func signOut()', 'func accountDataChanged(')}
    func checkPending() {
        precondition(lock.withLock { syncStart != nil && syncService == nil })
    }
    func checkClean() {
        precondition(syncService == nil && syncStart == nil && roomEntries == nil && roomOrder == nil)
        precondition(search.starts == 0 && accountDataWatch.starts == 0 && receiptWatch.starts == 0)
    }
    func checkLive(_ service: SyncService, starts: Int = 1) {
        precondition(syncService === service && roomEntries === service && roomOrder != nil)
        precondition(service.starts == starts && service.stops == 0 && service.subscriptions == 1)
        precondition(search.starts == 1 && accountDataWatch.starts == 1 && receiptWatch.starts == 1)
        service.listener?.changed()
        accountDataWatch.update?()
        receiptWatch.update?()
        precondition(changes == 3)
    }
}
@main struct Regression {
    static func main() async throws {
        for timeout in [true, false] {
            let account = MatrixAccount(), failed = SyncService(timeout ? .timeout : .listFailure)
            let ready = timeout ? failed : SyncService(.ready)
            account.client.services = [failed, ready]
            do { try await account.startSync(timeout: -1); fatalError("unexpected success") }
            catch MatrixCoreError.timedOut("the first sync") where timeout {
                precondition(failed.stops == 0 && failed.subscriptions == 0)
                failed.recover()
            }
            catch MatrixCoreError.listFailed where !timeout {
                failed.checkStopped()
                account.checkClean()
            }
            async let first: Void = account.startSync(timeout: 1)
            async let second: Void = account.startSync(timeout: 1)
            _ = try await (first, second)
            try await account.startSync(timeout: 1)
            precondition(account.client.attempts == (timeout ? 1 : 2))
            account.checkLive(ready)
            try await account.signOut()
            ready.checkStopped()
        }
        let retry = MatrixAccount(), errored = SyncService(.timeout)
        retry.client.services = [errored]
        do { try await retry.startSync(timeout: -1); fatalError() }
        catch MatrixCoreError.timedOut("the first sync") {}
        errored.failAfterTimeout()
        try await retry.startSync(timeout: 1)
        precondition(retry.client.attempts == 1)
        retry.checkLive(errored, starts: 2)
        try await retry.signOut()
        errored.checkStopped(starts: 2)

        let offline = MatrixAccount(), waiting = SyncService(.timeout)
        offline.client.services = [waiting]
        for _ in 0..<2 {
            do { try await offline.startSync(timeout: -1); fatalError() }
            catch MatrixCoreError.timedOut("the first sync") {}
        }
        precondition(waiting.stops == 0)
        try await offline.signOut()
        waiting.checkStopped()

        let account = MatrixAccount(), pending = SyncService(.timeout)
        account.client.services = [pending]
        let start = Task { try await account.startSync(timeout: 5) }
        for await _ in pending.started.stream { break }
        account.checkPending()
        try await account.signOut()
        do { try await start.value; fatalError() } catch is CancellationError {}
        do { try await account.startSync(timeout: 1); fatalError() } catch is CancellationError {}
        pending.checkStopped()
        account.checkClean()
    }
}
`);
    const binary = join(directory, 'regression');
    const compile = Bun.spawnSync(['swiftc', '-parse-as-library', fixture, '-o', binary]);
    if (compile.exitCode !== 0) throw new Error(compile.stderr.toString());
    const run = Bun.spawnSync([binary]);
    expect(run.exitCode, run.stderr.toString()).toBe(0);
  } finally { rmSync(directory, { recursive: true, force: true }); }
}, 60_000);
