@testable import MatrixCore
import MatrixRustSDK
import XCTest

final class RateLimitedSendTests: XCTestCase {
    func testNineRateLimitsKeepOneTransactionWaitingUntilItIsSent() async throws {
        let fixture = SendServer(replies: [.header(1), .body(850), .body(850), .body(850), .header(1),
                                           .body(850), .header(1), .body(850), .body(850), .accept])
        let (account, sdkRoom) = try await open(fixture)
        let observer = SendUpdates()
        let watch = try await sdkRoom.subscribeToSendQueueUpdates(listener: observer)
        defer { watch.cancel() }
        _ = try await account.send(roomId: SendServer.room, text: "message")
        let live = try XCTUnwrap(account.readyTimeline(SendServer.room))
        try await waitFor(8, "first recoverable failure") { live.items.messages().last?.isWaitingToSend == true }
        let summaries = try await account.storedRooms()
        let preview = try XCTUnwrap(summaries.first { $0.id == SendServer.room })
        XCTAssertEqual([preview.lastStatus, preview.lastMessage], ["waiting", "message"])
        let other = RoomSummary(id: "!other:home.test", name: "Another network", isDirect: true, lastMessage: "Old",
                                lastSenderName: "", lastIsOwn: false, lastTimestamp: 1)
        let merge = ChatMerge(id: "test", name: "", rooms: [preview.id, other.id], defaultRoom: other.id)
        let merged = try XCTUnwrap(MergeStore.fold([preview, other], [merge], loading: false).first { $0.id == merge.chatId })
        XCTAssertEqual([merged.lastStatus, merged.lastMessage], ["waiting", "message"])

        try await waitFor(90, "ten attempts") { live.items.messages().last?.sendState == .sent }
        let attempts = fixture.attempts
        XCTAssertEqual(attempts.count, 10)
        guard attempts.count == 10 else { return }
        XCTAssertEqual(Set(attempts.map(\.transaction)).count, 1)
        XCTAssertEqual(fixture.accepted, 1)
        XCTAssertEqual(live.items.messages().map(\.body), ["message"])
        XCTAssertEqual(observer.recoverable, [true, true, true])
        for (index, minimum) in [(2, 9950), (5, 19_950), (8, 29_950)] {
            XCTAssertGreaterThanOrEqual(attempts[index].time.duration(to: attempts[index + 1].time), .milliseconds(minimum))
        }
        for (index, minimum) in [(0, 950), (1, 800), (3, 800), (4, 950), (6, 950), (7, 800)] {
            XCTAssertGreaterThanOrEqual(attempts[index].time.duration(to: attempts[index + 1].time), .milliseconds(minimum))
        }
    }

    func testLongHeaderAndBodyDelaysStayInsideTheSDKRetry() async throws {
        for reply in [SendServer.Reply.header(120), .body(120_000)] {
            let fixture = SendServer(replies: [reply, .accept])
            let (account, sdkRoom) = try await open(fixture)
            let observer = SendUpdates()
            let watch = try await sdkRoom.subscribeToSendQueueUpdates(listener: observer)
            defer { watch.cancel() }
            _ = try await account.send(roomId: SendServer.room, text: "long delay")
            try await waitFor(3, "first rate limit") { fixture.attempts.count == 1 }
            // An ordinary SDK retry would fire after 500 ms. Probe the long wait without
            // making the suite wait two minutes or requiring a clock inside the SDK.
            try await Task.sleep(for: .milliseconds(1100))
            XCTAssertEqual(fixture.attempts.count, 1)
            XCTAssertTrue(observer.recoverable.isEmpty, "the SDK still owns the in-flight retry")
            let live = try XCTUnwrap(account.readyTimeline(SendServer.room))
            XCTAssertEqual(live.items.messages().last?.sendState, .sending)
        }
    }

