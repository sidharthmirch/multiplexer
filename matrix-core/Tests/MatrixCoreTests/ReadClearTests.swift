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
            other.fillReads(account.chats, receipt: "$other")
            let folded = MergeStore.fold(rooms + [other], [merge])
            XCTAssertEqual(folded.first { $0.id == "!a" }?.unreadCount, count)
            XCTAssertEqual(folded.first { $0.id == "!b" }?.unreadCount, 2)
            XCTAssertEqual(folded.first { $0.id == merge.chatId }?.unreadCount, count + 2)
        }
        room.answer(1, nil)
        try await read.value
    }

    func testARefusedReceiptBringsTheBadgeBack() async throws {
        for failure in [FakeReceiptRefused(status: 403), FakeReceiptRefused(status: 429), FakeReceiptRefused(status: 500), URLError(.notConnectedToInternet)] as [Error] {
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
            XCTAssertFalse(account.chats.hasReads("!a"))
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

    /// Reading again while the first receipt is on its way: the first one's failure is not the second's.
    func testTwoReadsAtOnceEachEndOnTheirOwn() async throws {
        let (account, room) = try account(unread: 1)
        let first = Task { try await account.markRead(roomId: "!a") }
        try await room.asked(1)
        room.message(at: 20, unread: 2)
        let second = Task { try await account.markRead(roomId: "!a") }
        try await room.asked(2)
        try await expect(account, [0, 0, 0])
        room.answer(1, FakeReceiptRefused(status: 500))
        _ = try? await first.value
        try await expect(account, [0, 0, 0], "the second one is still on its way")
        room.answer(2, FakeReceiptRefused(status: 500))
        _ = try? await second.value
        try await expect(account, [2, 0, 0])
    }

    /// No answer (offline, a request that hangs), or one that no sync follows: the store's count shows again.
    func testAReadThatNothingConfirmsDoesNotHideTheBadgeForGood() async throws {
        for answered in [false, true] {
            let (account, room) = try account(unread: 3)
            account.chats.readPatience = 0.5
            let read = Task { try await account.markRead(roomId: "!a") }
            try await room.asked(1)
            if answered {
                room.answer(1, nil)
                try await read.value
            }
            try await expect(account, [0, 0, 0], "answered \(answered)")
            let told = Told()
            account.onChange { change in if case .rooms = change { told.count += 1 } }
            try await waitFor(5, "the list to look again") { told.count > 0 }
            try await expect(account, [3, 0, 0], "answered \(answered)")
            if !answered { room.answer(1, URLError(.timedOut)) }
            _ = try? await read.value
        }
    }

    /// An answer written before the receipt is back is the newest message, and not unread.
    func testYourOwnAnswerBringsNoBadge() {
        let chats = ChatStates()
        chats.startRead(chats.newRead(), of: "!a", unread: 3, mentions: 0, newest: 10, receipt: "$before")
        for (own, left) in [(true, 0), (false, 1)] {
            var row = RoomSummary(id: "!a", name: "", isDirect: true, lastMessage: "hi", lastSenderName: "", lastIsOwn: own, lastTimestamp: 20, unreadCount: 3)
            row.fillReads(chats, receipt: "$before")
            XCTAssertEqual(row.unreadCount, left, "own \(own)")
        }
    }

    func testMarkedUnreadWhileItsReceiptIsOnItsWayStaysMarked() async throws {
        let (account, room) = try account(unread: 1)
        let read = Task { try await account.markRead(roomId: "!a") }
        try await room.asked(1)
        try await account.setMarkedUnread(roomId: "!a", true)
        room.answer(1, nil)
        try await read.value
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
        try await waitFor(2, "the newer mark") { !account.chats.canClearMark(1, of: "!a") }
        gate.continuation.finish()
        try await read.value
        try await mark.value
        XCTAssertTrue(room.marked)
        try await expect(account, [0, 0, 1])
    }

    /// The clear of an earlier read can be slow: the mark shows at once, and it stays once the clear is in.
    func testAMarkShowsBeforeASlowClearEnds() async throws {
        let (account, room, read, gate) = try await clearing()
        let told = Told()
        account.onChange { change in if case .rooms = change { told.count += 1 } }
        let mark = Task { try await account.setMarkedUnread(roomId: "!a", true) }
        try await waitFor(2, "the list to hear of the mark") { told.count > 0 }
        try await expect(account, [0, 0, 1], "the mark waits for the clear")
        XCTAssertEqual(room.writes, [], "the mark was written before the clear ended")
        gate.finish()
        try await read.value
        try await mark.value
        XCTAssertEqual(room.writes, [false, true])
        try await expect(account, [0, 0, 1])
    }

    /// The clear's failure is not the mark's, and the mark's own takes only the mark back.
    func testARefusedFlagWriteTakesBackOnlyItsOwnChange() async throws {
        for refused in [false, true] {
            for status in [403, 429, 500] {
                let (account, room, read, gate) = try await clearing()
                // the receipt cleared the flag itself, and a sync brought that.
                if !refused { room.marked = false }
                let mark = Task { try await account.setMarkedUnread(roomId: "!a", true) }
                try await waitFor(2, "the mark") { !account.chats.canClearMark(1, of: "!a") }
                room.refuses = { $0 == refused ? refusal(status) : nil }
                // the mark waits here once the clear has ended.
                let writing = AsyncStream<Void>.makeStream()
                room.marking = { for await _ in writing.stream {} }
                gate.finish()
                let cleared = await read.result
                try await waitFor(2, "the mark's write") { room.marks == 1 }
                try await expect(account, [0, 0, 1], "the clear's end took the mark: \(status)")
                writing.continuation.finish()
                let marked = await mark.result
                XCTAssertEqual([cleared, marked].map { (try? $0.get()) == nil }, [!refused, refused], "\(status)")
                XCTAssertEqual(room.writes, [refused ? false : true])
                try await expect(account, [0, 0, refused ? 0 : 1], "\(status)")
            }
        }
    }

    /// A read after the mark shows at once too, and a mark refused only then does not bring anything back.
    func testAReadAfterAWaitingMarkWinsOverTheMarksFailure() async throws {
        let (account, room, first, gate) = try await clearing()
        room.refuses = { $0 ? refusal(500) : nil }
        let mark = Task { try await account.setMarkedUnread(roomId: "!a", true) }
        try await waitFor(2, "the mark") { !account.chats.canClearMark(1, of: "!a") }
        try await expect(account, [0, 0, 1])
        let second = Task { try await account.markRead(roomId: "!a") }
        try await room.asked(2)
        try await expect(account, [0, 0, 0])
        room.answer(2, nil)
        try await waitFor(2, "the second read's answer") { !account.chats.hidesMark("!a") }
        try await Task.sleep(nanoseconds: 50_000_000)
        try await expect(account, [0, 0, 0], "the newer read waits for the older writes")
        gate.finish()
        try await first.value
        _ = await mark.result
        try await second.value
        XCTAssertEqual(room.writes, [false, false])
        try await expect(account, [0, 0, 0])
    }

    /// The sdk writes no flag its store already has, and the store has the clear only after a sync.
    func testAChatMarkedUnreadAgainBeforeASyncBringsTheClearStaysUnread() async throws {
        let (account, room, client) = try flagged(true)
        try await account.markRead(roomId: "!a")
        XCTAssertEqual(room.onServer, false)
        try await expect(account, [0, 0, 0])
        try await account.setMarkedUnread(roomId: "!a", true)
        try await expect(account, [0, 0, 1])
        XCTAssertEqual(room.onServer, true, "the server keeps the chat read")
        // a sync that was on its way brings the clear, and the next one the mark.
        room.marked = false
        try await expect(account, [0, 0, 1], "the clear took the mark")
        room.sync()
        try await expect(account, [0, 0, 1])

        // a relaunch has only the store and the server.
        let next = try fakeAccount(client, in: self)
        try await expect(next, [0, 0, 1], "after a relaunch")
        room.sync()
        try await expect(next, [0, 0, 1], "after a relaunch and a sync")

        // a later read takes the mark, also when it was set again just before.
        try await next.setMarkedUnread(roomId: "!a", false)
        try await next.setMarkedUnread(roomId: "!a", true)
        try await next.markRead(roomId: "!a")
        XCTAssertEqual(room.onServer, false)
        room.sync()
        try await expect(next, [0, 0, 0])
        // and one that comes to an unmarked chat writes nothing.
        let writes = FakeHomeserverState.shared.reads
        try await next.markRead(roomId: "!a")
        XCTAssertEqual(FakeHomeserverState.shared.reads, writes)
    }

    /// The same the other way round: a mark that no sync has brought yet, and then a read.
    func testAReadRightAfterAMarkTakesIt() async throws {
        let (account, room, _) = try flagged(false)
        try await account.setMarkedUnread(roomId: "!a", true)
        try await account.markRead(roomId: "!a")
        XCTAssertEqual(room.onServer, false, "the server keeps the mark")
        for marked in [true, false] {
            room.marked = marked
            try await expect(account, [0, 0, 0], "the store says \(marked)")
        }
    }

    func testAMarkWrittenWithoutTheSDKRefreshesItsLoginWaitsForABusyServerAndTellsARefusal() async throws {
        let (account, room, _) = try flagged(true)
        let server = FakeHomeserverState.shared
        try await account.markRead(roomId: "!a")
        server.token = "new"
        try await account.setMarkedUnread(roomId: "!a", true)
        XCTAssertEqual(room.onServer, true)
        try await account.markRead(roomId: "!a")
        for status in [429, 500] {
            try await account.setMarkedUnread(roomId: "!a", false)
            server.events["!a/m.marked_unread"] = nil
            server.foreign = (status, #"{"retry_after_ms":10}"#)
            let reads = server.reads
            let mark = Task { try await account.setMarkedUnread(roomId: "!a", true) }
            try await waitFor(3, "the first try") { server.reads > reads }
            server.foreign = nil
            try await mark.value
            XCTAssertEqual(room.onServer, true, "\(status)")
        }
        try await account.setMarkedUnread(roomId: "!a", false)
        server.foreign = (403, #"{"errcode":"M_FORBIDDEN"}"#)
        do {
            try await account.setMarkedUnread(roomId: "!a", true)
            XCTFail("the refusal was lost")
        } catch {}
        server.foreign = nil
        try await expect(account, [0, 0, 0], "a refused mark still shows")
    }

    /// The sdk's receipt clears the flag itself, and that clear can reach the server after a newer mark.
    func testAMarkMadeWhileTheReceiptClearsTheFlagIsKept() async throws {
        for fails in [false, true] {
            let (account, room, client) = try flagged(true)
            let (read, gate) = try await clearingByReceipt(account, room)
            // the answer is lost, and the clear lands.
            if fails { room.receiptFails = URLError(.timedOut) }
            try await account.setMarkedUnread(roomId: "!a", true)
            XCTAssertEqual(room.onServer, true, "the mark waits for the receipt")
            gate.finish()
            let result = await read.result
            XCTAssertEqual((try? result.get()) == nil, fails)
            XCTAssertEqual(room.onServer, true, "the receipt's clear took the mark")
            room.sync()
            try await expect(account, [0, 0, 1])
            try await expect(try fakeAccount(client, in: self), [0, 0, 1], "after a relaunch")
        }
    }

    /// What was asked for last wins, whatever comes before it while the receipt is on its way.
    func testAMarkTakenAwayAgainWhileTheReceiptIsOnItsWayStaysAway() async throws {
        let (account, room, client) = try flagged(true)
        let (read, gate) = try await clearingByReceipt(account, room)
        try await account.setMarkedUnread(roomId: "!a", true)
        try await account.setMarkedUnread(roomId: "!a", false)
        gate.finish()
        try await read.value
        XCTAssertEqual(room.onServer, false)
        room.sync()
        try await expect(try fakeAccount(client, in: self), [0, 0, 0], "after a relaunch")
    }

    /// The other order: the mark is on its way when the chat is read.
    func testAReadWhileTheMarkIsOnItsWayTakesIt() async throws {
        let (account, room, client) = try flagged(false)
        let gate = AsyncStream<Void>.makeStream()
        room.marking = { for await _ in gate.stream {} }
        let mark = Task { try await account.setMarkedUnread(roomId: "!a", true) }
        try await waitFor(2, "the mark's write") { room.marks == 1 }
        let read = Task { try await account.markRead(roomId: "!a") }
        try await waitFor(2, "the receipt") { room.receipts == 1 }
        gate.continuation.finish()
        try await mark.value
        try await read.value
        XCTAssertEqual(room.onServer, false)
        room.sync()
        try await expect(account, [0, 0, 0])
        try await expect(try fakeAccount(client, in: self), [0, 0, 0], "after a relaunch")
    }

    /// The server refuses the receipt's clear: the chat keeps its mark, also one made meanwhile.
    func testARefusedClearByTheReceiptKeepsTheMark() async throws {
        for (status, again) in [(403, false), (403, true), (500, false), (500, true)] {
            let (account, room, client) = try flagged(true)
            FakeHomeserverState.shared.events["!a/m.marked_unread"] = #"{"unread":true}"#
            let (read, gate) = try await clearingByReceipt(account, room)
            room.receiptFails = refusal(status)
            if again { try await account.setMarkedUnread(roomId: "!a", true) }
            gate.finish()
            let result = await read.result
            XCTAssertNil(try? result.get(), "the refusal was lost: \(status)")
            XCTAssertEqual(room.onServer, true, "\(status) \(again)")
            room.sync()
            try await expect(account, [0, 0, 1], "\(status) \(again)")
            try await expect(try fakeAccount(client, in: self), [0, 0, 1], "after a relaunch: \(status) \(again)")
        }
    }

    /// A merged chat's rooms are marked together: a slow one does not put off the others past a later read.
    func testAMergedChatMarkedAgainWhileOneOfItsRoomsIsClearedIsKept() async throws {
        let (account, a, client) = try flagged(true)
        let b = FlagRoom("!b")
        client.knownRooms.append(b)
        let merge = ChatMerge(id: "pair", name: "", rooms: ["!a", "!b"], defaultRoom: "!a")
        client.store[MergeStore.type] = MergeStore.json([merge])
        let (read, gate) = try await clearingByReceipt(account, a)
        try await account.change(chatIds: [merge.chatId], .unread)
        gate.finish()
        try await read.value
        XCTAssertEqual([a.onServer, b.onServer], [true, true])
        a.sync()
        b.sync()
        var row = try await MergeStore.fold(account.storedRooms(), [merge]).first { $0.id == merge.chatId }
        XCTAssertEqual(row?.isMarkedUnread, true)

        // one room's mark is slow, and the other room is read meanwhile.
        try await account.change(chatIds: [merge.chatId], .read)
        a.sync()
        b.sync()
        let slow = AsyncStream<Void>.makeStream()
        a.marking = { for await _ in slow.stream {} }
        let mark = Task { try await account.change(chatIds: [merge.chatId], .unread) }
        try await waitFor(2, "the slow mark") { a.marks > 0 }
        try await waitFor(2, "the other room's mark") { b.onServer == true }
        try await account.markRead(roomId: "!b")
        slow.continuation.finish()
        try await mark.value
        XCTAssertEqual([a.onServer, b.onServer], [true, false], "the later read of one room was lost")

        // and marked unread while a merged chat's rooms are being read one after the other.
        for room in [a, b] { try await account.setMarkedUnread(roomId: room.roomId, true) }
        a.sync()
        b.sync()
        let clears = AsyncStream<Void>.makeStream(), before = a.receipts
        a.receiving = { for await _ in clears.stream {} }
        let reading = Task { try await account.change(chatIds: [merge.chatId], .read) }
        try await waitFor(2, "the first receipt") { a.receipts > before }
        try await account.change(chatIds: [merge.chatId], .unread)
        clears.continuation.finish()
        try await reading.value
        XCTAssertEqual([a.onServer, b.onServer], [true, true], "the rooms read later lost the newer mark")
        a.sync()
        b.sync()
        row = try await MergeStore.fold(fakeAccount(client, in: self).storedRooms(), [merge]).first { $0.id == merge.chatId }
        XCTAssertEqual(row?.isMarkedUnread, true, "after a relaunch")
    }

    /// A read is as old as its ask, however long it takes to look the chat up: a mark made meanwhile is newer.
    func testAMarkMadeWhileAnEarlierReadLooksTheChatUpIsKept() async throws {
        let merge = ChatMerge(id: "pair", name: "", rooms: ["!a", "!b"], defaultRoom: "!a")
        for merged in [false, true] {
            for step in FlagRoom.Step.allCases {
                let what = "\(step), merged \(merged)", (account, room, client) = try flagged(true)
                if merged {
                    client.knownRooms.append(FlagRoom("!b"))
                    client.store[MergeStore.type] = MergeStore.json([merge])
                    client.services = [syncing(2)]
                }
                let gate = AsyncStream<Void>.makeStream()
                room.holds[step] = { for await _ in gate.stream {} }
                let read = Task {
                    if merged { try await account.change(chatIds: [merge.chatId], .read) } else { try await account.markRead(roomId: "!a") }
                }
                try await waitFor(2, "the read's look, \(what)") { room.holds[step] == nil }
                try await account.setMarkedUnread(roomId: "!a", true)
                gate.continuation.finish()
                try await read.value
                XCTAssertNotEqual(room.onServer, false, "the older read took the mark: \(what)")
                room.sync()
                let row = try await account.storedRooms().first { $0.id == "!a" }
                XCTAssertEqual(row?.isMarkedUnread, true, what)
                let next = try await fakeAccount(client, in: self).storedRooms().first { $0.id == "!a" }
                XCTAssertEqual(next?.isMarkedUnread, true, "after a relaunch: \(what)")
            }
        }
    }

    func testAReadAskedForAfterAMarkTakesItHoweverSlowItsLookIs() async throws {
        for step in FlagRoom.Step.allCases {
            let (account, room, client) = try flagged(false)
            try await account.setMarkedUnread(roomId: "!a", true)
            let gate = AsyncStream<Void>.makeStream()
            room.holds[step] = { for await _ in gate.stream {} }
            let read = Task { try await account.markRead(roomId: "!a") }
            try await waitFor(2, "the read's look, \(step)") { room.holds[step] == nil }
            gate.continuation.finish()
            try await read.value
            XCTAssertEqual(room.onServer, false, "\(step)")
            room.sync()
            try await expect(account, [0, 0, 0], "\(step)")
            try await expect(try fakeAccount(client, in: self), [0, 0, 0], "after a relaunch: \(step)")
        }
    }

    /// A clear whose answer was lost, its retry, a newer mark, and only then the first clear.
    func testALostClearThatLandsAfterANewerMarkIsPutRight() async throws {
        let (account, room, client) = try await lostClear()
        let server = FakeHomeserverState.shared
        XCTAssertEqual(room.onServer, true)
        server.events[room.key] = server.puts[0]
        try await waitFor(3, "the mark to be put back") { room.onServer == true }
        try await waitFor(3, "the watch to end") { !account.chats.lateFlags.isWatching }
        room.sync()
        try await expect(account, [0, 0, 1])
        try await expect(try fakeAccount(client, in: self), [0, 0, 1], "after a relaunch")
    }

    /// The other way round, also when the mark's last try was refused.
    func testALostMarkThatLandsAfterANewerReadIsPutRight() async throws {
        for answers in [[504], [504, 403]] {
            let (account, room, client) = try flagged(true)
            let server = FakeHomeserverState.shared
            account.chats.lateFlags.pause = 0.05
            try await account.setMarkedUnread(roomId: "!a", false)
            server.lostPuts = answers
            let mark = await Task { try await account.setMarkedUnread(roomId: "!a", true) }.result
            XCTAssertEqual((try? mark.get()) == nil, answers.count > 1)
            try await account.markRead(roomId: "!a")
            XCTAssertEqual(room.onServer, false, "\(answers)")
            server.events[room.key] = server.puts[0]
            try await waitFor(3, "the read to be put back") { room.onServer == false }
            room.sync()
            try await expect(account, [0, 0, 0], "\(answers)")
            try await expect(try fakeAccount(client, in: self), [0, 0, 0], "after a relaunch: \(answers)")
        }
    }

    /// The sdk's own writes have no name: the flag's, and the clear that comes with a receipt.
    func testALostWriteOfTheSDKsThatLandsLateIsPutRight() async throws {
        for receipt in [false, true] {
            let (account, room, _) = try flagged(true)
            account.chats.lateFlags.pause = 0.05
            if receipt {
                room.receiptFails = URLError(.timedOut)
                let read = await Task { try await account.markRead(roomId: "!a") }.result
                XCTAssertNil(try? read.get())
            } else {
                room.flagFails = URLError(.timedOut)
                let clear = await Task { try await account.setMarkedUnread(roomId: "!a", false) }.result
                XCTAssertNil(try? clear.get())
                room.flagFails = nil
            }
            try await account.setMarkedUnread(roomId: "!a", true)
            XCTAssertEqual(room.onServer, true, "receipt \(receipt)")
            FakeHomeserverState.shared.events[room.key] = #"{"unread":false}"#
            try await waitFor(3, "the mark to be put back, receipt \(receipt)") { room.onServer == true }
            try await waitFor(3, "the watch to end") { !account.chats.lateFlags.isWatching }
            // a write lands once: what comes next is another device's.
            FakeHomeserverState.shared.events[room.key] = #"{"unread":false}"#
            try await Task.sleep(for: .milliseconds(300))
            XCTAssertEqual(room.onServer, false, "another device's read was undone, receipt \(receipt)")
        }
    }

    func testAnotherDevicesChangeStaysWhileALostClearCanLand() async throws {
        let (account, room, _) = try await lostClear()
        for content in [#"{"unread":false}"#, #"{"save":"other","unread":false}"#] {
            FakeHomeserverState.shared.events[room.key] = content
            try await Task.sleep(for: .milliseconds(300))
            XCTAssertEqual(room.onServer, false, "another device's read was undone")
        }
        XCTAssertTrue(account.chats.lateFlags.isWatching)
    }

    func testPuttingALateClearRightEndsAfterSomeTriesAndAfterItsTime() async throws {
        let server = FakeHomeserverState.shared
        let (account, room, _) = try await lostClear()
        let before = server.puts.count
        server.lostPuts = Array(repeating: 500, count: 50)
        server.events[room.key] = server.puts[0]
        try await waitFor(5, "the watch to give up") { !account.chats.lateFlags.isWatching }
        XCTAssertEqual(server.puts.count - before, LateFlags.maxRestores)
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertEqual(server.puts.count - before, LateFlags.maxRestores, "it went on")

        // nothing lands.
        let (quiet, _, _) = try await lostClear(patience: 1.5)
        try await waitFor(5, "the watch to end") { !quiet.chats.lateFlags.isWatching }
        let reads = server.reads
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertEqual(server.reads, reads, "it still reads")
    }

    func testTheEndOfALoginEndsTheWatchForLateWrites() async throws {
        for end in [{ try await $0.signOut() }, { await $0.stopSync() }] as [(MatrixAccount) async throws -> Void] {
            let server = FakeHomeserverState.shared, room: FlagRoom
            var account: MatrixAccount?
            do {
                let made = try await lostClear()
                (account, room) = (made.0, made.1)
            }
            let late = account!.chats.lateFlags
            try await end(account!)
            XCTAssertFalse(late.isWatching)
            // one look can be on its way.
            try await Task.sleep(for: .milliseconds(100))
            let (reads, puts) = (server.reads, server.puts.count)
            server.events[room.key] = server.puts[0]
            // nor does a later write start it again.
            late.unanswered("!a", false, id: "late")
            late.saved("!a", true)
            late.watch { XCTFail("a login that is over watches") }
            try await Task.sleep(for: .milliseconds(300))
            XCTAssertEqual([server.reads, server.puts.count], [reads, puts], "the ended login still asks")
            XCTAssertEqual(room.onServer, false)
            weak var gone = account
            account = nil
            try await waitFor(3, "the account to go") { gone == nil }
        }
    }

    /// A chat marked unread after a clear whose first try got no answer.
    private func lostClear(patience: TimeInterval = 60) async throws -> (MatrixAccount, FlagRoom, FakeClient) {
        let (account, room, client) = try flagged(false)
        (account.chats.lateFlags.pause, account.chats.lateFlags.patience) = (0.05, patience)
        try await account.setMarkedUnread(roomId: "!a", true)
        FakeHomeserverState.shared.lostPuts = [504]
        try await account.setMarkedUnread(roomId: "!a", false)
        XCTAssertEqual(FakeHomeserverState.shared.puts.count, 2, "the clear was not tried again")
        XCTAssertEqual(room.onServer, false)
        try await account.setMarkedUnread(roomId: "!a", true)
        XCTAssertTrue(account.chats.lateFlags.isWatching)
        return (account, room, client)
    }

    /// A mark waits for as long as the clear before it takes: its own patience starts with its write.
    func testAMarkWaitingBehindASlowClearDoesNotExpire() async throws {
        let (account, room, read, gate) = try await clearing()
        account.chats.patience = 0.2
        let mark = Task { try await account.setMarkedUnread(roomId: "!a", true) }
        try await waitFor(2, "the mark") { !account.chats.canClearMark(1, of: "!a") }
        // the clear is in, and a sync brought it, but its answer is late.
        room.marked = false
        for _ in 0..<3 {
            try await Task.sleep(nanoseconds: 150_000_000)
            try await expect(account, [0, 0, 1], "the waiting mark expired")
        }
        gate.finish()
        try await read.value
        try await mark.value
        XCTAssertEqual(room.writes, [false, true])
        try await expect(account, [0, 0, 1])
    }

    /// A marked chat whose receipt is in, while the sdk's own clear of the flag waits for the gate.
    private func clearingByReceipt(_ account: MatrixAccount, _ room: FlagRoom) async throws -> (Task<Void, Error>, AsyncStream<Void>.Continuation) {
        let gate = AsyncStream<Void>.makeStream()
        room.receiving = { for await _ in gate.stream {} }
        let read = Task { try await account.markRead(roomId: room.roomId) }
        try await waitFor(2, "the receipt") { room.receipts == 1 }
        return (read, gate.continuation)
    }

    private func flagged(_ marked: Bool) throws -> (MatrixAccount, FlagRoom, FakeClient) {
        FakeHomeserverState.shared.reset()
        let client = FakeClient(), room = FlagRoom("!a")
        room.marked = marked
        client.knownRooms = [room]
        return (try fakeAccount(client, in: self), room, client)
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

private struct FakeReceiptRefused: Error { let status: Int }
private func syncing(_ rooms: UInt32) -> FakeSyncService {
    let service = FakeSyncService(.ready)
    service.listed = rooms
    return service
}
private func refusal(_ status: Int) -> Error { ClientError.MatrixApi(kind: .unknown, code: "\(status)", msg: "", details: nil) }

private final class Told: @unchecked Sendable {
    @FakeLocked var count = 0
}

/// A room whose receipts the test answers, and whose counts change only with its syncs.
private final class ReadRoom: FakeRoom, @unchecked Sendable {
    @FakeLocked var unread: UInt64 = 0
    @FakeLocked var mentions: UInt64 = 0
    @FakeLocked var marked = false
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
    }
    override func setUnreadFlag(newValue: Bool) async throws {
        if newValue { marks += 1; await marking?() } else { unmarked += 1; await clearing?() }
        if let failure = refuses?(newValue) { throw failure }
        writes.append(newValue)
        marked = newValue
    }

    func asked(_ count: Int, file: StaticString = #filePath, line: UInt = #line) async throws {
        try await waitFor(5, "receipt \(count)", file: file, line: line) { self.asks.count >= count }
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

/// A room with the sdk's flag: one its store has already is not sent, and only a sync changes the store. Its
/// receipt clears the flag too, as `Room::send_single_receipt` does.
private final class FlagRoom: FakeRoom, @unchecked Sendable {
    @FakeLocked var marked = false
    @FakeLocked var marks = 0
    @FakeLocked var marking: (() async -> Void)?
    /// The receipts begun, what holds up the clear that comes with one, and its failure.
    @FakeLocked var receipts = 0
    @FakeLocked var receiving: (() async -> Void)?
    @FakeLocked var receiptFails: Error?
    /// What a look at the chat waits for, once each.
    enum Step: CaseIterable { case info, latest, receipt }
    @FakeLocked var holds: [Step: () async -> Void] = [:]
    private func pass(_ step: Step) async {
        guard let hold = holds[step] else { return }
        holds[step] = nil
        await hold()
    }
    /// The failure of a write of the flag, which does not reach the server.
    @FakeLocked var flagFails: Error?
    var key: String { roomId + "/m.marked_unread" }
    /// The flag on the server; nil when none was written.
    var onServer: Bool? { FakeHomeserverState.shared.events[key].map { $0.contains("true") } }
    func sync() { marked = onServer ?? marked }
    override func latestEvent() async -> LatestEventValue {
        await pass(.latest)
        return await super.latestEvent()
    }
    override func loadUserReceipt(receiptType: ReceiptType, thread: ReceiptThread, userId: String) async throws -> UserReceipt? {
        await pass(.receipt)
        return try await super.loadUserReceipt(receiptType: receiptType, thread: thread, userId: userId)
    }
    override func roomInfo() async throws -> RoomInfo {
        await pass(.info)
        var info = fakeRoomInfo(roomId)
        info.isMarkedUnread = marked
        return info
    }
    override func markAsRead(receiptType: ReceiptType) async throws {
        let clears = marked
        receipts += 1
        await receiving?()
        if let refused = receiptFails as? ClientError { throw refused }
        if clears { write(false) }
        if let receiptFails { throw receiptFails }
    }
    override func setUnreadFlag(newValue: Bool) async throws {
        let sends = marked != newValue
        if let flagFails { throw flagFails }
        if newValue { marks += 1; await marking?() }
        if sends { write(newValue) }
    }
    private func write(_ unread: Bool) { FakeHomeserverState.shared.events[key] = #"{"unread":\#(unread)}"# }
}
