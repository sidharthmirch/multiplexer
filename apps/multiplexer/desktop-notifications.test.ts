import { expect, mock, test } from 'bun:test';
import { desktopNotices, sendDesktopNotices, type DesktopNotification, type DesktopSeen, type DesktopNotificationRoom, type DesktopNotificationSnapshot } from './desktop-notifications.ts';

const now = 1_800_000_000_000;
const room = (changes: Partial<DesktopNotificationRoom> = {}): DesktopNotificationRoom => ({
  id: '!a:example.org', name: 'Alex', isDirect: true, lastMessage: 'old message',
  lastSender: 'Alex', lastIsOwn: false, lastTime: now - 1000, unread: 4,
  inboxHidden: false, listed: true, muted: false, mentions: 0, merge: '', open: '!a:example.org', mergeRooms: [], ...changes,
});
type Snapshot = DesktopNotificationSnapshot & { now: number };
const snapshot = (rooms: DesktopNotificationRoom[], changes: Partial<Snapshot> = {}): Snapshot => ({
  userId: '@me:example.org', rooms, openRoom: '', foreground: true, visible: true,
  notificationsEnabled: true, permissionGranted: true, now, ...changes,
});
const incoming = (changes: Partial<DesktopNotificationRoom> = {}) => room({ lastTime: now + 100, lastMessage: 'hello', ...changes });
// stands in for DesktopNotices.swift, which scripts/desktop-notices.test.ts runs.
const nativeMarks = () => {
  let user = '', settings = '', revision = 0, delivery = 0, started = 0;
  const marks = new Map<string, { time: number; mentions: number }>();
  return {
    begin(userId: string, enabled: boolean, granted: boolean) {
      revision++;
      const next = JSON.stringify([userId, enabled, granted]);
      if (next !== settings) { settings = next; delivery++; }
      if (!userId) { user = ''; marks.clear(); }
      return this.current();
    },
    current: () => ({ revision, delivery }),
    see(userId: string, now: number, rooms: { id: string; time: number; mentions: number }[]): DesktopSeen {
      const startup = userId !== user;
      if (startup) { user = userId; started = now; marks.clear(); }
      return { startup, rooms: rooms.map((r) => {
        const previous = marks.get(r.id) ?? { time: 0, mentions: 0 };
        marks.set(r.id, { time: Math.max(previous.time, r.time), mentions: r.mentions });
        return { time: Math.max(started, previous.time), mentions: previous.mentions };
      }) };
    },
  };
};
class Policy {
  private marks = nativeMarks();
  update(s: Snapshot): DesktopNotification[] {
    this.marks.begin(s.userId, s.notificationsEnabled, s.permissionGranted);
    if (!s.userId) return [];
    return desktopNotices(s, this.marks.see(s.userId, s.now, s.rooms.map((r) => ({ id: r.id, time: r.lastTime, mentions: r.mentions }))));
  }
}
const baseline = (rooms = [room()]) => {
  const policy = new Policy();
  expect(policy.update(snapshot(rooms))).toEqual([]);
  return policy;
};

test('startup establishes a silent baseline, even with unread mentions', () => {
  const policy = baseline([incoming({ mentions: 2, muted: true })]);
  expect(policy.update(snapshot([incoming({ mentions: 2, muted: true })]))).toEqual([]);
});

test('an empty startup followed by history stays silent; a newly observed live room notifies', () => {
  const policy = baseline([]);
  expect(policy.update(snapshot([room()]))).toEqual([]);
  expect(policy.update(snapshot([room(), incoming({ id: '!new', open: '!new' })]))).toEqual([
    { title: 'Alex', body: 'hello', tag: 'chat:@me:example.org:!new', data: '!new' },
  ]);
});

test('new incoming direct and group previews produce click-ready options regardless of filters', () => {
  const policy = baseline([room(), room({ id: '!group', open: '!group' })]);
  expect(policy.update(snapshot([
    incoming({ listed: false }),
    incoming({ id: '!group', open: '!group', name: 'Team', isDirect: false, lastSender: 'Sam' }),
  ]))).toEqual([
    { title: 'Alex', body: 'hello', tag: 'chat:@me:example.org:!a:example.org', data: '!a:example.org' },
    { title: 'Team', body: 'Sam: hello', tag: 'chat:@me:example.org:!group', data: '!group' },
  ]);
});

