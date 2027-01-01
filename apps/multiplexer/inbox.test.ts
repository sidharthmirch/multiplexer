import { afterEach, beforeEach, expect, mock, test } from 'bun:test';
import { attr, content, contract, draw, paths, view } from './contract-harness.ts';
import { NativeState, onDevice } from './native-stand-in.ts';

mock.module('@exact/clipboard', () => ({ ClipboardItem: class {}, write: async () => {} }));
mock.module('@exact/notifications', () => ({
  clearAppBadge: async () => {}, closeNotification: async () => {}, notificationStatus: async () => ({}),
  setAppBadge: async () => {}, showNotification: async () => {},
}));
const app = await import('./app');
const answer = onDevice(app.answer);
const { threadOf } = app;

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
    { ...saved, rooms: [{ ...saved.rooms[0], numberHidden: undefined, mergeDefaultHidden: undefined }] },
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
  expect(requests).toBe(10);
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

// each call of a device's `realm` makes a fresh one, as Exact 3 may for every data call; native state is shared.
const device = (state = new NativeState()) => async () =>
  onDevice((await import(`./app.ts?realm=${crypto.randomUUID()}`)).answer as typeof answer, state);

test('fresh JS realms leave what is warm to native, and an empty list still stops the older one', async () => {
  const realm = device();
  const lists: string[][] = [];
  let finish!: () => void;
  const waiting = new Promise<void>(resolve => { finish = resolve; });
  const native = { available: true, later: async ({ op, roomIds }: { op: string; roomIds: string[] }) => {
    expect(op).toBe('warmThreads');
    lists.push(roomIds);
    if (lists.length === 1) { await waiting; throw new Error('offline'); }
    return { ok: true };
  } } as never;
  // no realm has asked who is signed in: only native knows.
  const warm = async (rooms: string[]) => (await realm())('warmThreads', [rooms], {} as never, {} as never, native);
  const first = warm(['a', 'b']);
  while (lists.length === 0) await Bun.sleep(0);
  expect(await warm(['b', 'a'])).toEqual({ ok: true });
  expect(await warm([])).toEqual({ ok: true });
  finish();
  expect(await first).toEqual({ ok: true });
  expect(lists).toEqual([['a', 'b'], ['b', 'a'], []]);
});

const row = (body: string) => ({ id: body, event: `$${body}`, senderName: 'First', body, time: 1,
  video: {}, audio: {}, file: {}, reply: {}, readers: [] });

test('fresh JS realms take a chat to its newest messages once a visit, and a preview keeps its place', async () => {
  const realm = device();
  const latest: string[] = [];
  let offline = true;
  const native = { available: true, watch: () => {}, call: () => ({ userId: 'owner', store: 'visits' }),
    later: async ({ op, roomId = '' }: { op: string; roomId?: string }) => {
      if (op === 'latest') { latest.push(roomId); if (offline) throw new Error('offline'); }
      if (op === 'messages') return { atStart: true, atEnd: false, settling: false, firstUnread: roomId, messages: [row(roomId)] };
      return { text: '' };
    } };
  const load = async (room: string, screen = 'thread') => (await realm())('loadMessages',
    [room, true, 'First', 0, 'matrix', screen], {} as never, {} as never, native as never);
  // an ask that failed leaves going to the newest messages to the next one.
  await expect(load('a')).rejects.toThrow('offline');
  offline = false;
  await load('a');
  expect(latest.splice(0)).toEqual(['a', 'a']);
  // the chat on screen pages through its history: another load keeps it there, and is no opening.
  expect((await load('a')).openAtUnread).toBe(false);
  await load('a', 'peek');
  expect(latest).toEqual([]);
  // another chat, and back: each is a new visit.
  expect((await load('b')).openAtUnread).toBe(true);
  expect((await load('a')).openAtUnread).toBe(true);
  await load('b', 'peek');
  expect(latest.splice(0)).toEqual(['b', 'a', 'b']);
  // a screen that closed opens anew.
  await load('');
  await load('a');
  expect(latest).toEqual(['a']);
});

