import { expect, test } from 'bun:test';
import { readFileSync } from 'node:fs';
import { join } from 'node:path';
import { attr, contract as harness, paths, view } from './contract-harness.ts';

const detailsSource = readFileSync(join(import.meta.dir, 'details-members.contract'), 'utf8');
const appSource = readFileSync(join(import.meta.dir, 'app.contract'), 'utf8');

function extractDerive(source: string, name: string): string {
  const lines = source.split('\n');
  const start = lines.findIndex((line) => line.trimStart().startsWith(`derive ${name} =`));
  if (start < 0) throw new Error(`missing derive ${name}`);
  let expr = lines[start].replace(new RegExp(`^\\s*derive\\s+${name}\\s*=\\s*`), '').trim();
  let i = start + 1;
  while (expr.startsWith('(') && !isBalanced(expr) && i < lines.length) {
    expr += ' ' + lines[i].trim();
    i++;
  }
  return expr;
}

function isBalanced(expr: string): boolean {
  let depth = 0;
  for (const ch of expr) {
    if (ch === '(') depth++;
    if (ch === ')') depth--;
  }
  return depth === 0;
}

function extractTask(source: string, name: string): {
  gate: string;
  delayMs: number;
  action: string;
  wait: string | null;
  maxMs: number | null;
} {
  const lines = source.split('\n');
  const start = lines.findIndex((line) => line.trimStart().startsWith(`task ${name} when `));
  if (start < 0) throw new Error(`missing task ${name}`);
  const gate = lines[start].trim().slice(`task ${name} when `.length).trim();
  const afterLine = lines[start + 1]?.trim() ?? '';
  const m = /^after\((\d+),\s*([A-Za-z0-9_]+)(?:,\s*wait=([A-Za-z0-9_]+))?(?:,\s*max=(\d+))?\)$/.exec(afterLine);
  if (!m) throw new Error(`unexpected task schedule for ${name}: ${afterLine}`);
  return {
    gate,
    delayMs: Number(m[1]),
    action: m[2],
    wait: m[3] ?? null,
    maxMs: m[4] !== undefined ? Number(m[4]) : null,
  };
}

// Each statement of an action, as JavaScript. Blocks follow the contract's indentation.
function extractAction(source: string, name: string): string {
  const lines = source.split('\n');
  const start = lines.findIndex((line) => line.trim() === `action ${name}`);
  if (start < 0) throw new Error(`missing action ${name}`);
  const margin = (line: string) => line.length - line.trimStart().length;
  const out: string[] = [], blocks: number[] = [];
  for (let i = start + 1; i < lines.length; i++) {
    const code = lines[i].trim(), indent = margin(lines[i]);
    if (code === '' || code.startsWith('//')) continue;
    if (indent <= margin(lines[start])) break;
    while (blocks.length && indent <= blocks[blocks.length - 1]) { blocks.pop(); out.push('}'); }
    let m: RegExpExecArray | null;
    if (code.startsWith('if ')) { out.push(`if (${toJs(code.slice(3))}) {`); blocks.push(indent); }
    else if ((m = /^send (\w+) = (\w+)\((.*)\)$/.exec(code))) out.push(`send('${m[1]}', '${m[2]}', ${toJs(m[3])});`);
    else if ((m = /^let (\w+) = (.+)$/.exec(code))) out.push(`const ${m[1]} = ${toJs(m[2])};`);
    else if ((m = /^(\w+) = (.+)$/.exec(code))) out.push(`write('${m[1]}', ${toJs(m[2])});`);
    else out.push(`${toJs(code).replace(/, \w+=(?!=)/g, ', ')};`);
  }
  return out.join('\n') + blocks.map(() => '\n}').join('');
}

function toJs(expr: string): string {
  return expr
    .replace(/\bpending\((\w+)\)/g, 'pending_$1')
    .replace(/\bfailed\((\w+)\)/g, 'failed_$1')
    .replace(/\band\b/g, '&&')
    .replace(/\bor\b/g, '||')
    .replace(/\bnot\b/g, '!');
}

// The transcript's own rule for following its end.
function extractFollowEnd(): string {
  const at = appSource.indexOf('list id="transcript"');
  const start = appSource.indexOf('scrollFollowEnd=(', at) + 'scrollFollowEnd='.length;
  let end = start;
  do end = appSource.indexOf(')', end) + 1; while (!isBalanced(appSource.slice(start, end)));
  return appSource.slice(start, end);
}

