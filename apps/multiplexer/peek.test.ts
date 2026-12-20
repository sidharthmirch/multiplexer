import { expect, mock, test } from 'bun:test';

mock.module('@exact/clipboard', () => ({ ClipboardItem: class {}, write: async () => {} }));
mock.module('@exact/notifications', () => ({
  clearAppBadge: async () => {}, closeNotification: async () => {}, notificationStatus: async () => ({}),
  setAppBadge: async () => {}, showNotification: async () => {},
}));
const { answer } = await import('./app');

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

  const makeNative = (slot: ResourceState) => ({
    available: true,
    call: (req: NativeCall) => {
      if (req.op === 'keptLinkPreviews') return { items: [] };
      return { userId: 'owner', store };
    },
    watch: (topic: string) => { slot.topics.add(topic); },
    later: async (req: NativeCall) => {
      calls.push(req);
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
          room: req.roomId, atStart: true, settling: false, firstUnread: '',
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
    calls, resources, run, notify, count, resetCounts, initSession,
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

  // Open menu for room A: loads normally and watches thread:!roomA and links.
  const openA = await h.run('peek', roomA);
  expect(openA.room).toBe('!roomA');
  expect(openA.messages).toHaveLength(1);
  expect([...h.resources.get('peek')!.topics].sort()).toEqual(['links', 'thread:!roomA']);
  expect(h.count('messages', '!roomA')).toBe(1);
  expect(h.count('linkPreviews')).toBe(1);

  // While open, a room message update refreshes the preview normally.
  h.resetCounts();
  await h.notify('thread:!roomA');
  expect(h.count('messages', '!roomA')).toBe(1);
  expect(h.count('linkPreviews')).toBe(1);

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
  expect([...h.resources.get('thread')!.topics].sort()).toEqual(['links', 'thread:!roomA']);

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

  // Thread still receives updates on room A; peek gets zero.
  h.resetCounts();
  const peekRuns = h.resources.get('peek')!.runs;
  await h.notify('thread:!roomA');
  expect(h.resources.get('peek')!.runs).toBe(peekRuns);
  expect(h.count('messages', '!roomA')).toBe(1);
});

test('app.contract gates peek on peeking and keeps aimed intact when chat-menu closes', async () => {
  const contract = await Bun.file('app.contract').text();
  expect(contract).toContain('state peeking = false');
  expect(contract).toContain('derive peekRoom = peeking ? aimedOpen : ""');
  expect(contract).toContain('resource peek = loadMessages(peekRoom, (peeking ? aimedIsDirect : false), (peeking ? aimedRoomName : ""), time.utcOffset, (peeking ? aimedNetwork : "matrix"), "peek")');
  expect(contract).toContain('derive peekShown = peek.room == peekRoom and peekRoom != ""');
  expect(contract).toContain('task freshenPeek when peekShown and peek.cached key=peekRoom');
  expect(contract).toContain('column id="chat-menu" popover="auto" role="menu" toggle=chatMenuToggle');
  expect(contract).toMatch(/action chatMenuToggle\(e: ToggleEvent\)\s+peeking = e\.newState == "open"/);
  expect(contract).not.toMatch(/action chatMenuToggle[\s\S]{0,80}aimed = ""/);
  expect(contract).toMatch(/action signOut[\s\S]{0,160}aimed = ""\s+peeking = false/);
  expect(contract).toMatch(/action reloadPeek\s+if peekRoom != ""\s+refresh peek/);
});
