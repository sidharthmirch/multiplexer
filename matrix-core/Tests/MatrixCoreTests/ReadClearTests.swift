@testable import MatrixCore
import MatrixRustSDK
import XCTest

/// Reading a chat clears its unread badge on this device at once: a refused receipt brings it back, and
/// a later message counts again.
final class ReadClearTests: XCTestCase {
    override class func setUp() { URLProtocol.registerClass(FakeHomeserver.self) }
    override class func tearDown() { URLProtocol.unregisterClass(FakeHomeserver.self) }

    func testTheBadgeClearsBeforeTheReceiptIsAnswered() async throws {
        let (account, room) = try account(unread: 3, mentions: 1, marked: true)
        let told = Told()
        account.onChange { change in if case .rooms = change { told.count += 1 } }
        try await expect(account, [3, 1, 1])
        let read = Task { try await account.markRead(roomId: "!a") }
        try await room.asked(1)
        XCTAssertGreaterThan(told.count, 0, "the list is not told")
        try await expect(account, [0, 0, 0])
        room.answer(1, nil)
        try await read.value
        try await expect(account, [0, 0, 0], "the receipt was taken, and no sync brought it back yet")
        room.synced(unread: 0, receipt: "$read")
        try await expect(account, [0, 0, 0])
        // the next message is new, whatever was read before it.
        room.message(at: 20, unread: 1)
        try await expect(account, [1, 0, 0])
    }

    func testBurstDuringReadCountsEveryArrivalWithoutReopening() async throws {
        for batches in [[1], [1, 2], [3]] {
            let client = FakeClient()
            client.services = [FakeSyncService(.ready)]
            let (account, room) = try account(unread: 1, client: client)
            try await account.startSync(timeout: 2)
            let read = Task { try await account.markRead(roomId: "!a") }
            try await room.asked(1)
            try await expect(account, [0, 0, 0])
            // Sliding sync returns only the last timelineLimit events in a batch.
            // The SDK counts those events, even when the batch was limited.
            var arrivals = 0, delivered: UInt64 = 0
            for batch in batches {
                arrivals += batch
                delivered += UInt64(min(batch, client.timelineLimit))
                room.message(at: 10 + UInt64(arrivals), unread: 1 + delivered)
                try await expect(account, [arrivals, 0, 0])
            }
            room.answer(1, nil)
            try await read.value
            room.synced(unread: delivered, receipt: "$read")
            try await expect(account, [arrivals, 0, 0])
            // A second device advances the receipt without changing the preview.
            room.synced(unread: 1, receipt: "$later")
            try await expect(account, [1, 0, 0])
            room.synced(unread: 0, receipt: "$end")
            try await expect(account, [0, 0, 0])
        }
    }

    func testArrivalsCountWhetherTheStoreStillIncludesTheOpeningMessageOrNot() async throws {
        for baseline: UInt64 in [0, 1] {
            let (account, room) = try account(unread: 1)
            let read = Task { try await account.markRead(roomId: "!a") }
            try await room.asked(1)
            for arrival in 1...3 {
                room.message(at: 10 + UInt64(arrival), unread: baseline + UInt64(arrival))
                try await expect(account, [arrival, 0, 0])
                try await expect(account, [arrival, 0, 0], "refreshing the same preview")
            }
            room.answer(1, nil)
            try await read.value
            try await expect(account, [3, 0, 0])
            room.synced(unread: 1, receipt: "$otherDevice")
            try await expect(account, [1, 0, 0])
            room.synced(unread: 0, receipt: "$end")
            try await expect(account, [0, 0, 0])
        }
    }

