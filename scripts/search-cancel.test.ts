import { expect, test } from 'bun:test';
import { mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';

test('a search of newer words stops the older one and keeps its own answer and errors', () => {
  const matrix = readFileSync(join(import.meta.dir, '../apps/multiplexer/modules/apple/Matrix.swift'), 'utf8');
  const part = (from: RegExp): string => {
    const found = matrix.match(from)?.[0];
    if (found === undefined) throw new Error(`Missing Swift slice ${from}`);
    return found;
  };
  const state = part(/@MainActor private var indexedSearch:[\s\S]+?\n(?=    private var)/);
  const search = part(/@MainActor private func search\([\s\S]+?\n    }\n/);
  const newest = matrix.match(/@MainActor private func newestSearch[\s\S]+?\n    }\n/)?.[0] ?? '';

  const directory = mkdtempSync(join(tmpdir(), 'mux-search-cancel-'));
  try {
    const source = join(directory, 'Check.swift');
    const binary = join(directory, 'check');
    writeFileSync(source, `
import Foundation
enum SearchKind: String { case images }
enum SearchFailure: Error { case unavailable }
struct Picture { var thumbnailName = "", posterName = "", name = "", width = 0, height = 0, duration = 0, size = 0, isVoice = false }
struct RoomSummary: Sendable { var id = "", name = "", isDirect = true, network = "", avatarName = "" }
struct FoundPerson: Sendable { var id = "", name = "", detail = "", network = "", phones: [String] = [], accountId = "", identifier = "" }
struct FoundMessage: @unchecked Sendable {
    enum Kind: String { case text }
    var chat = RoomSummary(), eventId = "", senderName = "", isOwn = false, body = "", timestamp = 0, kind = Kind.text, links: [String] = []
    var image: Picture?, video: Picture?, audio: Picture?, file: Picture?, senderPictureName = "", senderPicture = ""
}
func moduleLog(_ line: String) {}
struct MediaOrigin { enum Kind { case images }; let room: String, own: Bool, kind: Kind }

final class MatrixAccount: @unchecked Sendable {
    private let lock = NSLock()
    private var states: [String: String] = [:]
    func state(_ query: String) -> String? { lock.withLock { states[query] } }
    func set(_ query: String, _ state: String) { lock.withLock { states[query] = state } }

    func roomsForSearch() async throws -> [RoomSummary] { [] }
    func chats(_ ids: [String]) async throws -> [RoomSummary] { [] }
    static func chatsNamed(_ query: String, in rooms: [RoomSummary]) -> [RoomSummary] { [] }
    // "slow…" works until it is stopped, or for two seconds.
    func people(_ query: String, in rooms: [RoomSummary]) -> (people: [FoundPerson], chats: [RoomSummary]) {
        set(query, "running")
        let end = Date().addingTimeInterval(2)
        while query.hasPrefix("slow"), Date() < end, !Task.isCancelled { usleep(1000) }
        set(query, Task.isCancelled ? "stopped" : "finished")
        return ([FoundPerson(name: query)], [])
    }
    func search(_ query: String, in room: String) async throws -> (messages: [FoundMessage], links: [FoundMessage]) {
        set(query, "running")
        if query == "broken" { throw SearchFailure.unavailable }
        do { if query.hasPrefix("slow") { try await Task.sleep(nanoseconds: 2_000_000_000) } }
        catch { set(query, "stopped"); throw error }
        set(query, "finished")
        return ([FoundMessage(body: query)], [])
    }
    func chatKind(_ kind: SearchKind, _ query: String, roomId: String) async throws -> [FoundMessage] { [FoundMessage(body: "photo")] }
    func avatarFile(roomId: String, directory: URL) async throws -> URL { directory }
    func searchPicture(eventId: String, directory: URL) async throws -> URL { directory }
    func pictureFile(url: String, directory: URL) async throws -> URL { directory }
}

@main @MainActor final class Check {
    let account: Task<MatrixAccount, Error>? = Task { MatrixAccount() }
    let media = URL(fileURLWithPath: "/")
    func signedIn() async throws -> MatrixAccount { try await account!.value }
    func cached(_ name: String, topic: String, origin: MediaOrigin? = nil, fetch: @escaping () async throws -> Void) -> String { "" }
    func roomRecord(_ room: RoomSummary, listed: Bool, _ account: MatrixAccount, topic: String) -> [String: Any] { [:] }
    func indexedMessages(_ account: MatrixAccount, visit: Int, query: String, kind: SearchKind?) async throws
        -> (messages: [FoundMessage], links: [FoundMessage]) { ([], []) }
    ${state}
    ${newest}
    ${search}

    func ask(_ place: [String: Any], _ query: String, _ visit: Int, kind: String = "") async throws -> [String] {
        let answer = try await search(place.merging(["query": query, "visit": visit, "kind": kind]) { _, new in new })
        return (answer["people"] as! [[String: Any]]).map { $0["name"] as! String }
            + (answer["messages"] as! [[String: Any]]).map { $0["body"] as! String }
    }

    static func main() async throws {
        let check = Check(), account = try await check.signedIn()
        let place: [String: Any] = CommandLine.arguments[1] == "people" ? ["part": "people"] : ["room": "!room"]
        func start(_ query: String, _ visit: Int) async throws -> Task<[String], Error> {
            let asked = Task { try await check.ask(place, query, visit) }
            while account.state(query) == nil { try await Task.sleep(nanoseconds: 1_000_000) }
            return asked
        }
        func refused(_ asked: Task<[String], Error>) async throws -> Bool {
            do { _ = try await asked.value; return false } catch is CancellationError { return true }
        }

        let older = try await start("slow harb", 1)
        let answer = try await check.ask(place, "harbour", 2)
        precondition(answer == ["harbour"], "the newer words answer")
        let olderRefused = try await refused(older)
        precondition(olderRefused && account.state("slow harb") == "stopped", "the older search goes on: \\(account.state("slow harb") ?? "")")

        // one that arrives late must not stop the newer.
        let late = Task { try await check.ask(place, "late", 1) }
        let lateRefused = try await refused(late)
        precondition(lateRefused && account.state("late") == nil)

        // the same words asked again (a change in the chat) stop neither.
        let first = try await start("slow same", 3)
        let again = Task { try await check.ask(place, "slow same", 3) }
        let both = try await [first.value, again.value]
        precondition(both == [["slow same"], ["slow same"]])

        if CommandLine.arguments[1] == "room" {
            // a failure of the newest words is reported, and asking again searches again.
            do { _ = try await check.ask(place, "broken", 4); fatalError("a failed search must say so") } catch SearchFailure.unavailable {}
            account.set("broken", "")
            do { _ = try await check.ask(place, "broken", 4); fatalError("a failed search must say so") } catch SearchFailure.unavailable {}
            precondition(account.state("broken") == "running")
            // a kind chosen stops the words' search too.
            let words = try await start("slow words", 5)
            let photos = try await check.ask(place, "slow words", 6, kind: "images")
            let wordsRefused = try await refused(words)
            precondition(photos == ["photo"] && wordsRefused && account.state("slow words") == "stopped")
        }
    }
}
`);
    const compile = Bun.spawnSync(['swiftc', '-parse-as-library', '-module-cache-path', join(tmpdir(), 'mux-swift-module-cache'), source, '-o', binary]);
    expect(compile.exitCode, compile.stderr.toString()).toBe(0);
    for (const place of ['people', 'room']) {
      const run = Bun.spawnSync([binary, place]);
      expect(run.exitCode, `${place}: ${run.stderr.toString()}`).toBe(0);
    }
  } finally {
    rmSync(directory, { recursive: true, force: true });
  }
}, 60_000);
