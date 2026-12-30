import { expect, mock, test } from 'bun:test';
import { attr, contract as harness, view } from './contract-harness.ts';
import { onDevice } from './native-stand-in.ts';
import { readFileSync } from 'node:fs';

mock.module('@exact/clipboard', () => ({ ClipboardItem: class {}, write: async () => {} }));
mock.module('@exact/notifications', () => ({
  clearAppBadge: async () => {}, closeNotification: async () => {}, notificationStatus: async () => ({}),
  setAppBadge: async () => {}, showNotification: async () => {},
}));
const answer = onDevice((await import('./app')).answer);
const { sampleInbox } = await import('./sample');

const shape = readFileSync(new URL('./inbox.contract', import.meta.url), 'utf8');
const tamber = readFileSync(new URL('./app.tamber', import.meta.url), 'utf8');

test('a saved inbox from before the preview kind and sender picture shows plain rows', async () => {
  const disk = new Map<string, string>();
  const room = { id: 'chat', inboxHidden: false, spaces: [], numberLabel: '', mergeRooms: [], name: 'Group', lastMessage: 'Photo',
    lastKind: 'photo', lastSenderAvatar: 'app:/cache/matrix-media/a-avatar.jpg' };
  const native = {
    available: true, watch: () => {},
    call: () => ({ userId: 'returning', store: 'device' }),
    later: async ({ op, roomId = '', text }: { op: string; roomId?: string; text: string }) => {
      if (op === 'readSnapshot') return { text: disk.get(roomId) ?? '' };
      if (op === 'saveSnapshot') disk.set(roomId, text);
      if (op === 'rooms') return { rooms: [room], pinned: [], networks: [], communities: [], unread: 0, archiveUnread: 0, lowPriorityUnread: 0, reminders: 0 };
      return { text: '' };
    },
  };
  const params = [{} as never, {} as never, native as never] as const;
  await answer('currentSession', [], ...params);
  const live = await answer('loadRoomsByRecency', ['returning', 'all'], ...params);
  expect(live.rooms[0]).toMatchObject({ lastKind: 'photo', lastSenderAvatar: 'app:/cache/matrix-media/a-avatar.jpg' });
  // the saved copy keeps both fields.
  const saved = JSON.parse(disk.get('')!);
  expect(saved.rooms[0]).toMatchObject({ lastKind: 'photo', lastSenderAvatar: 'app:/cache/matrix-media/a-avatar.jpg' });
  for (const old of [undefined, null, 3]) {
    await answer('signOut', [], ...params);
    disk.set('', JSON.stringify({ ...saved, rooms: [{ ...saved.rooms[0], lastKind: old, lastSenderAvatar: old }] }));
    await answer('currentSession', [], ...params);
    const cached = await answer('loadRoomsByRecency', ['returning', 'all'], ...params);
    expect(cached.cached).toBe(true);
    expect(cached.rooms[0].lastKind).toBe('');
    expect(cached.rooms[0].lastSenderAvatar).toBe('');
  }
});

test('the sample inbox has both fields empty on every row', async () => {
  const { rooms } = sampleInbox(true, 1_000_000);
  expect(rooms.length).toBeGreaterThan(0);
  for (const room of rooms) expect(room).toMatchObject({ lastKind: '', lastSenderAvatar: '' });
});

test('the Room shape carries both fields as strings', () => {
  expect(shape).toMatch(/^ {2}lastKind: string$/m);
  expect(shape).toMatch(/^ {2}lastSenderAvatar: string$/m);
});

const sender = view('app.contract', 'if not r.isDirect and not r.lastIsOwn');
const kind = view('app.contract', 'if previewSymbol(r.lastKind) != ""');

test('waiting previews keep their text without a sent receipt, including a merged row', () => {
  const app = harness();
  const preview = app.read('preview') as (r: object) => string;
  const receipt = app.read('hasPreviewReceipt') as (r: object) => boolean;
  for (const id of ['chat', 'merge:person']) {
    const room = { id, lastIsOwn: true, lastMessage: 'Hello', lastStatus: 'waiting' };
    expect(preview(room)).toBe('Waiting to send · Hello');
    expect(receipt(room)).toBe(false);
    expect(preview({ ...room, lastMessage: 'Photo', lastStatus: 'failed' })).toBe('Failed · Photo');
    expect(receipt({ ...room, lastStatus: 'failed' })).toBe(false);
    expect(receipt({ ...room, lastStatus: 'sent' })).toBe(true);
  }
});

test('only another person in a group shows a sender picture, 16 points round', () => {
  const app = harness();
  const room = { isDirect: false, lastIsOwn: false, lastSender: 'sam', lastMessage: 'Photo', lastSenderAvatar: '' };
  const shown = (more: object) => app.eval(sender.code.slice(3), { r: { ...room, ...more } });
  // with no picture too: the initial stands in.
  expect(shown({})).toBe(true);
  for (const none of [{ isDirect: true }, { lastIsOwn: true }, { lastSender: '' }, { lastMessage: '' }]) expect(shown(none)).toBe(false);
  const face = sender.children[0]!.children[0]!;
  expect(face.code.startsWith('Face(')).toBe(true);
  expect(app.eval(attr(face, 'initials')!, { r: room })).toBe('S');
  expect([attr(face, 'picture'), attr(face, 'size')]).toEqual(['r.lastSenderAvatar', '16']);
});

test('the kind icon is a symbol the app already declares, hidden from readers and tinted', () => {
  const app = harness();
  const icon = app.read('previewSymbol') as (kind: string) => string;
  const symbols = ['icon.photos', 'icon.photos', 'icon.video', 'icon.waveform', 'icon.waveform', 'icon.folder'];
  expect(['photo', 'sticker', 'video', 'voice', 'audio', 'file'].map(icon)).toEqual(symbols.map(s => 'symbol:' + s));
  expect(icon('')).toBe('');
  for (const name of symbols) expect(tamber).toMatch(new RegExp(`^ *${name.replace('.', '\\.')} = icon\\(`, 'm'));
  const shown = (lastKind: string, lastMessage: string) => app.eval(kind.code.slice(3), { r: { lastKind, lastMessage } });
  expect([shown('photo', 'Photo'), shown('', 'Hi'), shown('photo', '')]).toEqual([true, false, false]);
  const image = kind.children[0]!;
  expect([attr(image, 'aria-hidden'), attr(image, 'flex-shrink'), attr(image, 'color')]).toEqual(['true', '0', '"-exact-secondary-label"']);
});