test('an older load in another JS realm neither replaces the newest saved copy nor reads links for a closed chat', async () => {
  const realm = device();
  const saved: string[] = [], links: string[] = [];
  const held: (() => void)[] = [];
  const native = { available: true, watch: () => {}, call: () => ({ userId: 'owner', store: 'order' }),
    later: async ({ op, text = '' }: { op: string; text?: string }) => {
      if (op === 'saveSnapshot') saved.push(JSON.parse(text).messages[0].body);
      if (op === 'linkPreviews') { links.push(op); return { items: [] }; }
      if (op === 'messages') {
        const body = `https://example.com/${held.length}`;
        await new Promise<void>(resolve => { held.push(resolve); });
        return { atStart: true, settling: false, firstUnread: '', messages: [row(body)] };
      }
      return { text: '' };
    } };
  const params = [{} as never, {} as never, native as never] as const;
  const load = async (room: string) => {
    const screen = await realm();
    await screen('currentSession', [], ...params);
    const asked = held.length, answer = screen('loadMessages', [room, true, 'First', 0, 'matrix', 'thread'], ...params);
    if (room) while (held.length === asked) await Bun.sleep(0);
    return { answer };
  };
  const older = await load('a'), newer = await load('a');
  held[1]();
  await newer.answer;
  held[0]();
  await older.answer;
  expect(saved).toEqual(['https://example.com/1']);
  expect(links.splice(0)).toHaveLength(2);
  const left = await load('a');
  await (await load('')).answer;
  held[2]();
  await left.answer;
  expect(links).toEqual([]);
});

test('a chat warmed in one JS realm opens in another from its copy, without the native timeline', async () => {
  const disk = new Map<string, string>();
  const native = {
    available: true, watch: () => {}, call: () => ({ userId: 'owner', store: 'warm' }),
    later: async ({ op, roomId = '', roomIds = [] }: { op: string; roomId?: string; roomIds?: string[] }) => {
      // as ThreadWarming.swift: the first screens go to disk (scripts/thread-warming.test.ts).
      if (op === 'warmThreads') for (const id of roomIds) disk.set(id, JSON.stringify({
        atStart: true, atEnd: true, settling: false, firstUnread: '', messages: [{
          id: 'm', event: '$m', senderName: 'First', body: `hello ${id}`, time: 1, video: {}, audio: {}, file: {}, reply: {}, readers: [],
        }] }));
      if (op === 'readSnapshot') return { text: disk.get(roomId) ?? '' };
      // the live answer never comes: only the kept copy can answer.
      if (op === 'latest' || op === 'messages') return new Promise(() => {});
      return {};
    },
  };
  const params = [{} as never, {} as never, native as never] as const;
  const realm = device();
  const list = await realm(), screen = await realm();
  await list('warmThreads', [['a']], ...params);
  // this realm has not asked who is signed in: only native knows whose copies to show.
  const first = await screen('loadMessages', ['a', true, 'First', 0, 'matrix', 'thread'], ...params);
  expect(first.cached).toBe(true);
  expect(first.messages.map(m => m.body)).toEqual(['hello a']);
});

test('fresh JS realms show the saved inbox and chat once, then the live ones, and save those', async () => {
  const saved = (body: string) => JSON.stringify({ atStart: true, settling: false, firstUnread: '', messages: [{ ...row('older'), time: 0 }, row(body)] });
  const inbox = { owner: 'owner', filter: 'all', communities: [], pinned: [], networks: [], rooms: [
    { id: 'a', name: 'Saved', inboxHidden: false, numberHidden: false, mergeDefaultHidden: false, spaces: [], numberLabel: '', mergeRooms: [] }] };
  const disk = new Map([['', JSON.stringify(inbox)], ['a', saved('saved')]]);
  const early: unknown[] = [];
  let settling = true;
  const native = { available: true, watch: () => {}, call: () => ({ userId: 'owner', store: 'kept' }),
    later: async (ask: { op: string; store?: string; roomId?: string; text?: string; early?: boolean }) => {
      const { op, store, roomId = '', text = '' } = ask;
      if (op.endsWith('Snapshot')) expect(store).toBe('kept');
      if (op === 'readSnapshot') return { text: disk.get(roomId) ?? '' };
      if (op === 'saveSnapshot') disk.set(roomId, text);
      if (op === 'rooms') return { ...inbox, rooms: [{ ...inbox.rooms[0], name: 'Live' }], unread: 0, archiveUnread: 0, lowPriorityUnread: 0, reminders: 0 };
      if (op === 'messages') {
        early.push(ask.early);
        // the first live answer still fills: it holds the newest messages only.
        return { atStart: false, settling, firstUnread: '', messages: [row('saved'), row('live')] };
      }
      return {};
    } };
  const storage = { fs: { readFile: async () => new TextEncoder().encode('{}') } };
  // every call is a realm of its own, and none asks who is signed in.
  const realm = device();
  const rooms = async () => (await realm())('loadRoomsByRecency', ['owner', 'all'], {} as never, storage as never, native as never);
  const chat = async () => {
    const thread = await (await realm())('loadMessages', ['a', true, 'First', 0, 'matrix', 'thread'], {} as never, {} as never, native as never);
    return [thread.cached, ...thread.messages.map(m => m.body)];
  };
  expect(await rooms()).toMatchObject({ cached: true, rooms: [{ name: 'Saved' }] });
  expect(await rooms()).toMatchObject({ cached: false, rooms: [{ name: 'Live' }] });
  expect(JSON.parse(disk.get('')!).rooms[0].name).toBe('Live');
  expect(await chat()).toEqual([true, 'older', 'saved']);
  // the text already shown stays in front of an answer that still fills, as in one long realm.
  expect(await chat()).toEqual([false, 'older', 'saved', 'live']);
  expect(JSON.parse(disk.get('a')!).messages.map((m: { body: string }) => m.body)).toEqual(['older', 'saved', 'live']);
  settling = false;
  expect(await chat()).toEqual([false, 'saved', 'live']);
  expect(JSON.parse(disk.get('a')!).messages).toHaveLength(2);
  expect(early).toEqual([true, true]);
});

