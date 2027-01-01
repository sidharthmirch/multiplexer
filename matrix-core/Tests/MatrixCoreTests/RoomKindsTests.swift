@testable import MatrixCore
import XCTest

final class RoomKindsTests: XCTestCase {
    func testReceiverEvidenceMustAgreeAndRefreshCanInvalidateACachedLine() async throws {
        let first = #"{"type":"m.bridge","content":{"protocol":{"id":"whatsapp"},"com.beeper.room_type":"dm","channel":{"fi.mau.receiver":"15550101"}}}"#
        let same = #"{"type":"uk.half-shot.bridge","content":{"protocol":{"id":"whatsapp"},"channel":{"fi.mau.receiver":"15550101"}}}"#
        let conflict = same.replacingOccurrences(of: "15550101", with: "15550102")
        let foreign = same.replacingOccurrences(of: "whatsapp", with: "signal")
        func state(_ events: String...) throws -> BridgedChat {
            try XCTUnwrap(BridgedChat.of(state: Data(("[" + events.joined(separator: ",") + "]").utf8)))
        }
        let good = try state(first, same)
        let bad = try state(first, conflict)
        XCTAssertEqual(good.receiver, "15550101")
        XCTAssertEqual(bad.receiver, "")
        XCTAssertEqual(try state(first, foreign).receiver, "")
        XCTAssertEqual(try state(conflict, first).receiver, "")
        let migrated = try JSONDecoder().decode(BridgedChat.self, from: Data(#"{"kind":"direct","receiver":"15550101"}"#.utf8))
        XCTAssertNil(migrated.receiver)

        let kinds = RoomKinds(file: nil)
        let initial = expectation(description: "resolved")
        kinds.ask(["dm"], receivers: ["dm"], fetchAll: { _ in ["dm": good] }, fetch: { _ in nil },
                  done: { initial.fulfill() })
        await fulfillment(of: [initial], timeout: 2)
        let rechecked = expectation(description: "refreshed via room state")
        kinds.ask(["dm"], refresh: true, fetch: { _ in bad }, done: { rechecked.fulfill() })
        await fulfillment(of: [rechecked], timeout: 2)
        kinds.remember("dm", good)
        XCTAssertEqual(kinds.receiver("dm"), "", "an overlapping info read cannot restore old receiver evidence")
        await kinds.stop()
    }

    func testMissingWhatsAppReceiverCanBeRetried() async throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("room-kinds-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: file) }
        let incomplete = try XCTUnwrap(BridgedChat.of(state: Data("""
            [{"type":"m.bridge","content":{"com.beeper.room_type":"dm"}}]
            """.utf8)))
        let complete = try XCTUnwrap(BridgedChat.of(state: Data("""
            [{"type":"m.bridge","content":{"com.beeper.room_type":"dm","channel":{"fi.mau.receiver":"11111111234"}}}]
            """.utf8)))
        try JSONEncoder().encode(["dm": incomplete, "group": BridgedChat(kind: .group), "signal": incomplete]).write(to: file)
        let clock = ReceiverRetryClock()
        let kinds = RoomKinds(file: file, uptime: { clock.now })
        let stillMissing = expectation(description: "legacy empty receiver rechecked")
        kinds.ask(["dm"], receivers: ["dm"], fetch: { _ in incomplete }, done: { stillMissing.fulfill() })
        await fulfillment(of: [stillMissing], timeout: 2)

        let inboxRefresh = expectation(description: "inbox refresh completed")
        kinds.ask(["dm", "group", "signal", "new"], receivers: ["dm", "group"], fetch: { id in
            XCTAssertEqual(id, "new", "skip the cooling-down DM, known group, and other network")
            return BridgedChat(kind: .direct)
        }, done: { inboxRefresh.fulfill() })
        await fulfillment(of: [inboxRefresh], timeout: 2)
        XCTAssertEqual(kinds.receiver("dm"), "")

        clock.advance(by: 60)
        let recovered = expectation(description: "missing receiver recovered")
        kinds.ask(["dm", "group", "signal"], receivers: ["dm", "group"], fetch: { id in
            XCTAssertEqual(id, "dm")
            return complete
        }, done: { recovered.fulfill() })
        await fulfillment(of: [recovered], timeout: 2)
        await kinds.stop()
        XCTAssertEqual(RoomKinds(file: file).receiver("dm"), complete.receiver)
    }

    func testFailedFetchCanBeRetriedOnTheNextAsk() async {
        let kinds = RoomKinds(file: nil)
        let firstFinished = expectation(description: "failed room processed in first batch")
        let recovered = expectation(description: "healthy retry resolves the group")
        kinds.ask(["failed", "healthy"], fetch: { id in
            id == "failed" ? nil : BridgedChat(kind: .direct)
        }, done: { firstFinished.fulfill() })
        await fulfillment(of: [firstFinished], timeout: 2)
        XCTAssertNil(kinds.kind("failed"))
        XCTAssertTrue(RoomSummary.isOneToOne(people: 2, isDirect: false, bridged: true, kind: kinds.kind("failed")))
        kinds.ask(["failed"], fetch: { _ in BridgedChat(kind: .group) }, done: { recovered.fulfill() })
        await fulfillment(of: [recovered], timeout: 2)
        XCTAssertEqual(kinds.kind("failed"), .group)
        XCTAssertFalse(RoomSummary.isOneToOne(people: 2, isDirect: false, bridged: true, kind: kinds.kind("failed")))
        await kinds.stop()
    }

    func testALaterAskReadsOnlyTheRoomsJoinedSince() async {
        let kinds = RoomKinds(file: nil)
        for (rooms, new) in [(["a", "b"], ["a", "b"]), (["joined", "a", "b"], ["joined"])] {
            let read = expectation(description: "page read")
            kinds.ask(rooms, fetchAll: { ids in
                XCTAssertEqual(ids, new)
                return Dictionary(uniqueKeysWithValues: ids.map { ($0, BridgedChat(kind: .group)) })
            }, fetch: { _ in XCTFail("read alone"); return nil }, done: { read.fulfill() })
            await fulfillment(of: [read], timeout: 2)
        }
        await kinds.stop()
        XCTAssertEqual(kinds.kind("joined"), .group)
    }

    func testOverlappingAsksFetchEachRoomOnceAndCacheSuccess() async {
        let kinds = RoomKinds(file: nil)
        let entered = expectation(description: "first fetch entered")
        let found = expectation(description: "kind cached")
        let gate = RoomKindGate()
        kinds.ask(["room", "room"], fetch: { _ in
            entered.fulfill()
            await gate.wait()
            return BridgedChat(kind: .group)
        }, done: { found.fulfill() })
        await fulfillment(of: [entered], timeout: 2)
        kinds.ask(["room"], fetch: { _ in XCTFail("duplicate in-flight fetch"); return BridgedChat(kind: .direct) }, done: {})
        await gate.release()
        await fulfillment(of: [found], timeout: 2)
        kinds.ask(["room"], fetch: { _ in XCTFail("successful kind fetched again"); return nil }, done: {})
        await kinds.stop()
        XCTAssertEqual(kinds.kind("room"), .group)
    }

    func testStopCancelsWorkAndNeverRestarts() async {
        let kinds = RoomKinds(file: nil)
        let entered = expectation(description: "fetch entered")
        let cancelled = expectation(description: "fetch cancelled")
        entered.expectedFulfillmentCount = 4
        cancelled.expectedFulfillmentCount = 4
        kinds.ask(["one", "two", "three", "room", "queued"], fetch: { id in
            XCTAssertNotEqual(id, "queued", "cancellation must skip queued rooms")
            entered.fulfill()
            do { try await Task.sleep(nanoseconds: 60_000_000_000) }
            catch { cancelled.fulfill() }
            return nil
        }, done: { XCTFail("cancelled fetch notified") })
        await fulfillment(of: [entered], timeout: 2)
        await kinds.stop()
        await fulfillment(of: [cancelled], timeout: 2)
        kinds.ask(["room", "new"], fetch: { _ in XCTFail("stopped cache restarted"); return BridgedChat(kind: .group) }, done: {})
        await kinds.stop()
        XCTAssertNil(kinds.kind("room"))
        XCTAssertNil(kinds.kind("new"))
    }

    func testPersistedSuccessDoesNotFetchAgain() async {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("room-kinds-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: file) }
        let kinds = RoomKinds(file: file)
        let found = expectation(description: "kind persisted")
        kinds.ask(["room"], fetch: { _ in BridgedChat(kind: .group) }, done: { found.fulfill() })
        await fulfillment(of: [found], timeout: 2)
        await kinds.stop()
        let reloaded = RoomKinds(file: file)
        XCTAssertEqual(reloaded.kind("room"), .group)
        reloaded.ask(["room"], fetch: { _ in XCTFail("persisted kind fetched again"); return nil }, done: {})
        await reloaded.stop()
    }

    func testOpeningReadsAKeptAnswerAgainOncePerSession() async throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("room-kinds-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: file) }
        try JSONEncoder().encode([
            "early": BridgedChat(kind: .unknown, limits: RoomLimits()),
            "stale": BridgedChat(kind: .group, limits: RoomLimits(edit: 60, delete: 60)),
        ]).write(to: file)
        let now = BridgedChat(kind: .group, limits: RoomLimits(edit: 900))
        let kinds = RoomKinds(file: file)
        for room in ["early", "stale"] {
            let read = expectation(description: "\(room) read on open")
            kinds.ask([room], limits: [room], refresh: true, fetch: { _ in now }, done: { read.fulfill() })
            await fulfillment(of: [read], timeout: 2)
            XCTAssertEqual(kinds.kind(room), .group)
            XCTAssertEqual(kinds.limits(room), now.limits)
            kinds.ask([room], limits: [room], refresh: true, fetch: { _ in XCTFail("read twice in one session"); return nil }, done: {})
        }
        await kinds.stop()
        XCTAssertEqual(RoomKinds(file: file).limits("stale"), now.limits)
    }

    func testAFailedOpeningReadRestsBeforeTheNext() async {
        let clock = ReceiverRetryClock()
        let kinds = RoomKinds(file: nil, uptime: { clock.now })
        kinds.remember("room", BridgedChat(kind: .unknown, limits: RoomLimits()))
        let failed = expectation(description: "read failed")
        kinds.ask(["room"], limits: ["room"], refresh: true, fetch: { _ in failed.fulfill(); return nil }, done: {})
        await fulfillment(of: [failed], timeout: 2)
        try? await Task.sleep(nanoseconds: 100_000_000)
        kinds.ask(["room"], limits: ["room"], refresh: true, fetch: { _ in XCTFail("asked again at once"); return nil }, done: {})
        clock.advance(by: 60)
        let read = expectation(description: "read after the rest")
        kinds.ask(["room"], limits: ["room"], refresh: true, fetch: { _ in BridgedChat(kind: .group) }, done: { read.fulfill() })
        await fulfillment(of: [read], timeout: 2)
        XCTAssertEqual(kinds.kind("room"), .group)
        await kinds.stop()
    }

    func testEveryFailedOpeningReadRestsAMinute() async throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("room-kinds-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: file) }
        // "cold" has no entry, "legacy" the old bare kind, with no limits.
        try Data(#"{"legacy":"group","populated":{"kind":"group","limits":{}}}"#.utf8).write(to: file)
        let clock = ReceiverRetryClock()
        let kinds = RoomKinds(file: file, uptime: { clock.now })
        for room in ["cold", "legacy", "populated"] {
            let reads = RoomKindReads()
            for attempt in 1...5 {
                if attempt == 5 {
                    XCTAssertEqual(reads.count, 1, "\(room): four openings within a minute")
                    clock.advance(by: 60)
                }
                // the new probe room makes `done` run, after this ask has finished every read.
                let finished = expectation(description: "\(room) opening \(attempt)")
                kinds.ask([room, "\(room)-probe-\(attempt)"], limits: [room], refresh: true, fetch: { id in
                    guard id == room else { return BridgedChat(kind: .group) }
                    reads.record()
                    return nil
                }, done: { finished.fulfill() })
                await fulfillment(of: [finished], timeout: 2)
            }
            XCTAssertEqual(reads.count, 2, "\(room): one retry after a minute")
        }
        await kinds.stop()
    }

    func testStopRacingAnAskWaitsForEveryFetch() async {
        let observation = RoomKindStopObservation()
        for _ in 0..<1000 {
            let kinds = RoomKinds(file: nil)
            let stopped = RoomKindStopObservation()
            await withTaskGroup(of: Void.self) { group in
                group.addTask {
                    kinds.ask(["room"], fetch: { _ in
                        if stopped.hasStopped { observation.recordLateFetch() }
                        return nil
                    }, done: {})
                }
                group.addTask {
                    await kinds.stop()
                    stopped.recordStop()
                }
            }
            await kinds.stop()
        }
        XCTAssertEqual(observation.lateFetches, 0, "a fetch must not start after stop returned")
    }

    func testConcurrentRememberAndAskPreserveEveryKindOnReload() async throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("room-kinds-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: file) }
        // repeated overlapping writes exercise atomic replacement ordering without a storage hook.
        for round in 0..<12 {
            let seed = Dictionary(uniqueKeysWithValues: (0..<256).map { ("seed-\($0)", BridgedKind.direct) })
            try JSONEncoder().encode(seed).write(to: file, options: .atomic)
            let kinds = RoomKinds(file: file)
            let found = expectation(description: "asked kinds persisted in round \(round)")
            found.expectedFulfillmentCount = 4
            let asked = (0..<32).map { "asked-\($0)" }
            kinds.ask(asked, fetch: { _ in BridgedChat(kind: .group) }, done: { found.fulfill() })
            DispatchQueue.concurrentPerform(iterations: 32) { index in
                kinds.remember("remembered-\(index)", BridgedChat(kind: .group))
            }
            await fulfillment(of: [found], timeout: 2)
            await kinds.stop()
            let reloaded = RoomKinds(file: file)
            let ids = Array(seed.keys) + asked + (0..<32).map { "remembered-\($0)" }
            let missing = ids.filter { reloaded.kind($0) != kinds.kind($0) }
            XCTAssertTrue(missing.isEmpty, "round \(round) lost cached kinds on reload: \(missing)")
        }
    }
}

private final class ReceiverRetryClock: @unchecked Sendable {
    private let lock = NSLock()
    private var time: TimeInterval = 0
    var now: TimeInterval { lock.withLock { time } }
    func advance(by interval: TimeInterval) { lock.withLock { time += interval } }
}

private final class RoomKindReads: @unchecked Sendable {
    private let lock = NSLock()
    private var reads = 0
    var count: Int { lock.withLock { reads } }
    func record() { lock.withLock { reads += 1 } }
}

private final class RoomKindStopObservation: @unchecked Sendable {
    private let lock = NSLock()
    private var stopped = false
    private var late = 0
    var hasStopped: Bool { lock.withLock { stopped } }
    var lateFetches: Int { lock.withLock { late } }
    func recordStop() { lock.withLock { stopped = true } }
    func recordLateFetch() { lock.withLock { late += 1 } }
}

private actor RoomKindGate {
    private var continuation: CheckedContinuation<Void, Never>?
    private var released = false

    func wait() async {
        if released { return }
        await withCheckedContinuation { continuation = $0 }
    }

    func release() {
        released = true
        continuation?.resume()
        continuation = nil
    }
}
