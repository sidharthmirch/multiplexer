import { expect, mock, test } from 'bun:test';
import { readFileSync } from 'node:fs';
import type { Answer } from './app.contract.d.ts';
import { combinedHistoryRows, type HistorySource } from './combined-history.ts';

mock.module('@exact/clipboard', () => ({ ClipboardItem: class {}, write: async () => {} }));
mock.module('@exact/notifications', () => ({
  clearAppBadge: async () => {}, closeNotification: async () => {}, notificationStatus: async () => ({ state: 'granted' }),
  setAppBadge: async () => {}, showNotification: async () => {},
}));
const { answer } = await import('./app.ts');

const owner = '@synthetic:example.org';
const merge = 'merge:pair';
const a = '!a:example.org';
const b = '!b:example.org';
const page = (room: string, network = 'matrix'): HistorySource => ({ room, network, hasOlder: true, failed: false, messages: [] });
const message = (event: string, time: number) => ({ event, time, own: false, body: 'same body' });
const read = (path: string) => readFileSync(new URL(path, import.meta.url), 'utf8').replace(/\r\n/g, '\n');

test('rows stay distinct across sources and sort deterministically when event times match', () => {
  const result = combinedHistoryRows([
    { ...page(b), messages: [message('$same', 2), message('$b', 1)] },
    { ...page(a), messages: [message('$same', 2), message('$a', 2), message('$same', 2), message('', 3)] },
  ]);
  expect(result.rows.map(({ room, event }) => [room, event])).toEqual([[b, '$b'], [a, '$a'], [a, '$same'], [b, '$same']]);
  expect(new Set(result.rows.map((row) => row.key)).size).toBe(4);
  expect(result.sources.map(({ room, alias }) => [room, alias])).toEqual([[b, '1'], [a, '2']]);
  const older = combinedHistoryRows([{ ...page(a), messages: [message('$older', 0), message('$same', 2)] }, page(b)]);
  expect(older.rows[1].key).toBe(result.rows[2].key);
});

test('opening, paging, retrying and leaving issue only the history operation', async () => {
  const requests: unknown[] = [];
  const watches: string[] = [];
  const native = {
    available: true,
    watch: (key: string) => watches.push(key),
    later: async (request: unknown) => {
      requests.push(request);
      return { pages: [page(a, 'signal'), { ...page(b), failed: true }] };
    },
  } as unknown as Parameters<Answer>[4];
  const load = (id: string, visit: number, olderRoom = '', request = 0, ready = true) =>
    answer('loadCombinedHistory', [owner, id, visit, olderRoom, request, ready],
      {} as Parameters<Answer>[2], {} as Parameters<Answer>[3], native);
  await load('', 0);
  await load(merge, 1, '', 0, false);
  expect(requests).toEqual([]);
  expect(await load(merge, 1)).toMatchObject({ merge, visit: 1, sources: [{ room: a }, { room: b, failed: true }] });
  await load(merge, 1, a, 1);
  await load(merge, 1, b, 2);
  await load('', 1);
  expect(requests).toEqual([
    { op: 'combinedHistory', owner, mergeId: merge, visit: 1, olderRoom: '', request: 0 },
    { op: 'combinedHistory', owner, mergeId: merge, visit: 1, olderRoom: a, request: 1 },
    { op: 'combinedHistory', owner, mergeId: merge, visit: 1, olderRoom: b, request: 2 },
    { op: 'combinedHistory', owner, mergeId: '', visit: 1, olderRoom: '', request: 0 },
  ]);
  expect(new Set(watches)).toEqual(new Set(['rooms', 'linked-history']));
});

test('combined navigation never opens a normal room or mounts its composer and receipt actions', () => {
  const app = read('./app.contract');
  const open = app.slice(app.indexOf('  action openChat('), app.indexOf('  action togglePin'));
  expect(app).toContain('state combinedHistoryEnabled = false persist');
  expect(open).toContain('if combinedHistoryEnabled and id.startsWith("merge:")');
  const [historyBranch, legacyBranch] = open.split('\n      else\n');
  expect(historyBranch).toContain('path("combinedHistory", id)');
  expect(historyBranch).not.toContain('path("room"');
  expect(legacyBranch).toContain('path("room", room)');
  expect(app).toContain('if openRoom != "" and (notOpened or (reading and not away))');
  expect(app).toContain('derive warmRooms = (not combinedHistoryEnabled and listOnTop');
  const screen = read('./combined-history.contract');
  expect(screen).not.toMatch(/\b(markRead|ComposerRow|sendMessage|clearChatNotifications)\b/);
});

test('native history reads an isolated SDK timeline without starting queues or writing receipts', () => {
  const core = read('../../matrix-core/Sources/MatrixCore/CombinedHistory.swift').replace(/^\s*\/\/.*$/gm, '');
  expect(core).toContain('let timeline = try await room.timeline()');
  expect(core).toContain('timeline.paginateBackwards(numEvents: 50)');
  expect(core).not.toMatch(/\b(prepareTimelineQueues|liveTimeline|sendingTimeline|startSync|enable(All)?SendQueues?|markAsRead|sendSingleReceipt|setUnreadFlag)\s*\(/);
});
