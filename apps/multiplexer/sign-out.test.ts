import { afterEach, beforeEach, expect, mock, test } from 'bun:test';

const scheduled = new Map<string, Record<string, unknown>>();
mock.module('@exact/clipboard', () => ({ ClipboardItem: class {}, write: async () => {} }));
mock.module('@exact/notifications', () => ({
  clearAppBadge: async () => {}, setAppBadge: async () => {},
  notificationStatus: async () => ({ state: 'granted' }),
  showNotification: async (notice: { tag: string }) => { scheduled.set(notice.tag, notice); },
  closeNotification: async ({ tag }: { tag: string }) => { scheduled.delete(tag); },
}));
const { answer } = await import('./app');

const files = new Map<string, Uint8Array>();
const storage = { fs: {
  readFile: async (path: string) => files.get(path) ?? Promise.reject(new Error('ENOENT')),
  mkdir: async () => {},
  atomicWriteFile: async (path: string, bytes: Uint8Array) => { files.set(path, bytes); },
} } as never;
const reminder = { id: '!chat:example.org', merge: '', name: 'Maya', reminder: 5000, lastMessage: 'a private line', lastSender: 'Maya', lastIsOwn: false };
const native = (rooms: object[] = [reminder]) => ({
  available: true, watch: () => {}, call: () => ({ userId: '@test1:example.org', store: 'first' }),
  later: async ({ op }: { op: string }) => op === 'readSnapshot' ? { text: '' }
    : op === 'rooms' ? { rooms, pinned: [], networks: [], communities: [], unread: 0, archiveUnread: 0, lowPriorityUnread: 0, reminders: 1 } : { ok: true },
}) as never;
const signIn = () => answer('currentSession', [], {} as never, storage, native());
const load = () => answer('loadRoomsByRecency', ['@test1:example.org', 'all'], {} as never, storage, native());
const signOut = () => answer('signOut', [], {} as never, storage, native());
const settled = () => new Promise((resolve) => setTimeout(resolve, 20));

beforeEach(async () => { await signOut(); scheduled.clear(); files.clear(); });
afterEach(signOut);

test('signing out takes the account\'s reminders off the phone', async () => {
  signIn();
  await load();
  await settled();
  expect([...scheduled.keys()]).toEqual(['reminder-!chat:example.org']);
  await signOut();
  expect([...scheduled.keys()]).toEqual([]);
});

test('signing in again schedules the account\'s reminders again', async () => {
  signIn();
  await load();
  await settled();
  await signOut();
  signIn();
  await load();
  await settled();
  expect([...scheduled.keys()]).toEqual(['reminder-!chat:example.org']);
});

test('a sign-out that failed leaves the reminders', async () => {
  signIn();
  await load();
  await settled();
  const refusing = { available: true, later: async () => { throw new Error('the session\'s store is unavailable'); } } as never;
  await expect(answer('signOut', [], {} as never, storage, refusing)).rejects.toThrow();
  expect([...scheduled.keys()]).toEqual(['reminder-!chat:example.org']);
});

test('a surviving merge replaces its reminder when only the opening room changes', async () => {
  signIn();
  const refresh = async (open: string) => {
    const merged = { ...reminder, id: 'merge:pair', merge: 'pair', open };
    await answer('loadRoomsByRecency', ['@test1:example.org', 'all'], {} as never, storage, native([merged]));
    await settled();
    return scheduled.get('reminder-merge:pair');
  };
  expect((await refresh('departed'))?.data).toBe('departed');
  const replacement = await refresh('remaining');
  expect(replacement?.data).toBe('remaining');
  expect(await refresh('remaining')).toBe(replacement);
});
