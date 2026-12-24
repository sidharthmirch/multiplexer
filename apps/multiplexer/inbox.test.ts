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
        return { rooms: [{ id: 'chat', numberLabel: 'Work', hasCustomNumberName: true, inboxHidden: false, mergeRooms: [], name: 'Device Contact', roomName: 'Device Contact', nameBeforeContacts: 'First Last', lastMessage: 'hello' }], pinned: ['chat'], networks: [],
          inboxOverrides: [{ kind: 'number', id: 'chat', mode: 'default', mute: 'unmuted' }],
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
  const fresh = await inbox();
  expect(fresh.rooms[0].name).toBe('Device Contact');
  expect(fresh.inboxOverrides).toEqual([{ kind: 'number', id: 'chat', mode: 'default', mute: 'unmuted' }]);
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
  expect(first.pinned[0].numberLabel).toBe('Work');
  expect(disk.get('')).not.toContain('receiver');
  expect(first.rooms[0].lastMessage).toBe('hello');
  expect(first.cached).toBe(true);
  expect(first.inboxOverrides).toEqual(fresh.inboxOverrides);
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
  // Older snapshots still warm the inbox while the live room data loads.
  await answer('signOut', [], ...params);
  disk.set('', JSON.stringify({
    ...saved,
    rooms: [{ ...saved.rooms[0], hasCustomNumberName: undefined }],
    inboxOverrides: [{ kind: 'number', id: 'chat', mode: 'none' }],
  }));
  await answer('currentSession', [], ...params);
  const legacy = await inbox();
  expect(legacy.cached).toBe(true);
  expect(legacy.rooms[0].numberLabel).toBe('Work');
  expect(legacy.rooms[0].hasCustomNumberName).toBe(false);
  expect(legacy.inboxOverrides).toEqual([{ kind: 'number', id: 'chat', mode: 'none', mute: 'inherit' }]);
  expect(requests).toBe(2);
  for (const stale of [{ ...saved, rooms: [{ ...saved.rooms[0], inboxHidden: undefined }] },
    { ...saved, rooms: [{ ...saved.rooms[0], numberLabel: undefined }] },
    { ...saved, rooms: [{ ...saved.rooms[0], mergeRooms: [{ id: 'child', network: 'whatsapp' }] }] }]) {
    await answer('signOut', [], ...params);
    disk.set('', JSON.stringify(stale));
    await answer('currentSession', [], ...params);
    expect((await inbox()).cached).toBe(false);
  }
  await answer('signOut', [], ...params);
  disk.set('', JSON.stringify(saved));
  await answer('currentSession', [], ...params);
  expect((await inbox('unread')).cached).toBe(false);
  expect(requests).toBe(6);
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
    if (request.op === 'rooms') return { rooms: [{ id: 'chat', name: 'Chat', inboxHidden: true }], pinned: [], networks: [], communities: [] };
    calls.push(request);
    return { ok: true };
  } };
  const params = [{} as never, {} as never, native as never] as const;
  await answer('setScope', ['number', 'chat', 'inbox', 'none'], ...params);
  expect(calls).toEqual([{ op: 'scope', kind: 'number', id: 'chat', field: 'inbox', value: 'none' }]);
  expect((await answer('loadRoomsByRecency', ['owner', 'all'], ...params)).rooms[0].inboxHidden).toBe(true);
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
  expect(number).toContain('testId=`number-mute-${mode}`');
  expect(number).toMatch(/if mode == currentMute\s+image "symbol:checkmark"/);
  expect(number.match(/image "symbol:checkmark"/g)).toHaveLength(2);
  expect(number).not.toContain('Inherit');
  expect(app).toContain('currentMute=scopeMute(roomList.inboxOverrides, "number", openRoom)');
  expect(sheet).toMatch(/shape InboxOverride\s+kind: string\s+id: string\s+mode: string\s+mute: string/);
  expect(sheet).toMatch(/fn scopeMute[^\n]+o\.kind == kind and o\.id == id[^\n]+case some\(o\) => o\.mute, case none => "inherit"/);
  for (const [kind, id] of Object.entries({ network: 'n.network', label: 'l.id', space: 'c.id' })) {
    expect(sheet).toContain(`currentMute=scopeMute(overrides, "${kind}", ${id})`);
  }
  for (const kind of ['network', 'number', 'label', 'space']) {
    for (const value of ['inherit', 'muted', 'unmuted']) {
      expect(sheet).toContain('"' + value + '"');
      await answer('setScope', [kind, 'id', 'mute', value], {} as never, {} as never, native as never);
      expect(calls.pop()).toEqual({ op: 'scope', kind, id: 'id', field: 'mute', value });
    }
  }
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
  expect(bridge.split('case "clearGroupMutes", "resetGroupMutes":')[1].split('case "scope":')[0])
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
