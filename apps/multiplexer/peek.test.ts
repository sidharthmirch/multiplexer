import { expect, mock, test } from 'bun:test';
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

test('app.contract gates peek on peeking and keeps aimed intact when chat-menu closes', async () => {
  const contract = await Bun.file(new URL('./app.contract', import.meta.url)).text();
  expect(contract).toContain('state peeking = false');
  expect(contract).toContain('derive peekRoom = peeking ? aimedOpen : ""');
  expect(contract).toContain('resource peek = loadMessages(peekRoom, (peeking ? aimedIsDirect : false), (peeking ? aimedRoomName : ""), time.utcOffset, (peeking ? aimedNetwork : "matrix"), "peek")');
  expect(contract).toContain('derive peekShown = peek.room == peekRoom and peekRoom != ""');
  expect(contract).toContain('task freshenPeek when peekShown and peek.cached key=peekRoom');
  expect(contract).toContain('column id="chat-menu" popover="auto" role="menu" toggle=chatMenuToggle');
  expect(contract).not.toMatch(/action chatMenuToggle[\s\S]{0,80}aimed = ""/);
  expect(contract).toMatch(/action signOut[\s\S]{0,160}aimed = ""\s+peeking = false\s+menuOpen = false/);
  expect(contract).toMatch(/action reloadPeek\s+if peekRoom != ""\s+refresh peek/);
});

// The contract's own actions and gate run here, so a change to them fails the test.
const contractLines = (await Bun.file(new URL('./app.contract', import.meta.url)).text()).split('\n');
const js = (e: string) => e.replace(/\band\b/g, '&&').replace(/\bor\b/g, '||').replace(/\bnot\s+/g, '!');
const only = (start: string) => {
  const at = contractLines.flatMap((line, i) => line.startsWith(`  ${start}`) ? [i] : []);
  if (at.length !== 1) throw new Error(`${start} is in app.contract ${at.length} times`);
  return at[0];
};
function body(action: string) {
  const out: string[] = [];
  for (let i = only(`action ${action}`) + 1; contractLines[i].startsWith('    '); i++) {
    const line = contractLines[i], code = line.trim();
    if (code.startsWith('//')) continue;
    if (code.startsWith('if ')) out.push(`if (${js(code.slice(3))}) {`);
    else out.push(`${js(code)};${line.startsWith('      ') ? ' }' : ''}`);
  }
  return out.join('\n');
}
type Peek = { aimed: string; peeking: boolean; menuOpen: boolean; selecting: boolean };
// As in Exact, an action reads the state from before it: its writes land when it ends.
const act = (s: Peek, action: string, arg?: unknown) => {
  const writes: Partial<Peek> = {};
  const during = new Proxy({ ...s }, { set: (_before, key, value) => Reflect.set(writes, key, value) });
  new Function('s', 'arg', `with (s) { const ${action === 'aim(' ? 'id' : 'e'} = arg; ${body(action)} }`)(during, arg);
  Object.assign(s, writes);
};
const settles = (s: Peek) => {
  const [, gate] = contractLines[only('task settlePeek')].match(/when (.*) key=aimed$/)!;
  return new Function('s', `with (s) { return ${js(gate)}; }`)(s) as boolean;
};
const peekState = (more: Partial<Peek> = {}): Peek => ({ aimed: '', peeking: false, menuOpen: false, selecting: false, ...more });

test('the preview outlasts its menu until it settles, and an open menu never loses it', () => {
  expect(contractLines[only('task settlePeek') + 1].trim()).toBe('after(1500, stopPeeking)');
  const s = peekState();
  act(s, 'aim(', '!roomA');
  expect(s).toMatchObject({ aimed: '!roomA', peeking: true, menuOpen: false });
  act(s, 'chatMenuToggle(', { newState: 'open' });
  expect(settles(s)).toBe(false);
  act(s, 'stopPeeking');
  expect(s).toMatchObject({ peeking: true, menuOpen: true });
  act(s, 'chatMenuToggle(', { newState: 'closed' });
  expect(s).toMatchObject({ aimed: '!roomA', peeking: true, menuOpen: false });
  expect(settles(s)).toBe(true);
  act(s, 'stopPeeking');
  expect(s).toMatchObject({ aimed: '!roomA', peeking: false });
  expect(settles(s)).toBe(false);
});

test('a press released before its menu opens settles, and a late menu brings the preview back', () => {
  const s = peekState();
  act(s, 'aim(', '!roomA');
  expect(settles(s)).toBe(true);
  act(s, 'stopPeeking');
  expect(s.peeking).toBe(false);
  act(s, 'chatMenuToggle(', { newState: 'open' });
  expect(s.peeking).toBe(true);
});

test('a long press while choosing chats loads no preview', () => {
  const s = peekState({ selecting: true });
  act(s, 'aim(', '!roomA');
  expect(s).toMatchObject({ aimed: '!roomA', peeking: false });
  expect(settles(s)).toBe(false);
});

test('opening a chat from its preview leaves the preview drawn while it grows into the chat', () => {
  expect(body('prepareNavigation')).not.toContain('peeking');
  expect(body('openChat(')).not.toContain('peeking');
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
