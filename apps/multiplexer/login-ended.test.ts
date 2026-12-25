import { expect, mock, test } from 'bun:test';
import { onDevice } from './native-stand-in.ts';

mock.module('@exact/clipboard', () => ({ ClipboardItem: class {}, write: async () => {} }));
mock.module('@exact/notifications', () => ({
  clearAppBadge: async () => {}, closeNotification: async () => {}, notificationStatus: async () => ({}),
  setAppBadge: async () => {}, showNotification: async () => {},
}));
const answer = onDevice((await import('./app')).answer);

test('a login the server ended tells the person to sign in again, above the chats', async () => {
  let loginEnded = false;
  const native = {
    available: true, watch: () => {},
    call: () => ({ userId: 'revoked', store: 'device' }),
    later: async ({ op }: { op: string }) => op === 'rooms'
      ? { rooms: [], pinned: [], networks: [], communities: [], unread: 0, archiveUnread: 0, lowPriorityUnread: 0, reminders: 0,
        connections: [{ network: 'signal', label: '', status: 'signedOut' }], loginEnded }
      : { text: '' },
  };
  const params = [{} as never, {} as never, native as never] as const;
  await answer('currentSession', [], ...params);
  expect((await answer('loadRoomsByRecency', ['revoked', 'all'], ...params)).connectionNotice).toContain('Signal is disconnected');
  loginEnded = true;
  expect((await answer('loadRoomsByRecency', ['revoked', 'all'], ...params)).connectionNotice)
    .toBe('Your server signed you out. Sign out in Settings, then sign in again.');
});
