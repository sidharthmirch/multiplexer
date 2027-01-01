@testable import MatrixCore
import MatrixRustSDK
import XCTest

/// Sync retries install live observers once, and sign-out drains a pending start. On a fake SDK: no server.
final class SyncRetryTests: XCTestCase {
    private final class Counter: @unchecked Sendable {
        private let lock = NSLock()
        private var n = 0
        var value: Int { lock.withLock { n } }
        func add() { lock.withLock { n += 1 } }
    }

    private final class RetryRoom: FakeRoom, @unchecked Sendable {
        let starts = Counter()

        override func enableSendQueue(enable: Bool) {
            if enable { starts.add() }
        }
    }

    private func prepareRecoverableSend(_ client: FakeClient) throws -> (pending: RetryRoom, idle: RetryRoom) {
        let pending = RetryRoom("!pending:x"), idle = RetryRoom("!idle:x")
        client.knownRooms = [pending, idle]
        try XCTUnwrap(client.queueListener).onUpdate(
            roomId: pending.roomId,
            update: .sendError(transactionId: "pending", error: .genericApiError(msg: "offline"), isRecoverable: true)
        )
        return (pending, idle)
    }

    private func made(_ services: [FakeSyncService]) throws -> (MatrixAccount, FakeClient) {
        let client = FakeClient()
        client.services = services
        let account = try fakeAccount(client, in: self)
        // the fake server lists chats that never come.
        account.listPatience = 0.2
        return (account, client)
    }

    private func assertClean(_ account: MatrixAccount, _ client: FakeClient, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertFalse(account.hasSyncStart, file: file, line: line)
        XCTAssertNil(account.roomEntries, file: file, line: line)
        XCTAssertNil(account.roomOrder, file: file, line: line)
        XCTAssertEqual(client.backfills, 0, file: file, line: line)
        XCTAssertEqual(account.accountDataWatch.starts, 0, file: file, line: line)
        XCTAssertEqual(account.receiptWatch.starts, 0, file: file, line: line)
    }

    private func assertLive(_ account: MatrixAccount, _ client: FakeClient, _ service: FakeSyncService, backfills: Bool = true,
                            file: StaticString = #filePath, line: UInt = #line) async throws {
        XCTAssertNotNil(service.roomEntries, file: file, line: line)
        XCTAssertIdentical(account.roomEntries, service.roomEntries, file: file, line: line)
        XCTAssertNotNil(account.roomOrder, file: file, line: line)
        XCTAssertEqual(service.starts, 1, file: file, line: line)
        XCTAssertEqual(service.stops, 0, file: file, line: line)
        XCTAssertEqual(service.subscriptions, 1, file: file, line: line)
        XCTAssertEqual(service.stateListeners, 1, file: file, line: line)
        if backfills { try await waitFor(1, "the search backfill", file: file, line: line) { client.backfills == 1 } }
        else {
            try await Task.sleep(nanoseconds: 300_000_000)
            XCTAssertEqual(client.backfills, 0, "the search backfill began with the newest chats only", file: file, line: line)
        }
        XCTAssertEqual(account.accountDataWatch.starts, 1, file: file, line: line)
        XCTAssertEqual(account.receiptWatch.starts, 1, file: file, line: line)
        // the room list, another device's account data and another member's receipt each tell the list once.
        let changes = Counter()
        account.onChange { _ in changes.add() }
        service.listener?.onUpdate(roomEntriesUpdate: [])
        client.store[Bookmarks.type] = #"{"items": [], "changed": 1}"#
        account.receipts.remember([RoomSummary(id: "!a", name: "", isDirect: true, lastMessage: "x", lastSenderName: "",
                                               lastIsOwn: true, lastTimestamp: 5, lastStatus: "sent")])
        client.knownRooms = [FakeRoom("!a")]
        client.knownRooms[0].heroes = ["@other:x"]
        try await waitFor(6, "the changes", file: file, line: line) { changes.value >= 3 }
        try await Task.sleep(nanoseconds: 200_000_000)
        XCTAssertEqual(changes.value, 3, file: file, line: line)
        client.knownRooms = []
    }

