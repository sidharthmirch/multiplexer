import { expect, mock, test } from 'bun:test';
import { onDevice } from './native-stand-in.ts';
import { readFileSync } from 'node:fs';

mock.module('@exact/clipboard', () => ({ ClipboardItem: class {}, write: async () => {} }));
mock.module('@exact/notifications', () => ({
  clearAppBadge: async () => {}, closeNotification: async () => {}, notificationStatus: async () => ({}),
  setAppBadge: async () => {}, showNotification: async () => {},
}));
const answer = onDevice((await import('./app')).answer);
const { sampleInbox } = await import('./sample');

const contract = readFileSync(new URL('./app.contract', import.meta.url), 'utf8');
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

// the row's preview line, from its receipt to its text.
const line = contract.slice(contract.indexOf('a group\'s other sender\'s picture, then the media kind\'s icon'),
  contract.indexOf('testId=`room-preview-${r.id}`'));

test('only another person in a group shows a sender picture, 16 points round', () => {
  const guard = line.match(/^ *if (.*r\.lastSenderAvatar.*)$/m)![1];
  expect(guard).toContain('not r.isDirect');
  expect(guard).toContain('not r.lastIsOwn');
  expect(guard).toContain('r.lastSenderAvatar != ""');
  const image = line.match(/image r\.lastSenderAvatar .*/)![0];
  for (const attribute of ['width=16', 'height=16', 'border-radius=8', 'object-fit="cover"', 'aria-hidden=true', 'flex-shrink=0']) {
    expect(image).toContain(attribute);
  }
  // the sender's name stays in the text.
  expect(contract).toContain('`${r.lastSender.replaceAll(":", ":\\u200B")');
});

test('the kind icon is a symbol the app already declares, hidden from readers and tinted', () => {
  const body = contract.match(/^fn previewSymbol\(.*$/m)![0];
  const symbols = [...body.matchAll(/symbol:(icon\.[a-z-]+)/g)].map(m => m[1]);
  expect(symbols.sort()).toEqual(['icon.folder', 'icon.photos', 'icon.video', 'icon.waveform']);
  for (const name of symbols) expect(tamber).toMatch(new RegExp(`^ *${name.replace('.', '\\.')} = icon\\(`, 'm'));
  const image = line.match(/image previewSymbol\(r\.lastKind\) .*\n.*/)![0];
  expect(image).toContain('aria-hidden=true');
  expect(image).toContain('flex-shrink=0');
  expect(image).toContain('color="-exact-secondary-label"');
  expect(line).toContain('if previewSymbol(r.lastKind) != ""');
});

test('app.ts normalizes both fields in place', () => {
  const source = readFileSync(new URL('./app.ts', import.meta.url), 'utf8');
  expect(source).toContain("room.lastKind = typeof room.lastKind === 'string' ? room.lastKind : '';");
  expect(source).toContain("room.lastSenderAvatar = typeof room.lastSenderAvatar === 'string' ? room.lastSenderAvatar : '';");
});
