import { expect, mock, test } from 'bun:test';
import { attr, content, contract, draw, paths, view } from './contract-harness.ts';
import { onDevice } from './native-stand-in.ts';

mock.module('@exact/clipboard', () => ({ ClipboardItem: class {}, write: async () => {} }));
mock.module('@exact/notifications', () => ({
  clearAppBadge: async () => {}, closeNotification: async () => {}, notificationStatus: async () => ({}),
  setAppBadge: async () => {}, showNotification: async () => {},
}));

const app = await import('./app');
const answer = onDevice(app.answer);

const page = (thread: object, state = {}) => contract({
  thread, liveChat: true, roomVisit: 'v1/!room', openRoom: '!room', placeUnread: false, replying: false,
  firstKey: '', lastRow: 'last', olderRetry: false, threadShown: true, ...state,
});

test('both live and detached pages can load history until the start', () => {
  for (const atEnd of [true, false]) {
    expect(page({ atStart: false, atEnd, settling: false }).read('canLoadOlder')).toBe(true);
    expect(page({ atStart: true, atEnd, settling: false }).read('canLoadOlder')).toBe(false);
  }
});

test('the line above the loaded messages counts no hidden ones, and a detached page offers the way to the end', () => {
  const line = paths(view('details.contract', 'component OlderLine'), code => code === 'view')[0]!.at(-1)!;
  const app = contract();
  const texts = (atStart: boolean, failed: boolean) => draw(line, app.eval, { atStart, failed })
    .filter(d => d.node.code.startsWith('text ')).map(d => app.eval(content(d.node)));
  expect(texts(true, false)).toEqual(['Start of the chat']);
  expect(texts(false, true)).toEqual(['Couldn’t load older messages.', 'Retry']);
  // loading: the start line only holds the spinner's height, unseen.
  expect(texts(false, false)).toEqual(['Start of the chat']);

  const jump = view('app.contract', 'if (away or not thread.atEnd)');
  expect(paths(jump, code => code.startsWith('JumpButton(')).map(p => attr(p.at(-1)!, 'press'))).toEqual(['jumpToEnd']);
  const offered = (away: boolean, atEnd: boolean) => app.eval(jump.code.slice(3),
    { away, thread: { atEnd, messages: [{}] }, replying: false, flying: false });
  expect([offered(false, true), offered(true, true), offered(false, false)]).toEqual([false, true, true]);
});

function rows(count: number) {
  return Array.from({ length: count }, (_, i) => ({
    id: `m-${i}`, presentationId: `m-${i}`, event: `$ev-${i}`, sender: '@alex:server', senderName: 'Alex', body: `message ${i}`,
    time: 1_700_000_000_000 + i * 1_000, isOwn: false, state: 'sent', isImage: false, image: '', imageWidth: 0, imageHeight: 0,
    waitingForKey: false, isEdited: false, senderPicture: '', isDeleted: false, isEditable: false, reply: {}, file: {},
    progress: -1, reactions: [], isSticker: false, video: {}, poster: '', audio: {}, readers: [],
  }));
}

async function load(reply: Record<string, unknown>, messages = rows(50)) {
  const store = `store-${Math.random()}`;
  const saved: string[] = [];
  const native = {
    available: true,
    watch: () => {},
    call: () => ({ userId: '@me:server', store }),
    later: async (req: { op: string; text?: string }) => {
      if (req.op === 'readSnapshot') return { text: '' };
      if (req.op === 'saveSnapshot') { saved.push(req.text ?? ''); return {}; }
      if (req.op === 'messages') return { atStart: false, settling: false, firstUnread: '', messages, ...reply };
      return {};
    },
  };
  const params = [{} as never, {} as never, native as never] as const;
  await answer('currentSession', [], ...params);
  const thread = await answer('loadMessages', [`!room-${Math.random()}:server`, false, 'Room', 0, 'matrix', 'thread'], ...params);
  await answer('signOut', [], ...params);
  return { thread, saved };
}

test('a detached page never replaces the live snapshot', async () => {
  const { thread, saved } = await load({ atEnd: false });
  expect(thread.atEnd).toBe(false);
  expect(thread.messages).toHaveLength(50);
  expect(saved).toHaveLength(0);
});

test('legacy answers default to live and keep only the newest 40 rows', async () => {
  const { thread, saved } = await load({ capped: true }, rows(300));
  expect(thread.atEnd).toBe(true);
  expect(saved).toHaveLength(1);
  expect(JSON.parse(saved[0]).messages).toHaveLength(40);
});

test('old snapshots defer ambiguous failures to the live queue state', async () => {
  const message = { ...rows(1)[0], event: '', isOwn: true, state: 'failed' };
  for (const distinguishesSendFailures of [undefined, true] as const) {
    const store = `pending-${distinguishesSendFailures}`;
    const snapshot = { atStart: true, settling: false, firstUnread: '', messages: [message], distinguishesSendFailures };
    const native = {
      available: true, watch() {}, call: () => ({ userId: '@me:server', store }),
      later: async ({ op }: { op: string }) => op === 'readSnapshot' ? { text: JSON.stringify(snapshot) } : snapshot,
    };
    const params = [{} as never, {} as never, native as never] as const;
    const load = () => answer('loadMessages', ['!pending:server', false, 'Room', 0, 'matrix', 'thread'], ...params);
    await answer('currentSession', [], ...params);
    expect(await load()).toMatchObject({ cached: true, messages: [{ state: distinguishesSendFailures ? 'failed' : 'waiting', ticks: 0 }] });
    expect(await load()).toMatchObject({ cached: false, messages: [{ state: 'failed', ticks: 0 }] });
    await answer('signOut', [], ...params);
  }
});