    func testASlowFirstSyncAndAFailedListAreRetriedOnce() async throws {
        for outcome in [FakeSyncOutcome.timeout, .listFailure] {
            let failed = FakeSyncService(outcome), ready = FakeSyncService(.ready)
            let (account, client) = try made([failed, ready])
            do {
                try await account.startSync(timeout: -1)
                XCTFail("unexpected success")
            } catch MatrixCoreError.timedOut("the first sync") where outcome == .timeout {
            } catch is FakeListFailed where outcome == .listFailure {}
            // A timeout ends this wait. The same sync can answer before the next caller arrives.
            if outcome == .timeout {
                XCTAssert(failed.stops == 0 && failed.watched, "discarded a slow first sync")
                failed.answer(.running)
            } else { failed.assertStopped() }
            assertClean(account, client)
            async let first: Void = account.startSync(timeout: 1)
            async let second: Void = account.startSync(timeout: 1)
            _ = try await (first, second)
            try await account.startSync(timeout: 1)
            XCTAssertEqual(client.attempts, outcome == .timeout ? 1 : 2)
            let installed = outcome == .timeout ? failed : ready
            try await assertLive(account, client, installed)
            try await account.signOut()
            installed.assertStopped()
        }
    }

    func testAWaitingSyncStopsAtSignOutOrAnEndedLogin() async throws {
        for revoked in [false, true] {
            let slow = FakeSyncService(.timeout)
            let (account, _) = try made([slow])
            do { try await account.startSync(timeout: -1); XCTFail() }
            catch MatrixCoreError.timedOut("the first sync") {}
            if revoked {
                await account.stopSync()
                do { try await account.startSync(timeout: 1); XCTFail() } catch MatrixCoreError.loginEnded {}
            } else { try await account.signOut() }
            slow.assertStopped()
        }
    }

    // a kept sync that a later try waits for again is still the one that stops.
    func testAKeptSyncStillStops() async throws {
        for revoked in [false, true] {
            let slow = FakeSyncService(.timeout)
            let (account, client) = try made([slow])
            for _ in 0..<2 {
                do { try await account.startSync(timeout: -1); XCTFail() }
                catch MatrixCoreError.timedOut("the first sync") {}
            }
            let again = Task { try await account.startSync(timeout: 5) }
            try await waitFor(2, "the second start") { account.hasSyncStart }
            XCTAssert(slow.stateListeners == 1 && slow.stops == 0 && slow.watched)
            if revoked {
                await account.stopSync()
                do { try await again.value; XCTFail() } catch MatrixCoreError.loginEnded {}
            } else {
                try await account.signOut()
                do { try await again.value; XCTFail() } catch is CancellationError {}
            }
            XCTAssertEqual(client.attempts, 1)
            XCTAssertEqual(slow.starts, 1)
            XCTAssertGreaterThanOrEqual(slow.stops, 1)
            XCTAssertFalse(slow.watched)
            slow.answer(.running)
            try await Task.sleep(nanoseconds: 100_000_000)
            try await client.assertSendQueueStarts(0)
            assertClean(account, client)
            if revoked { try await account.signOut() }
        }
    }

    // the first answer's chats show without the next ones, in the service's order. An account whose
    // rules need more than that answer still waits.
    func testTheFirstAnswerShowsTheNewestChats() async throws {
        let first = FakeSyncService(.firstAnswer)
        let (newest, client) = try made([first])
        try await newest.startSync(timeout: 1)
        try await assertLive(newest, client, first, backfills: false)
        XCTAssertEqual(newest.listedRooms, 330)
        // the sdk's backfill pages back the chats it finds at its start, so it waits for the next ones.
        first.answer(.running)
        try await waitFor(2, "the search backfill") { client.backfills == 1 }
        try await newest.signOut()
        // the command line answers once and exits: it waits for the next chats too.
        let (once, _) = try made([FakeSyncService(.firstAnswer)])
        once.waitForMoreChats()
        do { try await once.startSync(timeout: 0.2); XCTFail("answered with the newest chats only") }
        catch MatrixCoreError.timedOut("the first sync") {}
        try await once.signOut()
        // signed out before the next chats came: no backfill starts on the account that left.
        let (gone, goneClient) = try made([FakeSyncService(.firstAnswer)])
        try await gone.startSync(timeout: 1)
        try await gone.signOut()
        XCTAssertEqual(goneClient.backfills, 0)
    }

