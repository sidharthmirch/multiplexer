import { expect, test } from 'bun:test';
import { mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join, resolve } from 'node:path';

const read = (path: string) => readFileSync(join(import.meta.dir, path), 'utf8');
const core = resolve(import.meta.dir, '../../matrix-core/Sources/MatrixCore');
// shared with the script tests: a new cache per run compiles the system modules again.
const moduleCache = join(tmpdir(), 'mux-swift-module-cache');

/** The rooms as MatrixCore folds one merge, each with the `merge` field the native module sends. */
function foldedRooms(): { id: string; name: string; merge: string }[] {
  const expression = read('modules/apple/Matrix.swift').match(/"merge": (.+?), *$/m)![1]!;
  const directory = mkdtempSync(join(tmpdir(), 'mux-merge-picker-'));
  try {
    const main = join(directory, 'main.swift');
    writeFileSync(main, `
import Foundation
var rooms = ["whatsapp", "signal", "alone"].map { name in
    var room = RoomSummary(id: name, name: name, isDirect: true, lastMessage: "", lastSenderName: "", lastIsOwn: false, lastTimestamp: 1, unreadCount: 0)
    room.network = name
    return room
}
rooms = MergeStore.fold(rooms, [ChatMerge(id: "m", name: "Ana", rooms: ["whatsapp", "signal"], defaultRoom: "signal")])
let records = rooms.map { room in ["id": room.id, "name": room.name, "merge": ${expression}] }
print(String(decoding: try JSONSerialization.data(withJSONObject: records), as: UTF8.self))
`);
    const binary = join(directory, 'check');
    const sources = ['RoomSummary', 'RoomNetwork', 'Merges', 'PhoneNumber', 'NumberMask'].map((name) => join(core, `${name}.swift`));
    const build = Bun.spawnSync(['xcrun', '--sdk', 'macosx', 'swiftc', '-module-cache-path', moduleCache,
      '-D', 'MATRIX_CORE_PURE_TESTS', ...sources, main, '-o', binary]);
    if (build.exitCode !== 0) throw new Error(build.stderr.toString());
    return JSON.parse(Bun.spawnSync([binary]).stdout.toString());
  } finally {
    rmSync(directory, { recursive: true, force: true });
  }
}

test.skipIf(!Bun.which('xcrun'))('the merge picker offers neither a merged chat nor the rooms folded into it', () => {
  const filter = read('merge-members.contract').match(/^ {2}derive mergeShown = (.+)$/m)![1]!
    .replace(/\band\b/g, '&&').replace(/\bor\b/g, '||').replace(/(!=|==)/g, '$1=');
  const shown = new Function('roomList', 'mergePicked', 'mergeQuery', `return (${filter});`);
  const rooms = foldedRooms();
  expect(rooms.map((room) => room.id).sort()).toEqual(['alone', 'merge:m', 'signal', 'whatsapp']);
  const offered = (query: string) => (shown({ rooms }, [], query) as { id: string }[]).map((room) => room.id);
  expect(offered('')).toEqual(['alone']);
  // a search by a folded room's name does not bring it back.
  expect(offered('signal')).toEqual([]);
}, 60_000);
