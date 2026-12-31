@testable import MatrixCore
import MatrixRustSDK
import XCTest

/// The background time that a send holds: asked for before it, and given back once whatever becomes of it. On a fake SDK.
final class OutgoingSendsTests: XCTestCase {
    func testOnlyAnIsolatedMatchingTextEchoQualifiesForImmediateRefresh() async throws {
        let items = TimelineItems(me: "@a:home.test")
        let changes = FakeLocked<[Bool]>(wrappedValue: [])
        items.onChange = { changes.wrappedValue.append($0) }

        let incoming = FakeItem("incoming", eventId: "$incoming")
        let sent = FakeItem("sent", own: true)
        items.onUpdate(diff: [.pushBack(value: incoming)])
        _ = try await items.enqueue(.text, body: "hi", presentationId: "send-1") {
            items.onUpdate(diff: [.pushBack(value: sent)])
        }
        items.onUpdate(diff: [.set(index: 1, value: sent)])
        _ = try await items.enqueue(.text, body: "hi", presentationId: "send-2") {
            let echo = FakeItem("second", own: true)
            let remote = FakeItem("remote", eventId: "$remote")
            items.onUpdate(diff: [.append(values: [echo, remote])])
        }
        items.onUpdate(diff: [.pushBack(value: FakeItem("unmatched", own: true))])
        XCTAssertEqual(changes.wrappedValue, [false, true, false, false, false])
    }

    func testEveryKindOfMessageHoldsTheTimeUntilTheServerHasIt() async throws {
        for kind in Kind.allCases {
            let chat = try Chat(self)
            chat.timeline.sending = { XCTAssertEqual(chat.time.held, 1, "\(kind): asked for after the send") }
            _ = try await chat.send(kind)
            XCTAssertEqual(chat.timeline.sends, 1)
            XCTAssertEqual([chat.time.asked, chat.time.held], [1, 1], "\(kind): the message still waits")
            chat.update(.sentEvent(transactionId: "t1", eventId: "$1"))
            XCTAssertEqual(chat.time.held, 0, "\(kind)")
            chat.update(.sentEvent(transactionId: "t1", eventId: "$1"))
            chat.time.assertGivenBackOnce()
        }
    }

    func testSeveralSendsShareTheTimeUntilTheLastEnds() async throws {
        let chat = try Chat(self)
        for kind in Kind.allCases { _ = try await chat.send(kind) }
        XCTAssertEqual(chat.time.asked, 1)
        chat.update(.sentEvent(transactionId: "t2", eventId: "$2"))
        // no network: the sdk tries again by itself.
        chat.update(.sendError(transactionId: "t1", error: .genericApiError(msg: ""), isRecoverable: true))
        chat.update(.cancelledLocalEvent(transactionId: "t3"))
        // another chat's, and an edit.
        chat.client.queueListener?.onUpdate(roomId: "!b", update: .sentEvent(transactionId: "t1", eventId: "$x"))
        chat.update(.newLocalEvent(transactionId: "edit"))
        XCTAssertEqual(chat.time.held, 1)
        chat.update(.sentEvent(transactionId: "t1", eventId: "$1"))
        XCTAssertEqual(chat.time.held, 1)
        chat.update(.sendError(transactionId: "t4", error: .genericApiError(msg: ""), isRecoverable: false))
        XCTAssertEqual(chat.time.held, 0)
        chat.time.assertGivenBackOnce()
        _ = try await chat.send(.text)
        XCTAssertEqual([chat.time.asked, chat.time.held], [2, 1], "the next send asks again")
        chat.update(.cancelledLocalEvent(transactionId: "t5"))
        chat.time.assertGivenBackOnce()
    }

    func testAMessageTheServerHadBeforeTheCallReturnedHoldsNothing() async throws {
        let chat = try Chat(self)
        chat.timeline.sent = { chat.update(.sentEvent(transactionId: $0, eventId: "$1")) }
        _ = try await chat.send(.text)
        chat.time.assertGivenBackOnce()
        XCTAssertEqual(chat.time.held, 0)
    }

    func testASendThatThrowsHoldsNothing() async throws {
        let chat = try Chat(self)
        for (count, kind) in Kind.allCases.enumerated() {
            chat.timeline.refuses = true
            do {
                _ = try await chat.send(kind)
                XCTFail("\(kind): the refusal was lost")
            } catch is URLError {}
            XCTAssertEqual([chat.time.asked, chat.time.held], [count + 1, 0], "\(kind)")
            chat.time.assertGivenBackOnce()
        }
    }