    func testOnlyTheShownMemberClearsAndItsBurstCountsInTheMerge() async throws {
        let (account, room) = try account(unread: 1)
        let merge = ChatMerge(id: "pair", name: "", rooms: ["!a", "!b"], defaultRoom: "!a")
        var other = RoomSummary(id: "!b", name: "", isDirect: true, lastMessage: "", lastSenderName: "", lastIsOwn: false, lastTimestamp: 5, unreadCount: 2)
        let read = Task { try await account.markRead(roomId: "!a") }
        try await room.asked(1)
        for count in [0, 3] {
            if count > 0 { room.message(at: 20, unread: 4) }
            let rooms = try await account.storedRooms()
            account.readWrites.fill(&other, receipt: "$other")
            let folded = MergeStore.fold(rooms + [other], [merge])
            XCTAssertEqual(folded.first { $0.id == "!a" }?.unreadCount, count)
            XCTAssertEqual(folded.first { $0.id == "!b" }?.unreadCount, 2)
            XCTAssertEqual(folded.first { $0.id == merge.chatId }?.unreadCount, count + 2)
        }
        room.answer(1, nil)
        try await read.value
    }

    func testARefusedReceiptBringsTheBadgeBack() async throws {
        for failure in [refusal(403), refusal(404)] {
            let (account, room) = try account(unread: 3, mentions: 1, marked: true)
            let told = Told()
            let read = Task { try await account.markRead(roomId: "!a") }
            try await room.asked(1)
            try await expect(account, [0, 0, 0], "\(failure)")
            account.onChange { change in if case .rooms = change { told.count += 1 } }
            room.answer(1, failure)
            do { try await read.value; XCTFail("no failure told: \(failure)") } catch {}
            XCTAssertGreaterThan(told.count, 0, "the list is not told: \(failure)")
            try await expect(account, [3, 1, 1], "\(failure)")
            XCTAssertFalse(account.readWrites.needsReceipt("!a"))
            XCTAssertEqual(room.attempts, 1)
            XCTAssertEqual(room.unmarked, 0, "a chat that was not read lost its mark")
            // the next try is a new one.
            let again = Task { try await account.markRead(roomId: "!a") }
            try await room.asked(2)
            try await expect(account, [0, 0, 0], "\(failure)")
            room.answer(2, nil)
            try await again.value
        }
    }

    func testAMessageAfterOpeningCountsAgain() async throws {
        let (account, room) = try account(unread: 3)
        let read = Task { try await account.markRead(roomId: "!a") }
        try await room.asked(1)
        // before the answer, on top of those just read.
        room.message(at: 20, unread: 4)
        try await expect(account, [1, 0, 0])
        room.answer(1, nil)
        try await read.value
        try await expect(account, [1, 0, 0])
        // the receipt is in: only the new one is left.
        room.synced(unread: 1, receipt: "$read")
        try await expect(account, [1, 0, 0])
        room.message(at: 30, unread: 2)
        try await expect(account, [2, 0, 0])
    }

    /// One sync brings the receipt and as many new messages as were read: the count is the same number.
    func testAsManyNewMessagesAsWereReadStillCount() async throws {
        let (account, room) = try account(unread: 2)
        let read = Task { try await account.markRead(roomId: "!a") }
        try await room.asked(1)
        room.answer(1, nil)
        try await read.value
        try await expect(account, [0, 0, 0])
        room.synced(unread: 2, receipt: "$read", newest: 30)
        try await expect(account, [2, 0, 0])
    }

    func testTwoReadsRunInOrderAndTheNewerReadKeepsShowing() async throws {
        let (account, room) = try account(unread: 1)
        let first = Task { try await account.markRead(roomId: "!a") }
        try await room.asked(1)
        room.message(at: 20, unread: 2)
        let told = Told()
        account.onChange { if case .rooms = $0 { told.count += 1 } }
        let second = Task { try await account.markRead(roomId: "!a") }
        try await waitFor(2, "the newer read to show") { told.count > 0 }
        XCTAssertEqual(room.attempts, 1)
        try await expect(account, [0, 0, 0])
        room.answer(1, refusal(403))
        _ = await first.result
        try await room.asked(2)
        try await expect(account, [0, 0, 0])
        room.answer(2, refusal(403))
        _ = await second.result
        try await expect(account, [2, 0, 0])
    }

