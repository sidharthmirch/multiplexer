import { afterEach, beforeEach, expect, mock, test } from 'bun:test';

const scheduled = new Map<string, { tag: string; body: string }>();
// holds a post until the test lets it land.
let posting = async () => {};
mock.module('@exact/clipboard', () => ({ ClipboardItem: class {}, write: async () => {} }));
mock.module('@exact/notifications', () => ({
  clearAppBadge: async () => {}, setAppBadge: async () => {},
  notificationStatus: async () => ({ state: 'granted' }),
  showNotification: async (notice: { tag: string; body: string }) => { await posting(); scheduled.set(notice.tag, notice); },
  closeNotification: async ({ tag }: { tag: string }) => { scheduled.delete(tag); },
}));
// two realms of one app: each has its own module state, over one phone.
const first = await import('./app');
const second = await import('./app?second-realm' as './app');

const files = new Map<string, Uint8Array>();
let saved = (_path: string) => {};
const missing = () => Object.assign(new Error('ENOENT'), { code: 'ENOENT' });
const fs = {
  readFile: async (path: string) => files.get(path) ?? Promise.reject(missing()),
  readdir: async (folder: string) => [...files.keys()].filter((p) => p.startsWith(`${folder}/`)).map((p) => p.slice(folder.length + 1)),
  mkdir: async () => {},
  atomicWriteFile: async (path: string, bytes: Uint8Array) => { files.set(path, bytes); saved(path); },
  rm: async (path: string) => { files.delete(path); },
};
const storage = { fs } as never;
const full = { fs: { ...fs, atomicWriteFile: async () => { throw new Error('no space'); } } } as never;
const reminder = { id: '!chat:example.org', merge: '', name: 'Maya', reminder: 5000, lastMessage: 'a private line', lastSender: 'Maya', lastIsOwn: false };
const tag = `reminder-${reminder.id}`;

// the native session: the store signed in now, "" for none.
let session = '';
let rooms = [reminder];
const native = {
  available: true, watch: () => {}, call: () => ({ userId: session && '@test1:example.org', store: session }),
  later: async ({ op }: { op: string }) => {
    if (op === 'sessionStore') return { store: session };
    if (op === 'signOut') { session = ''; scheduled.clear(); }
    if (op === 'rooms') return { rooms, pinned: [], networks: [], communities: [], unread: 0, archiveUnread: 0, lowPriorityUnread: 0, reminders: 1 };
    return { text: '' };
  },
} as never;

type Realm = typeof first;
const signIn = (realm: Realm, store: string) => { session = store; return realm.answer('currentSession', [], {} as never, storage, native); };
const load = (realm: Realm, on = storage) => realm.answer('loadRoomsByRecency', ['@test1:example.org', 'all'], {} as never, on, native);
const signOut = (realm: Realm, on = storage) => realm.answer('signOut', [], {} as never, on, native);
/** Loads the chats and waits for their reminders, which the load does not: the index is written last. */
const loadAndSchedule = async (realm: Realm) => {
  const written = new Promise<string>((resolve) => { saved = resolve; });
  await load(realm);
  return written;
};
const settle = async () => { for (let i = 0; i < 5; i++) await new Promise((resolve) => setTimeout(resolve)); };
/** A gate: `held` resolves when something waits at it, `release` lets that go on. */
const gate = () => {
  let arrive = () => {}, release = () => {};
  const held = new Promise<void>((resolve) => { arrive = resolve; });
  const open = new Promise<void>((resolve) => { release = resolve; });
  return { held, release, wait: () => { arrive(); return open; } };
};
/** Holds the next post only. */
const holdPost = () => {
  const post = gate();
  posting = () => { posting = async () => {}; return post.wait(); };
  return post;
};

beforeEach(async () => {
  posting = async () => {}; saved = () => {}; rooms = [reminder];
  await signOut(first); await signOut(second);
  scheduled.clear(); files.clear();
});
afterEach(async () => { await signOut(first); await signOut(second); });