test.each([true, false])('relaunch opens on the last confirmed send from a filling page (overlap: %s)', async (overlaps) => {
  const history = { ...row('history'), time: 0 };
  const previous = row('previous');
  // A bridged message can share the preceding message's timestamp. The overlapping event gives its order.
  const sent = { ...row('confirmed send'), time: overlaps ? previous.time : previous.time + 1, isOwn: true, state: 'sent' };
  let disk = JSON.stringify({ atStart: true, settling: false, firstUnread: '', messages: [history, previous] });
  let liveRows = overlaps ? [previous, sent] : [sent];
  let liveRequests = 0;
  const native = {
    available: true, watch() {}, call: () => ({ userId: 'owner', store: 'restart' }),
    async later({ op, text }: { op: string; text: string }) {
      if (op === 'readSnapshot') return { text: disk };
      if (op === 'saveSnapshot') disk = text;
      if (op === 'messages') {
        liveRequests++;
        return { atStart: false, atEnd: true, settling: true, firstUnread: '', messages: liveRows };
      }
      return {};
    },
  };
  const chat = async (realm: ReturnType<typeof device>) => (await realm())('loadMessages',
    ['a', true, 'First', 0, 'matrix', 'thread'], {} as never, {} as never, native as never);
  const beforeRestart = device();
  expect((await chat(beforeRestart)).messages.at(-1)?.id).toBe(previous.event);
  expect((await chat(beforeRestart)).messages.at(-1)?.id).toBe(sent.event);
  // A partial timeline that has only filled older rows must not replace the newer disk copy.
  liveRows = [history, previous];
  await chat(beforeRestart);
  // Drop both JS and native visit state. The first answer must come from disk without any live request.
  const reopened = await chat(device());
  expect(reopened.cached).toBe(true);
  expect(reopened.messages.map(m => m.id)).toEqual([history.event, previous.event, sent.event]);
  expect(liveRequests).toBe(2);
});

test('a fresh JS realm drops an inbox or chat answer whose session ended meanwhile', async () => {
  for (const [op, source, args] of [['rooms', 'loadRoomsByRecency', ['owner', 'all']],
    ['messages', 'loadMessages', ['a', true, 'First', 0, 'matrix', 'thread']]] as const) {
    let store = 'first', finish!: (answer: unknown) => void, asked!: () => void;
    const pending = new Promise(resolve => { finish = resolve; }), started = new Promise<void>(resolve => { asked = resolve; });
    const writes: string[] = [];
    const native = { available: true, watch: () => {}, call: () => ({ userId: 'owner', store }),
      later: async (ask: { op: string }) => {
        if (ask.op === op) { asked(); return pending; }
        if (ask.op === 'saveSnapshot') writes.push(ask.op);
        return { text: '' };
      } };
    const late = (await device()())(source, args as never, {} as never, {} as never, native as never);
    await started;
    store = 'second';
    finish({ rooms: [], pinned: [], networks: [], communities: [], atStart: true, settling: false, firstUnread: '', messages: [row('late')] });
    await expect(late).rejects.toThrow('session changed');
    expect(writes).toEqual([]);
  }
});

