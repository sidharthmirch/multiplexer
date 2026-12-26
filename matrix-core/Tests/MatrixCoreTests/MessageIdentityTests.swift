@testable import MatrixCore
import MatrixRustSDK
import XCTest

/// The app keeps a copy of a chat over a relaunch, and acts on what that copy shows. The timeline numbers its
/// rows anew at each launch, so a message's id must not be its row's number.
final class MessageIdentityTests: XCTestCase {
    func testAMessageFromTheSavedCopyIsNeverAnotherAfterARelaunch() throws {
        let before = timeline([("1", "$a"), ("2", "$b"), ("3", "$c")])
        let after = timeline([("1", "$c"), ("2", "$d")])
        let saved = before.messages()
        XCTAssertEqual(saved.map(\.id), ["$a", "$b", "$c"])
        for message in saved {
            let found = after.eventOrTransactionId(of: message.id)
            XCTAssertTrue(found == nil || found == .eventId(eventId: message.eventId), "\(message.eventId) became \(String(describing: found))")
        }
        XCTAssertEqual(after.eventOrTransactionId(of: "$c"), .eventId(eventId: "$c"))
        XCTAssertNil(after.eventOrTransactionId(of: "1"), "a row's number names no message")
        XCTAssertNil(after.eventOrTransactionId(of: ""))
    }

    func testAMessageKeepsItsFirstIdWhileItIsSent() async throws {
        let items = TimelineItems(me: me)
        let id = try await items.enqueue(.text, body: "Hello", presentationId: "send-1") {
            items.onUpdate(diff: [.pushBack(value: row("1", .transactionId(transactionId: "t1")))])
        }
        // what this launch did not send has only the sdk's transaction.
        items.onUpdate(diff: [.pushBack(value: row("2", .transactionId(transactionId: "t2")))])
        XCTAssertEqual(id, "send-1")
        XCTAssertEqual(items.messages().map(\.id), ["send-1", "t2"])
        items.onUpdate(diff: [.set(index: 0, value: row("1", .eventId(eventId: "$1"))), .set(index: 1, value: row("2", .eventId(eventId: "$2")))])
        XCTAssertEqual(items.messages().map(\.id), ["$1", "$2"])
        XCTAssertEqual(items.messages().map(\.presentationId), ["send-1", "t2"])
        for (old, event) in [("send-1", "$1"), ("t2", "$2")] {
            XCTAssertEqual(items.eventOrTransactionId(of: old), .eventId(eventId: event))
        }
    }

    /// The forward's echo comes late, once the next send waits for its own.
    func testAForwardsLateEchoLeavesTheNextSendItsName() async throws {
        let text = MessageType.text(content: .init(body: "copy", formatted: nil))
        let voice = MessageType.audio(content: .init(filename: "note.ogg", caption: nil, formattedCaption: nil,
                                                     source: try .fromUrl(url: "mxc://example.org/note"), info: nil, audio: nil, voice: .init()))
        for (type, kind) in [(text, SendEchoes.Kind.text), (voice, .voice)] {
            let items = TimelineItems(me: me), message = MessageContent(msgType: type, body: "copy", isEdited: false, mentions: nil)
            try await LiveTimeline(timeline: SilentTimeline(noHandle: .init()), items: items, handle: NoWatch(noHandle: .init())).sendCopy(of: message)
            let id = try await items.enqueue(kind, body: "copy", presentationId: "send-1") {
                for name in ["forward", "next"] { items.onUpdate(diff: [.pushBack(value: row(name, .transactionId(transactionId: name), type, body: "copy"))]) }
            }
            XCTAssertEqual(id, "send-1")
            XCTAssertEqual(items.eventOrTransactionId(of: "send-1"), .transactionId(transactionId: "next"))
            XCTAssertEqual(items.messages().map(\.id), ["forward", "send-1"])
        }
    }

    /// The sdk can drop an accepted send's echo when its listener falls behind: the next messages keep their own names.
    func testASendWhoseEchoIsLostLeavesTheNextOnesTheirNames() async throws {
        let items = TimelineItems(me: me)
        let lost = try await items.enqueue(.text, body: "lost", presentationId: "lost") {}
        XCTAssertNil(lost)
        // the sdk cuts a reply's quoted lines from its echo, only when the text starts with "> <" or "> * <".
        for (name, text, shown) in [("next", "next", "next"), ("quote", "> <@a:example.org> a line\n\nanswer", "answer")] {
            let id = try await items.enqueue(.text, body: text, presentationId: name) {
                items.onUpdate(diff: [.pushBack(value: row(name, .transactionId(transactionId: name), body: shown))])
            }
            XCTAssertEqual(id, name)
        }
        XCTAssertEqual(items.messages().map(\.id), ["next", "quote"])
    }