    func testScopesThatNeedMoreChatsAndAnUnorderedListWait() async throws {
        let needs = try ScopeSettings(json: nil).changing(kind: "space", id: "!s", field: "mute", value: "muted")
        for (outcome, settings) in [(FakeSyncOutcome.firstAnswer, needs as String?), (.unordered, nil)] {
            let service = FakeSyncService(outcome)
            let (waiting, client) = try made([service])
            if let settings { client.store[ScopeSettings.type] = settings }
            XCTAssertEqual(try ScopeSettings(json: settings).needsUnsyncedData, settings != nil)
            do { try await waiting.startSync(timeout: 0.2); XCTFail("showed \(outcome) too early") }
            catch MatrixCoreError.timedOut("the first sync") {}
            assertClean(waiting, client)
            try await waiting.signOut()
        }
    }

    // the messages an earlier launch left go at the start, and those a lost connection held go at its return.
    func testQueuedMessagesGoAtTheStartAndAtTheServersReturn() async throws {
        let service = FakeSyncService(.ready)
        let (offline, client) = try made([service])
        try await offline.startSync(timeout: 1)
        try await client.assertSendQueueStarts(1)
        service.outcome = .timeout
        service.fail()
        try await waitFor(3, "the sync with no server") { service.starts == 2 }
        try await Task.sleep(nanoseconds: 100_000_000)
        try await client.assertSendQueueStarts(1)
        let rooms = try prepareRecoverableSend(client)
        service.outcome = .ready
        service.fail()
        try await waitFor(4, "the sync once the server is back") { service.starts == 3 }
        try await waitFor(1, "the pending room queue to resume") { rooms.pending.starts.value == 1 }
        // The SDK starts all queues once after subscribing. Reconnect wakes only rooms with recoverable sends.
        try await client.assertSendQueueStarts(1)
        XCTAssertEqual(rooms.idle.starts.value, 0)
        try await offline.signOut()
    }

    // a login the server ended is asked once, also when its first sync never comes: neither the error that
    // comes with it, before or after the news, nor the list's own retry starts a sync again.
    func testAnEndedLoginIsAskedOnce() async throws {
        try await withThrowingTaskGroup(of: Void.self) { group in
            for outcome in [FakeSyncOutcome.ready, .timeout] {
                for errorFirst in [true, false] {
                    let service = FakeSyncService(outcome)
                    let (revoked, client) = try made([service])
                    group.addTask {
                        let changes = Counter()
                        revoked.onChange { _ in changes.add() }
                        let start = Task { try await revoked.startSync(timeout: 3) }
                        try await waitFor(2, "the sync's start") { service.starts >= 1 }
                        if outcome == .ready { try await start.value }
                        if errorFirst { service.fail() }
                        let told = changes.value
                        await revoked.stopSync()
                        XCTAssertGreaterThan(changes.value, told, "the list was not told the login ended")
                        if !errorFirst { service.fail() }
                        try await Task.sleep(nanoseconds: 1_500_000_000)
                        XCTAssert(service.starts == 1 && service.stops >= 1, "an ended login was asked again")
                        if outcome == .timeout {
                            // at a launch the list says so at once, not after the whole wait for an answer.
                            do { try await start.value; XCTFail() } catch MatrixCoreError.loginEnded {}
                            do { try await revoked.startSync(timeout: 0.5); XCTFail() } catch MatrixCoreError.loginEnded {}
                        } else { try await revoked.startSync(timeout: 0.5) }
                        XCTAssertEqual(client.attempts, 1, "an ended login opened another sync")
                        try await revoked.signOut()
                    }
                }
            }
            try await group.waitForAll()
        }
    }

