@testable import MatrixCore
import XCTest

/// labels read from their records: pure, no account, no server (`scripts/matrix-core-pure.test.ts` runs it offline).
final class LabelSnapshotTests: XCTestCase {
    private func labels(_ legacy: [ChatLabel] = [], _ fields: [LabelStore.Field]) -> [ChatLabel] {
        let byType = Dictionary(fields.map { ($0.type, $0) }, uniquingKeysWith: { _, last in last })
        return LabelStore.Snapshot(legacy: .init(labels: legacy, revision: nil), fields: byType).labels
    }
    private func room(_ id: String, _ room: String, _ included: Bool = true) -> LabelStore.Field {
        LabelStore.Field(id: id, roomId: room, included: included)
    }

    func testAnOldLabelNoRoomFieldChangesKeepsItsRoomsAsWritten() {
        let old = ChatLabel(id: "old", name: "Old", roomIds: ["b", "a", "b"])
        XCTAssertEqual(labels([old], []), [old])
        XCTAssertEqual(labels([old], [.init(id: "old", name: "New"), room("other", "c")]),
                       [ChatLabel(id: "old", name: "New", roomIds: ["b", "a", "b"])])
    }

    func testAnyRoomFieldMakesAnOldLabelsRoomsSortedAndUnique() {
        let old = ChatLabel(id: "old", name: "Old", roomIds: ["c", "a", "c", "b"])
        XCTAssertEqual(labels([old], [room("old", "d")])[0].roomIds, ["a", "b", "c", "d"])
        XCTAssertEqual(labels([old], [room("old", "a")])[0].roomIds, ["a", "b", "c"])
        XCTAssertEqual(labels([old], [room("old", "c", false)])[0].roomIds, ["a", "b"])
        // removing a room it does not have still counts as a change.
        XCTAssertEqual(labels([old], [room("old", "z", false)])[0].roomIds, ["a", "b", "c"])
        XCTAssertEqual(labels([old], ["a", "b", "c"].map { room("old", $0, false) })[0].roomIds, [])
    }

    func testRoomsSortByTheirTextAndEachLabelKeepsItsOwn() {
        let ids = ["!b:x", "!a:x", "!B:x", "!10:x", "!9:x", "!é:x"]
        let found = labels([], [.init(id: "one", name: "One"), .init(id: "two", name: "Two")]
            + ids.map { room("one", $0) } + [room("two", "!a:x"), room("two", "!b:x", false)])
        XCTAssertEqual(found, [ChatLabel(id: "one", name: "One", roomIds: ["!10:x", "!9:x", "!B:x", "!a:x", "!b:x", "!é:x"]),
                               ChatLabel(id: "two", name: "Two", roomIds: ["!a:x"])])
    }

    func testRoomsOfAnUnknownOrDeletedLabelBringNoLabel() {
        let old = ChatLabel(id: "old", name: "Old", roomIds: ["a"])
        XCTAssertEqual(labels([], [room("unknown", "a")]), [])
        XCTAssertEqual(labels([old], [room("old", "b"), .init(id: "old", deleted: true)]), [])
    }

    func testARepeatedOldLabelIsItsLastAtTheFirstOnesPlace() {
        let found = labels([ChatLabel(id: "x", name: "First", roomIds: ["a"]), ChatLabel(id: "y", name: "Y", roomIds: []),
                            ChatLabel(id: "x", name: "Last", roomIds: ["c", "b"])],
                           [.init(id: "n2", name: "N2"), .init(id: "n1", name: "N1"), room("x", "a")])
        XCTAssertEqual(found.map(\.id), ["x", "y", "n1", "n2"])
        XCTAssertEqual(found[0], ChatLabel(id: "x", name: "Last", roomIds: ["a", "b", "c"]))
    }

    // mark: writing many rooms

    private func add(_ rooms: [String], to state: LabelStates, _ server: SlowLabelServer) async throws {
        try await state.change(.membership("one", rooms, true), fetch: { await server.snapshot }, write: { try await server.write($0) },
                               mark: { await server.mark() }, changed: {})
    }

    func testManyRoomsAreWrittenAtMostEightAtATimeAndTheMarkerIsLast() async throws {
        let state = LabelStates(), server = SlowLabelServer()
        let rooms = (10..<30).map { "!\($0):x" }
        try await add(rooms, to: state, server)
        let (most, afterMark) = await (server.most, server.writtenAtMark)
        XCTAssertEqual(most, 8)
        XCTAssertEqual(afterMark, 20, "the marker must follow every room")
        let found = try await state.labels(fetch: { throw URLError(.badServerResponse) })
        XCTAssertEqual(found.first?.roomIds, rooms, "a finished change needs no new read")
    }

    func testAFailedRoomStopsTheRestReportsTheFirstErrorAndCanBeRetried() async throws {
        let state = LabelStates(), server = SlowLabelServer()
        let rooms = (10..<40).map { "!\($0):x" }
        // the later room fails sooner: the error is still the one that writing in order would give.
        await server.fail(["!12:x": .networkConnectionLost, "!15:x": .timedOut])
        do {
            try await add(rooms, to: state, server)
            XCTFail("a partial assignment cannot report success")
        } catch let error as URLError { XCTAssertEqual(error.code, .networkConnectionLost) }
        let (running, marked, partial) = await (server.running, server.writtenAtMark, server.snapshot.labels[0].roomIds)
        XCTAssertEqual(running, 0, "no write may land after the error is reported")
        XCTAssertNil(marked)
        XCTAssertTrue(Set(partial).isSuperset(of: ["!10:x", "!11:x"]))
        XCTAssertLessThan(partial.count, 16, "no more rooms may start after a failure")
        let read = try await state.labels(fetch: { await server.snapshot })
        XCTAssertEqual(read.first?.roomIds, partial, "the next read shows what the server took")

        await server.fail([:])
        try await add(rooms, to: state, server)
        let after = await server.snapshot.labels[0].roomIds
        XCTAssertEqual(after, rooms)
    }
}

private actor SlowLabelServer {
    private(set) var snapshot = LabelStore.Snapshot(legacy: .init(labels: [ChatLabel(id: "one", name: "One", roomIds: [])], revision: nil))
    private(set) var running = 0, most = 0
    private(set) var writtenAtMark: Int?
    private var failures: [String: URLError.Code] = [:]

    func fail(_ rooms: [String: URLError.Code]) { failures = rooms }
    func mark() { writtenAtMark = snapshot.fields.count }

    func write(_ field: LabelStore.Field) async throws {
        running += 1
        most = max(most, running)
        defer { running -= 1 }
        let code = failures[field.roomId ?? ""]
        try await Task.sleep(nanoseconds: code == .timedOut ? 5_000_000 : 20_000_000)
        if let code { throw URLError(code) }
        snapshot.fields[field.type] = field
    }
}