    /// Two stores of one account, as before and after a relaunch; a homeserver and a test user are needed.
    func testActionsOnTheSavedCopyReachTheirOwnMessages() async throws {
        let env = ProcessInfo.processInfo.environment
        guard let user = env["MATRIX_TEST_USER"], let password = env["MATRIX_TEST_PASSWORD"], !password.isEmpty else {
            throw XCTSkip("MATRIX_TEST_USER and MATRIX_TEST_PASSWORD are not set")
        }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("identity-\(UUID().uuidString)")
        func launch(_ store: String) async throws -> MatrixAccount {
            let account = try await MatrixAccount.signIn(homeserver: env["MATRIX_TEST_HOMESERVER"] ?? "matrix.org", user: user, password: password,
                                                         deviceName: "Multiplexer test", storeDirectory: folder.appendingPathComponent(store))
            addTeardownBlock { try await account.signOut() }
            _ = try await account.rooms(timeout: 120)
            return account
        }
        let first = try await launch("first")
        let room = try await first.createRoom(name: "Multiplexer identity test")
        for n in 0..<12 { try await sendOutside(first, room, "\(n)") }
        let saved = try await loaded(first, room) { shown in (0..<12).allSatisfy { n in shown.contains { $0.body == "\(n)" } } }
            .reduce(into: [:]) { $0[Int($1.body) ?? -1] = $1 }

        // newer messages came meanwhile: the next launch starts from them and pages back, so it numbers its rows anew.
        for n in 12..<40 { try await sendOutside(first, room, "\(n)") }
        let second = try await launch("second")
        _ = try await loaded(second, room) { shown in [3, 5, 7, 9].allSatisfy { n in shown.contains { $0.body == "\(n)" } } }
        try await second.edit(roomId: room, messageId: saved[3]!.id, text: "3, edited")
        try await second.toggleReaction(roomId: room, messageId: saved[5]!.id, key: "👍")
        try await second.delete(roomId: room, messageId: saved[7]!.id)
        let bookmark = try await second.bookmark(roomId: room, messageId: saved[9]!.id)
        XCTAssertEqual(bookmark.eventId, saved[9]!.eventId)
        try await second.delete(roomId: room, messageId: "1") // a row's number names no message.
        let now = try await loaded(second, room) { shown in
            shown.contains(where: \.isEdited) && shown.contains(where: \.isDeleted) && shown.contains { !$0.reactions.isEmpty }
        }
        XCTAssertEqual(now.filter(\.isEdited).map(\.eventId), [saved[3]!.eventId])
        XCTAssertEqual(now.filter { !$0.reactions.isEmpty }.map(\.eventId), [saved[5]!.eventId])
        XCTAssertEqual(now.filter(\.isDeleted).map(\.eventId), [saved[7]!.eventId])
    }
}

/// A message from no open chat, so that none is a local echo.
private func sendOutside(_ account: MatrixAccount, _ room: String, _ text: String) async throws {
    let session = try account.savedSession()
    let url = try XCTUnwrap(URL(string: session.homeserverUrl)).appendingPathComponent("_matrix/client/v3/rooms/\(room)/send/m.room.message/\(UUID().uuidString)")
    var request = URLRequest(url: url)
    request.httpMethod = "PUT"
    request.setValue("Bearer \(session.accessToken)", forHTTPHeaderField: "Authorization")
    request.httpBody = try JSONSerialization.data(withJSONObject: ["msgtype": "m.text", "body": text])
    let (_, response) = try await URLSession.shared.data(for: request)
    XCTAssertEqual((response as? HTTPURLResponse)?.statusCode, 200)
}

/// The chat's messages once they are as asked, paging back for more.
private func loaded(_ account: MatrixAccount, _ room: String, _ ready: ([Message]) -> Bool) async throws -> [Message] {
    let deadline = Date().addingTimeInterval(40)
    var shown = try await account.messages(roomId: room, limit: 20)
    while !ready(shown), Date() < deadline {
        try await account.loadOlder(roomId: room)
        try await Task.sleep(nanoseconds: 200_000_000)
        shown = try await account.messages(roomId: room, limit: 20)
    }
    XCTAssertTrue(ready(shown), "the chat shows \(shown.map(\.body))")
    return shown
}

private let me = "@me:example.org"

private func timeline(_ rows: [(id: String, event: String)]) -> TimelineItems {
    let items = TimelineItems(me: me)
    items.onUpdate(diff: [.append(values: rows.map { row($0.id, .eventId(eventId: $0.event)) })])
    return items
}

private func row(_ id: String, _ name: EventOrTransactionId, _ type: MessageType = .text(content: .init(body: "Hello", formatted: nil)),
                 body: String = "Hello") -> TimelineItem {
    var isRemote = false
    if case .eventId = name { isRemote = true }
    let text = MessageContent(msgType: type, body: body, isEdited: false, mentions: nil)
    return Row(id, EventTimelineItem(
        isRemote: isRemote, eventOrTransactionId: name, sender: me, senderProfile: .unavailable, forwarder: nil, forwarderProfile: nil,
        isOwn: true, isEditable: true,
        content: .msgLike(content: .init(kind: .message(content: text), inReplyTo: nil, threadRoot: nil, threadSummary: nil)),
        reactions: [], eventTypeRaw: "m.room.message", timestamp: 1, localSendState: isRemote ? nil : .notSentYet(progress: nil),
        editSendState: nil, redactionSendState: nil, localCreatedAt: nil, readReceipts: [:], origin: nil, canBeRepliedTo: isRemote,
        lazyProvider: LazyTimelineItemProvider(noHandle: .init())))
}

/// A timeline whose sends show no echo of their own.
private final class SilentTimeline: Timeline, @unchecked Sendable {
    override func send(msg: RoomMessageEventContentWithoutRelation) async throws -> SendHandle { SendHandle(noHandle: .init()) }
}

private final class NoWatch: TaskHandle, @unchecked Sendable {
    override func cancel() {}
}

/// A timeline row made here, not by the sdk.
private final class Row: TimelineItem, @unchecked Sendable {
    private let id: String, event: EventTimelineItem

    init(_ id: String, _ event: EventTimelineItem) {
        self.id = id
        self.event = event
        super.init(noHandle: .init())
    }

    required init(unsafeFromHandle handle: UInt64) { fatalError("not from the sdk") }

    override func uniqueId() -> TimelineUniqueId { .init(id: id) }
    override func asEvent() -> EventTimelineItem? { event }
}