const contract = {
  followEnd: extractFollowEnd(),
  olderLanding: extractDerive(detailsSource, 'olderLanding'),
  olderVisible: extractDerive(detailsSource, 'olderVisible'),
  olderFailed: extractDerive(detailsSource, 'olderFailed'),
  olderStalled: extractDerive(detailsSource, 'olderStalled'),
  olderRetry: extractDerive(detailsSource, 'olderRetry'),
  olderInJump: extractDerive(detailsSource, 'olderInJump'),
  canLoadOlder: extractDerive(appSource, 'canLoadOlder'),
  keepLoading: extractTask(detailsSource, 'keepLoading'),
  olderLanded: extractTask(detailsSource, 'olderLanded'),
  olderNoMore: extractTask(detailsSource, 'olderNoMore'),
  olderLoadFailed: extractTask(detailsSource, 'olderLoadFailed'),
  actions: {
    loadOlder: extractAction(appSource, 'loadOlder'),
    retryOlder: extractAction(appSource, 'retryOlder'),
    keepPlace: extractAction(detailsSource, 'keepPlace'),
    noteOlderEmpty: extractAction(detailsSource, 'noteOlderEmpty'),
    clearOlderFirst: extractAction(detailsSource, 'clearOlderFirst'),
  } as Record<string, string>,
};

function evalBool(expr: string, env: Record<string, unknown>): boolean {
  return Boolean(new Function(...Object.keys(env), `return (${toJs(expr)});`)(...Object.values(env)));
}

interface SimState {
  now: number;
  roomVisit: string;
  openRoom: string;
  liveChat: boolean;
  threadShown: boolean;
  threadAtStart: boolean;
  threadSettling: boolean;
  latestVisit: string;
  pendingThread: boolean;
  failedThread: boolean;
  pendingOlder: boolean;
  failedOlder: boolean;
  placing: boolean;
  placeUnread: boolean;
  newLineRoom: string;
  jumpRoom: string;
  jumpEvent: string;
  jumpedTo: string;
  olderVisit: string;
  olderAsked: string;
  olderFirst: string;
  olderEmptyVisit: string;
  olderEmpty: number;
  firstKey: string;
  scrollendStuck: boolean;
  olderRequests: number;
  timers: Record<string, { armedAt: number; fired: boolean }>;
}

function makeState(overrides: Partial<SimState> = {}): SimState {
  return {
    now: 0,
    roomVisit: 'v1/!harbour',
    openRoom: '!harbour',
    liveChat: true,
    threadShown: true,
    threadAtStart: false,
    threadSettling: false,
    latestVisit: '',
    pendingThread: false,
    failedThread: false,
    pendingOlder: false,
    failedOlder: false,
    placing: false,
    placeUnread: false,
    newLineRoom: '',
    jumpRoom: '',
    jumpEvent: '',
    jumpedTo: '',
    olderVisit: 'v1/!harbour',
    olderAsked: '',
    olderFirst: '',
    olderEmptyVisit: '',
    olderEmpty: 0,
    firstKey: 'message-360',
    scrollendStuck: false,
    olderRequests: 0,
    timers: {},
    ...overrides,
  };
}

function envOf(s: SimState): Record<string, unknown> {
  const base: Record<string, unknown> = {
    roomVisit: s.roomVisit,
    openRoom: s.openRoom,
    liveChat: s.liveChat,
    threadShown: s.threadShown,
    thread: { atStart: s.threadAtStart, settling: s.threadSettling, messages: [] },
    latestVisit: s.latestVisit,
    pending_thread: s.pendingThread,
    failed_thread: s.failedThread,
    pending_older: s.pendingOlder,
    failed_older: s.failedOlder,
    placing: s.placing,
    placeUnread: s.placeUnread,
    newLineRoom: s.newLineRoom,
    jumpRoom: s.jumpRoom,
    jumpEvent: s.jumpEvent,
    jumpedTo: s.jumpedTo,
    olderVisit: s.olderVisit,
    olderAsked: s.olderAsked,
    olderFirst: s.olderFirst,
    olderEmptyVisit: s.olderEmptyVisit,
    olderEmpty: s.olderEmpty,
    firstKey: s.firstKey,
    catchingUp: '',
    // no messages are drawn here, so none are left out.
    olderHidden: 0,
  };
  // in this order: each may read the ones before it.
  for (const name of ['olderVisible', 'olderFailed', 'olderStalled', 'olderRetry', 'olderInJump', 'olderLanding', 'canLoadOlder', 'followEnd'] as const) {
    base[name] = evalBool(contract[name], base);
  }
  return base;
}

