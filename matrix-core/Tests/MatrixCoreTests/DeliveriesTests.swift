@testable import MatrixCore
import MatrixRustSDK
import XCTest

final class DeliveriesTests: XCTestCase {
    private let room = "!chat:example.org"
    private let me = "@me:example.org"
    private let bot = "@bot:example.org"

    private func status(_ fields: String) -> String {
        #"{"network":"whatsapp","m.relates_to":{"rel_type":"m.reference","event_id":"$sent"},\#(fields)}"#
    }

    func testADeliveryReportNamesItsMessage() {
        let parsed = SendStatus.parse(status(#""status":"SUCCESS","delivered_to_users":["@other:example.org"]"#))
        XCTAssertEqual(parsed, SendStatus(eventId: "$sent", isSuccess: true, isDelivered: true))
    }

    func testASuccessWithoutDeliveredUsersIsNotDelivered() {
        XCTAssertEqual(SendStatus.parse(status(#""status":"SUCCESS""#)), SendStatus(eventId: "$sent", isSuccess: true, isDelivered: false))
        XCTAssertEqual(SendStatus.parse(status(#""status":"SUCCESS","delivered_to_users":null"#))?.isDelivered, false)
        XCTAssertEqual(SendStatus.parse(status(#""status":"SUCCESS","delivered_to_users":[]"#))?.isDelivered, false)
        XCTAssertEqual(SendStatus.parse(status(#""status":"SUCCESS","delivered_to_users":"@other:example.org""#))?.isDelivered, false)
    }

    func testAFailureIsNoSuccess() {
        for word in ["PENDING", "FAIL_RETRIABLE", "FAIL_PERMANENT"] {
            XCTAssertEqual(SendStatus.parse(status(#""status":"\#(word)""#))?.isSuccess, false, word)
        }
    }

    func testContentThatNamesNoMessageIsNothing() {
        XCTAssertNil(SendStatus.parse(""))
        XCTAssertNil(SendStatus.parse("[]"))
        XCTAssertNil(SendStatus.parse(#"{"status":"SUCCESS","delivered_to_users":["@other:example.org"]}"#))
        XCTAssertNil(SendStatus.parse(#"{"status":"SUCCESS","m.relates_to":{"rel_type":"m.annotation","event_id":"$sent"}}"#))
        XCTAssertNil(SendStatus.parse(#"{"status":"SUCCESS","m.relates_to":{"rel_type":"m.reference","event_id":""}}"#))
    }

    func testOnlyTheRoomsServiceMemberCanConfirmDelivery() {
        let deliveries = Deliveries(file: nil)
        let delivered = status(#""status":"SUCCESS","delivered_to_users":["@other:example.org"]"#)
        func record(_ content: String, sender: String, at: UInt64) -> Bool {
            deliveries.record(contentJson: content, roomId: room, sender: sender, timestamp: at, me: me,
                              serviceMembers: [bot, me])
        }
        XCTAssertFalse(record(delivered, sender: me, at: 1), "an own event is ignored")
        XCTAssertTrue(record(status(#""status":"SUCCESS""#), sender: bot, at: 2), "its receipt is news")
        XCTAssertTrue(record(status(#""status":"FAIL_PERMANENT","delivered_to_users":["@other:example.org"]"#), sender: bot, at: 3))
        XCTAssertTrue(record(delivered, sender: "@member:example.org", at: 4), "suppress its implicit read receipt")
        XCTAssertFalse(deliveries.contains("$sent", in: room))
        XCTAssertTrue(record(delivered, sender: bot, at: 5))
        XCTAssertTrue(deliveries.contains("$sent", in: room))
        XCTAssertFalse(record(delivered, sender: bot, at: 5), "known already: no news")
    }

    func testAStatusEventsOwnReceiptIsNoReading() {
        let deliveries = Deliveries(file: nil)
        XCTAssertFalse(deliveries.isReport(bot, 40, in: room))
        _ = deliveries.record(contentJson: status(#""status":"SUCCESS""#), roomId: room, sender: bot,
                              timestamp: 40, me: me, serviceMembers: [bot])
        XCTAssertTrue(deliveries.isReport(bot, 40, in: room))
        XCTAssertFalse(deliveries.isReport(bot, 41, in: room), "a receipt at another time is a reading")
        XCTAssertFalse(deliveries.isReport("@other:example.org", 40, in: room))
        XCTAssertFalse(deliveries.isReport(bot, 40, in: "!different:example.org"))
        XCTAssertFalse(deliveries.isReport(bot, nil, in: room))
    }

    func testInboxDeliveryUsesTheResolvedEventEvenBeforeAChatOpensAndAfterRestart() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        let deliveries = Deliveries(file: file)
        let newest = NewestMessages.Found(eventId: "$sent", timestamp: 42, sender: me, senderName: "Me",
                                          isOwn: true, preview: "Same text", seen: 42)
        var row = RoomSummary(id: room, name: "Fixture", isDirect: true, lastMessage: "", lastSenderName: "",
                              lastIsOwn: false, lastTimestamp: 0, lastStatus: "sent")
        newest.fill(&row)
        newest.applyDelivery(to: &row, in: deliveries, me: me)
        XCTAssertEqual(row.lastStatus, "sent")
        XCTAssertTrue(deliveries.record(contentJson: status(#""status":"SUCCESS","delivered_to_users":["@peer:example.org"]"#),
                                        roomId: room, sender: bot, timestamp: 44, me: me, serviceMembers: [bot]))
        let restarted = Deliveries(file: file)
        for store in [deliveries, restarted] {
            row.lastStatus = "sent"
            newest.applyDelivery(to: &row, in: store, me: me)
            XCTAssertEqual(row.lastStatus, "delivered")
        }
        row.lastStatus = "seen"
        newest.applyDelivery(to: &row, in: restarted, me: me)
        XCTAssertEqual(row.lastStatus, "seen")
        row.lastStatus = ""
        newest.applyDelivery(to: &row, in: restarted, me: me)
        XCTAssertEqual(row.lastStatus, "")
        row.lastStatus = "sent"
        var other = newest
        other.eventId = "$same-text-and-time"
        other.applyDelivery(to: &row, in: restarted, me: me)
        XCTAssertEqual(row.lastStatus, "sent")
        other = newest
        other.sender = "@peer:example.org"
        other.applyDelivery(to: &row, in: restarted, me: me)
        XCTAssertEqual(row.lastStatus, "sent")
        row.id = "!different:example.org"
        newest.applyDelivery(to: &row, in: restarted, me: me)
        XCTAssertEqual(row.lastStatus, "sent")
    }

    func testConcurrentReportsSurviveReopening() {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        let deliveries = Deliveries(file: file)
        let (room, bot, me) = (self.room, self.bot, self.me)
        DispatchQueue.concurrentPerform(iterations: 128) { number in
            let content = #"{"status":"SUCCESS","delivered_to_users":["user"],"m.relates_to":{"rel_type":"m.reference","event_id":"$\#(number)"}}"#
            _ = deliveries.record(contentJson: content, roomId: room, sender: bot,
                                  timestamp: UInt64(number), me: me, serviceMembers: [bot])
        }
        let reopened = Deliveries(file: file)
        for number in 0..<128 {
            XCTAssertTrue(reopened.contains("$\(number)", in: room))
        }
    }

    func testOldUnattributedDeliveryFileIsIgnored() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        try Data(#"{"delivered":["$sent"],"reports":["@bot:example.org 44"]}"#.utf8).write(to: file)
        let deliveries = Deliveries(file: file)
        XCTAssertFalse(deliveries.contains("$sent", in: room))
    }

    func testDeliveriesAreKeptInTheirFileUpToTheLimit() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("deliveries-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: file) }
        let deliveries = Deliveries(file: file)
        for number in 0..<(Deliveries.limit + 5) {
            let content = #"{"status":"SUCCESS","delivered_to_users":["@other:example.org"],"m.relates_to":{"rel_type":"m.reference","event_id":"$\#(number)"}}"#
            XCTAssertTrue(deliveries.record(contentJson: content, roomId: room, sender: bot,
                                            timestamp: UInt64(number), me: me, serviceMembers: [bot]))
        }
        let again = Deliveries(file: file)
        XCTAssertFalse(again.contains("$4", in: room), "the oldest are dropped")
        XCTAssertTrue(again.contains("$5", in: room))
        XCTAssertTrue(again.contains("$\(Deliveries.limit + 4)", in: room))
        XCTAssertFalse(again.isReport(bot, 4, in: room))
        XCTAssertTrue(again.isReport(bot, 5, in: room))
    }

    func testDeliveryFromClosedRoomSyncSurvivesAccountRestartAndOpeningTheChat() async throws {
        let store = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: store, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: store) }
        let client = FakeClient(), fixture = DeliveryRoom(room)
        client.knownRooms = [fixture]
        let account = MatrixAccount(client: client, storeDirectory: store)
        let sender = try client.userId()
        let resolved = NewestMessages.Found(eventId: "$sent", timestamp: 42, sender: sender, senderName: "Me",
                                            isOwn: true, preview: "Message", seen: nil)
        let saved = expectation(description: "the resolved inbox event is saved")
        account.newestMessages.ask([.init(id: room, raw: 42)], fetch: { _ in resolved }, done: { saved.fulfill() })
        await fulfillment(of: [saved], timeout: 5)
        let before = try await account.storedRooms().first
        XCTAssertEqual(before?.lastStatus, "sent")
        XCTAssertNil(account.readyTimeline(room))
        let updated = expectation(description: "the report refreshes the inbox")
        account.onChange { if $0 == .rooms { updated.fulfill() } }
        let reportType = messageLikeEventTypeFromString(s: SendStatus.eventType)
        let listener = try XCTUnwrap(fixture.statusListener)
        listener.onEvent(event: RoomMessageLikeEvent(eventType: reportType, eventId: "$report", sender: fixture.serviceMember,
                                                     timestamp: 44, contentJson: status(#""status":"SUCCESS","delivered_to_users":["@peer:x"]"#),
                                                     encryptionInfo: nil))
        await fulfillment(of: [updated], timeout: 5)
        let after = try await account.storedRooms().first
        XCTAssertEqual(after?.lastStatus, "delivered")
        XCTAssertNil(account.readyTimeline(room))
        try await account.signOut()
        XCTAssertNil(fixture.statusListener)

        let restoredClient = FakeClient(), restoredRoom = DeliveryRoom(room)
        restoredClient.knownRooms = [restoredRoom]
        restoredRoom.timelineFake = FakeChatTimeline([FakeItem("sent", eventId: "$sent", own: true, timestamp: 42)])
        let restored = MatrixAccount(client: restoredClient, storeDirectory: store)
        let restoredPreview = try await restored.storedRooms().first
        XCTAssertEqual(restoredPreview?.lastStatus, "delivered")
        let live = try await restored.liveTimeline(room, limit: 20, timeout: 5)
        let message = try XCTUnwrap(live.items.messages().first { $0.eventId == "$sent" })
        XCTAssertTrue(message.isDelivered)
        try await restored.signOut()
    }
}

private final class DeliveryRoom: FakeRoom, @unchecked Sendable {
    let serviceMember = "@bridge:x"
    @FakeLocked var statusListener: RoomMessageLikeEventsListener?

    override func roomInfo() async throws -> RoomInfo {
        var info = try await super.roomInfo()
        info.serviceMembers = [serviceMember]
        return info
    }

    override func latestEvent() async -> LatestEventValue {
        .remote(timestamp: 42, sender: "@a:home.test", isOwn: true, profile: .pending, content: textContent("Message"))
    }

    override func subscribeToMessageLikeEvents(eventType: MessageLikeEventType, listener: RoomMessageLikeEventsListener) -> TaskHandle {
        statusListener = listener
        return FakeTaskHandle { [weak self] in self?.statusListener = nil }
    }
}