    func testTransientFailuresKeepTheReadVisiblePastFiveAttempts() async throws {
        let (account, room) = try account(unread: 3, marked: true)
        let read = Task { try await account.markRead(roomId: "!a") }
        let offline = URLError(.notConnectedToInternet)
        let throttled = ClientError.Generic(msg: "timeline error", details: "Room(Http(Server(ClientApi(Error { status_code: 429, body: Standard(StandardErrorBody { kind: LimitExceeded(LimitExceeded { retry_after: Some(Delay(400ms)) }) }) }))))")
        let failures: [Error] = [throttled, offline, refusal(500), offline, throttled, refusal(500)]
        for (index, failure) in failures.enumerated() {
            try await room.asked(index + 1)
            try await expect(account, [0, 0, 0])
            let answered = ContinuousClock.now
            room.answer(index + 1, failure)
            let retried = await room.waitForAttempt(index + 2, within: .seconds(10))
            XCTAssertTrue(retried, "stopped retrying after attempt \(index + 1)")
            guard retried else { _ = await read.result; return }
            if index == 0 { XCTAssertGreaterThanOrEqual(answered.duration(to: .now), .milliseconds(400)) }
        }
        room.answer(7, nil)
        try await read.value
        XCTAssertEqual(room.writes, [false])
    }

    func testNewReadRespectsTheRoomsRetryAfter() async throws {
        for milliseconds in [UInt64(600), 60_000] {
            let (account, room) = try account(unread: 1)
            defer { account.readWrites.cancel() }
            let started = ContinuousClock.now
            room.refuses = { _ in
                ClientError.MatrixApi(kind: .limitExceeded(retryAfterMs: milliseconds), code: "M_LIMIT_EXCEEDED", msg: "", details: nil)
            }
            let unread = Task { try await account.setMarkedUnread(roomId: "!a", true) }
            try await waitFor(2, "the throttled unread write") { room.marks == 1 }
            let read = Task { try await account.markRead(roomId: "!a") }
            try await unread.value
            let sent = await room.waitForAttempt(1, within: .seconds(2))
            if sent { room.answer(1, nil) }
            if milliseconds == 60_000 {
                XCTAssertFalse(sent, "the new read bypassed the 60-second Retry-After")
            } else {
                XCTAssertTrue(sent, "the new read did not run when Retry-After expired")
                XCTAssertGreaterThanOrEqual(started.duration(to: .now), .milliseconds(Int64(milliseconds)))
            }
            if sent { try await read.value }
        }
    }

    func testRefusedFlagClearRestoresTheMarkWithoutResendingTheReceipt() async throws {
        for status in [403, 404] {
            let (account, room) = try account(unread: 1, marked: true)
            room.refuses = { $0 ? nil : refusal(status) }
            let read = Task { try await account.markRead(roomId: "!a") }
            try await room.asked(1)
            room.answer(1, nil)
            do { try await read.value; XCTFail("the clear succeeded") } catch {}
            try await expect(account, [1, 0, 1])
            room.synced(unread: 0, receipt: "$read")
            try await expect(account, [0, 0, 1])
            XCTAssertEqual(room.attempts, 1)
            XCTAssertEqual(room.unmarked, 1)
        }
    }

    /// An answer written before the receipt is back is the newest message, and not unread.
    func testYourOwnAnswerBringsNoBadge() async throws {
        let (account, room) = try account(unread: 3)
        let read = Task { try await account.markRead(roomId: "!a") }
        try await room.asked(1)
        for (own, left) in [(true, 0), (false, 1)] {
            var row = RoomSummary(id: "!a", name: "", isDirect: true, lastMessage: "hi", lastSenderName: "", lastIsOwn: own, lastTimestamp: 20, unreadCount: 3)
            account.readWrites.fill(&row, receipt: "$before $before")
            XCTAssertEqual(row.unreadCount, left, "own \(own)")
        }
        room.answer(1, nil)
        try await read.value
    }

    func testMarkedUnreadWhileItsReceiptIsOnItsWayStaysMarked() async throws {
        let (account, room) = try account(unread: 1)
        let read = Task { try await account.markRead(roomId: "!a") }
        try await room.asked(1)
        let told = Told()
        account.onChange { if case .rooms = $0 { told.count += 1 } }
        let mark = Task { try await account.setMarkedUnread(roomId: "!a", true) }
        try await waitFor(2, "the mark to show") { told.count > 0 }
        XCTAssertEqual(room.marks, 0)
        room.answer(1, nil)
        try await read.value
        try await mark.value
        try await expect(account, [0, 0, 1])
        XCTAssertEqual(room.unmarked, 0)
    }

