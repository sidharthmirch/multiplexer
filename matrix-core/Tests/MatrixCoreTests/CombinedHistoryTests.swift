import Foundation
@testable import MatrixCore
import MatrixRustSDK
import XCTest

final class CombinedHistoryTests: XCTestCase {
    func testOpeningAndPagingLeaveHeldQueuesAndAllReadStateAlone() async throws {
        let a = HistoryRoom("!a"), b = HistoryRoom("!b")
        let first = HistoryTimeline(), second = HistoryTimeline()
        first.opening = (21...40).map { Self.event($0) } + [FakeItem("local", own: true, timestamp: 41)]
        second.opening = (41...60).map { Self.event($0) }
        first.older = (1...20).map { Self.event($0) }
        a.timelineFake = first
        b.timelineFake = second
        let client = FakeClient()
        let account = try await linkedAccount(client, a, b)
        client.unsent = ["queued-before-open": "$queued"]
        let gate = AsyncStream<Void>.makeStream()
        let entered = FakeLocked(wrappedValue: false)
        client.whileSubscribing = {
            entered.wrappedValue = true
            for await _ in gate.stream {}
        }
        let watch = Task { try await account.watchSendQueue() }
        defer { gate.continuation.finish() }
        try await waitFor(2, "the startup queue hold") { entered.wrappedValue }

        let visit = CombinedHistory(account: account, mergeId: "merge:pair")
        let initial = try await visit.pages(olderRoom: "", request: 0)
        XCTAssertEqual(initial.map(\.roomId), ["!a", "!b"])
        XCTAssertEqual(initial.map { $0.messages.count }, [20, 20], "local echoes are omitted")
        let older = try await visit.pages(olderRoom: "!a", request: 1)
        XCTAssertEqual(older.map { $0.messages.count }, [40, 20])
        let repeated = try await visit.pages(olderRoom: "!a", request: 1)
        XCTAssertEqual(repeated.map { $0.messages.count }, [40, 20])
        XCTAssertEqual([first.pages, second.pages], [1, 0])
        await visit.close()

        XCTAssertTrue(account.openRoomIds().isEmpty)
        XCTAssertEqual(client.attempts, 0, "history did not start sync")
        XCTAssertEqual(client.unsent, ["queued-before-open": "$queued"])
        XCTAssertEqual(a.queueChanges + b.queueChanges, [])
        XCTAssertEqual(a.receiptWrites + b.receiptWrites, 0)
        XCTAssertEqual(a.unreadChanges + b.unreadChanges, [])
        XCTAssertEqual([first.closed, second.closed], [1, 1])

        gate.continuation.finish()
        try await watch.value
        await account.prepareTimelineQueues()
        XCTAssertTrue(client.unsent.isEmpty, "ordinary queue startup can still send the prepared event")
    }

    func testAHiddenNumberIsNeverOpenedAndDropsFromAnExistingVisit() async throws {
        let a = HistoryRoom("!a"), b = HistoryRoom("!b")
        a.heroes = ["@whatsapp_15550101:home.test"]
        a.timelineFake = HistoryTimeline([Self.event(1)])
        b.timelineFake = HistoryTimeline([Self.event(2)])
        let client = FakeClient()
        let account = try fakeAccount(client, in: self)
        let identified = expectation(description: "confirmed WhatsApp receiver")
        account.roomKinds.ask(["!a"], receivers: ["!a"], limits: ["!a"],
                              fetch: { _ in BridgedChat(kind: .direct, receiver: "15550101", limits: RoomLimits()) },
                              done: { identified.fulfill() })
        await fulfillment(of: [identified], timeout: 2)
        client.store[ScopeSettings.type] = Self.hidden
        try await setUpLink(account, client, a, b)
        let visit = CombinedHistory(account: account, mergeId: "merge:pair")

        let hidden = try await visit.pages(olderRoom: "!a", request: 1)
        XCTAssertEqual(hidden.map(\.roomId), ["!b"])
        XCTAssertEqual(a.opened, 0)
        client.store[ScopeSettings.type] = "{}"
        let restored = try await visit.pages(olderRoom: "", request: 2)
        XCTAssertEqual(restored.map(\.roomId), ["!a", "!b"])
        XCTAssertEqual(a.opened, 1)
        client.store[ScopeSettings.type] = Self.hidden
        let hiddenAgain = try await visit.pages(olderRoom: "!a", request: 3)
        XCTAssertEqual(hiddenAgain.map(\.roomId), ["!b"])
        XCTAssertEqual(a.opened, 1)
        XCTAssertEqual((a.timelineFake as? HistoryTimeline)?.closed, 1)
        await visit.close()
    }