    func testPermanentRefusalStaysFailedWithManualRetryAndDelete() async throws {
        let fixture = SendServer(replies: [.forbid, .forbid])
        let (account, sdkRoom) = try await open(fixture)
        let observer = SendUpdates()
        let watch = try await sdkRoom.subscribeToSendQueueUpdates(listener: observer)
        defer { watch.cancel() }
        try await account.send(roomId: SendServer.room, text: "refused")
        let live = try XCTUnwrap(account.readyTimeline(SendServer.room))
        try await waitFor(5, "permanent failure") {
            observer.recoverable == [false] && live.items.messages().last?.sendState == .failed
        }
        let failed = try XCTUnwrap(live.items.messages().last)
        XCTAssertFalse(failed.isWaitingToSend)
        XCTAssertEqual(fixture.attempts.count, 1)

        try await account.retry(roomId: SendServer.room, messageId: failed.id)
        try await waitFor(5, "retry also refused") {
            observer.recoverable == [false, false] && live.items.messages().last?.sendState == .failed
        }
        XCTAssertEqual(fixture.attempts.count, 2)
        XCTAssertEqual(Set(fixture.attempts.map(\.transaction)).count, 1)
        XCTAssertEqual(live.items.messages().last?.isWaitingToSend, false)

        try await account.discard(roomId: SendServer.room, messageId: failed.id)
        try await waitFor(2, "failed message deleted") { live.items.messages().isEmpty }
        XCTAssertEqual(fixture.accepted, 0)
    }

    func testPermanentCaptionedPhotoInTheInboxAfterRestore() async throws {
        let fixture = SendServer(replies: [.forbid])
        let (account, _, store) = try await openStore(fixture)
        let picture = store.appendingPathComponent("photo.png")
        let png = try XCTUnwrap(Data(base64Encoded:
            "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+aHioAAAAASUVORK5CYII="))
        try png.write(to: picture)
        let attachment = Attachment(file: picture, mimetype: "image/png", size: png.count, kind: .photo(width: 1, height: 1))
        try await account.sendAttachment(roomId: SendServer.room, attachment: attachment, caption: "A caption")
        let live = try XCTUnwrap(account.readyTimeline(SendServer.room))
        try await waitFor(5, "photo permanently refused") { live.items.messages().last?.sendState == .failed }
        XCTAssertEqual(live.items.messages().last?.body, "A caption")

        func checkPreviews(_ account: MatrixAccount) async throws {
            let rooms = try await account.storedRooms()
            let photo = try XCTUnwrap(rooms.first { $0.id == SendServer.room })
            XCTAssertEqual([photo.lastMessage, photo.lastStatus], ["Photo", "failed"])
            let other = RoomSummary(id: "!other:home.test", name: "Another network", isDirect: true, lastMessage: "Old",
                                    lastSenderName: "", lastIsOwn: false, lastTimestamp: 1)
            let merge = ChatMerge(id: "test", name: "", rooms: [photo.id, other.id], defaultRoom: other.id)
            let merged = try XCTUnwrap(MergeStore.fold([photo, other], [merge]).first { $0.id == merge.chatId })
            XCTAssertEqual([merged.lastMessage, merged.lastStatus], ["Photo", "failed"])
        }

        let room = try await account.room(SendServer.room, timeout: 3)
        for _ in 0..<60 {
            if case .local(_, _, _, _, .cannotBeSent) = await room.latestEvent() { break }
            try await Task.sleep(for: .milliseconds(50))
        }
        try await checkPreviews(account)
        await account.stopSync()
        let restored = try await MatrixAccount.restore(account.savedSession(), storeDirectory: store)
        XCTAssertNil(restored.readyTimeline(SendServer.room))
        try await checkPreviews(restored)
        XCTAssertNil(restored.readyTimeline(SendServer.room))
        XCTAssertEqual(fixture.attempts.count, 1)
    }

    private func open(_ fixture: SendServer) async throws -> (MatrixAccount, Room) {
        let (account, room, _) = try await openStore(fixture)
        return (account, room)
    }