function isHold(s: SimState): boolean {
  return s.olderFirst !== '' && s.olderAsked === s.roomVisit;
}

// The contract's own action runs, so a change to it fails these tests.
function runAction(s: SimState, name: string) {
  const writes: Record<string, unknown> = {};
  const write = (key: string, value: unknown) => {
    if (!(key in s)) throw new Error(`action ${name} writes unknown state ${key}`);
    writes[key] = value;
  };
  const send = (action: string, source: string, roomId: string) => {
    expect([action, source, roomId]).toEqual(['older', 'loadOlderMessages', s.openRoom]);
    Object.assign(writes, { pendingOlder: true, failedOlder: false, olderRequests: s.olderRequests + 1 });
  };
  const env = {
    ...envOf(s), write, send, scrollIntoView: () => {},
    // no row is drawn here, so keepPlace has no place to restore.
    frame: () => ({ unavailable: true }),
  };
  new Function('env', `with (env) { ${contract.actions[name]} }`)(env);
  // As in Exact, an action reads the state from before it: its writes land when it ends.
  Object.assign(s, writes);
}

function syncGates(s: SimState) {
  const env = envOf(s);
  const defs = [
    ['keepLoading', contract.keepLoading],
    ['olderLanded', contract.olderLanded],
    ['olderNoMore', contract.olderNoMore],
    ['olderLoadFailed', contract.olderLoadFailed],
  ] as const;
  for (const [name, task] of defs) {
    const on = evalBool(task.gate, env);
    if (!on) delete s.timers[name];
    else if (!s.timers[name]) s.timers[name] = { armedAt: s.now, fired: false };
  }
}

function advance(s: SimState, ms: number) {
  const end = s.now + ms;
  const defs = [
    ['keepLoading', contract.keepLoading],
    ['olderLanded', contract.olderLanded],
    ['olderNoMore', contract.olderNoMore],
    ['olderLoadFailed', contract.olderLoadFailed],
  ] as const;
  while (s.now <= end) {
    syncGates(s);
    let nextDue = Infinity;
    let dueName: string | null = null;
    let dueAction = '';
    for (const [name, task] of defs) {
      const t = s.timers[name];
      if (!t || t.fired) continue;
      let due = t.armedAt + task.delayMs;
      if (task.wait === 'scrollend' && s.scrollendStuck) {
        due = task.maxMs !== null ? due + task.maxMs : Infinity;
      }
      if (due < nextDue) {
        nextDue = due;
        dueName = name;
        dueAction = task.action;
      }
    }
    if (dueName === null || nextDue > end) {
      s.now = end;
      syncGates(s);
      break;
    }
    s.now = nextDue;
    s.timers[dueName].fired = true;
    runAction(s, dueAction);
    syncGates(s);
  }
}

test('hold clears into Retry when older succeeds and thread refresh fails without advancing message-360', () => {
  const s = makeState();
  advance(s, 0);
  runAction(s, 'loadOlder');
  expect(s.olderRequests).toBe(1);
  expect(isHold(s)).toBe(true);

  // older resolves ok and refreshes thread, which fails leaving message-360 as firstKey
  s.pendingOlder = false;
  s.failedOlder = false;
  s.pendingThread = true;
  advance(s, 10);
  expect(s.olderRequests).toBe(1);

  s.pendingThread = false;
  s.failedThread = true;
  advance(s, 16_000);

  expect(isHold(s)).toBe(false);
  expect(s.olderFirst).toBe('');
  expect(envOf(s).olderFailed).toBe(true);
  expect(envOf(s).olderRetry).toBe(true);
  expect(s.olderEmpty).toBe(0);
  expect(s.olderRequests).toBe(1);

  // Scrolling back to the top while Retry is visible must not page again.
  runAction(s, 'loadOlder');
  expect(s.olderRequests).toBe(1);

  // explicit Retry sends exactly one request and recovers once thread advances
  runAction(s, 'retryOlder');
  expect(s.olderRequests).toBe(2);
  expect(envOf(s).olderFailed).toBe(false);

  s.pendingOlder = false;
  s.failedThread = false;
  s.firstKey = 'message-340';
  advance(s, 10);

  expect(isHold(s)).toBe(false);
  expect(s.olderAsked).toBe('');
  expect(s.olderFirst).toBe('');
  expect(envOf(s).olderRetry).toBe(false);
});

test('hold recovers automatically when a live thread refresh succeeds after a thread failure', () => {
  const s = makeState({ olderAsked: 'v1/!harbour', olderFirst: 'message-360', failedThread: true, olderRequests: 1 });
  advance(s, 5);
  expect(isHold(s)).toBe(false);
  expect(envOf(s).olderRetry).toBe(true);

  s.failedThread = false;
  advance(s, 250);
  expect(s.olderRequests).toBe(2);
});

