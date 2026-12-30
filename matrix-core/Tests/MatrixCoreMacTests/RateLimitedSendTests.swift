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
        var states: [String] = []
        try await waitFor(75, "ten attempts") {
            if let state = live.items.messages().last?.sendState.rawValue, states.last != state {
                states.append(state)
            }
            return live.items.messages().last?.sendState == .sent
        }
        let attempts = fixture.attempts
        XCTAssertEqual(attempts.count, 10)
        guard attempts.count == 10 else { return }
        XCTAssertEqual(Set(attempts.map(\.transaction)).count, 1)
        XCTAssertEqual(fixture.accepted, 1)
        XCTAssertEqual(live.items.messages().map(\.body), ["message"])
        XCTAssertEqual(observer.recoverable, [true, true, true])
        XCTAssertTrue(states.contains("waiting"), "\(states)")
        XCTAssertFalse(states.contains("failed"), "\(states)")
        let elapsed = attempts[0].time.duration(to: attempts[8].time)
        XCTAssertGreaterThan(elapsed, .seconds(30))
        for (index, minimum) in [(0, 950), (1, 800), (3, 800), (4, 950), (6, 950), (7, 800)] {
            XCTAssertGreaterThanOrEqual(attempts[index].time.duration(to: attempts[index + 1].time), .milliseconds(minimum))
        }
        print("send trace: \(observer.recoverable) recoverable, 9 rate limits in \(elapsed), 1 acceptance")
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

    func testPermanentRefusalAndManualActionsDuringRecoverableWait() async throws {
        let fixture = SendServer(replies: [.forbid, .body(1), .body(1), .body(1), .accept,
                                           .body(1), .body(1), .body(1)])
        let (account, sdkRoom) = try await open(fixture)
        let observer = SendUpdates()
        let watch = try await sdkRoom.subscribeToSendQueueUpdates(listener: observer)
        defer { watch.cancel() }
        func send(_ text: String) async throws { _ = try await account.send(roomId: SendServer.room, text: text) }
        try await send("refused")
        let live = try XCTUnwrap(account.readyTimeline(SendServer.room))
        func last() -> Message? { live.items.messages().last }
        try await waitFor(5, "permanent failure") { last()?.sendState == .failed }
        XCTAssertEqual(observer.recoverable, [false])
        XCTAssertEqual(fixture.attempts.count, 1)
        try await account.discard(roomId: SendServer.room, messageId: XCTUnwrap(last()?.id))

        try await send("retry")
        try await waitFor(5, "recoverable failure") { observer.recoverable.count == 2 && last()?.sendState != .sending }
        XCTAssertEqual(last()?.sendState.rawValue, "waiting")
        let summaries = try await account.storedRooms()
        let preview = try XCTUnwrap(summaries.first { $0.id == SendServer.room })
        XCTAssertEqual(preview.lastStatus, "waiting")
        let other = RoomSummary(id: "!other:home.test", name: "Another network", isDirect: true, lastMessage: "Old",
                                lastSenderName: "", lastIsOwn: false, lastTimestamp: 1)
        let merge = ChatMerge(id: "test", name: "", rooms: [preview.id, other.id], defaultRoom: other.id)
        let merged = try XCTUnwrap(MergeStore.fold([preview, other], [merge], loading: false).first { $0.id == merge.chatId })
        XCTAssertEqual([merged.lastStatus, merged.lastMessage], ["waiting", "retry"])
        let pressed = ContinuousClock.now
        try await account.retry(roomId: SendServer.room, messageId: XCTUnwrap(last()?.id))
        try await waitFor(3, "manual retry") { last()?.sendState == .sent }
        XCTAssertLessThan(pressed.duration(to: .now), .seconds(3))
        XCTAssertEqual(Set(fixture.attempts.dropFirst().map(\.transaction)).count, 1)
        XCTAssertEqual(fixture.accepted, 1)

        try await send("delete")
        try await waitFor(5, "waiting for delete") { observer.recoverable.count == 3 && last()?.sendState != .sending }
        XCTAssertEqual(last()?.sendState.rawValue, "waiting")
        try await account.discard(roomId: SendServer.room, messageId: XCTUnwrap(last()?.id))
        try await waitFor(2, "waiting message removed") { live.items.messages().map(\.body) == ["retry"] }
        XCTAssertEqual(fixture.attempts.count, 8)
        XCTAssertEqual(fixture.accepted, 1)
    }

    func testDeleteIsRefusedWhileRetryIsInFlight() async throws {
        for (manual, permanent) in [(true, false), (false, false), (true, true)] {
            let rejects: [SendServer.Reply] = permanent ? [.forbid] : [.body(1), .body(1), .body(1)]
            let fixture = SendServer(replies: rejects + [.acceptWhileHeld])
            let (account, _) = try await open(fixture)
            _ = try await account.send(roomId: SendServer.room, text: "retrying")
            let live = try XCTUnwrap(account.readyTimeline(SendServer.room))
            let parked: SendState = permanent ? .failed : .waiting
            try await waitFor(5, "message parked") { live.items.messages().last?.sendState == parked }
            let id = try XCTUnwrap(live.items.messages().last?.id)
            if manual { try await account.retry(roomId: SendServer.room, messageId: id) }
            try await waitFor(15, "active retry") { fixture.attempts.count == rejects.count + 1 }
            defer { fixture.release.signal() }
            let page = await account.pageNow(live, roomId: SendServer.room, limit: 20)
            XCTAssertEqual(page.messages.last?.sendState, .sending)
            for delete in [MatrixAccount.discard, MatrixAccount.delete] {
                do {
                    try await delete(account)(SendServer.room, id, 3)
                    XCTFail("Delete succeeded during an active retry (manual: \(manual), permanent: \(permanent))")
                } catch MatrixCoreError.sendFailed {}
            }
            fixture.release.signal()
            try await waitFor(3, "retry sent") { live.items.messages().last?.sendState == .sent }
            XCTAssertEqual(fixture.accepted, 1)
            XCTAssertEqual(fixture.redactions, 0)
        }
    }

    func testEndingLoginDuringSendLookupLeavesTheRoomDisabled() async throws {
        let fixture = SendServer(replies: [])
        let (account, sdkRoom) = try await open(fixture)
        await account.client.enableAllSendQueues(enable: false)
        let watch = try await sdkRoom.subscribeToSendQueueUpdates(listener: SendUpdates())
        defer { watch.cancel() }
        let send = Task { try await account.send(roomId: SendServer.room, text: "too late") }
        try await waitFor(2, "timeline opening") { account.openRoomIds().contains(SendServer.room) }
        XCTAssertNil(account.readyTimeline(SendServer.room))
        await account.stopSync()
        do {
            _ = try await send.value
            XCTFail("An ended login accepted a new send")
        } catch MatrixCoreError.loginEnded {}
        XCTAssertFalse(sdkRoom.isSendQueueEnabled())
        XCTAssertTrue(fixture.attempts.isEmpty)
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
    enum Reply { case header(Int), body(Int), accept, acceptWhileHeld, forbid }
    static let room = "!test:home.test"
    private let replies: [Reply]
    @FakeLocked private(set) var attempts: [(transaction: String, time: ContinuousClock.Instant)] = []
    @FakeLocked private(set) var accepted = 0
    @FakeLocked private(set) var redactions = 0
    @FakeLocked private var synced = false
    let release = DispatchSemaphore(value: 0)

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
        if path.contains("/redact/") {
            redactions += 1
            return .init(body: #"{"event_id":"$redacted"}"#)
        }
        guard path.contains("/send/m.room.message/"), let transaction = path.split(separator: "/").last else { return nil }
        attempts.append((String(transaction), .now))
        switch replies.indices.contains(attempts.count - 1) ? replies[attempts.count - 1] : .forbid {
        case .header(let seconds):
            return .init(status: "429 Too Many Requests", body: #"{"errcode":"M_LIMIT_EXCEEDED","error":"rate limited"}"#,
                         headers: "Retry-After: \(seconds)\r\n")
        case .body(let ms):
            return .init(status: "429 Too Many Requests", body: #"{"errcode":"M_LIMIT_EXCEEDED","error":"rate limited","retry_after_ms":\#(ms)}"#)
        case .accept, .acceptWhileHeld:
            if case .acceptWhileHeld = replies[attempts.count - 1] {
                _ = release.wait(timeout: .now() + 5)
            }
            accepted += 1
            return .init(body: #"{"event_id":"$accepted"}"#)
        case .forbid:
            return .init(status: "403 Forbidden", body: #"{"errcode":"M_FORBIDDEN","error":"refused"}"#)
        }
    }
}