    /// The message stays in the sdk's queue as it was: it goes out at the next open, once.
    func testWhenTheTimeIsUpItIsGivenBackAtOnceAndTheMessageStaysQueued() async throws {
        let chat = try Chat(self)
        _ = try await chat.send(.text)
        chat.update(.sendError(transactionId: "t1", error: .genericApiError(msg: ""), isRecoverable: true))
        let switches = chat.room.switches
        chat.time.expire()
        XCTAssertEqual(chat.time.held, 0, "the system ends an app that still holds its time then")
        XCTAssertEqual(chat.timeline.cancels, 0)
        XCTAssertEqual(chat.room.switches, switches, "the queue was switched")
        chat.update(.sentEvent(transactionId: "t1", eventId: "$1"))
        XCTAssertEqual(chat.timeline.sends, 1)
        chat.time.assertGivenBackOnce()
        // an old stretch's end says nothing of a new one.
        _ = try await chat.send(.text)
        chat.time.expire(0)
        XCTAssertEqual(chat.time.held, 1)
        chat.time.expire()
        chat.time.assertGivenBackOnce()
    }

    func testTheTimeCanBeUpOrRefusedWhileItIsAskedFor() async throws {
        let chat = try Chat(self)
        chat.time.expiresAtOnce = true
        _ = try await chat.send(.text)
        XCTAssertEqual(chat.time.held, 0)
        chat.time.assertGivenBackOnce()
        (chat.time.expiresAtOnce, chat.time.refuses) = (false, true)
        _ = try await chat.send(.text)
        XCTAssertEqual(chat.timeline.sends, 2, "a send must not need the time")
        chat.update(.sentEvent(transactionId: "t2", eventId: "$2"))
        chat.time.assertGivenBackOnce()
    }

    /// The first messages wait for the network, with no time and no end of it to hear of.
    func testASendAfterARefusalAsksAgain() async throws {
        let chat = try Chat(self)
        chat.time.refuses = true
        for n in 1...2 {
            _ = try await chat.send(.text)
            chat.update(.sendError(transactionId: "t\(n)", error: .genericApiError(msg: ""), isRecoverable: true))
            XCTAssertEqual([chat.time.requests, chat.time.held], [n, 0], "the refusal still counts")
        }
        chat.time.refuses = false
        _ = try await chat.send(.text)
        XCTAssertEqual([chat.time.requests, chat.time.held], [3, 1])
        chat.update(.sentEvent(transactionId: "t3", eventId: "$3"))
        XCTAssertEqual(chat.time.held, 0, "the messages from before still hold the time")
        chat.update(.sentEvent(transactionId: "t1", eventId: "$1"))
        chat.time.assertGivenBackOnce()
    }

    func testTheEndOfALoginGivesTheTimeBack() async throws {
        for end in [{ try await $0.signOut() }, { await $0.stopSync() }] as [(MatrixAccount) async throws -> Void] {
            let chat = try Chat(self)
            _ = try await chat.send(.text)
            XCTAssertEqual(chat.time.held, 1)
            try await end(chat.account)
            XCTAssertEqual(chat.time.held, 0)
            chat.update(.sentEvent(transactionId: "t1", eventId: "$1"))
            _ = chat.account.outgoing.call("!a")
            XCTAssertEqual(chat.time.asked, 1, "a login that is over asked for time")
            chat.time.assertGivenBackOnce()
        }
    }

    func testSendsAtTheSameTimeGiveEachStretchBackOnce() async throws {
        let sends = OutgoingSends(), time = FakeTime()
        sends.use(time.ask)
        await withTaskGroup(of: Void.self) { group in
            for n in 0..<200 {
                group.addTask {
                    let call = sends.call("!a")
                    sends.updated("!a", .newLocalEvent(transactionId: "\(n)"))
                    if n % 7 == 0 { time.expire() }
                    if n % 2 == 0 { sends.called(call, transaction: "\(n)") }
                    sends.updated("!a", .sentEvent(transactionId: "\(n)", eventId: "$\(n)"))
                    if n % 2 == 1 { sends.called(call, transaction: "\(n)") }
                }
            }
        }
        XCTAssertEqual(time.held, 0)
        time.assertGivenBackOnce()
    }
}

private enum Kind: CaseIterable { case text, reply, media, voice }

/// An open chat on an account that asks a fake system for time.
private final class Chat: @unchecked Sendable {
    let client = FakeClient(), room = SendingRoom("!a"), timeline = SendingTimeline(), time = FakeTime(), account: MatrixAccount

    init(_ test: XCTestCase) throws {
        room.timelineFake = timeline
        client.knownRooms = [room]
        account = try fakeAccount(client, in: test)
        account.useBackgroundTime(time.ask)
        let queue = client
        timeline.queued = { queue.queueListener?.onUpdate(roomId: "!a", update: .newLocalEvent(transactionId: $0)) }
    }

