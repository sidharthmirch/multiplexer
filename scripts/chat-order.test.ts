import { expect, test } from 'bun:test';
import { mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';

function source(name: string) {
  return readFileSync(join(import.meta.dir, '../matrix-core/Sources/MatrixCore', name + '.swift'), 'utf8');
}

test('chat order and newest message cache work without the SDK', () => {
  const directory = mkdtempSync(join(tmpdir(), 'mux-order-'));
  try {
    const fixture = join(directory, 'Fixture.swift');
    writeFileSync(fixture, `
${source('ChatOrder')}
${source('NewestMessages').split('extension MatrixAccount')[0]}
// Exercise the production scan with a failed fetch, malformed content, or a state event before a sticker.
struct Scan {
    enum Message { case roomMessage(String, Int), sticker, poll(String), roomEncrypted, other }
    enum Content { case messageLike(Message), state }
    func loadOrFetchEvent(eventId: String) async throws -> Event {
        if eventId == "failed" { throw URLError(.timedOut) }
        return Event(id: eventId)
    }
    struct Event {
        let id: String
        func content() throws -> Content {
            if id == "malformed" { throw URLError(.cannotParseResponse) }
            return id == "state" ? .state : .messageLike(.sticker)
        }
        func senderId() -> String { "sender" }
        func timestamp() -> UInt64 { 1 }
    }
    func memberDisplayName(userId: String) async throws -> String? { nil }
    func preview(_ text: String) -> String { text }
    func previewKind(for type: String) -> String { "" }
    func scan(_ ids: [String]) async -> NewestMessages.Found? {
        let room = self, me = "me"
        for id in ids {${source('NewestMessages').split('for id in ids {')[1].split('/// The ids of')[0]}
struct RoomSummary {
    var channelSenders: Set<String> = []
    var lastTimestamp: UInt64 = 0
    var lastMessage = "", lastSenderName = "", lastKind = "", lastSenderPicture = ""
    var lastIsOwn = false
}
extension RoomSummary {
    mutating func showLast(message: String, kind: String, senderName: String, senderPicture: String, isOwn: Bool) {
        lastMessage = message
        lastKind = kind
        lastSenderName = senderName
        lastSenderPicture = senderPicture
        lastIsOwn = isOwn
    }
    mutating func showDeleted(senderName: String, isOwn: Bool) {
        showLast(message: "Message deleted", kind: "", senderName: senderName, senderPicture: "", isOwn: isOwn)
    }
}

@main struct Checks {
    static func check(_ times: [UInt64], _ expected: [Int]) {
        let rows = Array(times.indices)
        let sorted = inMessageOrder(rows) { times[$0] }
        precondition(sorted == expected)
        precondition(inMessageOrder(sorted) { times[$0] } == sorted)
    }

    static func main() async throws {
        let failed = await Scan().scan(["failed", "older"])
        precondition(failed == nil)
        let recovered = await Scan().scan(["malformed", "older"])
        precondition(recovered?.eventId == "older")
        let skipped = await Scan().scan(["state", "older"])
        precondition(skipped?.eventId == "older")
        check([], [])
        check([20, 40, 10, 30], [1, 3, 0, 2])
        check([10, 20, 10, 20], [1, 3, 0, 2])
        check([0, 0, 10, 0, 0, 30, 0, 20], [0, 1, 5, 6, 7, 2, 3, 4])
        check([0, 0, 0], [0, 1, 2])

        // A channel post's bot never shows as the sender, nor its picture, even when the event carried one.
        let post = NewestMessages.Found(eventId: "p", timestamp: 5, sender: "bot", senderName: "Bot", isOwn: false,
                                        preview: "Post", seen: nil, kind: "photo", senderPicture: "mxc://example.org/bot")
        var channel = RoomSummary(channelSenders: ["bot"])
        post.fill(&channel)
        precondition(channel.lastSenderName == "" && channel.lastSenderPicture == "" && channel.lastKind == "photo")
        var member = RoomSummary(channelSenders: ["other"])
        post.fill(&member)
        precondition(member.lastSenderName == "Bot" && member.lastSenderPicture == "mxc://example.org/bot")

        let file = URL(fileURLWithPath: CommandLine.arguments[1])
        let json = #"{"r":{"eventId":"a","timestamp":1,"sender":"s","senderName":"S","isOwn":false,"preview":"old"}}"#
        try Data(json.utf8).write(to: file)
        let cache = NewestMessages(file: file)
        let old = cache.newest("r")!
        precondition(old.seen == nil && old.timestamp == 1)
        precondition(cache.pendingTime(.init(id: "r", raw: 10)) == nil)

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
        precondition(cache.newest("r")?.seen == 10)
        cache.ask([.init(id: "r", raw: 10)], fetch: { _ in fatalError("duplicate") }, done: {})
        await resolve([.init(id: "r", raw: 20)], time: 4)
        precondition(cache.newest("r")?.seen == 20)
        // A stale answer arrives after the second edit. The other room ensures a batch callback.
        await resolve([.init(id: "r", raw: 15), .init(id: "other", raw: 0)], time: 2)
        precondition(cache.newest("other")?.seen == 0)
        precondition(cache.newest("r")?.timestamp == 4)
        precondition(cache.pendingTime(.init(id: "r", raw: 15)) == nil)
        precondition(NewestMessages(file: file).newest("r")?.seen == 20)

        // Hold the resolved time for an edit, then release it even if the only lookup fails.
        let next = NewestMessages.Request(id: "r", raw: 25)
        precondition(cache.pendingTime(next) == 4)
        precondition(cache.pendingTime(.init(id: "other", raw: 25)) == nil)
        await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
            cache.ask([next], fetch: { _ in
                precondition(cache.pendingTime(next) == 4)
                return nil
            }, done: { done.resume() })
        }
        precondition(cache.pendingTime(next) == nil)
        cache.ask([next], fetch: { _ in fatalError("retried failed lookup") }, done: {})
        precondition(cache.pendingTime(.init(id: "r", raw: 26)) == 4)
        await resolve([.init(id: "r", raw: 26)], time: 26)
        precondition(cache.newest("r")?.timestamp == 26)

        // An empty preview after a deletion supersedes the previous raw timestamp.
        await resolve([.init(id: "r", raw: 0), .init(id: "batch", raw: 0)], time: 1)
        precondition(cache.newest("r")?.seen == 0)
        precondition(NewestMessages(file: file).newest("r")?.timestamp == 1)

        await withCheckedContinuation { (started: CheckedContinuation<Void, Never>) in
            cache.ask([.init(id: "r", raw: 30)], fetch: { _ in
                started.resume()
                while !Task.isCancelled { await Task.yield() }
                return old
            }, done: { fatalError("stopped request notified") })
        }
        await cache.stop()
        precondition(cache.newest("r")?.seen == 0)
        cache.ask([.init(id: "r", raw: 40)], fetch: { _ in fatalError("restarted") }, done: {})
        await cache.stop()
    }
}
`);
    const binary = join(directory, 'checks');
    const compile = Bun.spawnSync(['swiftc', '-parse-as-library', fixture, '-o', binary]);
    if (compile.exitCode !== 0) throw new Error(compile.stderr.toString());
    const run = Bun.spawnSync([binary, join(directory, 'cache.json')], { timeout: 10000 });
    if (run.exitCode !== 0) throw new Error(run.stderr.toString());
    expect(run.exitCode).toBe(0);
  } finally { rmSync(directory, { recursive: true, force: true }); }
}, 60_000);

test('rooms resolves after raw deletion checks and before receipts and merges', () => {
  const rooms = source('MatrixAccount').split('private func readRooms(')[1].split('return rooms')[0];
  let offset = 0;
  for (const step of [
    'case .remote(', 'summary.fillLast(timestamp: timestamp', 'latest.fill(&summary)',
    'if summary.lastMessage != "Message deleted"', 'case .callInvite, .rtcNotification:',
    'break', 'case .msgLike, .roomMembership, .profileChange, .state,',
    '.failedToParseMessageLike, .failedToParseState:', 'found.seen == timestamp', 'if case .msgLike = content',
    'summary.lastTimestamp = found.timestamp', 'found.fill(&summary)', 'raw: timestamp',
    'summary.lastTimestamp = newestMessages.pendingTime(request) ?? timestamp', 'unknown.append(request)',
    'previewStatus(room, info: info, timestamp: summary.lastTimestamp', 'case .local(',
    'case .none:', '(found.seen ?? 0) == 0', 'found.fill(&summary)', 'raw: 0', 'rooms.append(summary)', 'rooms = inMessageOrder(rooms)',
    'receipts.remember(rooms)', 'fillMerges(&rooms)',
  ]) {
    const index = rooms.indexOf(step, offset);
    expect(index, step).toBeGreaterThanOrEqual(offset);
    offset = index + step.length;
  }
});
