import { expect, mock, test } from 'bun:test';
import { contract, js } from './contract-harness.ts';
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

const page = (thread: object, state = {}) => contract({
  thread, liveChat: true, roomVisit: 'v1/!room', openRoom: '!room', placeUnread: false, replying: false,
  firstKey: '', lastRow: 'last', olderRetry: false, threadShown: true, ...state,
});

test('both live and detached pages can load history until the start', () => {
  for (const atEnd of [true, false]) {
    expect(page({ atStart: false, atEnd, settling: false }).read('canLoadOlder')).toBe(true);
    expect(page({ atStart: true, atEnd, settling: false }).read('canLoadOlder')).toBe(false);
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
  expect(appSource).toContain('reachend=loadNewer');
  expect(page(thread).read('reading')).toBe(false);
  expect(page({ ...thread, atEnd: true }).read('reading')).toBe(true);
  expect(page({ ...thread, atEnd: true }, { replying: true }).read('reading')).toBe(false);
  expect(page({ ...thread, atEnd: true }, { liveChat: false }).read('reading')).toBe(false);
});

test('the transcript does not follow its end while it pages toward the newest', () => {
  const expression = /scrollFollowEnd=\((.*?)\) scroll-behavior=/.exec(appSource)![1];
  const follows = new Function('catchingUp', 'roomVisit', 'olderLanding', 'return ' + js(expression));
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
