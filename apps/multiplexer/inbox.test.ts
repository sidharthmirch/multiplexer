import { expect, mock, test } from 'bun:test';

mock.module('@exact/clipboard', () => ({ ClipboardItem: class {}, write: async () => {} }));
mock.module('@exact/notifications', () => ({
  clearAppBadge: async () => {}, closeNotification: async () => {}, notificationStatus: async () => ({}),
  setAppBadge: async () => {}, showNotification: async () => {},
}));
const { answer } = await import('./app');

test('opening and leaving the sample inbox never touches a store or the native account', async () => {
  const unexpected = () => { throw new Error('the sample accessed an account or store'); };
  const isolated = new Proxy({}, { get: unexpected, set: unexpected }) as never;
  const open = await answer('sampleInbox', [true, 1000], isolated, isolated, isolated);
  expect(open.rooms.length).toBeGreaterThan(0);
  expect(open.messages.length).toBeGreaterThan(0);
  const closed = await answer('sampleInbox', [false, 1000], isolated, isolated, isolated);
  expect(closed).toEqual({ rooms: [], messages: [] });
});

test('a large inbox keeps native row and pin order across batch boundaries', async () => {
  const rooms = Array.from({ length: 411 }, (_, i) => ({
    id: String(i), name: 'First Last', oneToOne: i !== 40, avatar: '', unread: 0, markedUnread: i === 40, reminder: 0,
  }));
  const native = {
    available: true, watch: () => {},
    later: async () => ({
      rooms, pinned: ['410', 'missing', '40'], networks: [], communities: [], unread: 0, archiveUnread: 0, lowPriorityUnread: 0, reminders: 0,
    }),
  };
  const list = await answer('loadRoomsByRecency', ['owner', '', '', '', ''], {} as never, {} as never, native as never);
  expect(list.rooms.map((room) => room.id)).toEqual(rooms.map((room) => room.id));
  expect(list.rooms[40].initials).toBe('FL');
  expect(list.rooms[40]).not.toHaveProperty('oneToOne');
  expect(list.pinned).toEqual([
    { id: '410', name: 'First Last', shortName: 'First', initials: 'FL', avatar: '', unread: false },
    { id: '40', name: 'First Last', shortName: 'First Last', initials: 'FL', avatar: '', unread: true },
  ]);
});

test('an older inbox answer arriving last cannot reconcile reminders again', async () => {
  let resolveOlder!: (value: unknown) => void;
  const older = new Promise((resolve) => { resolveOlder = resolve; });
  let requests = 0;
  let reconciliations = 0;
  const empty = { rooms: [], pinned: [], networks: [], communities: [], unread: 0, archiveUnread: 0, lowPriorityUnread: 0, reminders: 0 };
  const native = {
    available: true, watch: () => {},
    later: async () => (++requests === 1 ? older : empty),
  };
  const storage = { fs: { readFile: async () => { reconciliations++; return new TextEncoder().encode('{}'); } } };
  const load = () => answer('loadRoomsByRecency', ['owner', '', '', '', ''], {} as never, storage as never, native as never);
  const first = load();
  await load();
  resolveOlder(empty);
  await first;
  expect(reconciliations).toBe(1);
});

