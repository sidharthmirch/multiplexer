import { expect, test } from 'bun:test';
import { mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';

function source(name: string) {
  return readFileSync(join(import.meta.dir, '../matrix-core/Sources/MatrixCore', name + '.swift'), 'utf8');
}

test('the number-name sheet shows reset only for a custom number name', () => {
  const contract = (name: string) => readFileSync(join(import.meta.dir, '../apps/multiplexer', name + '.contract'), 'utf8');
  const sheet = contract('info').split('component NumberNameSheet')[1].split('component AddMemberSheet')[0];
  expect(sheet).toMatch(/if hasCustomNumberName\s+section\s+button press=reset [^\r\n]*testId="number-reset"/);
  const app = contract('app');
  expect(app).toContain('case some(r) => r.hasCustomNumberName, case none => false');
  expect(app).toMatch(/NumberNameSheet\([^)]*hasCustomNumberName=openHasCustomNumberName[^)]*reset=resetNumberName/);
  const actions = contract('info-members');
  expect(actions).toMatch(/action editNumber\s+customDraft = openHasCustomNumberName \? openNumberLabel : ""/);
  expect(actions).toMatch(/action resetNumberName\s+infoAsked = true\s+send numberNamed = nameNumber\(openRoom, ""\)/);
});

test('bridge cache, number labels, merges and native room payload without the SDK', () => {
  const dir = mkdtempSync(join(tmpdir(), 'mux-numbers-'));
  try {
    const file = join(dir, 'Checks.swift');
    const apple = readFileSync(join(import.meta.dir, '../apps/multiplexer/modules/apple/Matrix.swift'), 'utf8');
    const record = apple.split('private func roomRecord')[1].split('\n    }')[0];
    expect(record).not.toContain('receiver');
    writeFileSync(file, `
${source('RoomKinds').split('extension MatrixAccount')[0]}
public struct RoomSummary${source('MatrixCore').split('public struct RoomSummary')[1].split('public struct Message:')[0]}
${source('Merges').split('final class MergeStates')[0]}
enum CustomNames${source('ChatInfo').split('enum CustomNames')[1].split('final class ChatInfoStates')[0]}
${source('ChatNumbers').split('extension MatrixAccount')[0]}

struct MatrixAccount {
    func avatarFile(roomId: String, directory: URL) async throws {}
}
struct Payload {
    var media = FileManager.default.temporaryDirectory
    func cached(_ name: String, topic: String, load: () async throws -> Void) -> String { "" }
    func roomRecord${record}
    }
}

@main struct Checks {
    static func main() async throws {
        let a = String(repeating: "1", count: 7) + "1234"
        let b = String(repeating: "2", count: 7) + "1234"
        func bridge(_ type: String, _ value: String) throws -> BridgedChat? {
            let content: [String: Any] = ["channel": ["fi.mau.receiver": value], "com.beeper.room_type.v2": "dm"]
            return BridgedChat.of(state: try JSONSerialization.data(withJSONObject: [["type": type, "content": content]]))
        }
        let direct = try bridge("m.bridge", a)
        let legacy = try bridge("uk.half-shot.bridge", b)
        let invalid = try bridge("m.bridge", UUID().uuidString)
        precondition(direct?.receiver == a && legacy?.receiver == b && invalid?.receiver == "")
        let file = URL(fileURLWithPath: CommandLine.arguments[1])
        try JSONEncoder().encode(["a": "direct"]).write(to: file)
        let cache = RoomKinds(file: file)
        precondition(cache.kind("a") == .direct && cache.receiver("a") == nil)
        await withCheckedContinuation { finished in
            cache.ask(["a", "other"], receivers: ["a"], fetch: { id in
                id == "a" ? nil : invalid
            }, done: { finished.resume() })
        }
        precondition(cache.kind("a") == .direct && cache.receiver("a") == nil)
        await withCheckedContinuation { finished in
            cache.ask(["a"], receivers: ["a"], fetch: { _ in direct }, done: { finished.resume() })
        }
        cache.remember("a", BridgedChat(kind: .direct))
        await cache.stop()
        let saved = RoomKinds(file: file)
        precondition(saved.receiver("a") == a && saved.kind("a") == .direct)
        func room(_ id: String, _ number: String, _ network: String = "whatsapp", _ dm: Bool = true) -> RoomSummary {
            RoomSummary(id: id, name: id, isDirect: dm, lastMessage: "", lastSenderName: "", lastIsOwn: false,
                        lastTimestamp: 0, network: network, isOneToOne: dm, receiver: number)
        }
        var rooms = [room("a", a), room("g", b, "whatsapp", false), room("t", b, "telegram"), room("s", b, "signal")]
        ChatNumbers.fill(&rooms, names: ["whatsapp:" + a: "Work"])
        precondition(rooms.allSatisfy { $0.numberLabel.isEmpty && !$0.hasCustomNumberName })
        rooms.append(room("b", b))
        rooms[4].isArchived = true
        rooms[4].isHidden = true
        ChatNumbers.fill(&rooms, names: [:])
        precondition(rooms.map(\\.numberLabel) == ["WhatsApp ··11234", "", "", "", "WhatsApp ··21234"])
        precondition(rooms.allSatisfy { !$0.hasCustomNumberName })
        let names = CustomNames.names(json: CustomNames.json(["whatsapp:" + a: "WhatsApp # Work", "whatsapp:" + b: ""]))
        ChatNumbers.fill(&rooms, names: names)
        precondition(rooms.map(\\.hasCustomNumberName) == [true, false, false, false, false])
        let row = MergeStore.fold(rooms, [ChatMerge(id: "pair", name: "", rooms: ["a", "s", "b"], defaultRoom: "b")])[0]
        precondition(row.networks == ["whatsapp", "signal"] && row.receiver.isEmpty && row.numberLabel.isEmpty)
        precondition(!row.hasCustomNumberName)
        precondition(row.mergeRooms.map(\\.numberLabel) == ["WhatsApp # Work", "", "WhatsApp ··21234"])
        let records = ([row] + rooms).map { Payload().roomRecord($0, listed: true, MatrixAccount(), topic: "") }
        precondition(records.compactMap { $0["hasCustomNumberName"] as? Bool } == [false, true, false, false, false, false])
        let json = String(decoding: try JSONSerialization.data(withJSONObject: records), as: UTF8.self)
        precondition(json.contains("Work") && !json.contains(a) && !json.contains(b) && !json.contains("receiver"))
        ChatNumbers.fill(&rooms, names: CustomNames.names(json: CustomNames.json(["whatsapp:" + a: ""])))
        precondition(rooms[0].numberLabel == "WhatsApp ··11234" && !rooms[0].hasCustomNumberName)
        var normal = [room("x", a), room("y", String(repeating: "7", count: 10))]
        ChatNumbers.fill(&normal, names: ["whatsapp:" + a: "+" + a])
        precondition(normal.map(\\.numberLabel) == ["WhatsApp ··1234", "WhatsApp ··7777"])
        precondition(normal.allSatisfy { !$0.hasCustomNumberName })
        var edge = [room("x", "1234"), room("y", "2234")]
        ChatNumbers.fill(&edge, names: [:])
        precondition(edge.map(\\.numberLabel) == ["WhatsApp #1", "WhatsApp #2"])
        precondition(edge.allSatisfy { !$0.hasCustomNumberName })
    }
}
`);
    const binary = join(dir, 'checks');
    const core = join(import.meta.dir, '../matrix-core/Sources/MatrixCore');
    const compile = Bun.spawnSync(['swiftc', '-parse-as-library', file,
      join(core, 'RoomName.swift'), join(core, 'PhoneNumber.swift'), '-o', binary]);
    expect(compile.exitCode, compile.stderr.toString()).toBe(0);
    const run = Bun.spawnSync([binary, join(dir, 'cache.json')], { timeout: 5000 });
    expect(run.exitCode, run.stderr.toString()).toBe(0);
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
}, 30000);