test('repeated snapshots, unread counts, read receipts and preview edits do not repeat a message', () => {
  const policy = baseline();
  expect(policy.update(snapshot([incoming()]))).toHaveLength(1);
  expect(policy.update(snapshot([incoming()]))).toEqual([]);
  expect(policy.update(snapshot([incoming({ unread: 0, mentions: 1 })]))).toEqual([]);
  expect(policy.update(snapshot([incoming({ lastMessage: 'edited', lastSender: 'new name', unread: 9 })]))).toEqual([]);
  expect(policy.update(snapshot([incoming({ lastTime: now + 200 })]))).toHaveLength(1);
});

test('outgoing messages advance the baseline and cannot replay as incoming', () => {
  const policy = baseline();
  expect(policy.update(snapshot([incoming({ lastIsOwn: true })]))).toEqual([]);
  expect(policy.update(snapshot([incoming()]))).toEqual([]);
  expect(policy.update(snapshot([incoming({ lastTime: now + 200 })]))).toHaveLength(1);
});

for (const suppression of [
  { openRoom: '!a:example.org' },
  { notificationsEnabled: false },
  { permissionGranted: false },
]) {
  test(`suppression consumes the message without replay: ${JSON.stringify(suppression)}`, () => {
    const policy = baseline();
    expect(policy.update(snapshot([incoming()], suppression))).toEqual([]);
    expect(policy.update(snapshot([incoming()]))).toEqual([]);
    expect(policy.update(snapshot([incoming({ lastTime: now + 200 })]))).toHaveLength(1);
  });
}

test('the selected room notifies when the app is backgrounded or its window is hidden', () => {
  for (const state of [{ foreground: false }, { visible: false }]) {
    const policy = baseline();
    expect(policy.update(snapshot([incoming()], { openRoom: '!a:example.org', ...state }))).toHaveLength(1);
  }
});

test('a muted room requires a new mention increase, not an existing unread mention', () => {
  const policy = baseline([room({ muted: true, mentions: 2 })]);
  expect(policy.update(snapshot([incoming({ muted: true, mentions: 2 })]))).toEqual([]);
  expect(policy.update(snapshot([incoming({ muted: true, mentions: 3, lastTime: now + 200 })]))).toHaveLength(1);
  expect(policy.update(snapshot([incoming({ muted: true, mentions: 3, lastTime: now + 300 })]))).toEqual([]);
  expect(policy.update(snapshot([incoming({ lastTime: now + 300 })]))).toEqual([]);
});

test('mention reset allows a later new mention, while initial historical mentions stay silent', () => {
  const policy = baseline([room({ muted: true, mentions: 3 })]);
  expect(policy.update(snapshot([room({ muted: true, mentions: 0 })]))).toEqual([]);
  expect(policy.update(snapshot([incoming({ muted: true, mentions: 1 })]))).toHaveLength(1);
});

test('merged children stay silent and merged rows route to a real room', () => {
  const child = room({ merge: 'pair', listed: false });
  const merged = room({ id: 'merge:pair', name: 'Both networks', merge: 'pair', mergeRooms: [{ id: child.id, network: 'matrix', numberLabel: '' }] });
  const policy = baseline([child, merged]);
  const updated = [incoming({ ...child, lastTime: now + 100 }), incoming({ ...merged, lastTime: now + 100 })];
  expect(policy.update(snapshot(updated))).toEqual([
    { title: 'Both networks', body: 'old message', tag: 'chat:@me:example.org:merge:pair', data: child.id },
  ]);
  expect(policy.update(snapshot([incoming({ lastTime: now + 100 })]))).toEqual([]);
});