    // back in front after a blip the room list never noticed: the queues start again, once per return,
    // and not for an ended login.
    func testAReturnToTheFrontStartsTheQueuesOnce() async throws {
        let (resumed, client) = try made([FakeSyncService(.ready)])
        try await resumed.startSync(timeout: 1)
        try await client.assertSendQueueStarts(1)
        let rooms = try prepareRecoverableSend(client)
        resumed.setForeground(true)
        try await waitFor(1, "the pending room queue to resume") { rooms.pending.starts.value == 1 }
        resumed.setForeground(true)
        try await Task.sleep(nanoseconds: 100_000_000)
        XCTAssertEqual(rooms.pending.starts.value, 1)
        resumed.setForeground(false)
        resumed.setForeground(true)
        try await waitFor(1, "the pending room queue to resume on the next return") { rooms.pending.starts.value == 2 }
        await resumed.stopSync()
        resumed.setForeground(false)
        resumed.setForeground(true)
        try await Task.sleep(nanoseconds: 100_000_000)
        XCTAssertEqual(rooms.pending.starts.value, 2)
        XCTAssertEqual(rooms.idle.starts.value, 0)
        // Foreground recovery wakes affected rooms without globally enabling the SDK queues again.
        try await client.assertSendQueueStarts(1)
        try await resumed.signOut()
    }

    // an ended login's token is dead: the bridges are not polled with it, now or on a later return to the front.
    func testAnEndedLoginStopsTheBridgeHealthPoll() async throws {
        let (account, _) = try made([])
        account.setForeground(true)
        account.watchBridgeHealth(["whatsapp"])
        XCTAssertTrue(account.hasBridgeHealthPoller)
        await account.stopSync()
        XCTAssertFalse(account.hasBridgeHealthPoller, "still polling after the login ended")
        account.setForeground(false)
        account.setForeground(true)
        account.watchBridgeHealth(["signal"])
        XCTAssertFalse(account.hasBridgeHealthPoller, "the poll started again")
        try await account.signOut()
    }

    // the login ends while the sync service is still being built: it is never started.
    func testALoginThatEndsWhileTheSyncIsBuiltNeverStartsIt() async throws {
        let unbuilt = FakeSyncService(.ready)
        let (early, client) = try made([unbuilt])
        client.whileBuilding = { await early.stopSync() }
        do { try await early.startSync(timeout: 1); XCTFail("an ended login started to sync") } catch MatrixCoreError.loginEnded {}
        XCTAssert(unbuilt.starts == 0 && unbuilt.stops == 1 && !unbuilt.watched, "an ended login was asked")
        assertClean(early, client)
        try await early.signOut()
    }

    // one end told twice leaves one start waiting, not two.
    func testOneEndToldTwiceStartsOnce() async throws {
        let twice = SyncKeeper(firstDelay: 0.05, longestDelay: 0.4), doubled = FakeSyncService(.ready)
        twice.start(doubled)
        doubled.fail()
        doubled.fail(.terminated)
        try await Task.sleep(nanoseconds: 600_000_000)
        XCTAssertEqual(doubled.starts, 1)
        await twice.stop()
    }

    func testSignOutDrainsAPendingStart() async throws {
        let pending = FakeSyncService(.timeout)
        let (account, client) = try made([pending])
        let start = Task { try await account.startSync(timeout: 5) }
        try await waitFor(2, "the sync's start") { pending.starts >= 1 }
        XCTAssert(account.hasSyncStart && account.roomEntries == nil)
        try await account.signOut()
        do { try await start.value; XCTFail() } catch is CancellationError {}
        do { try await account.startSync(timeout: 1); XCTFail() } catch is CancellationError {}
        pending.assertStopped()
        assertClean(account, client)
    }

    // a lost network, a session the server expired: the sync starts again, on the same room list.
    func testAFailedSyncStartsAgainUntilSignOut() async throws {
        let live = FakeSyncService(.ready)
        let (kept, client) = try made([live])
        try await kept.startSync(timeout: 1)
        live.fail()
        try await waitFor(3, "the sync after an error") { live.starts == 2 }
        XCTAssert(client.attempts == 1 && live.subscriptions == 1 && live.stops == 0)
        // signing out while it waits to start again: it stays stopped.
        live.fail(.terminated)
        try await kept.signOut()
        try await Task.sleep(nanoseconds: 2_500_000_000)
        XCTAssert(live.starts == 2 && live.stops == 1 && !live.watched, "the sync started again after sign-out")
    }