test('non-advancing ok responses clear hold, space retries by 250ms, and stop at Retry after 3 rounds', () => {
  const s = makeState();
  for (let round = 1; round <= 3; round++) {
    runAction(s, 'loadOlder');
    expect(s.olderRequests).toBe(round);
    expect(isHold(s)).toBe(true);

    s.pendingOlder = false;
    s.pendingThread = true;
    advance(s, 5);
    // reachstart during thread refresh must not send a duplicate request
    runAction(s, 'loadOlder');
    expect(s.olderRequests).toBe(round);

    s.pendingThread = false;
    s.failedThread = false;
    advance(s, 5);

    expect(isHold(s)).toBe(false);
    expect(s.olderEmpty).toBe(round);
    expect(s.olderAsked).toBe('');
  }

  expect(envOf(s).olderStalled).toBe(true);
  expect(envOf(s).olderRetry).toBe(true);
  advance(s, 5_000);
  expect(s.olderRequests).toBe(3);

  runAction(s, 'retryOlder');
  expect(s.olderRequests).toBe(4);
  expect(s.olderEmpty).toBe(0);
});

test('stuck scrollend cannot leave hold open forever once older messages advance', () => {
  const s = makeState({ scrollendStuck: true });
  runAction(s, 'loadOlder');
  expect(s.olderRequests).toBe(1);

  s.pendingOlder = false;
  s.firstKey = 'message-340';
  advance(s, 500);
  expect(isHold(s)).toBe(true);

  advance(s, 600);
  expect(isHold(s)).toBe(false);
  expect(s.olderFirst).toBe('');
  expect(s.olderAsked).toBe('');
});

test('advancing firstKey while older is in flight cannot clear hold early or allow duplicates', () => {
  const s = makeState();
  runAction(s, 'loadOlder');
  expect(s.olderRequests).toBe(1);

  s.firstKey = 'message-350';
  advance(s, 2_000);
  expect(s.olderAsked).toBe('v1/!harbour');
  expect(s.olderFirst).toBe('message-360');

  runAction(s, 'loadOlder');
  expect(s.olderRequests).toBe(1);

  s.pendingOlder = false;
  // answered but not yet cleared: the hold alone stops a second request.
  runAction(s, 'loadOlder');
  expect(s.olderRequests).toBe(1);
  advance(s, 10);
  expect(isHold(s)).toBe(false);
});

test('start of chat and unrelated later thread failures preserve existing behavior', () => {
  const atStart = makeState({ olderAsked: 'v1/!harbour', olderFirst: 'message-1', firstKey: 'message-1', threadAtStart: true });
  advance(atStart, 10);
  expect(isHold(atStart)).toBe(false);
  expect(atStart.olderEmpty).toBe(0);
  expect(envOf(atStart).canLoadOlder).toBe(false);

  const unrelated = makeState({ failedThread: true });
  advance(unrelated, 10);
  expect(envOf(unrelated).olderFailed).toBe(false);
  expect(envOf(unrelated).olderRetry).toBe(false);
});

test('older messages landing in a chat resting at its end do not make it follow the end', () => {
  const s = makeState();
  advance(s, 0);
  expect(envOf(s).followEnd).toBe(true);
  runAction(s, 'loadOlder');
  // still loading: a message that arrives now is followed.
  expect(envOf(s).followEnd).toBe(true);

  // the refreshed thread can show the older messages before or after the request itself is done.
  s.firstKey = 'message-340';
  expect(envOf(s).followEnd).toBe(false);
  s.pendingOlder = false;
  expect(envOf(s).followEnd).toBe(false);

  advance(s, 10);
  expect(s.olderFirst).toBe('');
  expect(envOf(s).followEnd).toBe(true);
});

test('a chat left while older messages load does not stop the next chat following its end', () => {
  const s = makeState();
  runAction(s, 'loadOlder');
  Object.assign(s, { roomVisit: 'v2/!book', openRoom: '!book', firstKey: 'other-1' });
  expect(envOf(s).followEnd).toBe(true);
});

// The tests above simulate the hold's own timers. These run the app's actions and tasks in the shared harness.
const loaded = (from: number, to: number, room = '!a') => ({
  room, atStart: false, atEnd: true, settling: false, cached: false, firstUnread: '', openAtUnread: false, refusedEdit: { message: '', text: '' },
  messages: Array.from({ length: to - from }, (_, i) => ({ id: `m${from + i}`, presentationId: `m${from + i}` })),
});