test('selecting any member of a merge suppresses its row while foregrounded', () => {
  const merged = room({ id: 'merge:pair', merge: 'pair', open: '!b', mergeRooms: [{ id: '!a', network: 'matrix', numberLabel: '' }, { id: '!b', network: 'signal', numberLabel: '' }] });
  for (const openRoom of ['!a', '!b', 'merge:pair']) {
    const child = room({ id: '!a', open: '!a', merge: 'pair' });
    const policy = baseline([child, merged]);
    const changed = [{ ...child, lastTime: now + 100 }, { ...merged, lastTime: now + 100 }];
    expect(policy.update(snapshot(changed, { openRoom }))).toEqual([]);
    expect(policy.update(snapshot(changed))).toEqual([]);
  }
});

test('merged membership suppresses children even when their merge field is empty', () => {
  const child = room();
  const merged = room({ id: 'merge:pair', merge: 'pair', mergeRooms: [{ id: child.id, network: 'matrix', numberLabel: '' }] });
  const policy = baseline([child, merged]);
  const notices = policy.update(snapshot([
    { ...child, lastTime: now + 100 }, { ...merged, lastTime: now + 100 },
  ]));
  expect(notices).toHaveLength(1);
  expect(notices[0]?.tag).toBe('chat:@me:example.org:merge:pair');
});

test('an account switch and signout reset all baselines without startup notifications', () => {
  const policy = baseline();
  expect(policy.update(snapshot([incoming()]))).toHaveLength(1);
  expect(policy.update(snapshot([incoming()], { userId: '@other:example.org' }))).toEqual([]);
  expect(policy.update(snapshot([incoming({ lastTime: now + 200 })], { userId: '@other:example.org' }))[0]?.tag)
    .toBe('chat:@other:example.org:!a:example.org');
  expect(policy.update(snapshot([incoming()], { userId: '' }))).toEqual([]);
  expect(policy.update(snapshot([incoming()]))).toEqual([]);
  expect(policy.update(snapshot([incoming({ lastTime: now + 200 })]))).toHaveLength(1);
});

test('disappearing or regressing rooms cannot replay an already observed timestamp', () => {
  const policy = baseline();
  expect(policy.update(snapshot([incoming()]))).toHaveLength(1);
  expect(policy.update(snapshot([]))).toEqual([]);
  expect(policy.update(snapshot([room()]))).toEqual([]);
  expect(policy.update(snapshot([incoming()]))).toEqual([]);
});

test('timestamp collisions are deliberately suppressed without an event id', () => {
  const policy = baseline();
  expect(policy.update(snapshot([incoming()]))).toHaveLength(1);
  expect(policy.update(snapshot([incoming({ lastMessage: 'another message in the same millisecond' })]))).toEqual([]);
});

test('a newly observed message already read on another device stays silent', () => {
  const policy = baseline();
  expect(policy.update(snapshot([incoming({ unread: 0, mentions: 0 })]))).toEqual([]);
});


test('merged notification eligibility respects the originating room mute and read state', () => {
  const child = room({ merge: 'pair', muted: true });
  const other = room({ id: '!b', open: '!b', merge: 'pair' });
  const merged = room({ id: 'merge:pair', merge: 'pair', muted: false,
    mergeRooms: [{ id: child.id, network: 'matrix', numberLabel: '' }, { id: other.id, network: 'signal', numberLabel: '' }] });
  const policy = baseline([child, other, merged]);
  expect(policy.update(snapshot([{ ...child, lastTime: now + 100 }, other, { ...merged, lastTime: now + 100 }]))).toEqual([]);
  expect(policy.update(snapshot([{ ...child, lastTime: now + 200, mentions: 1 }, other,
    { ...merged, lastTime: now + 200, mentions: 1 }]))).toHaveLength(1);
  expect(policy.update(snapshot([{ ...child, lastTime: now + 300, muted: false, unread: 0, mentions: 0 }, other,
    { ...merged, lastTime: now + 300 }]))).toEqual([]);
});

