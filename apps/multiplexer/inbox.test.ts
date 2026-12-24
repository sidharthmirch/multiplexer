import { afterEach, beforeEach, expect, mock, test } from 'bun:test';

mock.module('@exact/clipboard', () => ({ ClipboardItem: class {}, write: async () => {} }));
mock.module('@exact/notifications', () => ({
  clearAppBadge: async () => {}, closeNotification: async () => {}, notificationStatus: async () => ({}),
  setAppBadge: async () => {}, showNotification: async () => {},
}));
const { answer, threadOf } = await import('./app');

// app.ts keeps the signed-in store for the whole process, across test files too: a store left signed in
// makes a later test save snapshots. Sign out on both sides of each test.
const signOut = () => answer('signOut', [], {} as never, {} as never, { later: async () => ({}) } as never);
beforeEach(signOut);
afterEach(signOut);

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
  const list = await answer('loadRoomsByRecency', ['owner', 'all'], {} as never, {} as never, native as never);
  expect(list.connectionNotice).toBe('');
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
  const load = (filter: string) =>
    answer('loadRoomsByRecency', ['owner', filter], {} as never, storage as never, native as never);
  const first = load('all');
  expect((await load('unread')).filter).toBe('unread');
  resolveOlder(empty);
  expect((await first).filter).toBe('all');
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
        return { rooms: [{ id: 'chat', inboxHidden: false, spaces: ['space'], numberLabel: 'Work', hasCustomNumberName: true, mergeDefault: 'side', mergeAlways: true, mergeRooms: [], name: 'Device Contact', roomName: 'Device Contact', nameBeforeContacts: 'First Last', lastMessage: 'hello' }], pinned: ['chat'],
          networks: [{ network: 'signal', unread: 0, disconnected: true }],
          connections: [{ network: 'signal', label: 'Personal', status: 'disconnected' }],
          communities: [], unread: 0, archiveUnread: 0, lowPriorityUnread: 0, reminders: 0 };
      }
      if (op === 'messages') return { atStart: true, settling: false, firstUnread: 'live', messages: [{
        id: 'message', senderName: 'First', body: String(++revision), time: 1234, video: {}, audio: {}, file: {}, reply: {}, readers: [],
      }] };
      return { text: '' };
    },
  };
  const params = [{} as never, {} as never, native as never] as const;
  const inbox = (filter = 'all') => answer('loadRoomsByRecency', ['returning', filter], ...params);
  const chat = () => answer('loadMessages', ['chat', true, 'First Last', 0, 'matrix', 'thread'], ...params);
  await answer('currentSession', [], ...params);
  const fresh = await inbox();
  expect(fresh.rooms[0]).toMatchObject({ name: 'Device Contact', mergeDefault: 'side', mergeAlways: true });
  expect(fresh.connectionNotice).toContain('Signal (Personal) is disconnected.');
  expect(fresh.networks[0].disconnected).toBe(true);
  expect(JSON.parse(disk.get('')!).connectionNotice).toBe('');
  expect(disk.get('')).not.toContain('Personal');
  expect(disk.get('')).not.toContain('Device Contact');
  expect((await chat()).openAtUnread).toBe(true);
  expect((await chat()).openAtUnread).toBe(false);
  // reset in-memory state, retaining a simulated disk as on process termination.
  await answer('signOut', [], ...params);
  await answer('currentSession', [], ...params);
  const first = await inbox();
  expect(requests).toBe(1);
  expect(first.rooms[0].numberLabel).toBe('Work');
  expect(first.rooms[0].hasCustomNumberName).toBe(true);
  expect(first.rooms[0]).toMatchObject({ mergeDefault: 'side', mergeAlways: true });
  expect(first.pinned[0].numberLabel).toBe('Work');
  expect(disk.get('')).not.toContain('receiver');
  expect(first.rooms[0].lastMessage).toBe('hello');
  expect(first.cached).toBe(true);
  expect(first.connectionNotice).toBe('');
  expect(first.networks[0].disconnected).toBe(false);
  expect(first.rooms[0].spaces).toEqual(['space']);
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
  const saved = JSON.parse(disk.get('')!);
  // Snapshots written before the flag still warm the inbox while the live room data loads.
  await answer('signOut', [], ...params);
  disk.set('', JSON.stringify({ ...saved, connectionNotice: 'stale', networks: [{ network: 'signal', unread: 0 }],
    rooms: [{ ...saved.rooms[0], hasCustomNumberName: undefined, mergeDefault: undefined, mergeAlways: undefined }] }));
  await answer('currentSession', [], ...params);
  const legacy = await inbox();
  expect(legacy.cached).toBe(true);
  expect(legacy.rooms[0].lastSender).toBe('');
  expect(legacy.connectionNotice).toBe('');
  expect(legacy.networks[0].disconnected).toBe(false);
  expect(legacy.rooms[0].numberLabel).toBe('Work');
  expect(legacy.rooms[0].hasCustomNumberName).toBe(false);
  expect(legacy.rooms[0]).toMatchObject({ mergeDefault: '', mergeAlways: false });
  expect(requests).toBe(2);
  // Old snapshots may have listed only one network, even under All.
  for (const stale of [{ ...saved, rooms: [{ ...saved.rooms[0], inboxHidden: undefined }] },
    { ...saved, rooms: [{ ...saved.rooms[0], numberLabel: undefined }] },
    { ...saved, rooms: [{ ...saved.rooms[0], mergeRooms: [{ id: 'child', network: 'whatsapp' }] }] },
    { ...saved, communities: [{ id: 'space', name: 'Old', avatar: '', unread: 0 }] },
    { ...saved, filter: 'unread' }, { ...saved, owner: 'other' },
    { ...saved, network: 'signal', rooms: [{ id: 'chat', listed: false }] }]) {
    await answer('signOut', [], ...params);
    disk.set('', JSON.stringify(stale));
    await answer('currentSession', [], ...params);
    expect((await inbox()).cached).toBe(false);
  }
  expect(requests).toBe(9);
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