test('a restart shows the saved inbox and the last message before asking Matrix again', async () => {
  const disk = new Map<string, string>();
  let revision = 0, requests = 0;
  const native = {
    available: true, watch: () => {},
    call: () => ({ userId: 'returning', store: 'device' }),
    later: async ({ op, roomId = '', text }: { op: string; roomId?: string; text: string }) => {
      if (op === 'readSnapshot') return { text: disk.get(roomId) ?? '' };
      if (op === 'saveSnapshot') disk.set(roomId, text);
      if (op === 'rooms') {
        requests++;
        return { rooms: [{ id: 'chat', name: 'Device Contact', roomName: 'Device Contact', nameBeforeContacts: 'First Last', lastMessage: 'hello' }], pinned: ['chat'], networks: [],
          communities: [], unread: 0, archiveUnread: 0, lowPriorityUnread: 0, reminders: 0 };
      }
      if (op === 'messages') return { atStart: true, settling: false, firstUnread: 'live', messages: [{
        id: 'message', senderName: 'First', body: String(++revision), time: 1234, video: {}, audio: {}, file: {}, reply: {}, readers: [],
      }] };
      return { text: '' };
    },
  };
  const params = [{} as never, {} as never, native as never] as const;
  const inbox = (filter = 'all') => answer('loadRoomsByRecency', ['returning', filter, '', '', ''], ...params);
  const chat = () => answer('loadMessages', ['chat', true, 'First Last', 0, 'matrix', 'thread'], ...params);
  await answer('currentSession', [], ...params);
  expect((await inbox()).rooms[0].name).toBe('Device Contact');
  expect(disk.get('')).not.toContain('Device Contact');
  expect((await chat()).openAtUnread).toBe(true);
  expect((await chat()).openAtUnread).toBe(false);
  // reset in-memory state, retaining a simulated disk as on process termination.
  await answer('signOut', [], ...params);
  await answer('currentSession', [], ...params);
  const first = await inbox();
  expect(requests).toBe(1);
  expect(first.rooms[0].lastMessage).toBe('hello');
  expect(first.cached).toBe(true);
  expect(first.rooms[0].name).toBe('First Last');
  expect(first.pinned[0].initials).toBe('FL');
  const kept = await chat();
  expect(kept.cached).toBe(true);
  expect(kept.firstUnread).toBe('');
  expect(kept.openAtUnread).toBe(false);
  expect(kept.messages[0].body).toBe('2');
  const live = await chat();
  expect(live.messages[0].body).toBe('3');
  expect(live.firstUnread).toBe('live');
  expect(live.openAtUnread).toBe(false);
  expect((await inbox()).cached).toBe(false);
  expect(requests).toBe(2);
  await answer('signOut', [], ...params);
  await answer('currentSession', [], ...params);
  expect((await inbox('unread')).cached).toBe(false);
  expect(requests).toBe(3);
});

test('a late reply cannot repopulate the cache after a session change', async () => {
  let started!: () => void;
  const requested = new Promise<void>(resolve => { started = resolve; });
  let finish!: (reply: unknown) => void;
  const pending = new Promise(resolve => { finish = resolve; });
  let store = 'first';
  const writes: string[] = [];
  const native = {
    available: true, watch: () => {},
    call: () => ({ userId: 'same', store }),
    later: async ({ op, store }: { op: string; store: string }) => {
      if (op === 'readSnapshot') return { text: '{broken' };
      if (op === 'saveSnapshot') writes.push(store);
      if (op === 'messages') { started(); return pending; }
      return {};
    },
  };
  const params = [{} as never, {} as never, native as never] as const;
  await answer('currentSession', [], ...params);
  const result = answer('loadMessages', ['chat', true, 'Test', 0, 'matrix', 'thread'], ...params);
  await requested;
  store = 'second';
  await answer('currentSession', [], ...params);
  finish({ messages: [], settling: false, atStart: true, firstUnread: '' });
  await expect(result).rejects.toThrow('session changed');
  expect(writes).toEqual([]);
  await answer('signOut', [], ...params);
});

test('a partial or older timeline cannot overwrite the newest complete screen', async () => {
  const writes: string[] = [];
  let release!: (reply: unknown) => void;
  const older = new Promise(resolve => { release = resolve; });
  let request = 0;
  const complete = { firstUnread: '', atStart: false, settling: false, messages: Array.from({ length: 80 }, (_, i) => ({
    id: String(i), event: String(i), time: i, body: 'hello', senderName: 'First', video: {}, audio: {}, file: {}, reply: {}, readers: [],
  })) };
  const native = {
    available: true, watch: () => {},
    call: () => ({ userId: 'owner', store: 'recent' }),
    later: async ({ op, text }: { op: string; text: string }) => {
      if (op === 'readSnapshot') return { text: '' };
      if (op === 'saveSnapshot') writes.push(text);
      if (op === 'messages') {
        request++;
        if (request === 2) return older;
        if (request === 4) return { ...complete, settling: true, messages: [] };
        return complete;
      }
      return {};
    },
  };
  const params = [{} as never, {} as never, native as never] as const;
  await answer('currentSession', [], ...params);
  const chat = () => answer('loadMessages', ['room', true, 'First', 0, 'matrix', 'thread'], ...params);
  expect((await chat()).messages).toHaveLength(80);
  const old = chat();
  await chat();
  release({ ...complete, messages: [] });
  await old;
  const partial = await chat();
  expect(partial.cached).toBe(true);
  expect(partial.messages[0].id).toBe('40');
  expect(partial.messages.at(-1)?.id).toBe('79');
  expect(writes).toHaveLength(2);
  expect(JSON.parse(writes[1]).messages).toHaveLength(40);
  await answer('signOut', [], ...params);
});