    func update(_ update: RoomSendQueueUpdate) { client.queueListener?.onUpdate(roomId: "!a", update: update) }

    func send(_ kind: Kind) async throws -> String? {
        let file = URL(fileURLWithPath: "/tmp/hi")
        switch kind {
        case .text: return try await account.send(roomId: "!a", text: "hi")
        case .reply: return try await account.send(roomId: "!a", text: "hi", replyTo: "$m")
        case .media:
            return try await account.sendAttachment(roomId: "!a", attachment: Attachment(file: file, name: "hi", mimetype: "text/plain", size: 1, kind: .file))
        case .voice: return try await account.sendVoice(roomId: "!a", note: VoiceNote(file: file, duration: 1, size: 1, waveform: []))
        }
    }
}

/// The system's background time.
private final class FakeTime: @unchecked Sendable {
    @FakeLocked private var ends: [Int] = []
    @FakeLocked private var expirations: [@Sendable () -> Void] = []
    @FakeLocked var expiresAtOnce = false
    @FakeLocked var refuses = false
    @FakeLocked var requests = 0
    var asked: Int { ends.count }
    var held: Int { ends.filter { $0 == 0 }.count }
    var ask: BackgroundTime {
        { [self] expired in
            _ = _requests.next()
            if refuses { return nil }
            expirations.append(expired)
            let number = _ends.appendIndex(0)
            if expiresAtOnce { expired() }
            return { [self] in ends[number] += 1 }
        }
    }
    func expire(_ number: Int? = nil) { (number.map { expirations[$0] } ?? expirations.last)?() }
    func assertGivenBackOnce(line: UInt = #line) { XCTAssertTrue(ends.allSatisfy { $0 == 1 }, "\(ends)", line: line) }
}

private extension FakeLocked where Value == [Int] {
    func appendIndex(_ value: Int) -> Int {
        func add(_ values: inout [Int]) -> Int { values.append(value); return values.count - 1 }
        return add(&wrappedValue)
    }
}

private final class SendingRoom: FakeRoom, @unchecked Sendable {
    @FakeLocked var switches = 0
    override func enableSendQueue(enable: Bool) { switches += 1 }
    override func clearComposerDraft(threadRoot: String?) async throws {}
}

/// Each send makes a row with the transaction "t1", "t2", ...
private final class SendingTimeline: FakeChatTimeline, @unchecked Sendable {
    @FakeLocked private var listener: TimelineListener?
    @FakeLocked var sends = 0
    @FakeLocked var cancels = 0
    @FakeLocked var refuses = false
    @FakeLocked var sending: () -> Void = {}
    @FakeLocked var queued: (String) -> Void = { _ in }
    @FakeLocked var sent: (String) -> Void = { _ in }
    override func addListener(listener: TimelineListener) async -> TaskHandle {
        self.listener = listener
        return await super.addListener(listener: listener)
    }
    func put(kind: MessageType) throws {
        sending()
        if refuses { throw URLError(.badURL) }
        sends += 1
        queued("t\(sends)")
        listener?.onUpdate(diff: [.append(values: [FakeItem("t\(sends)", own: true, type: kind)])])
        sent("t\(sends)")
    }
    private var text: MessageType { .text(content: TextMessageContent(body: "hi", formatted: nil)) }
    override func send(msg: RoomMessageEventContentWithoutRelation) async throws -> SendHandle { try put(kind: text); return FakeSent() }
    override func sendReply(msg: RoomMessageEventContentWithoutRelation, eventId: String) async throws -> SendHandle { try put(kind: text); return FakeSent() }
    override func sendAttachment(params: UploadParameters, attachment: AttachmentKind) throws -> SendAttachmentJoinHandle {
        let source = try! MediaSource.fromUrl(url: "mxc://s/file")
        if case .voice = attachment {
            try put(kind: .audio(content: AudioMessageContent(filename: "hi", caption: nil, formattedCaption: nil, source: source, info: nil,
                                                              audio: nil, voice: UnstableVoiceContent())))
        } else {
            try put(kind: .file(content: FileMessageContent(filename: "hi", caption: nil, formattedCaption: nil, source: source, info: nil)))
        }
        return FakeJoin()
    }
    override func redactEvent(eventOrTransactionId: EventOrTransactionId, reason: String?) async throws { cancels += 1 }
}

private final class FakeSent: SendHandle, @unchecked Sendable {
    init() { super.init(noHandle: .init()) }
    required init(unsafeFromHandle handle: UInt64) { fatalError() }
}

private final class FakeJoin: SendAttachmentJoinHandle, @unchecked Sendable {
    init() { super.init(noHandle: .init()) }
    required init(unsafeFromHandle handle: UInt64) { fatalError() }
    override func join() async throws {}
}