test('one unscoped rooms answer serves network, space and overlapping label choices', async () => {
  const row = { numberLabel: '', inboxHidden: false, listed: true, name: 'Chat', networks: ['signal'], spaces: ['space'], mergeRooms: [] };
  const pair = { ...row, id: 'pair', networks: ['signal', 'whatsapp'], mergeRooms: [{ id: 'left', numberLabel: '' }, { id: 'right', numberLabel: '' }], open: 'left' };
  const rooms = [pair, { ...row, id: 'right', listed: false }, { ...row, id: 'single' },
    { ...row, id: 'old', networks: ['whatsapp'], archived: true }, { ...row, id: 'pin', spaces: [] }];
  const requests: unknown[] = [];
  const native = { available: true, watch() {}, async later(request: { op: string }) {
    if (request.op === 'labels') return { labels: [{ id: 'a', rooms: ['right', 'single', 'old'] }, { id: 'b', rooms: ['single'] }] };
    requests.push(request);
    return { rooms, pinned: ['pin', 'pair'], communities: [], networks: [] };
  } };
  const params = [{} as never, {} as never, native as never] as const;
  const list = await answer('loadRoomsByRecency', ['owner', 'all'], ...params);
  const { labels } = await answer('loadLabels', ['owner'], ...params);
  // Expected rows and pin order from Inbox.on(network:), Inbox.on(community:) and labelInbox.
  const visible = list.rooms.filter(r => r.listed);
  const signal = visible.filter(r => r.networks.includes('signal'));
  const whatsapp = visible.filter(r => r.networks.includes('whatsapp'));
  const space = visible.filter(r => r.spaces.includes('space'));
  const pins = (scope: typeof visible) => list.pinned.filter(p => scope.some(r => r.id === p.id)).map(p => p.id);
  expect(pins(signal)).toEqual(['pin', 'pair']);
  expect(pins(space)).toEqual(['pair']);
  expect(whatsapp.map(r => r.id)).toEqual(['pair', 'old']);
  expect(whatsapp[0].open).toBe('left');
  expect(whatsapp.filter(r => r.archived).map(r => r.id)).toEqual(['old']);
  expect(labels.map(l => visible.filter(r => l.rooms.includes(r.id) || r.mergeRooms.some(m => l.rooms.includes(m.id)))
    .map(r => r.id))).toEqual([['pair', 'single', 'old'], ['single']]);
  expect(requests).toEqual([{ op: 'rooms', filter: 'all' }]);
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

test('a cold chat shows its disk snapshot before a delayed or failing session restore', async () => {
  const message = { id: 'saved', body: 'Saved before relaunch', senderName: 'First', time: 1,
    video: {}, audio: {}, file: {}, reply: {}, readers: [] };
  const requests: string[] = [];
  let beginRestore!: () => void;
  const restoreStarted = new Promise<void>(resolve => { beginRestore = resolve; });
  let failRestore!: (failure: Error) => void;
  const restore = new Promise<void>((_, reject) => { failRestore = reject; });
  let offline = true;
  const native = {
    available: true, watch: () => {}, call: () => ({ userId: 'owner', store: 'cold-chat' }),
    later: async ({ op }: { op: string }) => {
      if (op === 'readSnapshot') return { text: JSON.stringify({ atStart: true, messages: [message] }) };
      if (op === 'latest') {
        requests.push(op);
        if (offline) { beginRestore(); await restore; }
      }
      if (op === 'messages') {
        requests.push(op);
        return { atStart: true, firstUnread: '', settling: false, messages: [{ ...message, body: 'Live' }] };
      }
      return {};
    },
  };
  const params = [{} as never, {} as never, native as never] as const;
  const chat = () => answer('loadMessages', ['cold-room', true, 'First', 0, 'matrix', 'thread'], ...params);
  await answer('currentSession', [], ...params);
  try {
    const first = await Promise.race([chat(), restoreStarted]);
    expect(first).toMatchObject({ cached: true, messages: [{ body: message.body }] });
    expect(requests).toEqual([]);

    const refresh = chat();
    await restoreStarted;
    expect(requests).toEqual(['latest']);
    failRestore(new Error('offline'));
    await expect(refresh).rejects.toThrow('offline');

    offline = false;
    expect(await chat()).toMatchObject({ cached: false, messages: [{ body: 'Live' }] });
    expect(requests).toEqual(['latest', 'latest', 'messages']);
  } finally {
    await answer('signOut', [], ...params);
  }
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

test('only the inbox and requests watch room pictures', async () => {
  const watches: string[] = [];
  const native = {
    available: true, watch: (topic: string) => watches.push(topic),
    later: async () => ({ rooms: [], pinned: [], networks: [], communities: [], unread: 0, requests: [], labels: [] }),
  } as never;
  const args = [{} as never, {} as never, native] as const;
  await answer('loadRoomsByRecency', ['owner', 'all'], ...args);
  expect(watches.splice(0)).toEqual(['rooms', 'rooms/pictures']);
  await answer('loadRequests', ['owner'], ...args);
  expect(watches.splice(0)).toEqual(['rooms', 'rooms/pictures']);
  await answer('loadLabels', ['owner'], ...args);
  expect(watches.splice(0)).toEqual(['rooms']);
  await answer('updateDesktop', ['owner', true, 'granted', true, '', 'visible'], ...args);
  expect(watches).toEqual(['rooms', 'desktop']);
});

test('space edits send only changed fields and always discard the compressed upload', async () => {
  const calls: unknown[] = [], removed: string[] = [];
  const storage = { fs: {
    mkdir: async () => {},
    compressImage: async () => ({ path: 'tmp.jpg', type: 'image/jpeg', width: 100, height: 90 }),
    rm: async (path: string) => removed.push(path),
  } };
  const native = { later: async (request: { op: string }) => {
    calls.push(request);
    if (request.op === 'setPicture') throw new Error('upload failed');
  } };
  const edit = (name: string, pictures: unknown[]) => answer('editSpace',
    ['space', 'Friends', name, pictures as never], {} as never, storage as never, native as never);
  await edit('Friends', []);
  expect(calls).toEqual([]);
  await edit(' Family ', []);
  expect(calls.splice(0)).toEqual([{ op: 'rename', roomId: 'space', name: 'Family' }]);
  await expect(edit('Friends', [{ path: 'original' }])).rejects.toThrow('upload failed');
  expect(calls).toEqual([{ op: 'setPicture', roomId: 'space', path: 'tmp.jpg', mimetype: 'image/jpeg', width: 100, height: 90 }]);
  expect(removed).toEqual(['tmp.jpg']);
});

test('number edits send only the room ID and trimmed name, including reset', async () => {
  const calls: unknown[] = [];
  const native = { available: true, later: async (request: unknown) => { calls.push(request); } };
  for (const name of [' Work ', ' ']) {
    await answer('nameNumber', ['chat', name], {} as never, {} as never, native as never);
  }
  expect(calls).toEqual(['Work', ''].map(name => ({ op: 'nameNumber', roomId: 'chat', name })));
});

test('scope choices send only the inbox field and preserve native visibility on rows', async () => {
  const calls: unknown[] = [];
  const native = { available: true, watch() {}, async later(request: { op: string }) {
    if (request.op === 'rooms') return { rooms: [{ id: 'chat', name: 'Chat', inboxHidden: true }], pinned: [], networks: [], communities: [],
      inboxOverrides: [{ kind: 'number', id: 'chat', mode: 'none' }] };
    calls.push(request);
    return { ok: true };
  } };
  const params = [{} as never, {} as never, native as never] as const;
  await answer('setScope', ['number', 'chat', 'inbox', 'none'], ...params);
  expect(calls).toEqual([{ op: 'scope', kind: 'number', id: 'chat', field: 'inbox', value: 'none' }]);
  const list = await answer('loadRoomsByRecency', ['owner', 'all'], ...params);
  expect(list.rooms[0].inboxHidden).toBe(true);
  expect(list.inboxOverrides).toEqual([{ kind: 'number', id: 'chat', mode: 'none' }]);
  await answer('setScope', ['number', 'chat', 'inbox', 'default'], ...params);
  expect(calls[1]).toEqual({ op: 'scope', kind: 'number', id: 'chat', field: 'inbox', value: 'default' });
});

test('label and network popover wrappers stretch across the filter sheet', async () => {
  const sheet = await Bun.file(new URL('./sheet.contract', import.meta.url)).text();
  for (const menu of ['label', 'network']) {
    const wrapper = sheet.split('\n').find(line => line.includes('view contextPopover=`' + menu + '-menu-'));
    expect(wrapper).toContain('display="flex"');
    expect(wrapper).toContain('flex-direction="column"');
    expect(wrapper).toContain('width="100%"');
  }
});

test('the filter sheet footer keeps Settings and New Space outside the scroll', async () => {
  const sheet = await Bun.file(new URL('./sheet.contract', import.meta.url)).text();
  const app = await Bun.file(new URL('./app.contract', import.meta.url)).text();
  const inbox = sheet.split('component InboxSheet\n')[1].split('\nshape InboxOverride')[0];
  const scrollStart = inbox.search(/^    scroll id="inboxes" /m);
  expect(scrollStart).toBeGreaterThanOrEqual(0);
  const [scroll, footer] = inbox.slice(scrollStart).split(/\n(?= {4}\S)/);
  expect(footer).toMatch(/^    row /);
  expect(footer).toContain('press=openSettings aria-label="Settings" testId="inboxes-settings"');
  expect(footer).toContain('press=newSpace("new") aria-label="New Space" testId="inboxes-new-space"');
  expect(scroll).not.toContain('inboxes-settings');
  expect(scroll).not.toContain('inboxes-new-space');
  expect(app).toContain('openSettings=showSettings');
});

test('notification choices use the mute field for every scope', async () => {
  const calls: unknown[] = [];
  const native = { async later(request: unknown) { calls.push(request); return { ok: true }; } };
  const sheet = await Bun.file(new URL('./sheet.contract', import.meta.url)).text();
  const info = await Bun.file(new URL('./info.contract', import.meta.url)).text();
  const app = await Bun.file(new URL('./app.contract', import.meta.url)).text();
  expect(app).toContain('setScope(kind, id, field, value)');
  const scopeChoices = sheet.split('component ScopeChoices')[1];
  expect(scopeChoices).toContain('role="menuitemradio" press=changeScope(kind, scopeId, "inbox", mode) aria-checked=(mode == current)');
  expect(scopeChoices).toContain('role="menuitemradio" press=changeScope(kind, scopeId, "mute", mode) aria-checked=(mode == currentMute)');
  expect(scopeChoices).not.toContain('image "symbol:checkmark"');
  expect(scopeChoices).not.toContain('Inherit');
  const number = info.split('component NumberNameSheet')[1].split('component AddMemberSheet')[0];
  expect(number).not.toContain('popover');
  expect(number).toContain('press=changeScope("number", roomId, "inbox", mode) aria-pressed=(mode == current)');
  expect(number).toContain('press=changeScope("number", roomId, "mute", mode) aria-pressed=(mode == currentMute)');
  expect(number.match(/image "symbol:checkmark"/g)).toHaveLength(2);
  expect(number).not.toContain('Inherit');
  for (const kind of ['network', 'number', 'label', 'space']) {
    if (kind !== 'number') expect(sheet).toContain('ScopeChoices(kind="' + kind + '"');
    for (const value of ['inherit', 'muted', 'unmuted']) {
      expect(sheet).toContain('"' + value + '"');
      await answer('setScope', [kind, 'id', 'mute', value], {} as never, {} as never, native as never);
      expect(calls.pop()).toEqual({ op: 'scope', kind, id: 'id', field: 'mute', value });
    }
  }
});

test('channel posts omit the byline without hiding group members or changing sender identity', async () => {
  const contract = await Bun.file(import.meta.dir + '/app.contract').text();
  const expression = contract.match(/^fn preview\(r: Room\): string = (.+)$/m)![1];
  const preview = new Function('r', 'return ' + expression.replaceAll(' or ', ' || '));
  expect(preview({ lastSender: '', name: 'News', lastMessage: 'Post' })).toBe('Post');
  expect(preview({ lastSender: 'Sam', name: 'News', lastMessage: 'Post' })).toBe('Sam: Post');

  const post = { id: 'a', sender: '@whatsappbot:example.org', senderName: '', isOwn: false,
    time: 1, body: 'Post', video: {}, audio: {}, file: {}, reply: {}, readers: [] };
  const rows = (messages: typeof post[]) => threadOf({ messages, firstUnread: '', atStart: true, settling: false } as never,
    '!news:example.org', false, 'News', 0, 'whatsapp', true);
  expect(rows([post]).group).toBe(false);
  const mixed = rows([post, { ...post, id: 'b', sender: '@sid:example.org', senderName: 'Sid' }]);
  expect(mixed.group).toBe(true);
  expect(mixed.messages[0].sender).toBe(post.sender);
  expect(mixed.messages.map(m => m.showName)).toEqual([false, true]);
});

test('group mute reset requires confirmation and foreground retry skips hidden or signed-out sessions', async () => {
  const settings = await Bun.file(import.meta.dir + '/settings.contract').text();
  const app = await Bun.file(import.meta.dir + '/app.contract').text();
  const bridge = await Bun.file(import.meta.dir + '/modules/apple/Matrix.swift').text();
  expect(settings).toContain('press=askResetGroupMutes destructive=true');
  expect(settings).toContain('text "Reset Group Mutes"');
  expect(app).toContain('showModal("reset-group-mutes")');
  expect(app).toContain('press=confirmResetGroupMutes destructive=true commandfor="reset-group-mutes"');
  expect(app).toContain('send mutesReset = resetGroupMutes()');
  expect(bridge.split('case "resetGroupMutes":')[1].split('case "scope":')[0])
    .toMatch(/guard try sendsReadReceipts\(account\)[\s\S]*try await account.clearGroupMutes\(\)/);
  const calls: unknown[] = [];
  const native = { later: async (request: unknown) => { calls.push(request); } };
  const params = [{} as never, {} as never, native as never] as const;
  await answer('retryGroupMutes', ['', 'visible'], ...params);
  await answer('retryGroupMutes', ['user', 'hidden'], ...params);
  expect(calls).toEqual([]);
  await answer('retryGroupMutes', ['user', 'visible'], ...params);
  await answer('resetGroupMutes', [], ...params);
  expect(calls).toEqual([{ op: 'retryGroupMutes' }, { op: 'resetGroupMutes' }]);
});