test('only the device or a page without a module says who is signed in, never the build', async () => {
  // as at build: no module is linked, so Exact refuses the call and compiles no answer.
  const build = { available: false, call: () => { throw Object.assign(new Error('no module at build'), { code: 'bake' }); } };
  await expect((async () => answer('currentSession', [], {} as never, {} as never, build as never))()).rejects.toMatchObject({ code: 'bake' });
  const device = { available: true, call: () => ({ userId: '', store: '' }) };
  for (const signedOut of [device, null])
    expect(await answer('currentSession', [], {} as never, {} as never, signedOut as never)).toEqual({ userId: '', resolved: true });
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

test('only the inbox and requests watch room pictures', async () => {
  const watches: string[] = [];
  const native = {
    available: true, watch: (topic: string) => watches.push(topic), call: () => ({ revision: 1, delivery: 1, startup: true, rooms: [] }),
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

test('label loading carries settings on accounts without private labels', async () => {
  const rows = [{ kind: 'network', id: 'signal', icon: '', color: '', order: 'bq', hidden: true }];
  const native = { available: true, watch: () => {}, later: async () => ({ labels: [], rows }) } as never;
  expect(await answer('loadLabels', ['owner'], {} as never, {} as never, native)).toEqual({ owner: 'owner', labels: [], rows });
});

test('a label look write forwards the owner and only the fields selected in the picker', async () => {
  const requests: unknown[] = [];
  const native = { later: async (request: unknown) => { requests.push(request); return { ok: true, id: 'a', error: '' }; } } as never;
  const args = [{} as never, {} as never, native] as const;
  await answer('updateLabelLook', ['owner', 'a', 'star', null], ...args);
  await answer('updateLabelLook', ['owner', 'a', null, ''], ...args);
  expect(requests).toEqual([
    { op: 'label', action: 'look', owner: 'owner', id: 'a', icon: 'star' },
    { op: 'label', action: 'look', owner: 'owner', id: 'a', color: '' },
  ]);
});

test('row visibility forwards hide and show through the existing label bridge for each scope', async () => {
  const calls: unknown[] = [];
  const native = { async later(request: unknown) { calls.push(request); return { ok: true, id: 'row', error: '' }; } };
  const kinds = ['label', 'space', 'network'];
  for (const kind of kinds) for (const hidden of [true, false])
    await answer('updateRowVisibility', ['owner', kind, 'row', hidden], {} as never, {} as never, native as never);
  expect(calls).toEqual(kinds.flatMap(kind => [true, false].map(hidden =>
    ({ op: 'label', action: 'hide', owner: 'owner', kind, id: 'row', hidden }))));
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

// layout only, with no behaviour to run: without these a long-press wrapper shrinks its row in the filter sheet.
test('label, space and network popover wrappers stretch across the filter sheet', () => {
  const wrapper = view('sheet.contract', 'view contextPopover=');
  const app = contract();
  for (const kind of ['label', 'space', 'network'])
    expect(app.eval(attr(wrapper, 'contextPopover')!, { hasMenu: true, r: { kind, id: 'test' } })).toBe(`${kind}-menu-test`);
  expect(['display', 'flex-direction', 'flex', 'min-width'].map(name => attr(wrapper, name))).toEqual(['"flex"', '"column"', '1', '0']);
});

// structural: nothing here presses the button or lays the row out.
test('label, space and network rows have a secondary-colour options button for the same menu as a long press', () => {
  const row = view('sheet.contract', 'component FilterSheetRow');
  const found = paths(row, code => code.startsWith('button ') && code.includes('testId=`${r.kind}-menu-button-'));
  expect(found).toHaveLength(1);
  const above = found[0]!.slice(0, -1), button = found[0]!.at(-1)!;
  const condition = above.at(-1)!, line = above.at(-2)!;
  const [wrapper] = paths(line, code => code.startsWith('view contextPopover=')).map(path => path.at(-1)!);
  const app = contract();
  for (const kind of ['label', 'space', 'network']) {
    const locals = { hasMenu: true, r: { kind, id: 'trip', name: 'Trip' } };
    const value = (node: typeof button, name: string) => app.eval(attr(node, name)!, locals);
    expect(app.eval(condition.code.slice(3), locals)).toBe(true);
    expect(value(button, 'popovertarget')).toBe(`${kind}-menu-trip`);
    expect(value(wrapper!, 'contextPopover')).toBe(`${kind}-menu-trip`);
    expect(value(button, 'aria-label')).toBe('Options for Trip');
    expect(value(button, 'testId')).toBe(`${kind}-menu-button-trip`);
  }
  expect([attr(button, 'width'), attr(button, 'height')]).toEqual(['44', '44']);
  expect(button.children.map(n => n.code)).toEqual(['image "symbol:ellipsis" color="-exact-secondary-label" aria-hidden=true']);
  // beside the row, not inside its button or its long-press wrapper, so it never opens the label.
  expect(attr(button, 'press')).toBeUndefined();
  expect([line.code, line.children.indexOf(condition)]).toEqual(['row align-items="center"', 1]);
  expect(above.filter(n => /^(button|SheetRow|view contextPopover)\b/.test(n.code))).toEqual([]);
});

// Structural: where each control sits in the parsed view (nothing here lays the sheet out).
// Behavioural: what pressing it does, through the props the app hands the sheet.
test('the filter sheet footer keeps Settings and New Space outside the scroll', () => {
  const sheet = view('sheet.contract', 'component InboxSheet');
  const call = view('app.contract', 'InboxSheet(');
  const control = (testId: string) => {
    const found = paths(sheet, code => code.startsWith('button ') && code.includes(`testId="${testId}"`));
    expect(found).toHaveLength(1);
    const above = found[0]!.slice(0, -1);
    expect(above.filter(n => n.code.startsWith('scroll '))).toEqual([]);
    return { button: found[0]!.at(-1)!, footer: above.at(-1)! };
  };
  const settings = control('inboxes-settings'), space = control('inboxes-new-space');
  expect(settings.footer).toBe(space.footer);
  // the footer is the scroll's sibling, after it, and keeps its height while the list above it scrolls.
  const parts = paths(sheet, code => code === 'view')[0]!.at(-1)!.children;
  expect(parts.indexOf(settings.footer)).toBe(parts.findIndex(n => n.code.startsWith('scroll id="inboxes" ')) + 1);
  expect(attr(settings.footer, 'flex-shrink')).toBe('0');

  const press = ({ button }: ReturnType<typeof control>) => {
    const app = contract({ labelDraft: 'Old', labelEditing: 'old' });
    app.act('openInboxes');
    const handlers = Object.fromEntries(['openSettings', 'newSpace'].map(prop =>
      [prop, (...args: unknown[]) => app.act(attr(call, prop)!, ...args)]));
    app.press(attr(button, 'press')!, handlers);
    return app;
  };
  const toSettings = press(settings);
  expect((toSettings.read('nav') as { name: string }[]).map(e => e.name)).toEqual(['home', 'room', 'settings']);
  const toSpace = press(space);
  expect(toSpace.route()).toBe('labelEdit');
  expect([toSpace.read('labelDraft'), toSpace.read('labelEditing')]).toEqual(['', '']);
});

test('compact rules show Show in Inbox and three mute choices and send the selected field', async () => {
  const calls: unknown[] = [];
  const native = { async later(request: unknown) { calls.push(request); return { ok: true }; } };
  const app = contract();
  // the buttons drawn, each with what it sends when pressed and whether it shows as chosen.
  const choices = (menu: ReturnType<typeof view>, locals: Record<string, unknown>, chosenBy: string) => {
    const drawn = draw(menu, app.eval, locals);
    return drawn.filter(d => attr(d.node, 'press')?.startsWith('changeScope(')).map(d => {
      let sent: unknown[] = [];
      app.eval(attr(d.node, 'press')!, { ...d.locals, changeScope: (...args: unknown[]) => { sent = args; } });
      const under = draw(d.node, app.eval, d.locals);
      return {
        sent, chosen: app.eval(attr(d.node, chosenBy)!, d.locals),
        label: app.eval(content(under.find(u => u.node.code.startsWith('text '))!.node), d.locals),
        checked: under.some(u => u.node.code.startsWith('image "symbol:checkmark"')),
      };
    });
  };
  const mute = ['inherit', 'muted', 'unmuted'];
  const expected = (kind: string, id: string, chosen: string[], inbox = ['default', 'all', 'none', 'dms']) => [...inbox.map(m => ['inbox', m]), ...mute.map(m => ['mute', m])]
    .map(([field, mode]) => ({ sent: [kind, id, field, mode], chosen: chosen.includes(mode!) }));

  const rules = view('sheet.contract', 'list id="scope-rules"');
  expect(rules.children.map(section => [section.code, section.children[0]?.children[0]?.code])).toEqual([
    ['section', 'text "Show in Inbox"'], ['section', 'text "Mute"'],
  ]);
  for (const kind of ['space', 'network']) {
    const shown = choices(rules, { kind, scopeId: 'id', current: 'all', currentMute: 'muted', problem: '' }, 'aria-pressed');
    expect(shown.map(({ sent, chosen }) => ({ sent, chosen }))).toEqual(expected(kind, 'id', ['all', 'muted'], ['default', 'all', 'dms', 'none']));
    expect(shown.map(c => c.label)).toEqual(['Default', 'All', 'Only DMs', 'None', 'Default', 'On', 'Off']);
    expect(shown.map(c => c.checked)).toEqual(shown.map(c => c.chosen as boolean));
  }

  // a number's choices are a page in its name sheet, which draws the checkmarks itself.
  const number = paths(view('info.contract', 'component NumberNameSheet'), code => code.startsWith('list id="info-sheet"'))[0]!.at(-1)!;
  const shown = choices(number, { roomId: 'id', current: 'dms', currentMute: 'unmuted', refused: false, scopeProblem: '', hasCustomNumberName: false }, 'aria-pressed');
  expect(shown.map(({ sent, chosen }) => ({ sent, chosen }))).toEqual(expected('number', 'id', ['dms', 'unmuted']));
  expect(shown.map(c => c.checked)).toEqual(shown.map(c => c.chosen as boolean));
  expect(shown.map(c => c.label)).toEqual(['Default', 'All', 'None', 'Only DMs', 'Default', 'Mute', 'Unmute']);
  expect(paths(number, code => code.includes('popover'))).toEqual([]);

  for (const kind of ['network', 'number', 'label', 'space']) for (const value of mute) {
    app.act('changeScope', kind, 'id', 'mute', value);
    expect(app.sends.pop()).toEqual({ mutation: 'scopeChanged', source: 'setScope', args: [kind, 'id', 'mute', value, '', ''] });
    await answer('setScope', [kind, 'id', 'mute', value], {} as never, {} as never, native as never);
    expect(calls.pop()).toEqual({ op: 'scope', kind, id: 'id', field: 'mute', value });
  }
});

test('quick Unmute writes explicit off when clearing the scope would leave its chats muted', async () => {
  const label = { id: 'trip', rooms: ['chat'] };
  const room = { id: 'chat', network: 'signal', spaces: ['community'], mergeRooms: [] };
  const rule = (kind: string, id: string, mute: string) => ({ kind, id, mode: 'default', mute });
  const labelMute = rule('label', 'trip', 'muted');
  const networkMute = rule('network', 'signal', 'muted');
  const spaceMute = rule('space', 'community', 'muted');
  const unrelatedMute = rule('network', 'matrix', 'muted');
  const cases = [
    { kind: 'label', id: 'trip', overrides: [networkMute], caption: 'Unmute', value: 'off', wire: 'unmuted' },
    { kind: 'label', id: 'trip', overrides: [labelMute, networkMute], caption: 'Unmute', value: 'off', wire: 'unmuted' },
    { kind: 'space', id: 'community', overrides: [labelMute], caption: 'Unmute', value: 'off', wire: 'unmuted' },
    { kind: 'label', id: 'trip', overrides: [labelMute, unrelatedMute], caption: 'Unmute', value: 'inherit', wire: 'inherit' },
    { kind: 'label', id: 'trip', overrides: [labelMute, networkMute, { ...spaceMute, mute: 'unmuted' }], caption: 'Unmute', value: 'inherit', wire: 'inherit' },
    { kind: 'label', id: 'trip', overrides: [labelMute, networkMute, rule('number', 'chat', 'muted')], caption: 'Unmute', value: 'inherit', wire: 'inherit' },
    { kind: 'label', id: 'trip', overrides: [{ ...labelMute, mute: 'unmuted' }, networkMute], caption: 'Mute', value: 'muted', wire: 'muted' },
    { kind: 'network', id: 'signal', overrides: [networkMute, labelMute], caption: 'Unmute', value: 'inherit', wire: 'inherit' },
    { kind: 'network', id: 'signal', overrides: [], caption: 'Mute', value: 'muted', wire: 'muted' },
  ];
  const button = view('sheet.contract', 'button press=changeScope(kind, scopeId, "mute", muted');
  const sheet = view('sheet.contract', 'component InboxSheet');
  const muteChoice = view('sheet.contract', 'component ScopeMuteChoice');
  const muted = muteChoice.children.find(n => n.code.startsWith('derive muted = '))!.code.slice('derive muted = '.length);
  const app = contract(), calls: unknown[] = [];
  const native = { async later(request: unknown) { calls.push(request); return { ok: true }; } };
  for (const { kind, id, overrides, caption, value, wire } of cases) {
    const bound = paths(sheet, code => code.startsWith(`ScopeMuteChoice(kind="${kind}"`))[0]!.at(-1)!;
    const locals = { labels: [label], rooms: [room], overrides, l: label, c: { id }, n: { network: id } };
    const choice = {
      kind, scopeId: id,
      current: app.eval(attr(bound, 'current')!, locals),
      inheritsMute: app.eval(attr(bound, 'inheritsMute')!, locals),
    };
    const display = { ...choice, muted: app.eval(muted, choice) };
    expect(app.eval(content(button.children[0]!), display)).toBe(caption);
    app.press(attr(button, 'press')!, { ...display, changeScope: (...args: unknown[]) => app.act('changeScope', ...args) });
    const sent = app.sends.pop()!;
    expect(sent).toEqual({ mutation: 'scopeChanged', source: 'setScope', args: [kind, id, 'mute', value, '', ''] });
    await answer('setScope', [kind, id, 'mute', value], {} as never, {} as never, native as never);
    expect(calls.pop()).toEqual({ op: 'scope', kind, id, field: 'mute', value: wire });
  }
});

test('channel posts omit the byline without hiding group members or changing sender identity', async () => {
  const preview = contract().read('preview') as (room: object) => string;
  expect(preview({ lastSender: 'A:B', lastMessage: 'Post' })).toBe('A:\u200BB: Post');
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
  const menu = contract();
  const button = (file: string, testId: string) => paths(view(file, 'component '), code => code.includes(`testId="${testId}"`))[0]!.at(-1)!;
  const reset = button('settings.contract', 'reset-group-mutes');
  expect(content(draw(reset, menu.eval)[0]!.node)).toBe('"Reset Group Mutes"');
  expect(attr(view('app.contract', 'SettingsScreen('), 'askResetGroupMutes')).toBe('askResetGroupMutes');
  menu.act(attr(reset, 'press')!);
  expect(menu.calls).toContainEqual(['showModal', 'reset-group-mutes']);
  expect(menu.sends).toEqual([]);
  const confirm = paths(view('app.contract', 'dialog id="reset-group-mutes"'), code => code.includes('testId="reset-group-mutes-confirm"'))[0]!.at(-1)!;
  menu.act(attr(confirm, 'press')!);
  expect(menu.sends).toEqual([{ mutation: 'mutesReset', source: 'resetGroupMutes', args: [] }]);
  // source text: the native module's Swift cannot run here, and only test accounts may reset on the server.
  const bridge = await Bun.file(import.meta.dir + '/modules/apple/Matrix.swift').text();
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

const twoChats = () => {
  const room = (id: string) => ({ id, open: id, archived: false, muted: false });
  return contract({
    composer: { text: '', replyTo: '', attachments: [] }, composerReady: false,
    session: { userId: '@me' }, roomList: { rooms: [room('!a'), room('!b')] },
  });
};

test('a row action blocks opening and repeat swipes until it finishes, even if it fails', () => {
  const ui = twoChats();
  ui.act('swipeChat', '!a', 'archive');
  expect(ui.read('waitingRows')).toEqual(['!a']);
  const before = ui.read('nav');
  ui.act('openChat', '!a');
  expect(ui.read('nav')).toEqual(before);
  ui.act('openChat', '!b');
  expect(ui.read('nav')).not.toEqual(before);
  ui.act('swipeChat', '!a', 'archive');
  expect(ui.sends).toHaveLength(1);

  ui.fail('changedRow');
  expect(ui.read('waitingRows')).toEqual([]);
  ui.act('swipeChat', '!a', 'archive');
  expect(ui.sends).toHaveLength(2);
  ui.answer('changedRow', { ok: true, change: 'archive:!a' });
  ui.resource('roomList', { pending: false }); // the fresh list landed.
  ui.pass(10);
  expect(ui.read('waitingRows')).toEqual([]);
});

test('a second chat\'s action is sent while the first waits, and each row waits for its own', () => {
  const ui = twoChats();
  ui.act('swipeChat', '!a', 'archive');
  ui.act('aim', '!b');
  ui.act('changeAimed', 'delete');
  expect(ui.sends.map(s => s.args)).toEqual([['!a', 'archive', '@me'], ['!b', 'delete', '@me']]);
  expect(ui.read('waitingRows')).toEqual(['!a', '!b']);

  // the first is refused while the second is still on its way: only the first comes back.
  ui.answer('changedRow', { ok: false, change: 'archive:!a' });
  ui.resource('changedRow', { pending: true });
  expect(ui.read('waitingRows')).toEqual(['!b']);
  expect(ui.read('actionProblem')).toBe('Couldn’t Archive the Chat');
});

test('an archived row stays dimmed until the fresh list drops it, and no later refresh dims it again', () => {
  const ui = twoChats();
  const list = (archived: boolean, pending: boolean) => {
    ui.set({ roomList: { rooms: [{ id: '!a', open: '!a', archived, muted: false }, { id: '!b', open: '!b', archived: false, muted: false }] } });
    ui.resource('roomList', { pending });
  };
  for (const act of ['swipeChat', 'archiveOpen', 'changeChosen']) {
    if (act === 'swipeChat') ui.act(act, '!a', 'archive');
    else if (act === 'archiveOpen') { ui.set({ openChatId: '!a', openArchived: false }); ui.act(act); }
    else { ui.set({ openChatId: '' }); ui.act('startSelecting'); ui.act('toggleChosen', '!a'); ui.act(act, 'archive'); }
    expect(ui.read('waitingRows')).toEqual(['!a']);
    // saved; the list is asked again and still has the row.
    ui.resource('roomList', { pending: true });
    ui.answer(act === 'changeChosen' ? 'changedChats' : 'changedRow', { ok: true, change: 'archive:!a' });
    ui.pass(10);
    expect(ui.read('waitingRows')).toEqual(['!a']);
    list(true, false);
    ui.pass(10);
    expect(ui.read('waitingRows')).toEqual([]);
    // a new message brings the chat back.
    list(false, true);
    expect(ui.read('waitingRows')).toEqual([]);
    list(false, false);
  }
});

test('a delete from chat info is sent while the chat\'s archive waits, and once', () => {
  const ui = twoChats();
  ui.set({ openChatId: '!a', openArchived: false });
  ui.act('archiveOpen');
  ui.act('deleteOpen');
  expect(ui.sends.map(s => s.args)).toEqual([['!a', 'archive', '@me'], ['!a', 'delete', '@me']]);
  ui.act('deleteOpen');
  expect(ui.sends).toHaveLength(2);
  ui.answer('changedRow', { ok: true, change: 'archive:!a' });
  ui.resource('changedRow', { pending: true });
  expect(ui.read('waitingRows')).toEqual(['!a']);
  ui.answer('changedRow', { ok: false, change: 'delete:!a' });
  expect(ui.read('actionProblem')).toBe('Couldn’t Delete the Chat');
});

test('a mute the server does not answer holds up no archive', () => {
  const ui = twoChats();
  ui.act('swipeChat', '!a', 'mute');
  ui.act('swipeChat', '!b', 'archive');
  expect(ui.sends.map(s => s.mutation)).toEqual(['changedChat', 'changedRow']);
  expect(ui.read('waitingRows')).toEqual(['!b']);
});

test('an archive that fails after Sign Out dims and tells the next account nothing', () => {
  const ui = twoChats();
  ui.act('swipeChat', '!a', 'archive');
  ui.act('signOut');
  expect(ui.read('waitingRows')).toEqual([]);
  ui.answer('changedRow', { ok: false, change: 'archive:!a' });
  ui.pass(10);
  expect(ui.calls.filter(c => c[0] === 'showModal')).toEqual([]);
});

test('a change the list already shows leaves its row usable while the server saves it', () => {
  const ui = twoChats();
  ui.act('swipeChat', '!a', 'read');
  ui.act('swipeChat', '!b', 'archive');
  expect(ui.read('waitingRows')).toEqual(['!b']);
  const before = ui.read('nav');
  ui.act('openChat', '!a');
  expect(ui.read('nav')).not.toEqual(before);

  // archived in the list, its save still on its way: it can be opened, or unarchived again.
  const [a, b] = (ui.read('roomList') as { rooms: { id: string }[] }).rooms;
  ui.set({ roomList: { rooms: [a, { ...b, archived: true }] } });
  expect(ui.read('waitingRows')).toEqual([]);
  ui.act('swipeChat', '!b', 'unarchive');
  expect(ui.sends).toHaveLength(3);
  expect(ui.read('waitingRows')).toEqual(['!b']);
});

test('a refused chat change is an answer that names it', async () => {
  const native = (later: () => Promise<unknown>) => [{} as never, {} as never, { later } as never] as const;
  expect(await answer('changeChat', ['!a', 'archive'], ...native(async () => ({ ok: true }))))
    .toEqual({ ok: true, change: 'archive:!a' });
  expect(await answer('changeChat', ['!a', 'archive'], ...native(async () => { throw new Error('offline'); })))
    .toEqual({ ok: false, change: 'archive:!a' });
  // archive, unarchive and delete name the account that asked: one that waited through a sign-out is refused.
  const asked: unknown[] = [];
  expect(await answer('archiveChat', ['!a', 'delete', '@me'], {} as never, {} as never, { later: async (r: unknown) => { asked.push(r); } } as never))
    .toEqual({ ok: true, change: 'delete:!a' });
  expect(asked).toEqual([{ op: 'chat', roomId: '!a', action: 'delete', owner: '@me' }]);
});
