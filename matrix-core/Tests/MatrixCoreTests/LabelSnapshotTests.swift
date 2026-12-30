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

    private func event<T: Encodable>(_ type: String, _ content: T) throws -> [String: Any] {
        ["type": type, "content": try JSONSerialization.jsonObject(with: Data(LabelStore.json(content).utf8))]
    }

    private func snapshot(_ events: [[String: Any]]) throws -> LabelStore.Snapshot {
        try LabelStore.Snapshot.readSync(JSONSerialization.data(withJSONObject: ["next_batch": "test", "account_data": ["events": events]]))
    }

    func testRowFieldsAreIndependentOfV2RenameAndUnknownRowsAreRetained() throws {
        let name = LabelStore.Field(id: "one", name: "First")
        let member = room("one", "!chat:x")
        let core = try [event(name.type, name), event(member.type, member)]
        let fields: [LabelStore.RowField] = [
            .init(kind: .label, id: "one", icon: "star"), .init(kind: .label, id: "one", color: "blue"),
            .init(kind: .label, id: "one", order: "bq"), .init(kind: .label, id: "one", hidden: true),
            .init(kind: .space, id: "one", order: "jq"), .init(kind: .network, id: "signal", hidden: true),
        ]
        XCTAssertEqual(Set(fields.map(\.type)).count, fields.count)
        let rowEvents = try fields.map { try event($0.type, $0) }
        let loaded = try snapshot(core + rowEvents)
        XCTAssertEqual(loaded.labels, try snapshot(core).labels)
        XCTAssertEqual(loaded.rows.count, 3)
        let rename = try XCTUnwrap(LabelStore.Mutation.rename("one", "Second").fields(in: snapshot(core)).first)
        XCTAssertEqual(rename.type, name.type)
        let renamed = try snapshot([event(rename.type, rename), event(member.type, member)] + rowEvents)
        XCTAssertEqual(renamed.labels, [.init(id: "one", name: "Second", roomIds: ["!chat:x"])])
        XCTAssertEqual(renamed.rows, loaded.rows)
        let look = try XCTUnwrap(renamed.rows.first { $0.kind == .label })
        XCTAssertEqual(look, .init(kind: .label, id: "one", icon: "star", color: "blue", order: "bq", hidden: true))
        XCTAssertEqual(renamed.rows.first { $0.kind == .space }?.order, "jq")
    }

    func testMalformedAndUnknownRowFieldsDoNotFailLabelDiscovery() throws {
        let name = LabelStore.Field(id: "one", name: "First")
        let valid = LabelStore.RowField(kind: .label, id: "one", color: "purple")
        let invalid: [LabelStore.RowField] = [
            .init(kind: .label, id: "one", icon: "unknown"), .init(kind: .label, id: "one", color: "#ffffff"),
            .init(kind: .label, id: "one", icon: "star", color: "red"), .init(kind: .network, id: "signal", icon: "star"),
            .init(kind: .list, id: "inbox", hidden: true), .init(kind: .list, id: "inbox", order: "b"),
            .init(kind: .label, id: "", hidden: true),
        ] + ["cA", "ba", "👋", "b\n", String(repeating: "b", count: 65)].map { .init(kind: .label, id: "one", order: $0) }
        XCTAssertTrue(invalid.allSatisfy { !$0.isValid })
        let malformed: [[String: Any]] = [
            ["type": valid.type, "content": "{broken"],
            ["type": valid.type, "content": ["kind": "future", "id": "one", "color": "purple"]],
            ["type": valid.type, "content": ["kind": "label", "id": "two", "color": "purple"]],
            ["type": valid.type, "content": ["kind": "label", "id": "one", "color": "purple", "extra": true]],
            ["type": LabelStore.rowPrefix + "unknown." + valid.rowKey, "content": ["kind": "label", "id": "one", "unknown": true]],
        ]
        let result = try snapshot([event(name.type, name), event(valid.type, valid)] + invalid.map { try event($0.type, $0) } + malformed)
        XCTAssertEqual(result.labels, [.init(id: "one", name: "First", roomIds: [])])
        XCTAssertEqual(result.rows, [.init(kind: .label, id: "one", color: "purple")])
    }

    func testAllSpaceIconTokensAreUniqueAndAccepted() {
        let tokens = [
            "tag", "star", "heart", "book", "bookmark", "folder", "people", "calendar", "bolt", "bell", "house", "sparkles",
            "briefcase", "school", "chat", "phone", "mail", "globe", "airplane", "car", "game", "music",
            "film", "camera", "cart", "card", "gift", "food", "leaf", "paw", "dumbbell", "health",
            "moon", "sun", "cloud", "flame", "pin", "flag", "lock", "key", "wrench", "paintbrush",
        ]
        XCTAssertEqual(Set(tokens).count, 42)
        XCTAssertEqual(LabelStore.RowField.icons, Set(tokens))
        for token in tokens {
            XCTAssertTrue(LabelStore.RowField(kind: .label, id: "one", icon: token).isValid, token)
        }
    }

    func testFutureIconFallsBackAndItsRecordSurvivesReadAndRename() throws {
        let name = LabelStore.Field(id: "one", name: "First")
        let future = LabelStore.RowField(kind: .label, id: "one", icon: "futureicon")
        let fields: [LabelStore.RowField] = [
            future, .init(kind: .label, id: "one", color: "blue"),
            .init(kind: .label, id: "one", order: "bq"), .init(kind: .label, id: "one", hidden: true),
        ]
        var records = Dictionary(uniqueKeysWithValues: try fields.map { ($0.type, try event($0.type, $0)) })
        records[name.type] = try event(name.type, name)

        let loaded = try snapshot(Array(records.values))
        XCTAssertNil(loaded.rowFields[future.type])
        XCTAssertEqual(loaded.rows, [.init(kind: .label, id: "one", icon: "", color: "blue", order: "bq", hidden: true)])
        let futureContent = ["kind": "label", "id": "one", "icon": "futureicon"]
        XCTAssertEqual(records[future.type]?["content"] as? [String: String], futureContent)

        let writes = try LabelStore.Mutation.rename("one", "Second").fields(in: loaded)
        XCTAssertEqual(writes, [.init(id: "one", name: "Second")])
        for field in writes { records[field.type] = try event(field.type, field) }

        let renamed = try snapshot(Array(records.values))
        XCTAssertEqual(renamed.labels, [.init(id: "one", name: "Second", roomIds: [])])
        XCTAssertEqual(renamed.rows, loaded.rows)
        XCTAssertEqual(records[future.type]?["content"] as? [String: String], futureContent)
    }

    func testClearingAStringFieldWritesAnEmptyValueAtTheSameKey() throws {
        let icon = LabelStore.RowField(kind: .label, id: "one", icon: "star")
        let clear = LabelStore.RowField(kind: .label, id: "one", icon: "")
        let color = LabelStore.RowField(kind: .label, id: "one", color: "purple")
        let order = LabelStore.RowField(kind: .label, id: "one", order: String(repeating: "b", count: 64))
        let show = LabelStore.RowField(kind: .label, id: "one", hidden: false)
        XCTAssertEqual(clear.type, icon.type)
        XCTAssertEqual(try LabelStore.json(clear), #"{"icon":"","id":"one","kind":"label"}"#)
        let result = try snapshot([icon, clear, color, order, show].map { try event($0.type, $0) })
        XCTAssertEqual(result.rows, [.init(kind: .label, id: "one", color: "purple", order: String(repeating: "b", count: 64))])
    }

    func testASettingsOnlyWritePublishesAfterTheMarkerWithNoLabels() async throws {
        let state = LabelStates()
        let field = LabelStore.RowField(kind: .network, id: "signal", hidden: true)
        let events = ChangeLog()
        _ = try await state.labels(fetch: { .init() })
        try await state.changeRows([field], fetch: { .init() }, write: { events.add($0.type) },
                                   mark: { events.add("marker") }, changed: { events.add("changed") })
        XCTAssertEqual(events.values, [field.type, "marker", "changed"])
        let cached = try await state.read(fetch: { throw URLError(.badServerResponse) }, changed: {})
        XCTAssertEqual(cached.labels, [])
        XCTAssertEqual(cached.rows, [.init(kind: .network, id: "signal", hidden: true)])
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

private final class ChangeLog: @unchecked Sendable {
    private let lock = NSLock()
    private var entries: [String] = []
    var values: [String] { lock.withLock { entries } }
    func add(_ entry: String) { lock.withLock { entries.append(entry) } }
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
