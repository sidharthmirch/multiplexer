import { expect, test } from 'bun:test';
import { execFileSync } from 'node:child_process';
import { mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';

const core = join(import.meta.dir, '../matrix-core/Sources/MatrixCore');
const source = readFileSync(join(core, 'MatrixAccount.swift'), 'utf8');
function slice(from: string, to: string) {
  const start = source.indexOf(from);
  const end = source.indexOf(to, start);
  if (start < 0 || end < 0) throw new Error(`Missing Swift slice from ${from} to ${to}`);
  return source.slice(start, end);
}

test('a full chat reads its rows once per settled opening and makes only the messages it shows', () => {
  const dir = mkdtempSync(join(tmpdir(), 'mux-opening-'));
  try {
    const fixture = join(dir, 'Fixture.swift');
    const binary = join(dir, 'check');
    writeFileSync(fixture, `
import Foundation
${readFileSync(join(core, 'RoomKinds.swift'), 'utf8').split('extension MatrixAccount')[0]}
public struct RoomSummary {}
public struct Message: Sendable, WindowRow {
    let id: String
    var eventId: String { id }
    public var windowId: String { id }
    public var windowBytes: Int { MessageWindow.bytes(texts: [id]) }
}
// a row's message is made when it is asked for, as in TimelineRows.swift.
final class ChatRows {
    let rows: [Message], resets: Int, reachesCut: Bool, made: (String) -> Void
    init(_ rows: [Message], resets: Int, reachesCut: Bool, made: @escaping (String) -> Void) {
        self.rows = rows
        self.resets = resets
        self.reachesCut = reachesCut
        self.made = made
    }
    var all: [ChatRow] { rows.map { ChatRow(rows: self, row: $0) } }
}
struct ChatRow: WindowRow {
    let rows: ChatRows, row: Message
    var windowId: String { row.id }
    var eventId: String { row.id }
    var windowBytes: Int { message?.windowBytes ?? 0 }
    var message: Message? { rows.made(row.id); return row }
}
struct Timeline {
    func paginateBackwards(numEvents: UInt16) async throws -> Bool { true }
    func fetchDetailsForEvent(eventId: String) async throws {}
}
struct TaskHandle { func cancel() {} }
public struct RefusedEdit: Sendable {}
final class TimelineItems {
    let refusedEdit: RefusedEdit? = nil
    var since = 0, resetCount = 0, reads = 0, made: Set<String> = []
    let names = 0, reachesCut = false
    var loaded = (1...21).map { Message(id: String($0)) }
    func newestForPreview() -> Message? { loaded.last }
    var onSettle: (() -> Void)?
    func settle(quiet: TimeInterval = 0, limit: TimeInterval = 0) async { onSettle?() }
    func containsEvent(_ id: String) -> Bool { loaded.contains { $0.id == id } }
    func missingQuotes() -> [String] { [] }
    func rows() -> ChatRows {
        reads += 1
        return ChatRows(loaded, resets: resetCount, reachesCut: reachesCut) { self.made.insert($0) }
    }
    func report() {
        print(reads, made.count)
        reads = 0
        made = []
    }
}
${slice('final class LiveTimeline:', "/// A timeline's items, kept current")}
public final class MatrixAccount: @unchecked Sendable {
    let roomKinds = RoomKinds(file: nil)
    func openingFeatures(roomId: String) async -> BridgedChat? { nil }
    let items = TimelineItems()
    var ready: LiveTimeline?
    var unread = false, revealOlder = false
    enum Change { case room(String) }
    func notify(_ change: Change) {}
    struct Marks { let cleared = [String: Int]() }
    func chatMarks() async -> Marks { Marks() }
    func lookUpNames(_ room: String, _ names: Int) {}
    func liveTimeline(_ roomId: String, limit: Int, timeout: TimeInterval) async throws -> LiveTimeline {
        if let ready { return ready }
        let live = LiveTimeline(timeline: Timeline(), items: items, handle: TaskHandle())
        ${slice('let opened = Date()\n        while items.', '// from here on, a change is news')}
        ready = live
        ${slice('live.startFill(to: limit)', 'return live')}
        return live
    }
    // Like firstUnread, check the visible messages only when the room has unread messages.
    func firstUnread(roomId: String, pageBack: Bool = true, timeout: TimeInterval) async throws -> String? {
        guard unread, let live = ready else { return nil }
        if revealOlder {
            live.show(last: 21)
            return live.shown(limit: 20).first?.id
        }
        return live.shown(limit: 20).last?.id
    }
    ${slice('public func messages(roomId:', '/// Set by the tests')}
    ${slice('public func isAtStart(', '/// Puts a text message')}
}
@main struct Check {
    static func main() async throws {
        let account = MatrixAccount()
        for pass in 0...2 {
            account.unread = pass == 2
            account.items.loaded[20] = Message(id: "latest-" + String(pass))
            let result = try await account.opening(roomId: "room", limit: 20)
            precondition(!result.settling && !result.atStart && result.messages.count == 20)
            precondition(result.messages.last?.id == account.items.loaded.last?.id)
            precondition(result.firstUnread == (account.unread ? result.messages.last?.id : nil))
            account.items.report()
        }
        // An unread lookup can move firstShown. The final page must include that change.
        account.revealOlder = true
        let older = try await account.opening(roomId: "room", limit: 20)
        precondition(older.firstUnread == "1" && older.messages.first?.id == "1")

        let live = account.ready!
        account.unread = false
        account.items.loaded = (0..<1800).map { Message(id: String($0)) }
        live.show(last: 400)
        try await live.showOlder(20)
        let detached = try await account.opening(roomId: "room", limit: 20)
        precondition(!detached.atEnd && detached.messages.first?.id == "1380")
        account.items.loaded.append(Message(id: "1800"))
        let stable = try await account.opening(roomId: "room", limit: 20)
        precondition(stable.messages.last?.id == detached.messages.last?.id)
        let id = try await live.show(event: "800", context: 5, limit: 1000)
        let jump = try await account.opening(roomId: "room", limit: 20)
        precondition(!jump.atEnd && jump.messages[200].id == id && id == "800")
        for _ in 0..<30 { try await live.showOlder(20) }
        account.items.onSettle = {
            account.items.onSettle = nil
            account.items.loaded.insert(Message(id: "earlier"), at: 0)
            precondition(live.showLatest())
        }
        try await live.showOlder(20)
        let latest = try await account.opening(roomId: "room", limit: 20)
        precondition(latest.atEnd && !latest.atStart && latest.messages.last?.id == "1800")

        // A pending event jump must not pull the user back after tapping Latest.
        try await live.showOlder(200)
        account.items.onSettle = {
            account.items.onSettle = nil
            account.items.loaded.insert(Message(id: "target"), at: 0)
            precondition(live.showLatest())
        }
        let stale = try await live.show(event: "target", context: 5, limit: 0)
        precondition(stale == nil && account.items.onSettle == nil)
        let restored = try await account.opening(roomId: "room", limit: 20)
        precondition(restored.atEnd && restored.messages.map(\\.id) == latest.messages.map(\\.id))

        // back to the first message, then down again: the newer step reaches the newest and follows it.
        account.items.loaded = (0..<450).map { Message(id: String($0)) }
        live.show(last: 450)
        let newest = try await account.opening(roomId: "room", limit: 20)
        precondition(newest.atEnd && newest.messages.last?.id == "449")
        for _ in 0..<30 { try await live.showOlder(20) }
        let top = try await account.opening(roomId: "room", limit: 20)
        precondition(!top.atEnd && top.messages.first?.id == "0" && top.messages.last?.id == "399")
        live.showNewer(50)
        let back = try await account.opening(roomId: "room", limit: 20)
        precondition(back.atEnd && back.messages.first?.id == "50" && back.messages.count == 400)
        precondition(back.messages.last?.id == "449")
        account.items.loaded.append(Message(id: "450"))
        let followed = try await account.opening(roomId: "room", limit: 20)
        precondition(followed.atEnd && followed.messages.last?.id == "450")
    }
}
`);
    execFileSync('swiftc', ['-D', 'MATRIX_CORE_PURE_TESTS', fixture, join(core, 'TimelineJump.swift'), join(core, 'ChatOpening.swift'), join(core, 'MessageWindow.swift'), '-o', binary]);
    const counts = execFileSync(binary, { encoding: 'utf8', timeout: 5000 }).trim().split('\n');
    // reads of the rows, and the messages made of the 21 loaded, for first, settled and unread opens.
    expect(counts).toEqual(['3 20', '1 20', '2 20']);
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
}, 60000);