    func testManualMarkWinsEvenWhenTheEarlierFlagClearIsAlreadyWriting() async throws {
        let (account, room) = try account(unread: 1, marked: true)
        let gate = AsyncStream<Void>.makeStream()
        room.clearing = { for await _ in gate.stream {} }
        let read = Task { try await account.markRead(roomId: "!a") }
        try await room.asked(1)
        room.answer(1, nil)
        try await waitFor(2, "the clear to start") { room.unmarked == 1 }
        let mark = Task { try await account.setMarkedUnread(roomId: "!a", true) }
        try await waitForMark(account, true)
        gate.continuation.finish()
        try await read.value
        try await mark.value
        XCTAssertEqual(room.writes, [false, true])
        room.synced(unread: 0, receipt: "$read")
        try await expect(account, [0, 0, 1])
    }

    /// The clear of an earlier read can be slow: the mark shows at once, and it stays once the clear is in.
    func testAMarkShowsBeforeASlowClearEnds() async throws {
        let (account, room, read, gate) = try await clearing()
        defer { gate.finish() }
        let told = Told()
        account.onChange { change in if case .rooms = change { told.count += 1 } }
        let mark = Task { try await account.setMarkedUnread(roomId: "!a", true) }
        try await waitFor(2, "the list to hear of the mark") { told.count > 0 }
        try await expect(account, [0, 0, 1], "the mark waits for the clear")
        try await Task.sleep(for: .seconds(31))
        try await expect(account, [0, 0, 1], "the mark is still waiting for the clear after 30 seconds")
        XCTAssertEqual(room.writes, [], "the mark was written before the clear ended")
        gate.finish()
        try await read.value
        try await mark.value
        XCTAssertEqual(room.writes, [false, true])
        try await expect(account, [0, 0, 1])
    }

    func testReadBehindAnUnreadWriteWaitsForIt() async throws {
        let (account, room) = try account(unread: 1)
        let gate = AsyncStream<Void>.makeStream()
        defer { gate.continuation.finish() }
        room.marking = { for await _ in gate.stream {} }
        let mark = Task { try await account.setMarkedUnread(roomId: "!a", true) }
        try await waitFor(2, "the unread write to start") { room.marks == 1 }
        let told = Told()
        account.onChange { change in if case .rooms = change { told.count += 1 } }
        let read = Task { try await account.markRead(roomId: "!a") }
        try await waitFor(2, "the read to be shown") { told.count > 0 }
        try await expect(account, [0, 0, 0])
        XCTAssertEqual(room.attempts, 0, "the receipt overtook the running unread write")
        gate.continuation.finish()
        try await mark.value
        try await room.asked(1)
        room.answer(1, nil)
        try await read.value
        XCTAssertEqual(room.writes, [true, false])
    }

    /// The clear's failure is not the mark's, and the mark's own takes only the mark back.
    func testARefusedFlagWriteTakesBackOnlyItsOwnChange() async throws {
        for refused in [false, true] {
            for status in [403, 404] {
                let (account, room, read, gate) = try await clearing()
                let mark = Task { try await account.setMarkedUnread(roomId: "!a", true) }
                try await waitForMark(account, true)
                room.refuses = { $0 == refused ? refusal(status) : nil }
                // the mark waits here once the clear has ended.
                let writing = AsyncStream<Void>.makeStream()
                room.marking = { for await _ in writing.stream {} }
                gate.finish()
                let cleared = await read.result
                try await waitFor(2, "the mark's write") { room.marks == 1 }
                room.synced(unread: 0, receipt: "$read")
                try await expect(account, [0, 0, 1], "the clear's end took the mark: \(status)")
                writing.continuation.finish()
                let marked = await mark.result
                XCTAssertEqual([cleared, marked].map { (try? $0.get()) == nil }, [!refused, refused], "\(status)")
                room.synced(unread: 0, receipt: "$read")
                XCTAssertEqual(room.writes, [refused ? false : true])
                try await expect(account, [0, 0, refused ? 0 : 1], "\(status)")
            }
        }
    }