test('normal and focused threads offer quiet status and Delete for queued sends', () => {
  for (const id of ['transcript', 'reply-list']) {
    const list = view('app.contract', `list id="${id}"`);
    const waiting = paths(list, code => code === 'if m.state == "waiting"')[0]!.at(-1)!;
    const label = paths(waiting, code => code.startsWith('text "Waiting to Send"'))[0]!.at(-1)!;
    expect(attr(label, 'color')).toBe('"-exact-secondary-label"');
    expect(paths(waiting, code => code.startsWith('button ')).map(path => attr(path.at(-1)!, 'press'))).toEqual(['discard(removalTarget(m))']);
    const failed = paths(list, code => code === 'if m.state == "failed"')[0]!.at(-1)!;
    expect(paths(failed, code => code.startsWith('button press=retry(m.id)'))).toHaveLength(1);
  }
});

test('newer rows load only in a chat anchored in history', () => {
  const thread = { atStart: false, atEnd: false, settling: false };
  for (const action of ['loadNewer', 'loadOlder']) {
    const c = page(thread);
    expect(c.read('canLoadNewer')).toBe(true);
    c.act(action);
    expect(c.sends[0].source).toBe(action + 'Messages');
    expect(c.read('canLoadNewer')).toBe(false);
  }
  for (const blocked of [{ thread: { ...thread, atEnd: true } }, { thread: { ...thread, settling: true } },
    { olderFirst: 'm-0' }, { latestVisit: 'v1/!room' }, { placing: true }, { jumpEvent: '$ev', jumpRoom: '!room' },
  ]) expect(page(thread, blocked).read('canLoadNewer')).toBe(false);
  // reaching the list's end is what asks.
  const reached = page(thread);
  reached.act(attr(view('app.contract', 'list id="transcript"'), 'reachend')!);
  expect(reached.sends.map(s => s.source)).toEqual(['loadNewerMessages']);
  expect(page(thread).read('reading')).toBe(false);
  expect(page({ ...thread, atEnd: true }).read('reading')).toBe(true);
  expect(page({ ...thread, atEnd: true }, { replying: true }).read('reading')).toBe(false);
  expect(page({ ...thread, atEnd: true }, { liveChat: false }).read('reading')).toBe(false);
});

test('the transcript does not follow its end while it pages toward the newest', () => {
  const expression = attr(view('app.contract', 'list id="transcript"'), 'scrollFollowEnd')!;
  const app = contract();
  const follows = (catchingUp: string, roomVisit: string, olderLanding: boolean) =>
    app.eval(expression, { catchingUp, roomVisit, olderLanding });
  expect(follows('', 'v1/!room', false)).toBe(true);
  expect(follows('v1/!room', 'v1/!room', false)).toBe(false);
  expect(follows('v1/!other', 'v1/!room', false)).toBe(true);
});

test('newer asks the native window to slide, and the newest page is live again', async () => {
  let atEnd = false;
  const store = `store-${Math.random()}`;
  const asked: Record<string, unknown>[] = [];
  const saved: string[] = [];
  const native = {
    available: true,
    watch: () => {},
    call: () => ({ userId: '@me:server', store }),
    later: async (req: { op: string; roomId?: string; text?: string }) => {
      if (req.op === 'readSnapshot') return { text: '' };
      if (req.op === 'saveSnapshot') { saved.push(req.text ?? ''); return {}; }
      if (req.op === 'messages') return { atStart: false, atEnd, settling: false, firstUnread: '', messages: rows(atEnd ? 450 : 400).slice(atEnd ? 50 : 0) };
      if (req.op === 'newer') { asked.push(req); atEnd = true; }
      return {};
    },
  };
  const params = [{} as never, {} as never, native as never] as const;
  await answer('currentSession', [], ...params);
  const args = [`!room-${Math.random()}:server`, false, 'Room', 0, 'matrix', 'thread'] as const;
  const detached = await answer('loadMessages', [...args], ...params);
  expect(detached.atEnd).toBe(false);
  expect(saved).toHaveLength(0);
  await answer('loadNewerMessages', [args[0]], ...params);
  expect(asked).toEqual([{ op: 'newer', roomId: args[0] }]);
  const live = await answer('loadMessages', [...args], ...params);
  expect(live.atEnd).toBe(true);
  expect(live.messages.at(-1)!.id).toBe('$ev-449');
  expect(saved).toHaveLength(1);
  await answer('signOut', [], ...params);
});

test('with no native module the empty chat is live', async () => {
  const params = [{} as never, {} as never, { available: false } as never] as const;
  const thread = await answer('loadMessages', ['!room:server', false, 'Room', 0, 'matrix', 'thread'], ...params);
  expect(thread.atEnd).toBe(true);
  expect(thread.atStart).toBe(true);
});
