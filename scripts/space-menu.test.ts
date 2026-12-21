import { expect, test } from 'bun:test';
import { readFileSync } from 'node:fs';
import { join } from 'node:path';

const read = (path: string) => readFileSync(join(import.meta.dir, '..', path), 'utf8');
const source = read('matrix-core/Sources/MatrixCore/Communities.swift');

test('every space has inbox choices while only owners see edit actions', () => {
  const sheet = read('apps/multiplexer/sheet.contract');
  expect(sheet).toContain('for c in communities key=c.id\n      column id=`space-menu-');
  expect(sheet).toContain('button popovertarget=`space-menu-');
  expect(sheet).toMatch(/ScopeChoices\(kind="space".*\n        if c.isMine\n          button press=editSpace/);
  expect(sheet).toContain('for mode in ["default", "all", "none", "dms"]');
  expect(sheet).toContain('if mode == current\n          image "symbol:checkmark"');
  expect(read('apps/multiplexer/modules/apple/Matrix.swift')).toContain('"isMine": c.isMine');
});

// Run the production projections and membership methods against an in-memory space graph.
test('ownership survives listing and counting, merged removal skips nested links and reports partial writes', () => {
  const ownership = source.match(/isMine: (info\.creators.*),/)![1];
  const swift = `
import Foundation
struct MergeStore { static let prefix = "merge:" }
struct RoomNetwork { static func network(ofBridgeUser: String) -> String? { nil } }
public struct RoomSummary: Sendable {
    var id: String
    var foldedInto: String? = nil
    var mergeRooms: [RoomSummary] = []
    var isInInbox = true, isLoudlyUnread = true
}
public struct Inbox {
    var chats: [RoomSummary], listed: Set<String> = [], pinned: [RoomSummary] = []
}
${source.slice(source.indexOf('public struct Community:'), source.indexOf('extension MatrixAccount'))}
struct Info { var creators: [String]? }
struct Space { func id() -> String { "s" } }
func owned(_ info: Info, _ editable: Set<String>) -> Bool {
    let me = "me", space = Space()
    return ${ownership}
}
precondition(owned(Info(creators: ["me"]), ["s"]))
precondition(!owned(Info(creators: ["other"]), ["s"]))
precondition(!owned(Info(creators: nil), ["s"]))
precondition(!owned(Info(creators: ["me"]), []))
let space = Community(id: "s", name: "S", avatarName: "", isMine: true, rooms: ["a"])
let listed = Community.listed([space], chats: ["a"])
precondition(Inbox(chats: []).counts(of: listed)[0].isMine)

enum Change { case rooms }
enum Failure: Error { case refused }
final class Graph {
    var removed: [String] = []
    func spaceService() async -> Graph { self }
    func topLevelJoinedSpaces() async -> [String] { ["s"] }
    func joinedParentIdsOfChild(childId: String) async throws -> [String] {
        childId == "nested" ? ["subspace"] : ["s"]
    }
    func removeChildFromSpace(childId: String, spaceId: String) async throws {
        if childId == "b" { throw Failure.refused }
        removed.append(childId)
    }
}
public final class Account {
    let client = Graph()
    var changes = 0
    func notify(_ change: Change) { changes += 1 }
    func startSync(timeout: Int) async throws {}
    func roomsOf(_ id: String) async -> [String] { id == "merge" ? ["a", "nested", "b"] : [id] }
    func rooms() async throws -> [RoomSummary] {
        let a = RoomSummary(id: "a", foldedInto: "merge")
        return [a, RoomSummary(id: "merge", mergeRooms: [a]), RoomSummary(id: "nested"), RoomSummary(id: "direct")]
    }
${source.slice(source.indexOf('    public func spaceChats('))}
let account = Account()
let chats = try await account.spaceChats(spaceId: "s")
precondition(chats.map { $0.id } == ["merge", "direct"])
do {
    try await account.removeFromSpace(chatId: "merge", spaceId: "s")
    fatalError("failure swallowed")
} catch Failure.refused {}
precondition(account.client.removed == ["a"] && account.changes == 1)
`;
  const result = Bun.spawnSync(['swift', '-'], { stdin: Buffer.from(swift) });
  expect(result.exitCode, result.stderr.toString()).toBe(0);
}, 30000);
