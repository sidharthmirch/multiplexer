import { expect, mock, test } from 'bun:test';
import { contract } from './contract-harness.ts';
import { onDevice } from './native-stand-in.ts';

mock.module('@exact/clipboard', () => ({ ClipboardItem: class {}, write: async () => {} }));
mock.module('@exact/notifications', () => ({
  clearAppBadge: async () => {}, closeNotification: async () => {}, notificationStatus: async () => ({}),
  setAppBadge: async () => {}, showNotification: async () => {},
}));
const app = await import('./app');
const answer = onDevice(app.answer);

type NativeCall = { op: string; roomId?: string; known?: string[] };
type ResourceState = {
  topics: Set<string>;
  args: [string, boolean, string, number, string, string];
  runs: number;
};

let nextStore = 0;

function makeHarness(messagesByRoom: Record<string, { body: string }[]>) {
  const store = `device-${++nextStore}`;
  const calls: NativeCall[] = [];
  const resources = new Map<string, ResourceState>();
  let pending: ((value: unknown) => void) | undefined;
  let holdMessages = false;
  const detached = new Set<string>();

  const makeNative = (slot: ResourceState) => ({
    available: true,
    call: (req: NativeCall) => {
      if (req.op === 'keptLinkPreviews') return { items: [] };
      return { userId: 'owner', store };
    },
    watch: (topic: string) => { slot.topics.add(topic); },
    later: async (req: NativeCall) => {
      calls.push(req);
      if (req.op === 'latest') detached.delete(req.roomId!);
      if (req.op === 'readSnapshot') return { text: '' };
      if (req.op === 'saveSnapshot') return { ok: true };
      if (req.op === 'linkPreviews') return { items: [] };
      if (req.op === 'messages') {
        if (holdMessages) {
          holdMessages = false;
          await new Promise((resolve) => { pending = resolve; });
        }
        const items = messagesByRoom[req.roomId ?? ''] ?? [];
        return {
          room: req.roomId, atEnd: !detached.has(req.roomId!), atStart: true, settling: false, firstUnread: '',
          messages: items.map((m, i) => ({
            id: `${req.roomId}-${i}`, senderName: 'Ana', body: m.body, time: 1000 + i,
            video: {}, audio: {}, file: {}, reply: {}, readers: [],
          })),
        };
      }
      return { ok: true };
    },
  });

  const run = async (screen: 'peek' | 'thread', args: [string, boolean, string, number, string, string]) => {
    const slot = resources.get(screen) ?? { topics: new Set<string>(), args, runs: 0 };
    // Exact replaces a resource's watched topics with the ones observed during this rerun.
    const nextTopics = new Set<string>();
    const nextSlot: ResourceState = { topics: nextTopics, args, runs: slot.runs + 1 };
    resources.set(screen, nextSlot);
    const result = await answer('loadMessages', args, {} as never, {} as never, makeNative(nextSlot) as never);
    return result;
  };

  const notify = async (topic: string) => {
    for (const [screen, slot] of resources) {
      if (slot.topics.has(topic)) {
        await run(screen as 'peek' | 'thread', slot.args);
      }
    }
  };

  const count = (op: string, roomId?: string) =>
    calls.filter((c) => c.op === op && (roomId === undefined || c.roomId === roomId)).length;

  const resetCounts = () => { calls.length = 0; };

  const initSession = async () => {
    const dummy: ResourceState = { topics: new Set(), args: ['', false, '', 0, 'matrix', 'peek'], runs: 0 };
    await answer('currentSession', [], {} as never, {} as never, makeNative(dummy) as never);
    calls.length = 0;
  };

  return {
    detached, calls, resources, run, notify, count, resetCounts, initSession,
    holdNextMessages: () => { holdMessages = true; },
    releaseMessages: () => { pending?.(undefined); pending = undefined; },
  };
}

const roomA: [string, boolean, string, number, string, string] = ['!roomA', true, 'Ana', 0, 'matrix', 'peek'];
const roomB: [string, boolean, string, number, string, string] = ['!roomB', true, 'Ben', 0, 'matrix', 'peek'];
const closedPeek: [string, boolean, string, number, string, string] = ['', false, '', 0, 'matrix', 'peek'];

