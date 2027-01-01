import { expect, test } from 'bun:test';
import { mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join, resolve } from 'node:path';
import { contract } from './contract-harness';

const read = (path: string) => readFileSync(join(import.meta.dir, path), 'utf8');
const core = resolve(import.meta.dir, '../../matrix-core/Sources/MatrixCore');
// shared with the script tests: a new cache per run compiles the system modules again.
const moduleCache = join(tmpdir(), 'mux-swift-module-cache');

/** The rooms as MatrixCore folds one merge, each with the `merge` field the native module sends. */
function foldedRooms(): { id: string; name: string; merge: string; numberHidden: boolean }[] {
  const expression = read('modules/apple/Matrix.swift').match(/"merge": (.+?), *$/m)![1]!;
  const count = read('modules/apple/Matrix.swift').match(/"reminders": (.+),$/m)![1]!;
  const swift = (name: string) => readFileSync(join(core, name + '.swift'), 'utf8');
  const list = swift('Reminders').match(/    public func reminderList\([\s\S]*?\n    }/)![0];
  const directory = mkdtempSync(join(tmpdir(), 'mux-merge-picker-'));
  try {
    const main = join(directory, 'main.swift');
    writeFileSync(main, `
import Foundation
${swift('RoomKinds').split('extension MatrixAccount')[0]}
${swift('RoomFilters').split('    /// What the room list service')[0]}
}
${swift('NetworkFilter').split('extension MatrixAccount')[0]}
enum MatrixCoreError: Error { case loginEnded }
struct MatrixAccount {
    let chats: [RoomSummary]
    func storedRooms() async throws -> [RoomSummary] { chats }
    func rooms(timeout: TimeInterval) async throws -> [RoomSummary] { chats }
    static func inPinOrder(_ rooms: [RoomSummary]) -> [RoomSummary] { rooms.filter { $0.isPinned } }
${swift('RoomFilters').match(/    public func scopedInbox\([\s\S]*?\n    }/)![0]}
${list}
}
var rooms = ["whatsapp", "signal", "alone", "hidden"].map { name in
    var room = RoomSummary(id: name, name: name, isDirect: true, lastMessage: "", lastSenderName: "", lastIsOwn: false, lastTimestamp: 1, unreadCount: 0)
    room.network = name
    room.reminderAt = name == "signal" ? 10 : 20
    room.isNumberHidden = name == "hidden"
    return room
}
rooms = MergeStore.fold(rooms, [ChatMerge(id: "m", name: "Ana", rooms: ["whatsapp", "signal"], defaultRoom: "signal")])
rooms[0].isPinned = true
rooms[0].isArchived = true
rooms[1].isPinned = true
let scoped = try await MatrixAccount(chats: rooms).scopedInbox()
precondition(scoped.pinned.map { $0.id } == ["merge:m"], "archive retains the saved pin for Unpin")
let inbox = try await MatrixAccount(chats: rooms).reminderList()
precondition(inbox.listed == ["merge:m", "alone"])
precondition(inbox.rooms.first { $0.id == "merge:m" }?.reminderAt == 10)
precondition(${count} == 2, "one reminder per visible chat")
let records = rooms.map { room in
    ["id": room.id, "name": room.name, "merge": ${expression}, "numberHidden": room.isNumberHidden] as [String: Any]
}
print(String(decoding: try JSONSerialization.data(withJSONObject: records), as: UTF8.self))
`);
    const binary = join(directory, 'check');
    const sources = ['RoomSummary', 'RoomNetwork', 'Merges', 'PhoneNumber', 'NumberMask', 'RoomName',
      'AddressBook', 'Search', 'ContactIdentity', 'PersonEndpoints', 'PersonLinks'].map((name) => join(core, `${name}.swift`));
    const build = Bun.spawnSync(['xcrun', '--sdk', 'macosx', 'swiftc', '-module-cache-path', moduleCache,
      '-D', 'MATRIX_CORE_PURE_TESTS', ...sources, main, '-o', binary]);
    if (build.exitCode !== 0) throw new Error(build.stderr.toString());
    const run = Bun.spawnSync([binary]);
    expect(run.exitCode, run.stderr.toString()).toBe(0);
    return JSON.parse(run.stdout.toString());
  } finally {
    rmSync(directory, { recursive: true, force: true });
  }
}

type PickerRoom = ReturnType<typeof foldedRooms>[number];

function offered(rooms: PickerRoom[], query: string, options: Record<string, unknown> = {}) {
  const app = contract({ roomList: { rooms }, mergeQuery: query, ...options });
  return (app.read('mergeShown') as PickerRoom[]).map(room => room.id);
}

test('hidden numbers stay out of manual merges and private contact reviews', () => {
  const rooms = [
    { id: 'visible', name: 'Visible', merge: '', numberHidden: false },
    { id: 'hidden', name: 'Hidden', merge: '', numberHidden: true },
  ];
  const mergePicked = ['visible', 'hidden'];
  expect(offered(rooms, 'Hidden')).toEqual([]);
  expect(offered(rooms, '', { mergePicked, personReview: true, personEligible: mergePicked })).toEqual(['visible']);
  expect(offered(rooms, '', { mergePicked, personLinkId: 'existing-link' })).toEqual(['visible']);
});

test.skipIf(!Bun.which('xcrun'))('folded rooms stay out of the merge picker, reminder list and reminder count', () => {
  const rooms = foldedRooms();
  expect(rooms.map((room) => room.id).sort()).toEqual(['alone', 'hidden', 'merge:m', 'signal', 'whatsapp']);
  expect(offered(rooms, '')).toEqual(['alone']);
  // a search by a folded room's name does not bring it back.
  expect(offered(rooms, 'signal')).toEqual([]);
  expect(offered(rooms, 'hidden')).toEqual([]);
}, 60_000);
