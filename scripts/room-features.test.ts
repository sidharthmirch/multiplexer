import { expect, test } from 'bun:test';
import { mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';

function source(name: string) {
  return readFileSync(join(import.meta.dir, '../matrix-core/Sources/MatrixCore', name + '.swift'), 'utf8');
}

test('com.beeper.room_features parsing, stale cache re-ask, and messages limits payload without the SDK', () => {
  const dir = mkdtempSync(join(tmpdir(), 'mux-room-features-'));
  try {
    const file = join(dir, 'Checks.swift');
    const apple = readFileSync(join(import.meta.dir, '../apps/multiplexer/modules/apple/Matrix.swift'), 'utf8');
    const limitsBlock = apple.split('if let limits = opening.limits')[1]?.split('\n        return record')[0];
    expect(limitsBlock).toBeDefined();
    writeFileSync(file, `
${source('RoomKinds').split('extension MatrixAccount')[0]}
public struct RoomSummary {}
enum RoomName {
    static func visible(_ name: String?) -> String? { name }
}

// the filtered read answers nothing here, so an opening falls back to the whole state.
struct BridgeInfoServer {
    init(session: Void) {}
    func chats(_ roomIds: [String]) async -> [String: BridgedChat]? { nil }
}

struct Room {
    let activeMembersCount: UInt64
    let serviceMembers: [String]
    var isDirect: Bool { false }
    func userId() throws -> String { "@test1:home.test" }
    func roomInfo() async throws -> Room { self }
    func getRoom(roomId: String) throws -> Room? { self }
}
struct MatrixAccount {
    let roomKinds: RoomKinds
    let client: Room
    func savedSession() throws {}
    func mayBeIMessage(_ info: Room, isDirect: Bool, ownUserId: String) -> Bool { false }
    func bridgedChat(roomId: String) async -> BridgedChat? { BridgedChat(kind: .direct) }
    func openingFeatures${source('RoomKinds').split('func openingFeatures')[1].split('    func bridgedChat(')[0]}
}

struct Opening { var limits: RoomLimits? }
func serializeLimits(_ limits: RoomLimits?) -> [String: Any] {
    let opening = Opening(limits: limits)
    var record: [String: Any] = [:]
    if let limits = opening.limits${limitsBlock}
    return record
}

@main struct Checks {
    static func main() async throws {
        func state(_ events: [[String: Any]]) throws -> BridgedChat? {
            BridgedChat.of(state: try JSONSerialization.data(withJSONObject: events))
        }
        let receiver = String(repeating: "1", count: 7) + "1234"
        // Non-empty state_key (bridgev2 posts under state_key = <bridge id>), disappearing_timer in ms
        // must be ignored, and edit_max_age is absent.
        let partial = try state([
            ["type": "m.bridge", "state_key": "whatsapp", "content": [
                "channel": ["fi.mau.receiver": receiver], "com.beeper.room_type": "dm"
            ]],
            ["type": "com.beeper.room_features", "state_key": "whatsapp-bridge-1", "content": [
                "disappearing_timer": ["types": ["after_send"], "timers": [86400000, 604800000]],
                "delete_max_age": 172800
            ]]
        ])
        precondition(partial?.kind == .direct)
        precondition(partial?.receiver == receiver)
        precondition(partial?.limits == RoomLimits(edit: nil, delete: 172800))

        let both = try state([
            ["type": "com.beeper.room_features", "state_key": "bridge-id", "content": [
                "edit_max_age": 900, "delete_max_age": 3600
            ]]
        ])
        precondition(both?.limits == RoomLimits(edit: 900, delete: 3600))

        let zero = try state([
            ["type": "com.beeper.room_features", "state_key": "bridge-id", "content": [
                "edit_max_age": 0
            ]]
        ])
        precondition(zero?.limits == RoomLimits(edit: 0, delete: nil))

        let invalid = try state([
            ["type": "com.beeper.room_features", "state_key": "bridge-id", "content": [
                "disappearing_timer": ["types": ["after_send"], "timers": [604800000]],
                "edit_max_age": true,
                "delete_max_age": "172800"
            ]]
        ])
        precondition(invalid?.limits == RoomLimits(edit: nil, delete: nil))

        let fractionalAndNegative = try state([
            ["type": "com.beeper.room_features", "state_key": "bridge-id", "content": [
                "edit_max_age": 12.5,
                "delete_max_age": -10
            ]]
        ])
        precondition(fractionalAndNegative?.limits == RoomLimits(edit: nil, delete: nil))

        let absent = try state([
            ["type": "m.room.member", "state_key": "@a:x", "content": ["membership": "join"]]
        ])
        precondition(absent?.limits == RoomLimits(edit: nil, delete: nil))

        // Verify the Matrix.swift reply serialization block directly.
        let pPartial = serializeLimits(partial?.limits)["limits"] as? [String: Int]
        precondition(pPartial == ["delete": 172800])
        let pBoth = serializeLimits(both?.limits)["limits"] as? [String: Int]
        precondition(pBoth == ["edit": 900, "delete": 3600])
        precondition(serializeLimits(absent?.limits)["limits"] == nil)
        precondition(serializeLimits(nil)["limits"] == nil)

        // Stale cache (kind + receiver present, limits absent; plus legacy string entry).
        let cacheFile = URL(fileURLWithPath: CommandLine.arguments[1])
        let stale: [String: Any] = [
            "a": ["kind": "direct", "receiver": receiver],
            "b": "group"
        ]
        try JSONSerialization.data(withJSONObject: stale).write(to: cacheFile)
        let cache = RoomKinds(file: cacheFile)
        precondition(cache.kind("a") == .direct && cache.receiver("a") == receiver && cache.limits("a") == nil)
        precondition(cache.kind("b") == .group && cache.limits("b") == nil)

        func asks(_ id: String, _ count: UInt64, service: [String] = [], expected: Bool) async {
            let room = Room(activeMembersCount: count, serviceMembers: service)
            let answer = await MatrixAccount(roomKinds: cache, client: room).openingFeatures(roomId: id)
            precondition((answer != nil) == expected)
        }
        await asks("b", 100, expected: true)
        await asks("other", 100, service: ["bot"], expected: true)
        await asks("other", 2, expected: true)
        await asks("other", 3, expected: false)
        cache.remember("plain", BridgedChat(kind: .unknown))
        await asks("plain", 100, expected: false)

        // Failed re-ask preserves kind and receiver and leaves limits nil.
        await withCheckedContinuation { finished in
            cache.ask(["a", "other"], limits: ["a", "other"], fetch: { id in
                id == "a" ? nil : absent
            }, done: { finished.resume() })
        }
        precondition(cache.kind("a") == .direct && cache.receiver("a") == receiver && cache.limits("a") == nil)
        precondition(cache.limits("other") == RoomLimits(edit: nil, delete: nil))

        cache.remember("other", BridgedChat(kind: .group, limits: both?.limits))
        precondition(cache.limits("other") == both?.limits)

        // Successful re-ask fills limits while preserving existing receiver (even though receivers set is empty).
        let refreshed = BridgedChat(kind: .direct, receiver: "", limits: RoomLimits(edit: nil, delete: 172800))
        await withCheckedContinuation { finished in
            cache.ask(["a"], limits: ["a"], fetch: { _ in refreshed }, done: { finished.resume() })
        }
        precondition(cache.kind("a") == .direct && cache.receiver("a") == receiver)
        precondition(cache.limits("a") == RoomLimits(edit: nil, delete: 172800))

        // remember without limits preserves cached limits and receiver.
        cache.remember("a", BridgedChat(kind: .direct))
        await cache.stop()

        let reloaded = RoomKinds(file: cacheFile)
        precondition(reloaded.kind("a") == .direct && reloaded.receiver("a") == receiver)
        precondition(reloaded.limits("a") == RoomLimits(edit: nil, delete: 172800))
        precondition(reloaded.limits("other") == both?.limits)
        reloaded.ask(["a", "other"], limits: ["a", "other"], fetch: { _ in
            fatalError("cached limits must not be fetched again")
        }, done: {})
        await reloaded.stop()
    }
}
`);
    const binary = join(dir, 'checks');
    const compile = Bun.spawnSync(['swiftc', '-parse-as-library', file, '-o', binary]);
    expect(compile.exitCode, compile.stderr.toString()).toBe(0);
    const run = Bun.spawnSync([binary, join(dir, 'cache.json')], { timeout: 5000 });
    expect(run.exitCode, run.stderr.toString()).toBe(0);
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
}, 30000);
