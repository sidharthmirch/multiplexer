@testable import MatrixCore
import MatrixRustSDK
import XCTest

final class ArchiveMarksTests: XCTestCase {
    override class func setUp() { URLProtocol.registerClass(FakeHomeserver.self) }
    override class func tearDown() { URLProtocol.unregisterClass(FakeHomeserver.self) }

    // an edit moves a chat's latest event time forward until the message behind it is looked up.
    func testAnEditWhoseLookupHasNotAnsweredDropsNoArchiveOrDeleteMark() async throws {
        FakeHomeserverState.shared.reset()
        let marks = ChatMarks(archived: ["!a:x": 100], hidden: ["!a:x": 100])
        func kept(_ room: RoomSummary) -> Bool {
            var after = marks
            after.dropReturned([room])
            var shown = [room]
            return !marks.apply(to: &shown) && after == marks
        }
        let client = FakeClient()
        let room = EditedRoom("!a:x")
        client.knownRooms = [room]
        let account = try fakeAccount(client, in: self)
        func read(at time: UInt64) async throws -> RoomSummary {
            room.edited = time
            return try await account.storedRooms()[0]
        }

        // nothing looked up yet, and a lookup that failed (the server has no messages to answer with).
        let cold = try await read(at: 200)
        XCTAssertTrue(kept(cold), "an edit's time dropped the mark")
        for _ in 0..<200 where FakeHomeserverState.shared.reads == 0 { try await Task.sleep(nanoseconds: 5_000_000) }
        try await Task.sleep(nanoseconds: 200_000_000)
        let failed = try await read(at: 200)
        XCTAssertTrue(kept(failed), "a failed lookup dropped the mark")

        // the lookup answers with a message newer than the mark: the chat came back, and its mark goes.
        room.time = 150
        FakeHomeserverState.shared.events["messages"] = newestMessagesAnswer(["e"])
        _ = try await read(at: 250)
        for _ in 0..<400 where account.newestMessages.newest("!a:x") == nil { try await Task.sleep(nanoseconds: 5_000_000) }
        XCTAssertEqual(account.newestMessages.newest("!a:x")?.seen, 250)
        // a further edit holds that time, which is the message's own.
        let held = try await read(at: 300)
        var after = marks
        after.dropReturned([held])
        XCTAssertEqual(held.lastTimestamp, 150)
        XCTAssertTrue(after.archived.isEmpty && after.hidden.isEmpty, "a returned chat kept its mark")
        await account.newestMessages.stop()
    }
}

private final class EditedRoom: NewestRoom, @unchecked Sendable {
    @FakeLocked var edited: UInt64 = 0
    override func latestEvent() async -> LatestEventValue {
        .remote(timestamp: edited, sender: "@b:x", isOwn: false, profile: .pending, content: textContent("edited"))
    }
}
