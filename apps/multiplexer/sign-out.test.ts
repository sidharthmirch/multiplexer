import { afterEach, beforeEach, expect, mock, test } from 'bun:test';

const scheduled = new Map<string, Record<string, unknown>>();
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
const storage = { fs: {
  readFile: async (path: string) => files.get(path) ?? Promise.reject(Object.assign(new Error('ENOENT'), { code: 'ENOENT' })),
  mkdir: async () => {},
  atomicWriteFile: async (path: string, bytes: Uint8Array) => { files.set(path, bytes); },
} } as never;
const reminder = { id: '!chat:example.org', merge: '', name: 'Maya', reminder: 5000, lastMessage: 'a private line', lastSender: 'Maya', lastIsOwn: false };
const native = (rooms: object[] = [reminder]) => ({
  available: true, watch: () => {}, call: () => ({ userId: '@test1:example.org', store: 'first' }),
  later: async ({ op }: { op: string }) => op === 'readSnapshot' ? { text: '' }
    : op === 'rooms' ? { now: 6000, rooms, pinned: [], networks: [], communities: [], unread: 0, archiveUnread: 0, lowPriorityUnread: 0, reminders: 1 } : { ok: true },
}) as never;
const signIn = () => answer('currentSession', [], {} as never, storage, native());
const load = () => answer('loadRoomsByRecency', ['@test1:example.org', 'all'], {} as never, storage, native());
const signOut = () => answer('signOut', [], {} as never, storage, native());
const settled = () => new Promise((resolve) => setTimeout(resolve, 20));

beforeEach(async () => { posting = async () => {}; await signOut(); scheduled.clear(); files.clear(); });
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
  let due = 7000;
  const refresh = async (open: string) => {
    const merged = { ...reminder, id: 'merge:pair', merge: 'pair', open, reminder: due };
    await answer('loadRoomsByRecency', ['@test1:example.org', 'all'], {} as never, storage, native([merged]));
    await settled();
    return scheduled.get('reminder-merge:pair');
  };
  expect((await refresh('departed'))?.data).toBe('departed');
  const replacement = await refresh('remaining');
  expect(replacement?.data).toBe('remaining');
  expect(await refresh('remaining')).toBe(replacement);
  // one that was shown at its time is not shown again: a past time posts at once.
  due = 5000;
  const shown = await refresh('remaining');
  expect(await refresh('departed')).toBe(shown);
});

test('a merged reminder saved as a bare time is not shown again once it is due', async () => {
  signIn();
  const merged = { ...reminder, id: 'merge:pair', merge: 'pair', open: '!chat:example.org' };
  files.set('app:/data/reminders/scheduled.json', new TextEncoder().encode(JSON.stringify({ 'merge:pair': merged.reminder })));
  await answer('loadRoomsByRecency', ['@test1:example.org', 'all'], {} as never, storage, native([merged]));
  await settled();
  expect([...scheduled.keys()]).toEqual([]);
});

test('a reminder that posts after sign-out cleared the phone is taken back, with no file to name it', async () => {
  let store = 'first', release!: () => void, began!: () => void, cleared!: () => void;
  const held = new Promise<void>((resolve) => { release = resolve; });
  const started = new Promise<void>((resolve) => { began = resolve; });
  const signedOut = new Promise<void>((resolve) => { cleared = resolve; });
  posting = () => { began(); return held; };
  const full = { fs: { ...(storage as { fs: object }).fs,
    atomicWriteFile: async () => { throw new Error('disk full'); } } } as never;
  const inner = native() as unknown as { later: (request: { op: string }) => Promise<unknown> };
  const device = { available: true, watch: () => {}, call: () => ({ userId: '@test1:example.org', store }),
    later: async (request: { op: string }) => {
      if (request.op !== 'signOut') return inner.later(request);
      // as Swift does: the session goes, then ChatNotifications.clearAll().
      store = '';
      scheduled.clear();
      cleared();
      return { ok: true };
    } } as never;
  const loading = answer('loadRoomsByRecency', ['@test1:example.org', 'all'], {} as never, full, device);
  await started;
  const leaving = answer('signOut', [], {} as never, full, device);
  await signedOut;
  release();
  await Promise.all([loading, leaving]);
  expect([...scheduled.keys()]).toEqual([]);
});

test('a reminder file that cannot be read is left as it is', async () => {
  signIn();
  const kept = new TextEncoder().encode(JSON.stringify({ '!other:example.org': 9000 }));
  files.set('app:/data/reminders/scheduled.json', kept);
  const locked = { fs: { ...(storage as { fs: object }).fs, readFile: async () => { throw new Error('locked'); } } } as never;
  await answer('loadRoomsByRecency', ['@test1:example.org', 'all'], {} as never, locked, native());
  expect(files.get('app:/data/reminders/scheduled.json')).toBe(kept);
  expect([...scheduled.keys()]).toEqual([]);
});

test('an index write that lands after another realm\'s sign-out does not stop the next session scheduling', async () => {
  // a second copy of the module, with a queue of its own.
  const other = (await import('./app?other-realm' as './app')).answer;
  let store = 'first', release!: () => void, began!: () => void;
  const held = new Promise<void>((resolve) => { release = resolve; });
  const writing = new Promise<void>((resolve) => { began = resolve; });
  let hold = true;
  const slow = { fs: { ...(storage as { fs: object }).fs,
    atomicWriteFile: async (path: string, bytes: Uint8Array) => {
      if (hold) { hold = false; began(); await held; }
      files.set(path, bytes);
    } } } as never;
  const inner = native() as unknown as { later: (request: { op: string }) => Promise<unknown> };
  const device = { available: true, watch: () => {}, call: () => ({ userId: '@test1:example.org', store }),
    later: async (request: { op: string }) => {
      if (request.op !== 'signOut') return inner.later(request);
      store = '';
      scheduled.clear();
      return { ok: true };
    } } as never;
  const load = () => answer('loadRoomsByRecency', ['@test1:example.org', 'all'], {} as never, slow, device);
  const loading = load();
  await writing;
  await other('signOut', [], {} as never, slow, device);
  release();
  await loading;
  store = 'second';
  await load();
  expect([...scheduled.keys()]).toEqual(['reminder-!chat:example.org']);
});

test('a reminder call that hangs holds back neither the inbox nor sign-out', async () => {
  posting = () => new Promise<void>(() => {});
  signIn();
  const inbox = await load() as { rooms: { id: string }[] };
  expect(inbox.rooms.map((room) => room.id)).toEqual(['!chat:example.org']);
  expect(await signOut()).toEqual({ ok: true });
  // the next session's sync starts past the hung one.
  posting = async () => {};
  signIn();
  await load();
  expect([...scheduled.keys()]).toEqual(['reminder-!chat:example.org']);
}, 10_000);
