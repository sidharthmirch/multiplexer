import { afterEach, beforeEach, expect, mock, test } from 'bun:test';

const scheduled = new Map<string, Record<string, unknown>>();
// holds a post until the test lets it land.
let posting = async () => {};
mock.module('@exact/clipboard', () => ({ ClipboardItem: class {}, write: async () => {} }));
mock.module('@exact/notifications', () => ({
  clearAppBadge: async () => {}, setAppBadge: async () => {},
  notificationStatus: async () => ({ state: 'granted' }),
  showNotification: async (notice: { tag: string }) => { await posting(); scheduled.set(notice.tag, notice); },
  closeNotification: async ({ tag }: { tag: string }) => { scheduled.delete(tag); },
}));
const { answer } = await import('./app');

const files = new Map<string, Uint8Array>();
let saved = () => {};
const storage = { fs: {
  readFile: async (path: string) => files.get(path) ?? Promise.reject(Object.assign(new Error('ENOENT'), { code: 'ENOENT' })),
  mkdir: async () => {},
  atomicWriteFile: async (path: string, bytes: Uint8Array) => { files.set(path, bytes); saved(); },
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
/** Loads the chats and waits for their reminders, which the load does not: the index is written last. */
const loadAndSchedule = async () => {
  const written = new Promise<void>((resolve) => { saved = resolve; });
  await load();
  await written;
};

beforeEach(async () => { posting = async () => {}; await signOut(); scheduled.clear(); files.clear(); });
afterEach(signOut);

test('signing out takes the account\'s reminders off the phone', async () => {
  signIn();
  await loadAndSchedule();
  expect([...scheduled.keys()]).toEqual(['reminder-!chat:example.org']);
  await signOut();
  expect([...scheduled.keys()]).toEqual([]);
});

test('signing in again schedules the account\'s reminders again', async () => {
  signIn();
  await loadAndSchedule();
  await signOut();
  signIn();
  await loadAndSchedule();
  expect([...scheduled.keys()]).toEqual(['reminder-!chat:example.org']);
});

test('signing out writes over a reminder index it cannot read', async () => {
  const path = 'app:/data/reminders/scheduled.json';
  files.set(path, new TextEncoder().encode('{"!chat:example.org": 50'));
  await signOut();
  expect(new TextDecoder().decode(files.get(path))).toBe('{}');
});

test('a sign-out that failed leaves the reminders', async () => {
  signIn();
  await loadAndSchedule();
  const refusing = { available: true, later: async () => { throw new Error('the session\'s store is unavailable'); } } as never;
  await expect(answer('signOut', [], {} as never, storage, refusing)).rejects.toThrow();
  expect([...scheduled.keys()]).toEqual(['reminder-!chat:example.org']);
});

// native sign-out clears the phone's notifications; a post already asked for can still land after that.
for (const lands of ['before', 'after'] as const) {
  test(`a reminder that lands ${lands} sign-out answers is taken off the phone, though its index cannot be written`, async () => {
    let asked = () => {}, land = () => {}, cleared = () => {}, reply = () => {};
    const isAsked = new Promise<void>((resolve) => { asked = resolve; });
    const landed = new Promise<void>((resolve) => { land = resolve; });
    const isCleared = new Promise<void>((resolve) => { cleared = resolve; });
    const replied = new Promise<void>((resolve) => { reply = resolve; });
    posting = () => { asked(); return landed; };
    const full = { fs: { ...(storage as { fs: object }).fs, atomicWriteFile: async () => { throw new Error('no space'); } } } as never;
    signIn();
    await answer('loadRoomsByRecency', ['@test1:example.org', 'all'], {} as never, full, native());
    await isAsked;
    const leaving = answer('signOut', [], {} as never, full,
      { available: true, later: async () => { scheduled.clear(); cleared(); await replied; return { ok: true }; } } as never);
    await isCleared;
    if (lands === 'after') reply();
    // lets the sign-out's answer arrive first.
    await new Promise((resolve) => setTimeout(resolve));
    land();
    await new Promise((resolve) => setTimeout(resolve));
    reply();
    await leaving;
    expect([...scheduled.keys()]).toEqual([]);
  });
}
