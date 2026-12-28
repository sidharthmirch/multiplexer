import { expect, test } from 'bun:test';
import { mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';

const read = (name: string) => readFileSync(join(import.meta.dir, '../matrix-core/Sources/MatrixCore', name + '.swift'), 'utf8');
/** One method of the account, from its signature to its closing brace. */
function method(file: string, signature: string): string {
  const source = read(file), start = source.indexOf(signature);
  const end = source.indexOf('\n    }\n', start);
  if (start < 0 || end < 0) throw new Error('Missing Swift member ' + signature);
  return source.slice(start, end + 7);
}
/** Compiles the Swift program and runs it: a failed precondition fails the test. */
function run(program: string) {
  const directory = mkdtempSync(join(tmpdir(), 'mux-send-queue-'));
  try {
    const fixture = join(directory, 'Fixture.swift'), binary = join(directory, 'check');
    writeFileSync(fixture, program);
    const compile = Bun.spawnSync(['swiftc', '-parse-as-library', fixture, '-o', binary]);
    if (compile.exitCode !== 0) throw new Error(compile.stderr.toString());
    const check = Bun.spawnSync([binary]);
    expect(check.exitCode, check.stderr.toString()).toBe(0);
  } finally { rmSync(directory, { recursive: true, force: true }); }
}

test('a new message goes after one that failed for now stopped the chat\'s send queue', () => {
  run(`
import Foundation
func typedContent(_ text: String) -> String { text }
enum Kind { case text }
/// a chat as the sdk keeps it: while its queue is stopped, messages wait in it.
final class Room {
    var running = true, busy = false
    var waiting: [String] = [], server: [String] = []
    func enableSendQueue(enable: Bool) { running = enable; flush() }
    func clearComposerDraft(threadRoot: String?) async throws {}
    func put(_ message: String) { waiting.append(message); flush() }
    private func flush() {
        while running, let next = waiting.first {
            if busy { running = false; return }
            server.append(next); waiting.removeFirst()
        }
    }
}
final class Timeline {
    let room: Room
    init(_ room: Room) { self.room = room }
    func send(msg: String) async throws { room.put(msg) }
    func sendReply(msg: String, eventId: String) async throws { room.put(msg) }
}
final class Items {
    func replyEventId(_ id: String?) -> String? { id }
    func enqueue(_ kind: Kind, body: String, presentationId: String, send: () async throws -> Void) async throws -> String? { try await send(); return "id" }
}
enum MatrixCoreError: Error { case noMessage(String) }
struct LiveTimeline { let timeline: Timeline, items = Items() }
final class MatrixAccount {
    let chat = Room()
    let lock = NSLock(), sendRetries: [String: Bool] = [:]
    func room(_ roomId: String, timeout: TimeInterval) async throws -> Room { chat }
    func liveTimeline(_ roomId: String, limit: Int, timeout: TimeInterval) async throws -> LiveTimeline { LiveTimeline(timeline: Timeline(chat)) }
    ${method('MatrixAccount', 'func sendingTimeline(')}
    ${method('MatrixAccount', 'public func send(roomId')}
}
@main struct Check {
    static func main() async throws {
        let account = MatrixAccount()
        account.chat.busy = true
        _ = try await account.send(roomId: "!a", text: "first")
        precondition(account.chat.server.isEmpty)
        account.chat.busy = false
        _ = try await account.send(roomId: "!a", text: "second")
        precondition(account.chat.server == ["first", "second"], "the second message waits for ever")
    }
}
`);
}, 60_000);

test('a forward reaches every other chat when one refuses it, and says which', () => {
  run(`
import Foundation
struct Refused: Error {}
final class MatrixAccount {
    var reached: [String] = []
    func forward(roomId: String, messageId: String, to targetRoomId: String, timeout: TimeInterval = 30) async throws {
        if targetRoomId == "!gone" { throw Refused() }
        reached.append(targetRoomId)
    }
    ${method('MessageActions', 'public func forward(roomId: String, messageId: String, to targets')}
}
@main struct Check {
    static func main() async throws {
        let account = MatrixAccount()
        let failed = try await account.forward(roomId: "!a", messageId: "m", to: ["!b", "!gone", "!c"])
        precondition(account.reached == ["!b", "!c"] && failed == ["!gone"])
    }
}
`);
}, 60_000);

test.each([['delete', 'MessageActions'], ['discard', 'MatrixAccount']])(
  '%s takes a waiting message out before the chat\'s send queue starts again', (name, file) => {
    run(`
import Foundation
enum EventOrTransactionId { case eventId(eventId: String), transactionId(transactionId: String) }
/// a chat whose queue a failed send stopped: its messages go once the queue starts.
final class Room {
    var running = false
    var waiting = ["unwanted", "later"], server: [String] = []
    func enableSendQueue(enable: Bool) { running = enable; flush() }
    private func flush() { while running, !waiting.isEmpty { server.append(waiting.removeFirst()) } }
}
final class Timeline {
    let room: Room
    init(_ room: Room) { self.room = room }
    func redactEvent(eventOrTransactionId: EventOrTransactionId, reason: String?) async throws {
        if case .transactionId(let id) = eventOrTransactionId { room.waiting.removeAll { $0 == id } }
    }
}
final class Items {
    func eventOrTransactionId(of id: String) -> EventOrTransactionId? { .transactionId(transactionId: id) }
}
enum MatrixCoreError: Error { case noMessage(String) }
struct LiveTimeline { let timeline: Timeline, items = Items() }
final class MatrixAccount {
    let chat = Room()
    let lock = NSLock(), sendRetries: [String: Bool] = [:]
    func room(_ roomId: String, timeout: TimeInterval) async throws -> Room { chat }
    func liveTimeline(_ roomId: String, limit: Int, timeout: TimeInterval) async throws -> LiveTimeline { LiveTimeline(timeline: Timeline(chat)) }
    ${method('MatrixAccount', 'func sendingTimeline(')}
    ${method(file!, `public func ${name}(roomId`)}
}
@main struct Check {
    static func main() async throws {
        let account = MatrixAccount()
        try await account.${name}(roomId: "!a", messageId: "unwanted")
        precondition(!account.chat.server.contains("unwanted"), "the removed message was sent")
        precondition(account.chat.server == ["later"], "the messages behind it still wait")
    }
}
`);
  }, 60_000);

// a queue started while the message still waits in it would send what the person deleted.
test.each([['eventId', ['later']], ['transactionId', [] as string[]]])(
  'a delete the server refuses (%s) starts the send queue only for a sent message', (kind, sent) => {
    run(`
import Foundation
struct Refused: Error {}
enum EventOrTransactionId { case eventId(eventId: String), transactionId(transactionId: String) }
final class Room {
    var running = false
    var waiting = ["later"], server: [String] = []
    func enableSendQueue(enable: Bool) { running = enable; while running, !waiting.isEmpty { server.append(waiting.removeFirst()) } }
}
final class Timeline {
    func redactEvent(eventOrTransactionId: EventOrTransactionId, reason: String?) async throws { throw Refused() }
}
final class Items {
    func eventOrTransactionId(of id: String) -> EventOrTransactionId? { .${kind}(${kind}: id) }
}
enum MatrixCoreError: Error { case noMessage(String) }
struct LiveTimeline { let timeline = Timeline(), items = Items() }
final class MatrixAccount {
    let chat = Room()
    func room(_ roomId: String, timeout: TimeInterval) async throws -> Room { chat }
    func liveTimeline(_ roomId: String, limit: Int, timeout: TimeInterval) async throws -> LiveTimeline { LiveTimeline() }
    ${method('MessageActions', 'public func delete(roomId')}
}
@main struct Check {
    static func main() async throws {
        let account = MatrixAccount()
        do { try await account.delete(roomId: "!a", messageId: "m"); fatalError("the refusal was lost") } catch is Refused {}
        precondition(account.chat.server == ${JSON.stringify(sent)} as [String], "server has \\(account.chat.server)")
    }
}
`);
  }, 60_000);

// the saved copy shows a failed message before the live rows have it.
test.each(['retry', 'discard'])('%s says so when the chat has not loaded the message yet, and starts nothing', name => {
  run(`
import Foundation
enum EventOrTransactionId { case eventId(eventId: String), transactionId(transactionId: String) }
enum Target { case event }
final class Room { var running = false; func enableSendQueue(enable: Bool) { running = enable } }
final class Timeline {
    func redactEvent(eventOrTransactionId: EventOrTransactionId, reason: String?) async throws {}
    func retrySend(itemId: EventOrTransactionId, target: Target) async throws -> Bool { true }
}
final class Items { func eventOrTransactionId(of id: String) -> EventOrTransactionId? { nil } }
enum MatrixCoreError: Error { case noMessage(String) }
struct LiveTimeline { let timeline = Timeline(), items = Items() }
final class MatrixAccount {
    let chat = Room()
    func room(_ roomId: String, timeout: TimeInterval) async throws -> Room { chat }
    func liveTimeline(_ roomId: String, limit: Int, timeout: TimeInterval) async throws -> LiveTimeline { LiveTimeline() }
    ${method('MatrixAccount', `public func ${name}(roomId`)}
}
@main struct Check {
    static func main() async throws {
        let account = MatrixAccount()
        do { try await account.${name}(roomId: "!a", messageId: "m"); fatalError("nothing was said") } catch MatrixCoreError.noMessage("m") {}
        precondition(!account.chat.running)
    }
}
`);
}, 60_000);