test('closing the menu clears peek watches so room and link updates trigger zero refreshes', async () => {
  const h = makeHarness({
    '!roomA': [{ body: 'check https://example.com' }],
    '!roomB': [{ body: 'second room' }],
  });
  await h.initSession();

  // Open menu for room A: loads normally and watches only thread:!roomA; it draws no link cards.
  const openA = await h.run('peek', roomA);
  expect(openA.room).toBe('!roomA');
  expect(openA.messages).toHaveLength(1);
  expect([...h.resources.get('peek')!.topics]).toEqual(['thread:!roomA']);
  expect(h.count('messages', '!roomA')).toBe(1);
  expect(h.count('linkPreviews')).toBe(0);

  // While open, a room message update refreshes the preview normally.
  h.resetCounts();
  await h.notify('thread:!roomA');
  expect(h.count('messages', '!roomA')).toBe(1);
  expect(h.count('linkPreviews')).toBe(0);

  // Close menu (peeking = false -> peekRoom = ""): clears watches without any native request.
  h.resetCounts();
  const closed = await h.run('peek', closedPeek);
  expect(closed.room).toBe('');
  expect(closed.messages).toEqual([]);
  expect([...h.resources.get('peek')!.topics]).toEqual([]);
  expect(h.calls).toEqual([]);

  // Room and link updates while closed trigger zero refreshes.
  const runsBeforeClosedUpdates = h.resources.get('peek')!.runs;
  await h.notify('thread:!roomA');
  await h.notify('links');
  expect(h.resources.get('peek')!.runs).toBe(runsBeforeClosedUpdates);
  expect(h.count('messages')).toBe(0);
  expect(h.count('linkPreviews')).toBe(0);

  // Reopening the same chat hits the cached copy immediately, then refreshes live.
  h.resetCounts();
  const reopened = await h.run('peek', roomA);
  expect(reopened.cached).toBe(true);
  expect(reopened.messages).toHaveLength(1);
  expect([...h.resources.get('peek')!.topics]).toEqual(['thread:!roomA']);
  expect(h.count('messages', '!roomA')).toBe(0);
  const live = await h.run('peek', roomA);
  expect(live.cached).toBe(false);
  expect(h.count('messages', '!roomA')).toBe(1);

  // Switching to room B replaces the watched topic; room A updates do not refresh room B's preview.
  h.resetCounts();
  await h.run('peek', roomB);
  expect([...h.resources.get('peek')!.topics]).toEqual(['thread:!roomB']);
  h.resetCounts();
  await h.notify('thread:!roomA');
  expect(h.count('messages')).toBe(0);
});

test('closing peek leaves an open thread on the same room watching and skips stale link previews', async () => {
  const h = makeHarness({
    '!roomA': [{ body: 'see https://example.com' }],
  });
  await h.initSession();

  // Open room A in thread, then peek it too.
  await h.run('thread', ['!roomA', true, 'Ana', 0, 'matrix', 'thread']);
  expect([...h.resources.get('thread')!.topics]).toEqual(['thread:!roomA']);

  // First peek hits the cached copy immediately; refresh it for the live in-flight request.
  const cachedPeek = await h.run('peek', roomA);
  expect(cachedPeek.cached).toBe(true);
  h.holdNextMessages();
  h.resetCounts();
  const inFlightPeek = h.run('peek', roomA);
  // Close peek before the in-flight messages call resolves.
  await h.run('peek', closedPeek);
  expect([...h.resources.get('peek')!.topics]).toEqual([]);
  h.releaseMessages();
  await inFlightPeek;
  // Stale in-flight peek must not ask native for linkPreviews after closing.
  expect(h.count('linkPreviews')).toBe(0);

  // Nor may a thread that closed while its messages were in flight.
  h.holdNextMessages();
  const inFlightThread = h.run('thread', ['!roomA', true, 'Ana', 0, 'matrix', 'thread']);
  await h.run('thread', ['', false, '', 0, 'matrix', 'thread']);
  h.releaseMessages();
  await inFlightThread;
  expect(h.count('linkPreviews')).toBe(0);
  // The chat opens again, from its copy.
  await h.run('thread', ['!roomA', true, 'Ana', 0, 'matrix', 'thread']);

  // Thread still receives updates on room A; peek gets zero.
  h.resetCounts();
  const peekRuns = h.resources.get('peek')!.runs;
  await h.notify('thread:!roomA');
  expect(h.resources.get('peek')!.runs).toBe(peekRuns);
  expect(h.count('messages', '!roomA')).toBe(1);
});

test('the menu and the peek resource use the preview controls', async () => {
  const app = await Bun.file(new URL('./app.contract', import.meta.url)).text();
  expect(app).toContain('resource peek = loadMessages(peekRoom, (peeking ? aimedIsDirect : false), (peeking ? aimedRoomName : ""), time.utcOffset, (peeking ? aimedNetwork : "matrix"), "peek", (peeking ? aimedKind : ""))');
  expect(app).toContain('column id="chat-menu" popover="auto" role="menu" toggle=chatMenuToggle');
});

const preview = () => contract({ roomList: { rooms: [] }, composerReady: false, replying: false },
  { peek: { value: { room: '!roomA', cached: true } } }, ['menuOpen']);