function history() {
  const world = {
    page: { visibilityState: 'visible' }, composerReady: false, roomList: { rooms: [] },
    // the rows' places: the one being read sits 40 points under the list's top.
    frame: (id: string) => ({ unavailable: false, y: id === 'transcript' ? 100 : 140, height: 50 }),
    openRoom: '!a',
  };
  const app = harness(world, { thread: { value: loaded(360, 364) } });
  // the line's button calls its `retry` prop, which the app wires to an action.
  const retry = attr(view('app.contract', 'OlderLine('), 'retry')!;
  const [button] = paths(view('details.contract', 'component OlderLine'), code => code.includes('testId="retry-older"'))
    .map(path => path.at(-1)!);
  const offersRetry = () => app.eval(attr(view('app.contract', 'OlderLine('), 'failed')!, {}) as boolean;
  const scrolls = () => app.calls.filter(c => c[0] === 'scrollIntoView');
  const hold = () => [app.read('olderAsked'), app.read('olderFirst'), app.read('olderLanding')];
  app.act('sawOlder', true);
  app.pass(250);
  expect(app.sends).toEqual([{ mutation: 'older', source: 'loadOlderMessages', args: ['!a'] }]);
  expect(hold()).toEqual([app.read('roomVisit'), 'm360', false]);
  return { app, world, retry: () => app.press(attr(button!, 'press')!, { retry: () => app.act(retry) }), offersRetry, scrolls, hold };
}
const released = ['', '', false];

test.each(['the request', 'the refresh after it'])('a failed history load (%s) releases the hold, and Retry loads without losing the place', failure => {
  const { app, retry, offersRetry, scrolls, hold } = history();
  if (failure === 'the request') app.fail('older');
  else {
    app.answer('older', { ok: true });
    app.resource('thread', { value: loaded(360, 364), failed: true });
  }
  app.pass(1);
  expect(app.read('olderFirst')).toBe('');
  expect(app.read('olderLanding')).toBe(false);
  expect(app.read('olderHidden')).toBe(0);
  expect(offersRetry()).toBe(true);
  // no retry by itself, with the line still on screen, nor by reaching the top again.
  app.pass(5_000);
  app.act('loadOlder');
  expect(app.sends).toHaveLength(1);

  retry();
  expect(app.sends).toHaveLength(2);
  expect(offersRetry()).toBe(false);
  expect(hold()).toEqual([app.read('roomVisit'), 'm360', false]);
  app.answer('older', { ok: true });
  app.resource('thread', { value: loaded(356, 364) });
  // the new rows stay hidden until the list is still, then show around the row being read.
  expect([app.read('olderLanding'), app.read('olderHidden')]).toEqual([true, 4]);
  expect(scrolls()).toEqual([]);
  app.pass(1);
  expect(scrolls()).toEqual([['scrollIntoView', 'transcript', 'm361', { offset: -40, behavior: 'instant' }]]);
  expect(hold()).toEqual(released);
  expect([app.read('olderHidden'), offersRetry()]).toEqual([0, false]);
});

test.each(['answers', 'fails'])('leaving a chat releases its history hold, and the old request that then %s holds nothing', outcome => {
  const { app, world, hold, offersRetry, scrolls } = history();
  const before = app.read('roomVisit');
  app.act('openChat', '!b');
  world.openRoom = '!b';
  app.resource('thread', { value: loaded(0, 4, '!b') });
  expect(app.read('roomVisit')).not.toBe(before);
  expect(hold()).toEqual(released);
  if (outcome === 'fails') app.fail('older');
  else app.answer('older', { ok: true });
  app.pass(5_000);
  expect(hold()).toEqual(released);
  expect([app.read('olderHidden'), offersRetry(), scrolls()]).toEqual([0, false, []]);
  expect(app.sends).toHaveLength(1);
});

test('a room change the chat did not ask for does not show the old hold in the new room', () => {
  const { app, world } = history();
  // no action clears the hold here: the visit alone must keep it out of the next room.
  app.set({ nav: [{ id: 0, name: 'home', params: [] }, { id: 99, name: 'room', params: ['!b'] }] });
  world.openRoom = '!b';
  app.resource('thread', { value: loaded(0, 4, '!b') });
  expect(app.read('olderFirst')).toBe('m360');
  expect([app.read('olderLanding'), app.read('olderHidden'), app.read('canLoadOlder')]).toEqual([false, 0, true]);
});
