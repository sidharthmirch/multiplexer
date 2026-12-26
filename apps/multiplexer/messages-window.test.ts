import { expect, mock, test } from 'bun:test';
import { onDevice } from './native-stand-in.ts';
import { readFileSync } from 'node:fs';
import { join } from 'node:path';

mock.module('@exact/clipboard', () => ({ ClipboardItem: class {}, write: async () => {} }));
mock.module('@exact/notifications', () => ({
  clearAppBadge: async () => {}, closeNotification: async () => {}, notificationStatus: async () => ({}),
  setAppBadge: async () => {}, showNotification: async () => {},
}));

const app = await import('./app');
const answer = onDevice(app.answer);

const appSource = readFileSync(join(import.meta.dir, 'app.contract'), 'utf8');
const detailsSource = readFileSync(join(import.meta.dir, 'details.contract'), 'utf8');

// the app's older-messages gate, read from the contract.
function canLoadOlderExpression(): string {
  const lines = appSource.split('\n');
  const start = lines.findIndex((line) => line.trimStart().startsWith('derive canLoadOlder ='));
  expect(start).toBeGreaterThanOrEqual(0);
  let expr = lines[start].replace(/^\s*derive\s+canLoadOlder\s*=\s*/, '').trim();
  const open = (s: string) => [...s].reduce((n, ch) => n + (ch === '(' ? 1 : ch === ')' ? -1 : 0), 0);
  for (let i = start + 1; open(expr) !== 0 && i < lines.length; i++) expr += ' ' + lines[i].trim();
  return expr;
}

function canLoadOlder(thread: { atStart: boolean; atEnd: boolean; settling: boolean }): boolean {
  const env: Record<string, unknown> = {
    liveChat: true, latestVisit: "", thread_atStart: thread.atStart, thread_atEnd: thread.atEnd, thread_settling: thread.settling,
    pending_older: false, olderAsked: '', roomVisit: 'v1/!room', placing: false, placeUnread: false,
    newLineRoom: '', openRoom: '!room', jumpEvent: '', jumpRoom: '',
  };
  const js = canLoadOlderExpression()
    .replace(/\bpending\((\w+)\)/g, 'pending_$1')
    .replace(/\bthread\.([A-Za-z0-9_]+)/g, 'thread_$1')
    .replace(/\band\b/g, '&&').replace(/\bor\b/g, '||').replace(/\bnot\b/g, '!');
  return Boolean(new Function(...Object.keys(env), `return (${js});`)(...Object.values(env)));
}

test('both live and detached pages can load history until the start', () => {
  for (const atEnd of [true, false]) {
    expect(canLoadOlder({ atStart: false, atEnd, settling: false })).toBe(true);
    expect(canLoadOlder({ atStart: true, atEnd, settling: false })).toBe(false);
  }
  expect(detailsSource).not.toContain('Older messages hidden');
  expect(appSource).toContain('away or not thread.atEnd');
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

// a `derive` or an attribute's expression from the contract, run over the values it reads.
function run(expression: string, env: Record<string, unknown>): boolean {
  const js = expression
    .replace(/\bpending\((\w+)\)/g, 'pending_$1')
    .replace(/\bthread\.([A-Za-z0-9_]+)/g, 'thread_$1')
    .replace(/\band\b/g, '&&').replace(/\bor\b/g, '||').replace(/\bnot\b/g, '!');
  return Boolean(new Function(...Object.keys(env), `return (${js});`)(...Object.values(env)));
}

test('newer rows load only in a chat anchored in history', () => {
  const expression = /derive canLoadNewer = ([\s\S]*?)\n\s*action loadNewer/.exec(appSource)![1].replace(/\n/g, ' ');
  const env = {
    liveChat: true, latestVisit: '', roomVisit: 'v1/!room', thread_atEnd: false, thread_settling: false, pending_newer: false,
    pending_older: false, olderFirst: '', placing: false, placeUnread: false, newLineRoom: '', openRoom: '!room',
    jumpEvent: '', jumpRoom: '',
  };
  expect(run(expression, env)).toBe(true);
  for (const blocked of [
    { thread_atEnd: true }, { thread_settling: true }, { pending_newer: true }, { pending_older: true },
    { olderFirst: 'm-0' }, { latestVisit: 'v1/!room' }, { placing: true }, { jumpEvent: '$ev', jumpRoom: '!room' },
  ]) expect(run(expression, { ...env, ...blocked })).toBe(false);
  expect(appSource).toContain('reachend=loadNewer');
  // unread rows below are never read by loading them.
  expect(appSource).toContain('derive reading = liveChat and thread.atEnd and not replying');
});

test('the transcript does not follow its end while it pages toward the newest', () => {
  const expression = /scrollFollowEnd=\((.*?)\) scroll-behavior=/.exec(appSource)![1];
  expect(run(expression, { catchingUp: '', roomVisit: 'v1/!room', olderLanding: false })).toBe(true);
  expect(run(expression, { catchingUp: 'v1/!room', roomVisit: 'v1/!room', olderLanding: false })).toBe(false);
  expect(run(expression, { catchingUp: 'v1/!other', roomVisit: 'v1/!room', olderLanding: false })).toBe(true);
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