test('only a matching cached preview refreshes and sign-out closes it', () => {
  const p = preview();
  expect(p.read('peeking')).toBe(false);
  p.act('reloadPeek');
  p.act('aim', '!other');
  p.pass(1);
  expect(p.refreshed).toEqual([]);
  p.resource('peek', { value: { room: '!roomA', cached: false } });
  p.act('aim', '!roomA');
  p.pass(1);
  expect(p.refreshed).toEqual([]);
  p.resource('peek', { value: { room: '!roomA', cached: true } });
  p.pass(1);
  expect(p.refreshed).toEqual(['peek']);
  p.act('chatMenuToggle', { newState: 'open' });
  p.act('signOut');
  expect([p.read('aimed'), p.read('peeking'), p.read('menuOpen')]).toEqual(['', false, false]);
});

test('the preview stays while the menu is open and for 1500 ms after closing', () => {
  const p = preview();
  p.act('aim', '!roomA');
  p.act('chatMenuToggle', { newState: 'open' });
  expect(p.read('menuOpen')).toBe(true);
  p.pass(1500);
  p.act('stopPeeking');
  expect(p.read('peekRoom')).toBe('!roomA');
  p.act('chatMenuToggle', { newState: 'closed' });
  p.pass(1499);
  expect(p.read('peekRoom')).toBe('!roomA');
  p.pass(1);
  expect(p.read('peekRoom')).toBe('');
  expect(p.read('aimed')).toBe('!roomA');
});

test('a short press settles, a late menu restores the preview and opening the chat keeps it drawn', () => {
  const p = preview();
  p.act('aim', '!roomA');
  expect(p.read('peekRoom')).toBe('!roomA');
  p.pass(1500);
  expect(p.read('peekRoom')).toBe('');
  p.act('chatMenuToggle', { newState: 'open' });
  expect(p.read('peekRoom')).toBe('!roomA');
  p.act('openChat', '!roomA');
  expect((p.read('nav') as unknown[]).at(-1)).toMatchObject({ name: 'room', params: ['!roomA'] });
  expect(p.read('peekRoom')).toBe('!roomA');
});

test('aiming at a second chat before the preview settles restarts its timer', () => {
  const p = preview();
  p.act('aim', '!roomA');
  p.pass(1000);
  p.act('aim', '!roomB');
  p.pass(1499);
  expect(p.read('peekRoom')).toBe('!roomB');
  p.pass(1);
  expect(p.read('peekRoom')).toBe('');
});

test('a second cached preview refreshes even when the first never stopped showing', () => {
  // the kept copy answers along with the room change, so peekShown stays true from one room to the next.
  const world = {
    roomList: { rooms: [] }, composerReady: false, replying: false,
    get peek(): { room: unknown; cached: boolean } { return { room: p.read('peekRoom'), cached: true }; },
  };
  const p = contract(world, {}, ['peek', 'menuOpen']);
  p.act('aim', '!roomA');
  p.pass(1);
  expect(p.refreshed).toEqual(['peek']);
  p.act('aim', '!roomB');
  p.pass(1);
  expect(p.refreshed).toEqual(['peek', 'peek']);
});

test('nothing is shown when nothing is aimed, though the empty answer matches the empty room', () => {
  const p = preview();
  p.resource('peek', { value: { room: '', cached: false } });
  expect(p.read('peekRoom')).toBe('');
  expect(p.read('peekShown')).toBe(false);
});

test('a long press while choosing chats loads no preview', () => {
  const p = preview();
  p.set({ selecting: true });
  p.act('aim', '!roomA');
  expect(p.read('aimed')).toBe('!roomA');
  expect(p.read('peekRoom')).toBe('');
});

test('reopening a detached thread or preview returns to live unless the reader is active', async () => {
  const h = makeHarness({ '!roomA': [{ body: 'newest' }] });
  await h.initSession();
  const thread: typeof roomA = [...roomA];
  thread[5] = 'thread';
  const close: typeof roomA = ['', false, '', 0, 'matrix', 'thread'];
  await h.run('thread', thread);
  h.detached.add(roomA[0]);
  expect((await h.run('thread', thread)).atEnd).toBe(false);
  await h.run('peek', roomA);
  expect(h.detached.has(roomA[0])).toBe(true);
  await h.run('peek', closedPeek);
  await h.run('thread', close);
  await h.run('thread', thread); // cached opening
  expect((await h.run('thread', thread)).atEnd).toBe(true);
  h.detached.add(roomA[0]);
  await h.run('thread', close);
  await h.run('peek', roomA);
  expect((await h.run('peek', roomA)).atEnd).toBe(true);
});
