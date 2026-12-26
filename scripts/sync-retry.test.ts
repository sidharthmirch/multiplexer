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
  const keeper = readFileSync(join(import.meta.dir, '../matrix-core/Sources/MatrixCore/SyncKeeper.swift'), 'utf8');
  const directory = mkdtempSync(join(tmpdir(), 'mux-sync-'));
  try {
    const fixture = join(directory, 'Fixture.swift');
    writeFileSync(fixture, `
import Foundation
enum MatrixCoreError: Error { case timedOut(String), listFailed, loginEnded }
enum RoomListServiceState { case initial, settingUp, recovering, running, error, terminated }
protocol RoomListServiceStateListener {}
enum SyncServiceState { case idle, running, terminated, error, offline }
protocol SyncServiceStateObserver: AnyObject { func onUpdate(state: SyncServiceState) }
// the sdk's handle ends its listener when it is let go, too.
final class TaskHandle { let end: () -> Void; init(_ end: @escaping () -> Void) { self.end = end }; func cancel() { end() }; deinit { end() } }
protocol ClientDelegate {}
typealias BackgroundTaskFailureReason = String
${keeper}
${section('private func poll(', '/// The room list in the room list service')}
enum Filter { case any(filters: [Filter]), joined, invite }
final class RoomEntries {
    let changed: () -> Void
    var isKnown = false
    init(_ changed: @escaping () -> Void) { self.changed = changed }
}
enum RoomListLoadingState { case notLoaded, loaded(maximumNumberOfRooms: UInt32?) }
protocol RoomListLoadingStateListener {}
struct ScopeSettings { var needsUnsyncedData = false }
// firstAnswer: the newest chats came, the next ones did not. unordered: nor did their order.
enum Outcome { case timeout, listFailure, firstAnswer, unordered, ready }
final class SyncService {
    var outcome: Outcome
    init(_ outcome: Outcome) { self.outcome = outcome }
    var starts = 0, stops = 0, subscriptions = 0, stateListeners = 0
    let started = AsyncStream<Void>.makeStream()
    private var stateListener: RoomListState?
    weak var listener: RoomEntries?
    func roomListService() -> SyncService { self }
    fileprivate func state(listener: RoomListState) -> TaskHandle {
        stateListener = listener
        stateListeners += 1
        return TaskHandle { self.stateListener = nil }
    }
    private var observer: SyncServiceStateObserver?
    func state(listener: SyncServiceStateObserver) -> TaskHandle {
        observer = listener
        return TaskHandle { self.observer = nil }
    }
    /// what the sdk does at an error: the sync is over, and only its state says so.
    func answer(_ state: RoomListServiceState) { stateListener?.onUpdate(state: state) }
    func fail(_ state: SyncServiceState = .error) {
        stateListener?.onUpdate(state: state == .error ? .error : .terminated)
        observer?.onUpdate(state: state)
    }
    var watched: Bool { observer != nil }
    func start() async {
        starts += 1
        started.continuation.yield(())
        observer?.onUpdate(state: .running)
        guard outcome != .timeout else { return }
        // each answer tells the state again.
        let answers: [RoomListServiceState] = outcome == .firstAnswer ? [.settingUp] : [.settingUp, .running, .running]
        for state in answers { stateListener?.onUpdate(state: state) }
    }
    func stop() async { stops += 1 }
    func allRooms() async throws -> SyncService {
        if outcome == .listFailure { throw MatrixCoreError.listFailed }
        return self
    }
    func entriesWithDynamicAdapters(pageSize: Int, listener: RoomEntries) -> SyncService {
        subscriptions += 1
        self.listener = listener
        listener.isKnown = outcome != .unordered
        return self
    }
    func loadingState(listener: RoomListLoadingStateListener) throws -> (state: RoomListLoadingState, stateStream: Int) {
        (.loaded(maximumNumberOfRooms: 330), 0)
    }
    func controller() -> SyncService { self }
    func setFilter(kind: Filter) -> Bool { true }
    func checkStopped() {
        precondition(starts == 1 && stops == 1 && stateListener == nil && listener == nil && !watched)
    }
}
final class Client {
    var services: [SyncService] = []
    var attempts = 0
    private let lock = NSLock()
    private var sendQueueStarts = 0
    func syncService() -> Client { self }
    var whileBuilding: (() async -> Void)?
    func finish() async throws -> SyncService {
        await whileBuilding?()
        defer { attempts += 1 }
        return services[attempts]
    }
    func enableAllSendQueues(enable: Bool) async { if enable { lock.withLock { sendQueueStarts += 1 } } }
    func waitForSendQueueStarts(_ count: Int) async throws {
        for _ in 0..<200 where lock.withLock({ sendQueueStarts }) < count { try await Task.sleep(nanoseconds: 5_000_000) }
        precondition(lock.withLock { sendQueueStarts } == count, "the chats' send queues did not start again")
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
    struct Avatars { func stop() async {} }
    let avatars = Avatars()
    let client = Client()
    let accountDataWatch = AccountDataWatch(), search = AccountDataWatch()
    let whoamiPoller = AccountDataWatch()
    func updateBridgeHealthPoller() {}
    func watchSendQueue() async throws {}
    func stopSendQueueWatch() {}
    var bridgeHealthForeground = false
    ${section('public func setBridgeHealthForeground', '/// Called with the account lock held.')}
    let newestMessages = AccountDataWatch(), roomKinds = AccountDataWatch()
    var heldByTests = false, changes = 0
    var changeHandler: (() -> Void)?
    var timelines: [String:Int] = [:], readyTimelines: [String:Int] = [:]
    var roomEntries: SyncService?, roomOrder: RoomEntries?, listedRooms = 0, backfillStart: Task<Void, Never>?
    var scopes = ScopeSettings()
    func scopeSettings() async throws -> ScopeSettings { scopes }
    ${section('let receiptWatch = PreviewReceiptWatch()', 'private var changeHandler')}
    func closeOpenedForTests() { fatalError() }
    func startSearchBackfill() { search.starts += 1 }
    func notify(_ change: Change) { changes += 1 }
    func accountDataChanged(_ types: Set<String>) { changes += 1 }
    ${section('public func signOut()', 'func accountDataChanged(')}
    var isStarting: Bool { lock.withLock { syncStart != nil } }
    func checkPending() {
        precondition(lock.withLock { syncStart != nil && roomEntries == nil })
    }
    func checkClean() {
        precondition(syncStart == nil && roomEntries == nil && roomOrder == nil)
        precondition(search.starts == 0 && accountDataWatch.starts == 0 && receiptWatch.starts == 0)
    }
    func checkLive(_ service: SyncService, backfills: Bool = true) async throws {
        precondition(roomEntries === service && roomOrder != nil)
        precondition(service.starts == 1 && service.stops == 0 && service.subscriptions == 1 && service.stateListeners == 1)
        if backfills { try await poll(timeout: 1, what: "the search backfill") { search.starts == 1 } }
        else { try await Task.sleep(nanoseconds: 300_000_000); precondition(search.starts == 0, "the search backfill began with the newest chats only") }
        precondition(accountDataWatch.starts == 1 && receiptWatch.starts == 1)
        service.listener?.changed()
        accountDataWatch.update?()
        receiptWatch.update?()
        precondition(changes == 3)
    }
}
@main struct Regression {
    static func main() async throws {
        for outcome in [Outcome.timeout, .listFailure] {
            let account = MatrixAccount(), failed = SyncService(outcome), ready = SyncService(.ready)
            account.client.services = [failed, ready]
            do { try await account.startSync(timeout: -1); fatalError("unexpected success") }
            catch MatrixCoreError.timedOut("the first sync") where outcome == .timeout {}
            catch MatrixCoreError.listFailed where outcome == .listFailure {}
            // A timeout ends this wait. The same sync can answer before the next caller arrives.
            if outcome == .timeout {
                precondition(failed.stops == 0 && failed.watched, "discarded a slow first sync")
                failed.answer(.running)
            } else { failed.checkStopped() }
            account.checkClean()
            async let first: Void = account.startSync(timeout: 1)
            async let second: Void = account.startSync(timeout: 1)
            _ = try await (first, second)
            try await account.startSync(timeout: 1)
            precondition(account.client.attempts == (outcome == .timeout ? 1 : 2))
            let installed = outcome == .timeout ? failed : ready
            try await account.checkLive(installed)
            try await account.signOut()
            installed.checkStopped()
        }
        for revoked in [false, true] {
            let account = MatrixAccount(), slow = SyncService(.timeout)
            account.client.services = [slow]
            do { try await account.startSync(timeout: -1); fatalError() }
            catch MatrixCoreError.timedOut("the first sync") {}
            if revoked {
                await account.stopSync()
                do { try await account.startSync(timeout: 1); fatalError() } catch MatrixCoreError.loginEnded {}
            } else { try await account.signOut() }
            slow.checkStopped()
        }
        // a kept sync that a later try waits for again is still the one that stops.
        for revoked in [false, true] {
            let account = MatrixAccount(), slow = SyncService(.timeout)
            account.client.services = [slow]
            for _ in 0..<2 {
                do { try await account.startSync(timeout: -1); fatalError() }
                catch MatrixCoreError.timedOut("the first sync") {}
            }
            let again = Task { try await account.startSync(timeout: 5) }
            while !account.isStarting { await Task.yield() }
            precondition(slow.stateListeners == 1 && slow.stops == 0 && slow.watched)
            if revoked {
                await account.stopSync()
                do { try await again.value; fatalError() } catch MatrixCoreError.loginEnded {}
            } else {
                try await account.signOut()
                do { try await again.value; fatalError() } catch is CancellationError {}
            }
            precondition(account.client.attempts == 1 && slow.starts == 1 && slow.stops >= 1 && !slow.watched)
            slow.answer(.running)
            try await Task.sleep(nanoseconds: 100_000_000)
            try await account.client.waitForSendQueueStarts(0)
            account.checkClean()
            if revoked { try await account.signOut() }
        }
        // the first answer's chats show without the next ones, in the service's order. An account whose
        // rules need more than that answer still waits.
        let newest = MatrixAccount(), first = SyncService(.firstAnswer)
        newest.client.services = [first]
        try await newest.startSync(timeout: 1)
        try await newest.checkLive(first, backfills: false)
        precondition(newest.listedRooms == 330)
        // the sdk's backfill pages back the chats it finds at its start, so it waits for the next ones.
        first.answer(.running)
        try await poll(timeout: 2, what: "the search backfill") { newest.search.starts == 1 }
        try await newest.signOut()
        // the command line answers once and exits: it waits for the next chats too.
        let once = MatrixAccount()
        once.client.services = [SyncService(.firstAnswer)]
        once.waitForMoreChats()
        do { try await once.startSync(timeout: 0.2); fatalError("answered with the newest chats only") }
        catch MatrixCoreError.timedOut("the first sync") {}
        try await once.signOut()
        // signed out before the next chats came: no backfill starts on the account that left.
        let gone = MatrixAccount(), unfinished = SyncService(.firstAnswer)
        gone.client.services = [unfinished]
        try await gone.startSync(timeout: 1)
        try await gone.signOut()
        precondition(gone.search.starts == 0)
        for (outcome, scopes) in [(Outcome.firstAnswer, ScopeSettings(needsUnsyncedData: true)), (.unordered, ScopeSettings())] {
            let waiting = MatrixAccount(), service = SyncService(outcome)
            waiting.scopes = scopes
            waiting.client.services = [service]
            do { try await waiting.startSync(timeout: 0.2); fatalError("showed \\(outcome) too early") }
            catch MatrixCoreError.timedOut("the first sync") {}
            waiting.checkClean()
            try await waiting.signOut()
        }
        // the messages an earlier launch left go at the start, and those a lost connection held go at its return.
        let offline = MatrixAccount(), service = SyncService(.ready)
        offline.client.services = [service]
        try await offline.startSync(timeout: 1)
        try await offline.client.waitForSendQueueStarts(1)
        service.outcome = .timeout
        service.fail()
        try await poll(timeout: 3, what: "the sync with no server") { service.starts == 2 }
        try await Task.sleep(nanoseconds: 100_000_000)
        try await offline.client.waitForSendQueueStarts(1)
        service.outcome = .ready
        service.fail()
        try await poll(timeout: 4, what: "the sync once the server is back") { service.starts == 3 }
        try await offline.client.waitForSendQueueStarts(2)
        try await offline.signOut()
        // a login the server ended is asked once, also when its first sync never comes: neither the error that
        // comes with it, before or after the news, nor the list's own retry starts a sync again.
        try await withThrowingTaskGroup(of: Void.self) { group in
            for outcome in [Outcome.ready, .timeout] { for errorFirst in [true, false] { group.addTask {
                let revoked = MatrixAccount(), service = SyncService(outcome)
                revoked.client.services = [service]
                let start = Task { try await revoked.startSync(timeout: 3) }
                for await _ in service.started.stream { break }
                if outcome == .ready { try await start.value }
                if errorFirst { service.fail() }
                let told = revoked.changes
                await revoked.stopSync()
                precondition(revoked.changes > told, "the list was not told the login ended")
                if !errorFirst { service.fail() }
                try await Task.sleep(nanoseconds: 1_500_000_000)
                precondition(service.starts == 1 && service.stops >= 1, "an ended login was asked again")
                if outcome == .timeout {
                    // at a launch the list says so at once, not after the whole wait for an answer.
                    do { try await start.value; fatalError() } catch MatrixCoreError.loginEnded {}
                    do { try await revoked.startSync(timeout: 0.5); fatalError() } catch MatrixCoreError.loginEnded {}
                } else { try await revoked.startSync(timeout: 0.5) }
                precondition(revoked.client.attempts == 1, "an ended login opened another sync")
                try await revoked.signOut()
            } } }
            try await group.waitForAll()
        }
        // back in front after a blip the room list never noticed: the queues start again, once per return,
        // and not for an ended login.
        let resumed = MatrixAccount()
        resumed.client.services = [SyncService(.ready)]
        try await resumed.startSync(timeout: 1)
        try await resumed.client.waitForSendQueueStarts(1)
        resumed.setBridgeHealthForeground(true)
        try await resumed.client.waitForSendQueueStarts(2)
        resumed.setBridgeHealthForeground(true)
        try await Task.sleep(nanoseconds: 100_000_000)
        try await resumed.client.waitForSendQueueStarts(2)
        resumed.setBridgeHealthForeground(false)
        resumed.setBridgeHealthForeground(true)
        try await resumed.client.waitForSendQueueStarts(3)
        await resumed.stopSync()
        resumed.setBridgeHealthForeground(false)
        resumed.setBridgeHealthForeground(true)
        try await Task.sleep(nanoseconds: 100_000_000)
        try await resumed.client.waitForSendQueueStarts(3)
        try await resumed.signOut()

        // the login ends while the sync service is still being built: it is never started.
        let early = MatrixAccount(), unbuilt = SyncService(.ready)
        early.client.services = [unbuilt]
        early.client.whileBuilding = { await early.stopSync() }
        do { try await early.startSync(timeout: 1); fatalError("an ended login started to sync") } catch MatrixCoreError.loginEnded {}
        precondition(unbuilt.starts == 0 && unbuilt.stops == 1 && !unbuilt.watched, "an ended login was asked")
        early.checkClean()
        try await early.signOut()

        // one end told twice leaves one start waiting, not two.
        let twice = SyncKeeper(firstDelay: 0.05, longestDelay: 0.4), doubled = SyncService(.ready)
        twice.start(doubled)
        doubled.fail()
        doubled.fail(.terminated)
        try await Task.sleep(nanoseconds: 600_000_000)
        precondition(doubled.starts == 1, "\\(doubled.starts) starts for one end of the sync")
        await twice.stop()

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

        // a lost network, a session the server expired: the sync starts again, on the same room list.
        let kept = MatrixAccount(), live = SyncService(.ready)
        kept.client.services = [live]
        try await kept.startSync(timeout: 1)
        live.fail()
        try await poll(timeout: 3, what: "the sync after an error") { live.starts == 2 }
        precondition(kept.client.attempts == 1 && live.subscriptions == 1 && live.stops == 0)
        // signing out while it waits to start again: it stays stopped.
        live.fail(.terminated)
        try await kept.signOut()
        try await Task.sleep(nanoseconds: 2_500_000_000)
        precondition(live.starts == 2 && live.stops == 1 && !live.watched, "the sync started again after sign-out")

        // a server that refuses every sync is asked less and less often.
        let keeper = SyncKeeper(firstDelay: 0.05, longestDelay: 0.4), refused = SyncService(.ready)
        keeper.start(refused)
        let asked = Task { for await _ in refused.started.stream { refused.fail() } }
        await refused.start()
        try await Task.sleep(nanoseconds: 2_000_000_000)
        await keeper.stop()
        asked.cancel()
        precondition((4...9).contains(refused.starts), "\\(refused.starts) starts in 2 s")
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

// the server ended the login: the app's list shows the chats this device keeps, beside its notice to sign in
// again. every other ask, the command line's among them, still hears that the login ended.
test('the inbox keeps its stored chats once the login ended', () => {
  const read = (name: string) => readFileSync(join(import.meta.dir, '../matrix-core/Sources/MatrixCore', name + '.swift'), 'utf8');
  const account = read('MatrixAccount'), filters = read('RoomFilters');
  const between = (text: string, from: string, to: string) => {
    const start = text.indexOf(from), end = text.indexOf(to, start);
    if (start < 0 || end < 0) throw new Error('Missing Swift section ' + from);
    return text.slice(start, end);
  };
  const directory = mkdtempSync(join(tmpdir(), 'mux-ended-inbox-'));
  try {
    const fixture = join(directory, 'Fixture.swift'), binary = join(directory, 'check');
    writeFileSync(fixture, `
import Foundation
enum MatrixCoreError: Error { case loginEnded, timedOut(String) }
enum RoomFilter { case all }
enum ChatList { case inbox }
struct RoomSummary {
    var id = "!a", isHidden = false, foldedInto: String? = nil
    var list: ChatList? = .inbox
    func passes(_ filter: RoomFilter) -> Bool { true }
}
struct Inbox { var chats: [RoomSummary], listed: Set<String>, pinned: [RoomSummary] }
final class Shared { func value(_ read: () async -> [RoomSummary]?) async -> [RoomSummary]? { await read() } }
final class MatrixAccount {
    let lock = NSLock(), roomsRead = Shared()
    var signingOut = false, failure: MatrixCoreError? = nil
    func startSync(timeout: TimeInterval) async throws { if let failure { throw failure } }
    func readRooms() async -> [RoomSummary] { [RoomSummary()] }
    static func inPinOrder(_ rooms: [RoomSummary]) -> [RoomSummary] { [] }
    ${between(account, 'public func rooms(timeout', 'private func readRooms()')}
    ${between(filters, 'public func scopedInbox(', '\n}')}
}
@main struct Check {
    static func main() async throws {
        let account = MatrixAccount()
        account.failure = .loginEnded
        let inbox = try await account.scopedInbox()
        precondition(inbox.chats.map(\\.id) == ["!a"], "the stored chats are gone")
        do { _ = try await account.rooms(); fatalError("an ended login read as a live one") } catch MatrixCoreError.loginEnded {}
        account.signingOut = true
        do { _ = try await account.scopedInbox(); fatalError("read an account that signs out") } catch is CancellationError {}
        account.signingOut = false
        account.failure = .timedOut("the first sync")
        do { _ = try await account.scopedInbox(); fatalError("hid a failed sync") } catch MatrixCoreError.timedOut {}
    }
}
`);
    const compile = Bun.spawnSync(['swiftc', '-parse-as-library', fixture, '-o', binary]);
    if (compile.exitCode !== 0) throw new Error(compile.stderr.toString());
    const run = Bun.spawnSync([binary]);
    expect(run.exitCode, run.stderr.toString()).toBe(0);
  } finally { rmSync(directory, { recursive: true, force: true }); }
}, 60_000);