    private func openStore(_ fixture: SendServer) async throws -> (MatrixAccount, Room, URL) {
        let server = try LoginServer(route: { fixture.response(path: $0, request: $1) })
        addTeardownBlock { server.stop() }
        let port = try await server.port()
        let store = URL.temporaryDirectory.appendingPathComponent("mux-429-\(UUID().uuidString)")
        addTeardownBlock { try? FileManager.default.removeItem(at: store) }
        let account = try await MatrixAccount.signIn(homeserver: "http://127.0.0.1:\(port)", user: "a", password: "p",
                                                     deviceName: "d", storeDirectory: store)
        addTeardownBlock { await account.stopSync() }
        try await account.startSync(timeout: 8)
        return (account, try await account.room(SendServer.room, timeout: 3), store)
    }
}

private final class SendUpdates: SendQueueListener, @unchecked Sendable {
    @FakeLocked var recoverable: [Bool] = []
    func onUpdate(update: RoomSendQueueUpdate) {
        if case .sendError(_, _, let canRetry) = update { recoverable.append(canRetry) }
    }
}

private final class SendServer: @unchecked Sendable {
    enum Reply { case header(Int), body(Int), accept, forbid }
    static let room = "!test:home.test"
    private let replies: [Reply]
    @FakeLocked private(set) var attempts: [(transaction: String, time: ContinuousClock.Instant)] = []
    @FakeLocked private(set) var accepted = 0
    @FakeLocked private var synced = false

    init(replies: [Reply]) { self.replies = replies }

    func response(path: String, request: String) -> LoginServer.Response? {
        if path.contains("/sync") {
            let first = !synced
            synced = true
            if !first { Thread.sleep(forTimeInterval: 0.05) }
            let rooms = first ? """
                {"!test:home.test":{"name":"Synthetic chat","initial":true,"is_dm":true,"notification_count":0,
                "joined_count":2,"timeline":[],"required_state":[{"type":"m.room.member","state_key":"@a:home.test",
                "sender":"@a:home.test","event_id":"$join","origin_server_ts":1,"content":{"membership":"join"}}]}}
                """ : "{}"
            let lists = (try? JSONSerialization.jsonObject(with: Data(request.utf8)) as? [String: Any])?["lists"] as? [String: Any] ?? [:]
            let encoded = lists.keys.sorted().map { key in
                #""\#(key)":{"count":1,"ops":[{"op":"SYNC","range":[0,0],"room_ids":["!test:home.test"]}]}"#
            }.joined(separator: ",")
            return .init(body: #"{"pos":"\#(first ? "1" : "2")","lists":{\#(encoded)},"rooms":\#(rooms)}"#)
        }
        if path.contains("/messages") { return .init(body: #"{"start":"p","chunk":[]}"#) }
        if path.hasSuffix("/media/config") { return .init(body: #"{"m.upload.size":1048576}"#) }
        if path.contains("/upload") { return .init(body: #"{"content_uri":"mxc://home.test/photo"}"#) }
        guard path.contains("/send/m.room.message/"), let transaction = path.split(separator: "/").last else { return nil }
        attempts.append((String(transaction), .now))
        switch replies.indices.contains(attempts.count - 1) ? replies[attempts.count - 1] : .forbid {
        case .header(let seconds):
            return .init(status: "429 Too Many Requests", body: #"{"errcode":"M_LIMIT_EXCEEDED","error":"rate limited"}"#,
                         headers: "Retry-After: \(seconds)\r\n")
        case .body(let ms):
            return .init(status: "429 Too Many Requests", body: #"{"errcode":"M_LIMIT_EXCEEDED","error":"rate limited","retry_after_ms":\#(ms)}"#)
        case .accept:
            accepted += 1
            return .init(body: #"{"event_id":"$accepted"}"#)
        case .forbid:
            return .init(status: "403 Forbidden", body: #"{"errcode":"M_FORBIDDEN","error":"refused"}"#)
        }
    }
}