    func testOnlyTheLatestQueuedChoiceIsSent() async throws {
        let (account, room, first, gate) = try await clearing()
        defer { gate.finish() }
        let mark = Task { try await account.setMarkedUnread(roomId: "!a", true) }
        try await waitForMark(account, true)
        let read = Task { try await account.markRead(roomId: "!a") }
        try await waitForMark(account, false)
        XCTAssertEqual(room.attempts, 1)
        gate.finish()
        try await room.asked(2)
        room.answer(2, nil)
        try await first.value
        try await mark.value
        try await read.value
        XCTAssertEqual(room.writes, [false])
    }

    func testUnreadSupersedesAReadThatHasNotSentItsReceipt() async throws {
        let (account, room) = try account(unread: 1)
        let gate = AsyncStream<Void>.makeStream()
        defer { gate.continuation.finish() }
        room.marking = { for await _ in gate.stream {} }
        let first = Task { try await account.setMarkedUnread(roomId: "!a", true) }
        try await waitFor(2, "the unread write to start") { room.marks == 1 }
        let read = Task { try await account.markRead(roomId: "!a") }
        try await waitForMark(account, false)
        let last = Task { try await account.setMarkedUnread(roomId: "!a", true) }
        try await waitForMark(account, true)
        gate.continuation.finish()
        try await first.value
        try await read.value
        try await last.value
        XCTAssertEqual(room.attempts, 0)
    }

    func testAnOppositeFlagWaitsForTheSDKStoreAfterTheFirstWriteReturns() async throws {
        for startingMarked in [true, false] {
            let (account, room) = try account(unread: 0, marked: startingMarked)
            room.delayFlagSync = true
            try await account.setMarkedUnread(roomId: "!a", !startingMarked)
            try await expect(account, [0, 0, startingMarked ? 0 : 1])
            let opposite = Task { try await account.setMarkedUnread(roomId: "!a", startingMarked) }
            try await waitForMark(account, startingMarked)
            try await Task.sleep(for: .milliseconds(100))
            XCTAssertEqual(room.skippedFlags, 0, "the SDK would skip the opposite write against stale RoomInfo")
            XCTAssertEqual(room.writes, [!startingMarked])
            room.marked = !startingMarked
            try await opposite.value
            XCTAssertEqual(room.writes, [!startingMarked, startingMarked])
            room.marked = startingMarked
            try await expect(account, [0, 0, startingMarked ? 1 : 0])
        }
    }

    func testRemoteReadAfterConfirmedMarkDoesNotCauseARepairWrite() async throws {
        let (account, room) = try account(unread: 0)
        try await account.setMarkedUnread(roomId: "!a", true)
        try await expect(account, [0, 0, 1])
        room.marked = false
        room.synced(unread: 0, receipt: "$remoteRead")
        try await expect(account, [0, 0, 0])
        XCTAssertEqual(room.writes, [true])
        XCTAssertEqual(room.attempts, 0)
    }

    func testRemoteReadCanBeTheFirstFlagSyncAfterOurUnreadWrite() async throws {
        let client = FakeClient()
        let (account, room) = try account(unread: 0, client: client)
        room.delayFlagSync = true
        try await account.setMarkedUnread(roomId: "!a", true)
        try await expect(account, [0, 0, 1])
        // The next sync can coalesce the unread echo and the second device's read.
        client.roomFlagListeners["!a"]?.onChange(event: .markedUnread(unread: false), roomId: "!a")
        room.synced(unread: 0, receipt: "$remoteRead")
        try await expect(account, [0, 0, 0])
        XCTAssertEqual(room.writes, [true])
        XCTAssertTrue(client.roomFlagListeners.isEmpty)
    }

