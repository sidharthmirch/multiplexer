@testable import MatrixCore
import MatrixRustSDK
import XCTest

/// A chat is opened once, is read without waiting, and is let go when it fails, is closed or signs out.
final class OpenChatsTests: XCTestCase {
    func testTwoCallersShareOneOpeningWhichAReaderDoesNotWaitFor() async throws {
        let (account, room) = try account()
        // the list is told of a kept delivery as the chat opens: it must find the chat ready.
        XCTAssertTrue(account.deliveries.record(
            contentJson: #"{"status":"SUCCESS","network":"","m.relates_to":{"rel_type":"m.reference","event_id":"$d"},"delivered_to_users":["@b:x"]}"#,
            sender: "@bot:x", timestamp: 2, me: "@a:home.test"))
        let told = Told()
        account.onChange { [weak account] change in
            if case .rooms = change { told.ready.append(account?.readyTimeline("a") != nil) }
        }
        let first = open(account)
        try await room.opening(1)
        let second = open(account)
        XCTAssertNil(account.readyTimeline("a"))
        XCTAssertEqual(account.openRoomIds(), ["a"])
        try await Task.sleep(nanoseconds: 50_000_000)
        room.finish(1, true)
        let live = try await first.value, same = try await second.value, later = try await open(account).value
        XCTAssertTrue(live === same && live === later && account.readyTimeline("a") === live)
        XCTAssertEqual(room.openings, 1)
        XCTAssertEqual(told.ready, [true])
        // closed, it is gone at once, and the next caller opens it anew.
        account.closeMessages(roomId: "a")
        XCTAssertNil(account.readyTimeline("a"))
        XCTAssertEqual(account.openRoomIds(), [])
        let again = open(account)
        try await room.opening(2)
        room.finish(2, true)
        let anew = try await again.value
        XCTAssertTrue(anew !== live && account.readyTimeline("a") === anew)
        // so does a sign-out.
        try await account.signOut()
        XCTAssertNil(account.readyTimeline("a"))
        XCTAssertEqual(account.openRoomIds(), [])
    }

    func testBothCallersHearOfAFailedOpeningAndTheNextOneTriesAgain() async throws {
        let (account, room) = try account()
        let one = open(account)
        try await room.opening(1)
        let two = open(account)
        try await Task.sleep(nanoseconds: 50_000_000)
        room.finish(1, false)
        let failures = [await fails(one), await fails(two)]
        XCTAssertEqual(failures, [true, true])
        XCTAssertEqual(room.openings, 1)
        XCTAssertNil(account.readyTimeline("a"))
        XCTAssertEqual(account.openRoomIds(), [])
        let retried = open(account)
        try await room.opening(2)
        room.finish(2, true)
        let opened = try await retried.value
        XCTAssertTrue(account.readyTimeline("a") === opened)
    }

    func testAChatClosedWhileItOpensStillAnswersItsOwnCaller() async throws {
        let (account, room) = try account()
        let old = open(account)
        try await room.opening(1)
        account.closeMessages(roomId: "a")
        let new = open(account)
        try await room.opening(2)
        room.finish(1, true)
        let stale = try await old.value
        room.finish(2, true)
        let current = try await new.value, next = try await open(account).value
        XCTAssertTrue(stale !== current && next === current && account.readyTimeline("a") === current)
        XCTAssertEqual(room.openings, 2)
    }

    func testAnOpeningThatEndsAfterItsChatWasLetGoChangesNothingForTheOnesAfterIt() async throws {
        for (opens, signsOut) in [(true, false), (false, false), (true, true), (false, true)] {
            let (account, room) = try account()
            let old = open(account)
            try await room.opening(1)
            if signsOut { try await account.signOut() } else { account.closeMessages(roomId: "a") }
            var current: LiveTimeline?
            if !signsOut {
                let new = open(account)
                try await room.opening(2)
                room.finish(2, true)
                current = try await new.value
            }
            room.finish(1, opens)
            let failed = await fails(old)
            let what = "opens \(opens), signs out \(signsOut)"
            XCTAssertNotEqual(failed, opens, what)
            XCTAssertTrue(account.readyTimeline("a") === current, what)
            XCTAssertEqual(account.openRoomIds(), signsOut ? [] : ["a"], what)
        }
    }

    private func account() throws -> (MatrixAccount, GatedRoom) {
        let room = GatedRoom("a"), client = FakeClient()
        client.knownRooms = [room]
        return (try fakeAccount(client, in: self), room)
    }

    private func open(_ account: MatrixAccount) -> Task<LiveTimeline, Error> {
        Task { try await account.liveTimeline("a", limit: 20, timeout: 1) }
    }

    private func fails(_ task: Task<LiveTimeline, Error>) async -> Bool {
        do { _ = try await task.value; return false } catch { return true }
    }
}

private final class Told: @unchecked Sendable {
    @FakeLocked var ready: [Bool] = []
}

private struct Failed: Error {}

/// Each opening of the chat ends when the test says so.
private final class GatedRoom: FakeRoom, @unchecked Sendable {
    @FakeLocked private var gates: [AsyncStream<Bool>.Continuation] = []
    var openings: Int { gates.count }
    func finish(_ n: Int, _ opens: Bool) { gates[n - 1].yield(opens) }
    /// Returns once opening number `n` runs; throws if it never does.
    func opening(_ n: Int) async throws {
        let deadline = Date().addingTimeInterval(5)
        while openings < n {
            if Date() > deadline { throw Failed() }
            await Task.yield()
        }
    }
    override func timeline() async throws -> Timeline {
        let gate = AsyncStream.makeStream(of: Bool.self)
        gates.append(gate.continuation)
        for await opens in gate.stream {
            if opens { return FakeChatTimeline([FakeItem("d", eventId: "$d", own: true)]) }
            break
        }
        throw Failed()
    }
}