test('signing out takes the account\'s reminders off the phone', async () => {
  await signIn(first, 'one');
  await loadAndSchedule(first);
  expect([...scheduled.keys()]).toEqual([tag]);
  // as on the mac, where native sign-out leaves the notifications.
  await first.answer('signOut', [], {} as never, storage, { available: true, later: async () => { session = ''; return {}; } } as never);
  expect([...scheduled.keys()]).toEqual([]);
  expect([...files.keys()]).toEqual([]);
});

test('signing in again schedules the account\'s reminders again', async () => {
  await signIn(first, 'one');
  await loadAndSchedule(first);
  await signOut(first);
  await signIn(first, 'two');
  await loadAndSchedule(first);
  expect([...scheduled.keys()]).toEqual([tag]);
});

test('signing out removes a reminder index it cannot read', async () => {
  files.set('app:/data/reminders/scheduled.json', new TextEncoder().encode('{"!chat:example.org": 50'));
  await signOut(first);
  expect([...files.keys()]).toEqual([]);
});

test('the index of an earlier build is taken over, and what it names that is gone is closed', async () => {
  scheduled.set('reminder-!gone:example.org', { tag: 'reminder-!gone:example.org', body: '' });
  files.set('app:/data/reminders/scheduled.json', new TextEncoder().encode('{"!gone:example.org": 50}'));
  await signIn(first, 'one');
  await loadAndSchedule(first);
  await settle();
  expect([...scheduled.keys()]).toEqual([tag]);
  expect([...files.keys()]).toEqual(['app:/data/reminders/scheduled-one.json']);
});

test('a sign-out that failed leaves the reminders', async () => {
  await signIn(first, 'one');
  await loadAndSchedule(first);
  const refusing = { available: true, later: async () => { throw new Error('the session\'s store is unavailable'); } } as never;
  await expect(first.answer('signOut', [], {} as never, storage, refusing)).rejects.toThrow();
  expect([...scheduled.keys()]).toEqual([tag]);
});

for (const [from, leaving] of [['this', first], ['another', second]] as const) {
  test(`a reminder that lands after ${from} realm signed out is taken off the phone, though its index cannot be written`, async () => {
    const post = holdPost();
    await signIn(first, 'one');
    await load(first, full);
    await post.held;
    await signOut(leaving, full);
    post.release();
    await settle();
    expect([...scheduled.keys()]).toEqual([]);
  });
}

test('an index write that lands after sign-out and sign-in leaves the new session\'s index and reminder', async () => {
  const write = gate();
  const slow = { fs: { ...fs, atomicWriteFile: async (path: string, bytes: Uint8Array) => { await write.wait(); files.set(path, bytes); } } } as never;
  await signIn(first, 'one');
  await load(first, slow);
  await write.held;
  await signOut(second);
  await signIn(second, 'two');
  rooms = [{ ...reminder, reminder: 9000 }];
  const path = await loadAndSchedule(second);
  const index = files.get(path);
  write.release();
  await settle();
  expect(files.get(path)).toEqual(index!);
  expect([...files.keys()]).toEqual([path]);
  expect([...scheduled.keys()]).toEqual([tag]);
});

test('an old post that replaces the new session\'s reminder goes, and the new one is posted again', async () => {
  const post = holdPost();
  await signIn(first, 'one');
  await load(first);
  await post.held;
  await signOut(second);
  await signIn(second, 'two');
  rooms = [{ ...reminder, lastMessage: 'the new line' }];
  await loadAndSchedule(second);
  post.release();
  await settle();
  expect([...scheduled.keys()]).toEqual([]);
  await loadAndSchedule(second);
  expect(scheduled.get(tag)?.body).toBe('Maya: the new line');
});

test('a reminder post that hangs holds up neither the chats, sign-out nor the next session\'s reminders', async () => {
  const post = holdPost();
  await signIn(first, 'one');
  expect((await load(first) as { rooms: unknown[] }).rooms).toHaveLength(1);
  await post.held;
  expect((await load(first) as { rooms: unknown[] }).rooms).toHaveLength(1);
  await signOut(first);
  await signIn(first, 'two');
  await loadAndSchedule(first);
  expect([...scheduled.keys()]).toEqual([tag]);
  post.release();
  await settle();
});