    func testReadSendsAReceiptWhenRemoteReadSyncPrecedesTheUnreadResponse() async throws {
        let client = FakeClient()
        let (account, room) = try account(unread: 1, client: client)
        defer { account.readWrites.cancel() }
        room.delayFlagSync = true
        let gate = AsyncStream<Void>.makeStream()
        defer { gate.continuation.finish() }
        room.marking = { for await _ in gate.stream {} }
        let unread = Task { try await account.setMarkedUnread(roomId: "!a", true) }
        try await waitFor(2, "the unread write to start") { room.marks == 1 }
        let listener = try XCTUnwrap(client.roomFlagListeners["!a"])
        room.synced(unread: 0, receipt: "$remoteRead")
        listener.onChange(event: .markedUnread(unread: false), roomId: "!a")
        gate.continuation.finish()
        try await unread.value

        room.message(at: 20, unread: 1)
        let read = Task { try await account.markRead(roomId: "!a") }
        let sent = await room.waitForAttempt(1, within: .seconds(5))
        XCTAssertTrue(sent, "the receipt waited for a flag sync that already arrived")
        guard sent else { return }
        room.answer(1, nil)
        try await read.value
        XCTAssertEqual(room.writes, [true])
    }

    func testStopAndSignOutWaitForInFlightAndCancelQueuedAndRetryingWork() async throws {
        for signOut in [false, true] {
            let client = FakeClient()
            let (account, room) = try account(unread: 1, client: client)
            let retrying = ReadRoom("!retry")
            retrying.refuses = { _ in
                ClientError.MatrixApi(kind: .limitExceeded(retryAfterMs: 60_000), code: "M_LIMIT_EXCEEDED", msg: "", details: nil)
            }
            client.knownRooms = [room, retrying]
            let read = Task { try await account.markRead(roomId: "!a") }
            try await room.asked(1)
            let mark = Task { try await account.setMarkedUnread(roomId: "!a", true) }
            try await waitForMark(account, true)
            let retry = Task { try await account.setMarkedUnread(roomId: "!retry", true) }
            try await waitFor(2, "the throttled write") { retrying.marks == 1 }
            let finished = Told()
            let stop = Task {
                if signOut { try await account.signOut() } else { await account.stopSync() }
                finished.count += 1
            }
            try await Task.sleep(for: .milliseconds(100))
            XCTAssertEqual(finished.count, 0, "shutdown returned before the receipt ended")
            room.answer(1, nil)
            try await stop.value
            for action in [read, mark, retry] {
                guard case .failure = await action.result else { XCTFail("write survived shutdown"); continue }
            }
            do { try await account.setMarkedUnread(roomId: "!a", true); XCTFail("new action after shutdown") } catch {}
            XCTAssertEqual(room.writes, [], "an SDK flag write ran during or after shutdown")
            XCTAssertEqual(retrying.marks, 1)
            XCTAssertTrue(client.roomFlagListeners.isEmpty)
        }
    }

    func testBulkUnreadReturnsOnceQueuedAndRetriesOfflineRooms() async throws {
        let client = FakeClient()
        let (account, room) = try account(unread: 0, client: client)
        defer { account.readWrites.cancel() }
        let other = ReadRoom("!b")
        client.knownRooms = [room, other]
        room.refuses = { _ in URLError(.notConnectedToInternet) }
        let returned = Told()
        let change = Task {
            try await account.change(chatIds: ["!a", "!b"], .unread)
            returned.count += 1
        }
        try await waitFor(2, "bulk selection to finish offline") { returned.count == 1 }
        try await waitFor(2, "the offline room to retry") { room.marks >= 2 }
        try await waitFor(2, "the other room to be marked") { other.writes == [true] }
        XCTAssertEqual(room.writes, [])
        room.refuses = nil
        try await waitFor(3, "the online room to be marked") { room.writes == [true] }
        guard room.writes == [true] else { return }
        try await change.value
    }