// a native account whose timelines take their waits only on the first ask, as MatrixCore's do.
const coldAccount = (store: string, unread: string[] = []) => {
  const asked: string[] = [], open = new Set<string>(), disk = new Map<string, string>();
  const gates = new Map<string, Promise<void>>();
  const native = {
    available: true, watch: () => {}, call: () => ({ userId: 'owner', store }),
    later: async ({ op, roomId = '', text = '' }: { op: string; roomId?: string; text?: string }) => {
      if (op === 'readSnapshot') return { text: disk.get(roomId) ?? '' };
      if (op === 'saveSnapshot') disk.set(roomId, text);
      if (op !== 'messages') return {};
      asked.push(roomId);
      await gates.get(roomId);
      if (roomId === 'broken') throw new Error('offline');
      open.add(roomId);
      return { atStart: true, settling: false, firstUnread: unread.includes(roomId) ? 'm' : '', messages: [{
        id: 'm', event: '$m', senderName: 'First', body: `hello ${roomId}`, time: 1, video: {}, audio: {}, file: {}, reply: {}, readers: [],
      }] };
    },
  };
  const params = [{} as never, {} as never, native as never] as const;
  return { asked, open, disk, gates,
    start: () => answer('currentSession', [], ...params),
    warm: (...rooms: string[]) => answer('warmThreads', [rooms], ...params),
    chat: (room: string) => answer('loadMessages', [room, true, 'First', 0, 'matrix', 'thread'], ...params),
    signOut: () => answer('signOut', [], ...params) };
};

test('a first open of a warmed chat shows its messages without waiting for the native timeline', async () => {
  const account = coldAccount('warm');
  await account.start();
  await account.warm('a', 'broken', 'b');
  expect(account.asked).toEqual(['a', 'broken', 'b']);
  // the live answer never comes: only the kept copy can answer.
  account.gates.set('b', new Promise(() => {}));
  const first = await account.chat('b');
  expect(first.cached).toBe(true);
  expect(first.messages.map(m => m.body)).toEqual(['hello b']);
  // a new order asks only for what is not ready yet.
  await account.warm('b', 'a', 'broken', 'c');
  expect(account.asked).toEqual(['a', 'broken', 'b', 'broken', 'c']);
  await account.signOut();
});

test('a warmed chat with unread messages still opens live at its New line', async () => {
  const account = coldAccount('warm-unread', ['a']);
  await account.start();
  await account.warm('a');
  expect(account.open.has('a')).toBe(true);
  expect(account.disk.has('a')).toBe(false);
  const first = await account.chat('a');
  expect(first.cached).toBe(false);
  expect(first.openAtUnread).toBe(true);
  expect(first.firstUnread).toBe('m');
  await account.signOut();
});

test('sign-out and a newer list stop warming, and a late answer is not kept', async () => {
  const account = coldAccount('warm-stop');
  let release!: () => void;
  account.gates.set('a', new Promise<void>(resolve => { release = resolve; }));
  await account.start();
  const older = account.warm('a', 'b');
  await Bun.sleep(0);
  await account.warm('c');
  const last = account.warm('a', 'd');
  await Bun.sleep(0);
  await account.signOut();
  release();
  await Promise.all([older, last]);
  expect(account.asked).toEqual(['a', 'c', 'a']);
  expect([...account.disk.keys()]).toEqual(['c']);
});

test('warming leaves a chat its screen is loading alone, and its own older answer is not kept', async () => {
  const account = coldAccount('warm-race');
  let releaseWarm!: () => void, releaseChat!: () => void;
  await account.start();
  account.gates.set('a', new Promise<void>(resolve => { releaseWarm = resolve; }));
  const warming = account.warm('a');
  await Bun.sleep(0);
  // the chat opens while warming still waits for it.
  account.gates.set('a', new Promise<void>(resolve => { releaseChat = resolve; }));
  const opened = account.chat('a');
  await Bun.sleep(0);
  releaseWarm();
  await warming;
  expect(account.disk.has('a')).toBe(false);

  account.gates.set('b', new Promise<void>(resolve => { const go = releaseChat; releaseChat = () => { go(); resolve(); }; }));
  const second = account.chat('b');
  await Bun.sleep(0);
  await account.warm('b');
  expect(account.asked).toEqual(['a', 'a', 'b']);
  releaseChat();
  expect((await opened).cached).toBe(false);
  await second;
  expect([...account.disk.keys()].sort()).toEqual(['a', 'b']);
  await account.signOut();
});
