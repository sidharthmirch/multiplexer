import { expect, mock, test } from 'bun:test';
import { readFileSync } from 'node:fs';
import { join } from 'node:path';

mock.module('@exact/clipboard', () => ({ ClipboardItem: class {}, write: async () => {} }));
mock.module('@exact/notifications', () => ({
  clearAppBadge: async () => {}, closeNotification: async () => {}, notificationStatus: async () => ({}),
  setAppBadge: async () => {}, showNotification: async () => {},
}));

const { answer } = await import('./app');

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

function canLoadOlder(thread: { atStart: boolean; capped: boolean; settling: boolean }): boolean {
  const env: Record<string, unknown> = {
    liveChat: true, thread_atStart: thread.atStart, thread_capped: thread.capped, thread_settling: thread.settling,
    pending_older: false, olderAsked: '', roomVisit: 'v1/!room', placing: false, placeUnread: false,
    newLineRoom: '', openRoom: '!room', jumpEvent: '', jumpRoom: '',
  };
  const js = canLoadOlderExpression()
    .replace(/\bpending\((\w+)\)/g, 'pending_$1')
    .replace(/\bthread\.([A-Za-z0-9_]+)/g, 'thread_$1')
    .replace(/\band\b/g, '&&').replace(/\bor\b/g, '||').replace(/\bnot\b/g, '!');
  return Boolean(new Function(...Object.keys(env), `return (${js});`)(...Object.values(env)));
}

test('the older-messages gate opens for a live chat and shuts when it is capped', () => {
  expect(canLoadOlder({ atStart: false, capped: false, settling: false })).toBe(true);
  expect(canLoadOlder({ atStart: false, capped: true, settling: false })).toBe(false);
  expect(canLoadOlder({ atStart: true, capped: false, settling: false })).toBe(false);
});

test('the older line says older messages are hidden when capped, and the chat start wins over it', () => {
  const start = detailsSource.indexOf('component OlderLine');
  const body = detailsSource.slice(start, detailsSource.indexOf('// the controls float', start));
  expect(body).toContain('capped: bool');
  const chatStart = body.indexOf('if atStart');
  const hidden = body.indexOf('else if capped');
  const failed = body.indexOf('else if failed');
  expect(chatStart).toBeGreaterThan(-1);
  expect(hidden).toBeGreaterThan(chatStart);
  expect(failed).toBeGreaterThan(hidden);
  expect(body).toContain('text "Older messages hidden"');
  expect(appSource).toContain('OlderLine(atStart=thread.atStart, capped=thread.capped,');
  expect(appSource).toMatch(/shape Thread\n {2}room: string\n {2}atStart: bool\n {2}capped: bool\n/);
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
  const saved: string[] = [];
  const native = {
    available: true,
    watch: () => {},
    call: () => ({ userId: '@me:server', store: `store-${Math.random()}` }),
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

test('a capped answer reaches the screen as capped and not at its start', async () => {
  const { thread } = await load({ capped: true });
  expect(thread.capped).toBe(true);
  expect(thread.atStart).toBe(false);
  expect(thread.messages).toHaveLength(50);
});

test('an answer without capped (or with anything but true) is not capped', async () => {
  expect((await load({})).thread.capped).toBe(false);
  expect((await load({ capped: false })).thread.capped).toBe(false);
  expect((await load({ capped: 'yes' })).thread.capped).toBe(false);
});

test('a kept copy of a capped answer is not capped, since it keeps only the newest messages', async () => {
  const { saved } = await load({ capped: true }, rows(300));
  expect(saved).toHaveLength(1);
  const copy = JSON.parse(saved[0]) as { capped?: boolean; atStart: boolean; messages: unknown[] };
  expect(copy.capped).toBe(false);
  expect(copy.atStart).toBe(false);
  expect(copy.messages).toHaveLength(40);
});

test('with no native module the empty chat is not capped', async () => {
  const params = [{} as never, {} as never, { available: false } as never] as const;
  const thread = await answer('loadMessages', ['!room:server', false, 'Room', 0, 'matrix', 'thread'], ...params);
  expect(thread.capped).toBe(false);
  expect(thread.atStart).toBe(true);
});