    func testOneSourceCanKeepItsLatestMessagesAndRetryAnOlderPage() async throws {
        let a = HistoryRoom("!a"), b = HistoryRoom("!b")
        let first = HistoryTimeline((1...20).map { Self.event($0) })
        let second = HistoryTimeline([Self.event(22)])
        second.refusesPage = true
        second.older = [Self.event(21)]
        a.timelineFake = first
        b.timelineFake = second
        let account = try await linkedAccount(FakeClient(), a, b)
        let visit = CombinedHistory(account: account, mergeId: "merge:pair")

        let initial = try await visit.pages(olderRoom: "", request: 0)
        XCTAssertEqual(initial.map(\.failed), [false, true])
        XCTAssertEqual(initial.map { $0.messages.count }, [20, 1])
        let refreshed = try await visit.pages(olderRoom: "", request: 0)
        XCTAssertEqual(refreshed.map(\.failed), [false, true])
        second.refusesPage = false
        let retried = try await visit.pages(olderRoom: "!b", request: 1)
        XCTAssertEqual(retried.map(\.failed), [false, false])
        XCTAssertEqual(retried.map { $0.messages.count }, [20, 2])
        XCTAssertEqual([first.pages, second.pages], [0, 2])
        await visit.close()
    }

    private static let hidden = #"{"number":{"whatsapp:15550101":{"inbox":"none"}}}"#

    private static func event(_ number: Int) -> FakeItem {
        FakeItem("row-\(number)", eventId: "$event-\(number)", timestamp: UInt64(number))
    }

    private func linkedAccount(_ client: FakeClient, _ a: HistoryRoom, _ b: HistoryRoom) async throws -> MatrixAccount {
        let account = try fakeAccount(client, in: self)
        try await setUpLink(account, client, a, b)
        return account
    }

    private func setUpLink(_ account: MatrixAccount, _ client: FakeClient, _ a: HistoryRoom, _ b: HistoryRoom) async throws {
        client.knownRooms = [a, b]
        client.store[MergeStore.type] = MergeStore.json([
            ChatMerge(id: "pair", name: "Synthetic contact", rooms: [a.id(), b.id()], defaultRoom: a.id()),
        ])
        _ = try await account.storedRooms()
    }
}

private final class HistoryRoom: FakeRoom, @unchecked Sendable {
    @FakeLocked var opened = 0
    @FakeLocked var queueChanges: [Bool] = []
    @FakeLocked var receiptWrites = 0
    @FakeLocked var unreadChanges: [Bool] = []

    override func timeline() async throws -> Timeline {
        opened += 1
        return try await super.timeline()
    }
    override func roomInfo() async throws -> RoomInfo {
        var info = try await super.roomInfo()
        info.numUnreadMessages = 1
        info.isMarkedUnread = true
        return info
    }
    override func enableSendQueue(enable: Bool) { queueChanges.append(enable) }
    override func markAsRead(receiptType: ReceiptType) async throws { receiptWrites += 1 }
    override func sendSingleReceipt(receiptType: ReceiptType, thread: ReceiptThread, eventId: String) async throws { receiptWrites += 1 }
    override func setUnreadFlag(newValue: Bool) async throws { unreadChanges.append(newValue) }
}

private final class HistoryTimeline: FakeChatTimeline, @unchecked Sendable {
    @FakeLocked var older: [TimelineItem] = []
    @FakeLocked var pages = 0
    @FakeLocked var closed = 0
    @FakeLocked var refusesPage = false
    @FakeLocked private var listener: TimelineListener?

    override func addListener(listener: TimelineListener) async -> TaskHandle {
        self.listener = listener
        listener.onUpdate(diff: [.append(values: opening)])
        return FakeTaskHandle { [weak self] in self?.closed += 1 }
    }

    override func paginateBackwards(numEvents: UInt16) async throws -> Bool {
        pages += 1
        if refusesPage { throw URLError(.notConnectedToInternet) }
        for item in older.reversed() { listener?.onUpdate(diff: [.pushFront(value: item)]) }
        return true
    }
}