    func testBulkReadReturnsBeforeReceiptsAreAnswered() async throws {
        let client = FakeClient()
        let (account, room) = try account(unread: 1, client: client)
        defer { account.readWrites.cancel() }
        let other = ReadRoom("!b")
        client.knownRooms = [room, other]
        let returned = Told()
        let change = Task {
            try await account.change(chatIds: ["!a", "!b"], .read)
            returned.count += 1
        }
        try await room.asked(1)
        try await other.asked(1)
        defer {
            if room.attempts == 1 { room.answer(1, nil) }
            if other.attempts == 1 { other.answer(1, nil) }
        }
        try await waitFor(2, "bulk selection to finish while receipts are pending") { returned.count == 1 }
        if returned.count == 1 { try await change.value }
    }

    func testCancelInterruptsTheRoomLookup() async throws {
        let queue = ReadWrites()
        let lookup = Told()
        let read = Task {
            try await queue.submit("!a", .read, timeout: 3, room: { timeout in
                lookup.count += 1
                try await Task.sleep(for: .seconds(timeout))
                throw CancellationError()
            }, snapshot: { _ in throw CancellationError() }, observeFlag: { _ in nil }, changed: {})
        }
        try await waitFor(2, "the room lookup to start") { lookup.count == 1 }
        let workers = queue.cancel()
        let stopped = Told()
        let drain = Task {
            for worker in workers { await worker.value }
            stopped.count += 1
        }
        try await waitFor(1, "shutdown to interrupt the room lookup") { stopped.count == 1 }
        await drain.value
        guard case .failure = await read.result else { return XCTFail("read survived shutdown") }
    }

    func testMergedActionReachesEachRealRoomWhileOneRoomIsBusy() async throws {
        let client = FakeClient()
        let (account, room) = try account(unread: 0, client: client)
        let other = ReadRoom("!b")
        client.knownRooms = [room, other]
        let merge = ChatMerge(id: "pair", name: "", rooms: ["!a", "!b"], defaultRoom: "!a")
        client.store[MergeStore.type] = MergeStore.json([merge])
        let read = Task { try await account.markRead(roomId: "!a") }
        try await room.asked(1)
        let change = Task { try await account.change(chatIds: [merge.chatId], .unread, waitForReadWrites: true) }
        try await waitFor(2, "the second room's unread write") { other.marks == 1 }
        XCTAssertEqual(room.marks, 0)
        room.answer(1, nil)
        try await read.value
        try await change.value
        XCTAssertEqual(room.writes, [true])
        XCTAssertEqual(other.writes, [true])

        _ = try await account.storedRooms()
        let clear = Task { try await account.change(chatIds: [merge.chatId], .read, waitForReadWrites: true) }
        try await room.asked(2)
        try await other.asked(1)
        room.answer(2, nil)
        other.answer(1, nil)
        try await clear.value
        XCTAssertEqual(room.writes, [true, false])
        XCTAssertEqual(other.writes, [true, false])
    }

    private func waitForMark(_ account: MatrixAccount, _ marked: Bool) async throws {
        let until = ContinuousClock.now + .seconds(2)
        repeat {
            if try await account.storedRooms().first(where: { $0.id == "!a" })?.isMarkedUnread == marked { return }
            try await Task.sleep(for: .milliseconds(10))
        } while ContinuousClock.now < until
        XCTFail("the new unread choice did not show")
    }

    /// A marked chat that was read, while the clear of its mark waits for the gate.
    private func clearing() async throws -> (MatrixAccount, ReadRoom, Task<Void, Error>, AsyncStream<Void>.Continuation) {
        let (account, room) = try account(unread: 1, marked: true)
        let gate = AsyncStream<Void>.makeStream()
        room.clearing = { for await _ in gate.stream {} }
        let read = Task { try await account.markRead(roomId: "!a") }
        try await room.asked(1)
        room.answer(1, nil)
        try await waitFor(2, "the clear to start") { room.unmarked == 1 }
        return (account, room, read, gate.continuation)
    }

    private func account(unread: UInt64, mentions: UInt64 = 0, marked: Bool = false, client: FakeClient = FakeClient()) throws -> (MatrixAccount, ReadRoom) {
        FakeHomeserverState.shared.reset()
        let room = ReadRoom("!a")
        (room.unread, room.mentions, room.marked) = (unread, mentions, marked)
        client.knownRooms = [room]
        return (try fakeAccount(client, in: self), room)
    }

