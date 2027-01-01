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
  expect(sheet).toContain('text "Remove Custom Name"');
  expect(sheet).toMatch(/InfoSheetFrame\([\s\S]*list id="info-sheet"[\s\S]*text "Show in Inbox"[\s\S]*text "Notifications"/);
  const app = contract('app');
  expect(app).toContain('case some(r) => r.hasCustomNumberName, case none => false');
  expect(app).toMatch(/NumberNameSheet\([^\n]*hasCustomNumberName=openHasCustomNumberName[^)]*reset=resetNumberName/);
  const actions = contract('info-members');
  expect(actions).toMatch(/action editNumber\s+customDraft = openHasCustomNumberName \? openNumberLabel : ""/);
  expect(actions).toMatch(/action resetNumberName\s+infoAsked = true\s+send numberNamed = nameNumber\(openRoom, "", "", ""\)/);
});

test('bridge cache, number labels, merges and native room payload without the SDK', () => {
  const dir = mkdtempSync(join(tmpdir(), 'mux-numbers-'));
  try {
    const file = join(dir, 'Checks.swift');
    const apple = readFileSync(join(import.meta.dir, '../apps/multiplexer/modules/apple/Matrix.swift'), 'utf8');
    const record = apple.split('private func roomRecord')[1].split('\n    }')[0];
    expect(record).not.toContain('receiver');
    // a one-to-one chat, or a post whose sender name is hidden (a channel's bot), shows no sender picture.
    expect(record).toMatch(/"lastSenderAvatar": \(!room\.isOneToOne && !room\.lastIsOwn && !room\.lastSenderName\.isEmpty && !room\.lastSenderPicture\.isEmpty\)/);
    expect(readFileSync(join(import.meta.dir, '../apps/multiplexer/app.contract'), 'utf8'))
      .toContain('if not r.isDirect and not r.lastIsOwn and r.lastSender != "" and r.lastMessage != ""');
    const conversations = source('Conversations');
    const convCore = conversations.split('extension MatrixAccount')[0];
    writeFileSync(file, `
${source('RoomKinds').split('extension MatrixAccount')[0]}
${source('Merges').split('final class MergeStates')[0]}
enum CustomNames${source('ChatInfo').split('enum CustomNames')[1].split('final class ChatInfoStates')[0]}
${convCore}
${source('ChatNumbers').split('extension MatrixAccount')[0]}

func avatarFileName(_ url: String) -> String { url }
struct MatrixAccount {
    func avatarFile(roomId: String, directory: URL) async throws {}
    func pictureFile(url: String, directory: URL) async throws {}
}
final class Downloads { var rooms = [String: String]() }
struct Payload {
    let downloads = Downloads()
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
        let conflict = [
            ["type": "m.bridge", "content": ["protocol": ["id": "whatsapp"], "channel": ["fi.mau.receiver": a]]],
            ["type": "uk.half-shot.bridge", "content": ["protocol": ["id": "whatsapp"], "channel": ["fi.mau.receiver": b]]],
        ]
        for events in [conflict, Array(conflict.reversed())] {
            let state = try JSONSerialization.data(withJSONObject: events)
            precondition(BridgedChat.of(state: state)?.receiver == "")
        }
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

        // ConversationWhoami decoding with missing profile/name + WhoamiNames disk cache
        let whoamiJSON = Data("""
        {"network":{"displayname":"whatsapp","network_id":"whatsapp"},"logins":[
            {"id":"\\(a)","profile":{"name":"  Personal  "}},
            {"id":"\\(b)","name":"+\\(b)"},
            {"id":"333"}
        ]}
        """.utf8)
        let decodedWhoami = try JSONDecoder().decode(ConversationWhoami.self, from: whoamiJSON)
        let extracted = decodedWhoami.whatsappProfileNames()
        precondition(extracted == ["whatsapp:" + a: "Personal"])
        let embedded = try JSONDecoder().decode(ConversationWhoami.self, from: Data("""
        {"network":{"displayname":"WhatsApp","network_id":"whatsapp"},"logins":[
            {"id":"111","name":"Work +14155550101","profile":{"name":"Alex"}},
            {"id":"222","profile":{"name":"Personal +1 (650) 555-0101"}},
            {"id":"333","name":"+123"}
        ]}
        """.utf8))
        let maskedLabels = ["Alex (Work ··55550101)", "Personal ··05550101", "+123"]
        precondition(embedded.connections().map(\\.label) == maskedLabels)
        let bridgeBase = URL(string: "https://example.org/whatsapp")!
        precondition(embedded.sources(base: bridgeBase).map(\\.account.name) == maskedLabels.map { "WhatsApp: " + $0 })

        let signalWhoami = try JSONDecoder().decode(ConversationWhoami.self, from: Data("""
        {"network":{"displayname":"signal","network_id":"signal"},"logins":[{"id":"sig","profile":{"name":"Ignored"}}]}
        """.utf8))
        precondition(signalWhoami.whatsappProfileNames().isEmpty)

        let whoamiFile = file.deletingLastPathComponent().appendingPathComponent(WhoamiNames.fileName)
        let whoamiCache = WhoamiPoller(names: WhoamiNames(file: whoamiFile))
        @Sendable func round(_ names: [String: String], complete: Bool = true) -> BridgeConnectionPoll {
            BridgeConnectionPoll(logins: [], networksByBase: [:], complete: complete, profileNames: names)
        }
        await whoamiCache.refresh(.names, chatNetworks: [], fetch: { round(extracted) })?.value
        precondition(whoamiCache.names.snapshot() == ["whatsapp:" + a: "Personal"])
        let reloadedWhoami = WhoamiPoller(names: WhoamiNames(file: whoamiFile))
        precondition(reloadedWhoami.names.snapshot() == ["whatsapp:" + a: "Personal"])

        // Failed refresh preserves cached values and sets retry cooldown
        let start = Date()
        await reloadedWhoami.refresh(.names, now: start, chatNetworks: [], fetch: { nil })?.value
        precondition(reloadedWhoami.names.snapshot() == ["whatsapp:" + a: "Personal"])
        precondition(reloadedWhoami.refresh(.names, now: start.addingTimeInterval(29), chatNetworks: [],
                                            fetch: { round([:]) }) == nil)

        // Partial refresh merges without dropping existing entries
        await reloadedWhoami.refresh(.names, now: start.addingTimeInterval(30), chatNetworks: [],
                                     fetch: { round(["whatsapp:" + b: "Biz"], complete: false) })?.value
        precondition(reloadedWhoami.names.snapshot() == ["whatsapp:" + a: "Personal", "whatsapp:" + b: "Biz"])

        // Complete refresh replaces cache (e.g. missing bridge discovery)
        await reloadedWhoami.refresh(.names, now: start.addingTimeInterval(60), chatNetworks: [],
                                     fetch: { round([:]) })?.value
        precondition(reloadedWhoami.names.snapshot().isEmpty)
        precondition(WhoamiNames(file: whoamiFile).snapshot().isEmpty)
        precondition(reloadedWhoami.refresh(.names, now: start.addingTimeInterval(659), chatNetworks: [],
                                            fetch: { round(extracted) }) == nil)
        // A partial round retries after 30 seconds. A complete health round waits 60.
        let poller = WhoamiPoller(names: WhoamiNames(file: nil))
        func health(_ seconds: TimeInterval, complete: Bool = true) -> Task<Void, Never>? {
            poller.refresh(.health, now: start.addingTimeInterval(seconds), chatNetworks: [],
                           fetch: { round(extracted, complete: complete) })
        }
        await health(0, complete: false)?.value
        precondition(health(29) == nil)
        await health(30)!.value
        precondition(health(89) == nil)

        // Names are still fresh. Joining for names must not keep this health round alive.
        let gate = AsyncStream<Void>.makeStream()
        let now = start.addingTimeInterval(90)
        let running = poller.refresh(.health, now: now, chatNetworks: [], fetch: {
            for await _ in gate.stream { break }
            return round([:])
        })!
        precondition(poller.refresh(.names, now: now, chatNetworks: [], fetch: { fatalError() }) == running)
        poller.cancelRefresh()
        gate.continuation.finish()
        await running.value
        precondition(running.isCancelled && poller.names.snapshot() == extracted)
        await health(90)!.value // cancellation did not consume the cooldown

        // When both are due, a names caller keeps the shared round alive.
        let due = start.addingTimeInterval(690)
        let shared = AsyncStream<Void>.makeStream()
        let task = poller.refresh(.health, now: due, chatNetworks: [], fetch: {
            for await _ in shared.stream { break }
            return round([:])
        })!
        precondition(poller.refresh(.names, now: due, chatNetworks: [], fetch: { fatalError() }) == task)
        poller.cancelRefresh()
        shared.continuation.finish()
        await task.value
        precondition(!task.isCancelled && poller.names.snapshot().isEmpty)
        await whoamiCache.stop()
        await reloadedWhoami.stop()
        precondition(reloadedWhoami.refresh(.names, now: start.addingTimeInterval(660), chatNetworks: [],
                                            fetch: { round(extracted) }) == nil)
        precondition(reloadedWhoami.names.snapshot().isEmpty)

        func room(_ id: String, _ number: String, _ network: String = "whatsapp", _ dm: Bool = true) -> RoomSummary {
            RoomSummary(id: id, name: id, isDirect: dm, lastMessage: "", lastSenderName: "", lastIsOwn: false,
                        lastTimestamp: 0, network: network, isOneToOne: dm, receiver: number)
        }
        var rooms = [room("a", a), room("g", b, "whatsapp", false), room("t", b, "telegram"), room("s", b, "signal")]
        ChatNumbers.fill(&rooms, names: ["whatsapp:" + a: "Work"], whoamiNames: ["whatsapp:" + a: "Personal"])
        precondition(rooms.allSatisfy { $0.numberLabel.isEmpty && !$0.hasCustomNumberName })
        rooms.append(room("b", b))
        rooms[4].isArchived = true
        rooms[4].isHidden = true
        ChatNumbers.fill(&rooms, names: [:])
        precondition(rooms.map(\\.numberLabel) == ["WhatsApp ··11234", "", "", "", "WhatsApp ··21234"])
        precondition(rooms.allSatisfy { !$0.hasCustomNumberName })

        // Tiering: custom > whoami profile.name > ··1234
        let tieredNames = CustomNames.names(json: CustomNames.json(["whatsapp:" + a: "Work", "whatsapp:" + b: ""]))
        ChatNumbers.fill(&rooms, names: tieredNames, whoamiNames: ["whatsapp:" + a: "Alice", "whatsapp:" + b: "Business"])
        precondition(rooms.map(\\.numberLabel) == ["Work", "", "", "", "Business"])

        precondition(rooms.map(\\.hasCustomNumberName) == [true, false, false, false, false])

        // Missing/empty whoami degrades cleanly to ··1234
        ChatNumbers.fill(&rooms, names: ["whatsapp:" + a: "Work"], whoamiNames: [:])
        precondition(rooms.map(\\.numberLabel) == ["Work", "", "", "", "WhatsApp ··21234"])

        // Reject phone-number-containing profile.name (own or other receiver), allow benign digits
        var digitCheck = [room("a", a), room("b", b)]
        ChatNumbers.fill(&digitCheck, names: [:], whoamiNames: ["whatsapp:" + a: "Me +" + a, "whatsapp:" + b: "Shop 2"])
        precondition(digitCheck.map(\\.numberLabel) == ["WhatsApp ··11234", "Shop 2"])
        ChatNumbers.fill(&digitCheck, names: [:], whoamiNames: ["whatsapp:" + a: b, "whatsapp:" + b: "1234"])
        precondition(digitCheck.map(\\.numberLabel) == ["WhatsApp ··11234", "1234"])
        let formatted = "+" + a.prefix(4) + "-" + a.dropFirst(4)
        ChatNumbers.fill(&digitCheck, names: ["whatsapp:" + a: formatted], whoamiNames: ["whatsapp:" + a: "SafePush", "whatsapp:" + b: ""])
        precondition(digitCheck.map(\\.numberLabel) == ["SafePush", "WhatsApp ··21234"])

        let phone = "16045551234"
        var partial = [room("p", phone), room("b", b)]
        ChatNumbers.fill(&partial, names: ["whatsapp:" + phone: "(604) 555-1234"],
                         whoamiNames: ["whatsapp:" + phone: "Work 2", "whatsapp:" + b: "555-1234"])
        precondition(partial.map(\\.numberLabel) == ["Work 2", "WhatsApp ··21234"])
        ChatNumbers.fill(&partial, names: ["whatsapp:" + b: "6045551", "whatsapp:" + phone: "Line 1"],
                         whoamiNames: ["whatsapp:" + b: "551234"])
        precondition(partial.map(\\.numberLabel) == ["Line 1", "551234"])

        // Duplicate push names disambiguated (case-insensitive, custom vs whoami, and short IDs)
        var dupes = [room("a", a), room("b", b)]
        ChatNumbers.fill(&dupes, names: [:], whoamiNames: ["whatsapp:" + a: "Alice", "whatsapp:" + b: "alice"])
        precondition(dupes.map(\\.numberLabel) == ["Alice ··11234", "alice ··21234"])
        ChatNumbers.fill(&dupes, names: ["whatsapp:" + a: "Alice"], whoamiNames: ["whatsapp:" + a: "Other", "whatsapp:" + b: "Alice"])
        precondition(dupes.map(\\.numberLabel) == ["Alice", "Alice ··21234"])

        var edge = [room("x", "1234"), room("y", "2234")]
        ChatNumbers.fill(&edge, names: [:])
        precondition(edge.map(\\.numberLabel) == ["WhatsApp #1", "WhatsApp #2"])
        ChatNumbers.fill(&edge, names: [:], whoamiNames: ["whatsapp:1234": "Alice", "whatsapp:2234": "Alice"])
        precondition(edge.map(\\.numberLabel) == ["Alice #1", "Alice #2"])

        // Payload never leaks full phone numbers
        ChatNumbers.fill(&rooms, names: tieredNames, whoamiNames: ["whatsapp:" + a: "Alice", "whatsapp:" + b: "Business"])
        let row = MergeStore.fold(rooms, [ChatMerge(id: "pair", name: "", rooms: ["a", "s", "b"], defaultRoom: "b")])[0]
        precondition(row.networks == ["whatsapp", "signal"] && row.receiver.isEmpty && row.numberLabel.isEmpty)
        precondition(row.mergeRooms.map(\\.numberLabel) == ["Work", "", "Business"])
        let records = ([row] + rooms).map { Payload().roomRecord($0, listed: true, MatrixAccount(), topic: "") }
        precondition(!row.hasCustomNumberName)
        precondition(records.compactMap { $0["hasCustomNumberName"] as? Bool } == [false, true, false, false, false, false])
        let json = String(decoding: try JSONSerialization.data(withJSONObject: records), as: UTF8.self)
        precondition(json.contains("Work") && json.contains("Business") && !json.contains(a) && !json.contains(b) && !json.contains("receiver"))

        let names = CustomNames.names(json: CustomNames.json(["whatsapp:" + a: "WhatsApp # Work", "whatsapp:" + b: ""]))
        ChatNumbers.fill(&rooms, names: names)
        precondition(rooms.map(\\.hasCustomNumberName) == [true, false, false, false, false])
        precondition(rooms.map(\\.numberLabel) == ["WhatsApp # Work", "", "", "", "WhatsApp ··21234"])
        ChatNumbers.fill(&rooms, names: CustomNames.names(json: CustomNames.json(["whatsapp:" + a: ""])))
        precondition(rooms[0].numberLabel == "WhatsApp ··11234" && !rooms[0].hasCustomNumberName)
        var normal = [room("x", a), room("y", String(repeating: "7", count: 10))]
        ChatNumbers.fill(&normal, names: ["whatsapp:" + a: "+" + a])
        precondition(normal.map(\\.numberLabel) == ["WhatsApp ··1234", "WhatsApp ··7777"])
        precondition(normal.allSatisfy { !$0.hasCustomNumberName })
        precondition(edge.allSatisfy { !$0.hasCustomNumberName })
    }
}
`);
    const binary = join(dir, 'checks');
    const core = join(import.meta.dir, '../matrix-core/Sources/MatrixCore');
    const compile = Bun.spawnSync(['swiftc', '-parse-as-library', '-D', 'MATRIX_CORE_PURE_TESTS', file,
      join(core, 'RoomSummary.swift'), join(core, 'RoomName.swift'), join(core, 'PhoneNumber.swift'), join(core, 'NumberMask.swift'),
      join(core, 'AddressBook.swift'), join(core, 'Search.swift'), join(core, 'ContactIdentity.swift'), join(core, 'PersonEndpoints.swift'), join(core, 'PersonLinks.swift'),
      join(core, 'BridgeConnections.swift'), join(core, 'SavedSession.swift'), join(core, 'RoomNetwork.swift'), '-o', binary]);
    expect(compile.exitCode, compile.stderr.toString()).toBe(0);
    const run = Bun.spawnSync([binary, join(dir, 'cache.json')], { timeout: 5000 });
    expect(run.exitCode, run.stderr.toString()).toBe(0);
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
}, 30000);
