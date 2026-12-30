@testable import MatrixCore
import MatrixRustSDK
import XCTest

final class ChatOrderTests: XCTestCase {
    override class func setUp() { URLProtocol.registerClass(FakeHomeserver.self) }
    override class func tearDown() { URLProtocol.unregisterClass(FakeHomeserver.self) }

    func testUnknownTimesTravelWithTheTimedRowAbove() {
        func check(_ times: [UInt64], _ expected: [Int], line: UInt = #line) {
            let sorted = inMessageOrder(Array(times.indices)) { times[$0] }
            XCTAssertEqual(sorted, expected, line: line)
            XCTAssertEqual(inMessageOrder(sorted) { times[$0] }, sorted, "sorting again moved a row", line: line)
        }
        check([], [])
        check([20, 40, 10, 30], [1, 3, 0, 2])
        check([10, 20, 10, 20], [1, 3, 0, 2])
        check([0, 0, 10, 0, 0, 30, 0, 20], [0, 1, 5, 6, 7, 2, 3, 4])
        check([0, 0, 0], [0, 1, 2])
    }

    func testNewestMessageScanStopsAtAFailedFetchAndSkipsWhatIsNoMessage() async throws {
        FakeHomeserverState.shared.reset()
        let client = FakeClient()
        let room = NewestRoom("!a:x")
        client.knownRooms = [room]
        let account = try fakeAccount(client, in: self)
        func scan(_ first: String) async -> NewestMessages.Found? {
            FakeHomeserverState.shared.events["messages"] = newestMessagesAnswer([first, "older"])
            return await account.newestMessage(roomId: "!a:x")
        }
        let failed = await scan("failed")
        XCTAssertNil(failed, "an older message stood in for one that could not be fetched")
        for skipped in ["malformed", "state"] {
            let found = await scan(skipped)
            XCTAssertEqual(found?.eventId, "older", skipped)
            XCTAssertEqual(found?.preview, "Sticker", skipped)
        }
    }

    func testAChannelPostShowsNeitherItsBotNorItsPicture() {
        let post = NewestMessages.Found(eventId: "p", timestamp: 5, sender: "bot", senderName: "Bot", isOwn: false,
                                        preview: "Post", seen: nil, kind: "photo", senderPicture: "mxc://example.org/bot")
        var channel = RoomSummary(id: "!c", name: "", isDirect: false, lastMessage: "", lastSenderName: "", lastIsOwn: false, lastTimestamp: 0)
        channel.channelSenders = ["bot"]
        var member = channel
        member.channelSenders = ["other"]
        post.fill(&channel)
        XCTAssertEqual([channel.lastSenderName, channel.lastSenderPicture, channel.lastKind], ["", "", "photo"])
        post.fill(&member)
        XCTAssertEqual([member.lastSenderName, member.lastSenderPicture], ["Bot", "mxc://example.org/bot"])
    }