    // a server that refuses every sync is asked less and less often.
    func testARefusingServerIsAskedLessOften() async throws {
        let keeper = SyncKeeper(firstDelay: 0.05, longestDelay: 0.4), refused = FakeSyncService(.ready)
        keeper.start(refused)
        let asked = Task { for await _ in refused.started.stream { refused.fail() } }
        await refused.start()
        try await Task.sleep(nanoseconds: 2_000_000_000)
        await keeper.stop()
        asked.cancel()
        XCTAssert((4...9).contains(refused.starts), "\(refused.starts) starts in 2 s")
    }

    // the server ended the login: the app's list shows the chats this device keeps, beside its notice to sign
    // in again. every other ask, the command line's among them, still hears that the login ended.
    func testTheInboxKeepsItsStoredChatsOnceTheLoginEnded() async throws {
        let (account, client) = try made([])
        client.knownRooms = [FakeRoom("!a")]
        await account.stopSync()
        let inbox = try await account.scopedInbox()
        XCTAssertEqual(inbox.chats.map(\.id), ["!a"], "the stored chats are gone")
        do { _ = try await account.rooms(); XCTFail("an ended login read as a live one") } catch MatrixCoreError.loginEnded {}
        try await account.signOut()
        do { _ = try await account.scopedInbox(); XCTFail("read an account that signs out") } catch is CancellationError {}
        let (failing, _) = try made([FakeSyncService(.timeout)])
        do { _ = try await failing.scopedInbox(timeout: 0.2); XCTFail("hid a failed sync") } catch MatrixCoreError.timedOut {}
        try await failing.signOut()
    }

    func testWaitingForMoreChatsSkipsPreviewNameLookupsAfterExpiry() async throws {
        let (account, client) = try made([])
        let room = InboxRoom("!a:x")
        room.isGroup = true
        room.latest = .remote(timestamp: 50, sender: "@s:x", isOwn: false, profile: .pending, content: textContent("hello"))
        client.knownRooms = [room]
        account.waitForMoreChats()
        await account.newestMessages.stop()
        _ = try await account.storedRooms()
        XCTAssertEqual(room.memberReads, 1)
        await account.stopSync()
        _ = try await account.storedRooms()
        XCTAssertEqual(room.memberReads, 1, "an expired login started another member lookup")
    }

    func testAnEndedLoginStopsPreviewNameLookups() async throws {
        let (account, _) = try made([])
        let names = account.previewNames
        let members = (1...12).map { PreviewNames.Member(room: "!room\($0)", user: "@sender:test") }
        let gates = Dictionary(uniqueKeysWithValues: members.map { ($0, AsyncStream<Void>.makeStream()) })
        let started = Counter(), cancelled = Counter(), fresh = Counter()
        let batchDone = XCTestExpectation(description: "the original batch finished without cancellation")
        let freshDone = XCTestExpectation(description: "a fresh request finished after expiry")
        names.ask(members, settled: true, fetch: { member in
            started.add()
            var gate = gates[member]!.stream.makeAsyncIterator()
            if await gate.next() == nil { cancelled.add() }
            return "Sender"
        }, done: { batchDone.fulfill() })

        do {
            try await waitFor(2, "four preview-name lookups") { started.value == 4 }
        } catch {
            await names.stop()
            throw error
        }
        await account.stopSync()
        XCTAssertTrue(account.loginHasEnded)
        XCTAssertEqual(cancelled.value, 4, "expiry should drain the four active requests")

        for gate in gates.values { gate.continuation.yield(()); gate.continuation.finish() }
        let newMember = PreviewNames.Member(room: "!fresh", user: "@sender:test")
        names.ask([newMember], settled: false, fetch: { _ in nil }, done: {})
        let accepted = names.waits
        XCTAssertFalse(accepted, "an expired login accepted a fresh lookup")
        names.ask([newMember], settled: true, fetch: { _ in
            fresh.add()
            return "Sender"
        }, done: { freshDone.fulfill() })

        // Let the unfixed code drain so a red run counts both queued and fresh requests.
        if accepted { await fulfillment(of: [batchDone, freshDone], timeout: 2) }
        await names.stop()
        XCTAssertEqual(started.value, 4, "expiry started queued preview-name lookups")
        XCTAssertEqual(fresh.value, 0, "expiry started a fresh preview-name lookup")
    }
}