// updateDesktop as the app asks it, each ask in a JS realm of its own over one native module.
const shown: { data: string }[] = [], badges: number[] = [];
let onShow = async () => {};
mock.module('@exact/clipboard', () => ({ ClipboardItem: class {}, write: async () => {} }));
mock.module('@exact/notifications', () => ({
  clearAppBadge: async () => { badges.push(0); }, closeNotification: async () => {}, notificationStatus: async () => ({}),
  setAppBadge: async ({ contents }: { contents: number }) => { badges.push(contents); },
  showNotification: async (notice: { data: string }) => { shown.push(notice); await onShow(); },
}));
const mac = () => {
  shown.length = badges.length = 0;
  onShow = async () => {};
  const marks = nativeMarks();
  const app = { rooms: [room()], reads: 0, read: async (rooms: DesktopNotificationRoom[]) => rooms };
  const native = {
    available: true, watch: () => {},
    call: (r: { op: string; userId: string; enabled: boolean; granted: boolean; now: number; rooms: { id: string; time: number; mentions: number }[] }) =>
      r.op === 'desktopBegin' ? marks.begin(r.userId, r.enabled, r.granted)
        : r.op === 'desktopSeen' ? marks.see(r.userId, r.now, r.rooms) : marks.current(),
    later: async () => { app.reads++; return { rooms: await app.read(app.rooms), unread: 4, active: true, visible: true, now }; },
  };
  const ask = async (userId = '@me', enabled = true, permission = 'granted') => {
    const { answer } = await import(`./app.ts?realm=${crypto.randomUUID()}`) as typeof import('./app.ts');
    return answer('updateDesktop', [userId, true, permission, enabled, '', 'visible'], {} as never, {} as never, native as never);
  };
  return Object.assign(app, { ask });
};

test('fresh JS realms notify of a new message once, and never of what was there at startup', async () => {
  const app = mac();
  expect(await app.ask()).toEqual({ unread: 4, notified: 0 });
  app.rooms = [incoming()];
  expect(await app.ask()).toEqual({ unread: 4, notified: 1 });
  expect(await app.ask()).toEqual({ unread: 4, notified: 0 });
  expect(shown).toHaveLength(1);
  // signing out forgets the account: the next sign-in is a silent start again.
  expect(await app.ask('')).toEqual({ unread: 0, notified: 0 });
  expect(badges.at(-1)).toBe(0);
  app.rooms = [incoming({ lastTime: now + 900 })];
  expect((await app.ask()).notified).toBe(0);
});

test('an ask that a newer realm overtook leaves its messages and the badge to the newer', async () => {
  const app = mac();
  await app.ask();
  let finish!: () => void;
  const waiting = new Promise<void>((resolve) => { finish = resolve; });
  app.rooms = [incoming()];
  app.reads = 0;
  app.read = async (rooms) => { await waiting; return rooms; };
  const older = app.ask();
  while (app.reads === 0) await Bun.sleep(0);
  app.read = async (rooms) => rooms;
  const newer = await app.ask();
  finish();
  expect(newer.notified).toBe(1);
  expect(await older).toEqual({ unread: 0, notified: 0 });
  expect(badges).toEqual([4, 4]);
});

test('an ordinary refresh cannot abandon an in-flight batch', async () => {
  const app = mac();
  await app.ask();
  app.rooms = [incoming(), incoming({ id: '!b', open: '!b' })];
  onShow = async () => { onShow = async () => {}; await app.ask(); };
  expect((await app.ask()).notified).toBe(2);
  expect(shown.map((n) => n.data)).toEqual(['!a:example.org', '!b']);
});

for (const change of [['@other'], ['@me', false], ['@me', true, 'denied'], ['']] as [string, boolean?, string?][]) {
  test(`account or permission changes in another realm cancel pending deliveries: ${JSON.stringify(change)}`, async () => {
    const app = mac();
    await app.ask();
    app.rooms = [incoming(), incoming({ id: '!b', open: '!b' })];
    onShow = async () => { await app.ask(...change); };
    expect((await app.ask()).notified).toBe(1);
    expect(shown).toHaveLength(1);
  });
}

test('one notification that fails does not stop the next', async () => {
  const notices = ['a', 'b'].map((data) => ({ title: '', body: '', tag: '', data }));
  expect(await sendDesktopNotices(notices, () => true, async ({ data }) => { if (data === 'a') throw new Error('refused'); })).toBe(1);
});

test('channel notifications have no sender prefix or dangling colon', () => {
  expect(baseline().update(snapshot([incoming({ name: 'News', isDirect: false, lastSender: '' })]))[0])
    .toMatchObject({ title: 'News', body: 'hello' });
});
