import { expect, mock, test } from 'bun:test';

mock.module('@exact/clipboard', () => ({ ClipboardItem: class {}, write: async () => {} }));
mock.module('@exact/notifications', () => ({
  clearAppBadge: async () => {}, closeNotification: async () => {}, notificationStatus: async () => ({}),
  setAppBadge: async () => {}, showNotification: async () => {},
}));
const { answer } = await import('./app');
const { sampleInbox } = await import('./sample');

test('a saved inbox from before the preview kind and sender picture shows plain rows', async () => {
  const disk = new Map<string, string>();
  const room = { id: 'chat', mergeRooms: [], name: 'Group', lastMessage: 'Photo',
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