    func testNewestMessageCacheHoldsReplacesAndStops() async throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("newest-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: file) }
        try Data(#"{"r":{"eventId":"a","timestamp":1,"sender":"s","senderName":"S","isOwn":false,"preview":"old"}}"#.utf8).write(to: file)
        let cache = NewestMessages(file: file)
        let old = try XCTUnwrap(cache.newest("r"))
        XCTAssertNil(old.seen)
        XCTAssertEqual(old.timestamp, 1)
        XCTAssertNil(cache.pending(.init(id: "r", raw: 10))?.timestamp)

        func resolve(_ requests: [NewestMessages.Request], time: UInt64) async {
            await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
                cache.ask(requests, fetch: { _ in
                    var answer = old
                    answer.timestamp = time
                    return answer
                }, done: { done.resume() })
            }
        }
        await resolve([.init(id: "r", raw: 10)], time: 3)
        XCTAssertEqual(cache.newest("r")?.seen, 10)
        cache.ask([.init(id: "r", raw: 10)], fetch: { _ in XCTFail("duplicate"); return nil }, done: {})
        await resolve([.init(id: "r", raw: 20)], time: 4)
        XCTAssertEqual(cache.newest("r")?.seen, 20)
        // A stale answer arrives after the second edit. The other room ensures a batch callback.
        await resolve([.init(id: "r", raw: 15), .init(id: "other", raw: 0)], time: 2)
        XCTAssertEqual(cache.newest("other")?.seen, 0)
        XCTAssertEqual(cache.newest("r")?.timestamp, 4)
        XCTAssertNil(cache.pending(.init(id: "r", raw: 15))?.timestamp)
        XCTAssertEqual(NewestMessages(file: file).newest("r")?.seen, 20)

        // Hold the resolved time for an edit, then release it even if the only lookup fails.
        let next = NewestMessages.Request(id: "r", raw: 25)
        XCTAssertEqual(cache.pending(next)?.timestamp, 4)
        XCTAssertNil(cache.pending(.init(id: "other", raw: 25))?.timestamp)
        await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
            cache.ask([next], fetch: { _ in
                XCTAssertEqual(cache.pending(next)?.timestamp, 4)
                return nil
            }, done: { done.resume() })
        }
        XCTAssertNil(cache.pending(next)?.timestamp)
        cache.ask([next], fetch: { _ in XCTFail("retried failed lookup"); return nil }, done: {})
        XCTAssertEqual(cache.pending(.init(id: "r", raw: 26))?.timestamp, 4)
        await resolve([.init(id: "r", raw: 26)], time: 26)
        XCTAssertEqual(cache.newest("r")?.timestamp, 26)

        // An empty preview after a deletion supersedes the previous raw timestamp.
        await resolve([.init(id: "r", raw: 0), .init(id: "batch", raw: 0)], time: 1)
        XCTAssertEqual(cache.newest("r")?.seen, 0)
        XCTAssertEqual(NewestMessages(file: file).newest("r")?.timestamp, 1)

        await withCheckedContinuation { (started: CheckedContinuation<Void, Never>) in
            cache.ask([.init(id: "r", raw: 30)], fetch: { _ in
                started.resume()
                while !Task.isCancelled { await Task.yield() }
                return old
            }, done: { XCTFail("stopped request notified") })
        }
        await cache.stop()
        XCTAssertEqual(cache.newest("r")?.seen, 0)
        cache.ask([.init(id: "r", raw: 40)], fetch: { _ in XCTFail("restarted"); return nil }, done: {})
        await cache.stop()
    }
}

/// A `/messages` answer that lists these events, newest first.
func newestMessagesAnswer(_ ids: [String]) -> String {
    let chunk = ids.map { #"{"event_id":"\#($0)","content":{"body":"b"}}"# }
    return #"{"chunk":[\#(chunk.joined(separator: ","))]}"#
}

/// A room whose events are named by what goes wrong with them; any other id is a sticker.
class NewestRoom: FakeRoom, @unchecked Sendable {
    @FakeLocked var time: UInt64 = 1
    override func loadOrFetchEvent(eventId: String) async throws -> TimelineEvent {
        if eventId == "failed" { throw URLError(.timedOut) }
        return NewestEvent(eventId, timestamp: time)
    }
    override func memberDisplayName(userId: String) async throws -> String? { nil }
}

private final class NewestEvent: TimelineEvent, @unchecked Sendable {
    private let kind: String
    private let time: UInt64
    init(_ kind: String, timestamp: UInt64) {
        self.kind = kind
        time = timestamp
        super.init(noHandle: .init())
    }
    required init(unsafeFromHandle handle: UInt64) { fatalError() }
    override func content() throws -> TimelineEventContent {
        if kind == "malformed" { throw URLError(.cannotParseResponse) }
        return kind == "state" ? .state(content: .roomCreate) : .messageLike(content: .sticker)
    }
    override func senderId() -> String { "@s:x" }
    override func timestamp() -> Timestamp { time }
}