    /// The chat's count, its mentions and its mark, as the list shows them.
    private func expect(_ account: MatrixAccount, _ badge: [Int], _ message: String = "", file: StaticString = #filePath, line: UInt = #line) async throws {
        let rooms = try await account.storedRooms()
        let row = try XCTUnwrap(rooms.first, file: file, line: line)
        XCTAssertEqual([row.unreadCount, row.unreadMentions, row.isMarkedUnread ? 1 : 0], badge, message, file: file, line: line)
    }
}

private func refusal(_ status: Int) -> ClientError {
    .MatrixApi(kind: .badStatus(status: UInt16(status), body: nil), code: "M_BAD_STATUS", msg: "", details: nil)
}

private final class Told: @unchecked Sendable {
    @FakeLocked var count = 0
}

/// A room whose receipts the test answers, and whose counts change only with its syncs.
private final class ReadRoom: FakeRoom, @unchecked Sendable {
    @FakeLocked var unread: UInt64 = 0
    @FakeLocked var mentions: UInt64 = 0
    @FakeLocked var marked = false
    @FakeLocked var delayFlagSync = false
    @FakeLocked var skippedFlags = 0
    @FakeLocked var unmarked = 0
    @FakeLocked var clearing: (() async -> Void)?
    /// The writes of the mark begun, what holds them up, the failure of a write, and the writes that went through.
    @FakeLocked var marks = 0
    @FakeLocked var marking: (() async -> Void)?
    @FakeLocked var refuses: ((Bool) -> Error?)?
    @FakeLocked var writes: [Bool] = []
    @FakeLocked private var newest: UInt64 = 10
    @FakeLocked private var receipt = "$before"
    @FakeLocked private var asks: [CheckedContinuation<Void, Error>] = []
    var attempts: Int { asks.count }

    override func roomInfo() async throws -> RoomInfo {
        var info = fakeRoomInfo(roomId)
        (info.numUnreadMessages, info.numUnreadMentions, info.isMarkedUnread) = (unread, mentions, marked)
        return info
    }
    override func latestEvent() async -> LatestEventValue {
        .remote(timestamp: newest, sender: "@b:x", isOwn: false, profile: .pending, content: textContent("hi"))
    }
    override func loadUserReceipt(receiptType: ReceiptType, thread: ReceiptThread, userId: String) async throws -> UserReceipt? {
        UserReceipt(eventId: receipt, receipt: Receipt(timestamp: 10))
    }
    override func markAsRead(receiptType: ReceiptType) async throws {
        try await withCheckedThrowingContinuation { asks.append($0) }
        // The pinned FFI's live timeline clears the flag internally when RoomInfo says it is set.
        if marked { try await setUnreadFlag(newValue: false) }
    }
    override func setUnreadFlag(newValue: Bool) async throws {
        if delayFlagSync, marked == newValue { skippedFlags += 1; return }
        if newValue { marks += 1; await marking?() } else { unmarked += 1; await clearing?() }
        if let failure = refuses?(newValue) { throw failure }
        writes.append(newValue)
        if !delayFlagSync { marked = newValue }
    }

    func asked(_ count: Int, file: StaticString = #filePath, line: UInt = #line) async throws {
        try await waitFor(5, "receipt \(count)", file: file, line: line) { self.asks.count >= count }
    }
    func waitForAttempt(_ count: Int, within timeout: Duration) async -> Bool {
        let end = ContinuousClock.now + timeout
        while ContinuousClock.now < end {
            if attempts >= count { return true }
            try? await Task.sleep(for: .milliseconds(10))
        }
        return false
    }

    func answer(_ number: Int, _ failure: Error?) {
        if let failure { asks[number - 1].resume(throwing: failure) } else { asks[number - 1].resume() }
    }
    func message(at time: UInt64, unread count: UInt64) { (newest, unread) = (time, count) }
    func synced(unread count: UInt64, receipt event: String, newest time: UInt64? = nil) {
        (unread, mentions, receipt) = (count, 0, event)
        if let time { newest = time }
    }
}
