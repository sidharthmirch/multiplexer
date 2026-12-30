import { afterEach, expect, mock, test } from 'bun:test';
import { mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { onDevice } from './native-stand-in.ts';

mock.module('@exact/clipboard', () => ({ ClipboardItem: class {}, write: async () => {} }));
mock.module('@exact/notifications', () => ({
  clearAppBadge: async () => {}, closeNotification: async () => {}, notificationStatus: async () => ({}),
  setAppBadge: async () => {}, showNotification: async () => {},
}));

const app = await import('./app');
const answer = onDevice(app.answer);

type SchedulerGlobal = { scheduler?: { yield?: () => Promise<void> } };
const g = globalThis as SchedulerGlobal;
const originalScheduler = g.scheduler;

afterEach(() => {
  if (originalScheduler === undefined) delete g.scheduler;
  else g.scheduler = originalScheduler;
});

function makeMessages(count: number) {
  const base = 1_700_000_000_000;
  return Array.from({ length: count }, (_, i) => {
    const isLink = i % 10 === 0;
    const isReply = i > 0 && i % 7 === 0;
    const isOwn = i % 3 === 0;
    const url = `https://example.com/item/${i}`;
    return {
      id: `m-${i}`,
      presentationId: `m-${i}`,
      event: `$ev-${i}`,
      sender: isOwn ? '@me:server' : '@alex:server',
      senderName: isOwn ? 'Me' : 'Alex',
      body: isLink ? `check ${url}` : `message ${i}`,
      time: base + i * 1_000,
      isOwn,
      state: 'sent',
      isImage: false,
      image: '',
      imageWidth: 0,
      imageHeight: 0,
      waitingForKey: false,
      isEdited: false,
      senderPicture: '',
      isDeleted: false,
      isEditable: isOwn,
      reply: isReply
        ? { senderName: 'Alex', body: `message ${i - 1}`, isOwn: false, event: `$ev-${i - 1}` }
        : {},
      file: {},
      progress: -1,
      reactions: [],
      isSticker: false,
      video: {},
      poster: '',
      audio: {},
      readers: [],
    };
  });
}

test('loadMessages yields across 420 messages while preserving order, runs, links, replies, and snapshot cap', async () => {
  const batches = [0];
  let previewsReturned = false;
  let yieldedAfterPreviews = false;
  g.scheduler = {
    yield: async () => {
      batches.push(0);
      if (previewsReturned) yieldedAfterPreviews = true;
      await Promise.resolve();
    },
  };

  let messageCalls = 0;
  const saved: { store: string; roomId: string; text: string }[] = [];
  const raw = makeMessages(420);
  // Only row construction reads progress. Keep it out of snapshot serialization.
  for (const m of raw) Object.defineProperty(m, 'progress', {
    enumerable: false,
    get() { batches[batches.length - 1]++; return -1; },
  });
  const native = {
    available: true,
    watch: () => {},
    call: () => ({ userId: '@me:server', store: 'store-420' }),
    later: async (req: { op: string; store?: string; roomId?: string; text?: string }) => {
      if (req.op === 'readSnapshot') return { text: '' };
      if (req.op === 'saveSnapshot') {
        saved.push({ store: req.store ?? '', roomId: req.roomId ?? '', text: req.text ?? '' });
        return {};
      }
      if (req.op === 'messages') {
        messageCalls++;
        return { atStart: false, settling: false, firstUnread: '', messages: raw };
      }
      if (req.op === 'linkPreviews') {
        previewsReturned = true;
        return {
          items: [{ url: 'https://example.com/item/0', title: 'Item 0', image: '', width: 0, height: 0, state: 'ready' }],
        };
      }
      return {};
    },
  };
  const params = [{} as never, {} as never, native as never] as const;

  await answer('currentSession', [], ...params);
  const thread = await answer('loadMessages', ['!harbour:server', false, 'Harbour Club', 0, 'matrix', 'thread'], ...params);

  expect(messageCalls).toBe(1);
  expect(batches.reduce((sum, n) => sum + n, 0)).toBe(420);
  expect(Math.max(...batches)).toBeLessThanOrEqual(40);
  expect(yieldedAfterPreviews).toBe(true);
  expect(thread.messages).toHaveLength(420);
  expect(thread.messages.map((m) => m.id)).toEqual(raw.map((m) => m.event));

  // Verify runs and link metadata.
  expect(thread.messages[0].runs).toEqual([
    { id: '0', text: 'check ', href: '' },
    { id: '1', text: 'https://example.com/item/0', href: 'https://example.com/item/0' },
  ]);
  expect(thread.messages[0].previewUrl).toBe('https://example.com/item/0');
  expect(thread.messages[0].linkOnly).toBe(false);
  expect(thread.messages[0].linkSite).toBe('example.com');
  expect(thread.messages[0].card.title).toBe('Item 0');
  expect(thread.messages[1].runs).toEqual([{ id: '0', text: 'message 1', href: '' }]);
  expect(thread.messages[1].previewUrl).toBe('');

  // Verify replies and reply-thread adjacency survived chunking.
  expect(thread.messages[7].hasReply).toBe(true);
  expect(thread.messages[7].replyEvent).toBe('$ev-6');
  expect(thread.messages[7].replyAdjacent).toBe(true);
  expect(thread.messages[7].replyRoot).toBe('$ev-6');
  expect(thread.messages[6].replyCount).toBe(1);

  // Verify snapshot remains capped at 2 * MESSAGE_COUNT (40 messages).
  expect(saved).toHaveLength(1);
  const snapshot = JSON.parse(saved[0].text) as { atStart: boolean; messages: { id: string }[] };
  expect(snapshot.atStart).toBe(false);
  expect(snapshot.messages).toHaveLength(40);
  expect(snapshot.messages[0].id).toBe('m-380');
  expect(snapshot.messages[39].id).toBe('m-419');

  await answer('signOut', [], ...params);
});

test('sign-out during a yield before snapshot save aborts without saving or polluting the next session', async () => {
  let store = 'session-a';
  let yields = 0;
  let swapOnYield = true;
  const saved: { store: string; roomId: string; text: string }[] = [];
  const raw = makeMessages(420);
  const native = {
    available: true,
    watch: () => {},
    call: () => ({ userId: '@me:server', store }),
    later: async (req: { op: string; store?: string; roomId?: string; text?: string }) => {
      if (req.op === 'readSnapshot') return { text: '' };
      if (req.op === 'saveSnapshot') {
        saved.push({ store: req.store ?? '', roomId: req.roomId ?? '', text: req.text ?? '' });
        return {};
      }
      if (req.op === 'messages') {
        return { atStart: true, settling: false, firstUnread: '', messages: raw };
      }
      return {};
    },
  };
  const params = [{} as never, {} as never, native as never] as const;

  g.scheduler = {
    yield: async () => {
      yields++;
      if (swapOnYield && yields === 1) {
        swapOnYield = false;
        store = 'session-b';
        await answer('currentSession', [], ...params);
      }
    },
  };

  await answer('currentSession', [], ...params);
  await expect(
    answer('loadMessages', ['!harbour:server', false, 'Harbour Club', 0, 'matrix', 'thread'], ...params),
  ).rejects.toThrow('session changed');

  expect(saved).toEqual([]);
  // Confirm session-b does not receive session-a's cached copy.
  store = 'session-b';
  const nextRaw = makeMessages(1);
  native.later = async (req: { op: string }) => {
    if (req.op === 'readSnapshot') return { text: '' };
    if (req.op === 'messages') return { atStart: true, settling: false, firstUnread: '', messages: nextRaw };
    if (req.op === 'linkPreviews') return { items: [] };
    return {};
  };
  const next = await answer('loadMessages', ['!harbour:server', false, 'Harbour Club', 0, 'matrix', 'thread'], ...params);
  expect(next.cached).toBe(false);
  expect(next.messages).toHaveLength(1);
  expect(next.messages[0].id).toBe('$ev-0');

  await answer('signOut', [], ...params);
});

test('sign-out during a yield inside the 420-message row loop aborts safely', async () => {
  let store = 'session-loop-a';
  let yields = 0;
  let swapped = false;
  const saved: { store: string }[] = [];
  const raw = makeMessages(420);
  const native = {
    available: true,
    watch: () => {},
    call: () => ({ userId: '@me:server', store }),
    later: async (req: { op: string; store?: string }) => {
      if (req.op === 'readSnapshot') return { text: '' };
      if (req.op === 'saveSnapshot') {
        saved.push({ store: req.store ?? '' });
        return {};
      }
      if (req.op === 'messages') {
        return { atStart: false, settling: true, firstUnread: '', messages: raw };
      }
      return {};
    },
  };
  const params = [{} as never, {} as never, native as never] as const;

  g.scheduler = {
    yield: async () => {
      yields++;
      // Swap mid-loop (well past the pre-save and pre-loop yields).
      if (!swapped && yields === 5) {
        swapped = true;
        store = 'session-loop-b';
        await answer('currentSession', [], ...params);
      }
    },
  };

  await answer('currentSession', [], ...params);
  await expect(
    answer('loadMessages', ['!harbour:server', false, 'Harbour Club', 0, 'matrix', 'thread'], ...params),
  ).rejects.toThrow('session changed');

  // At yield #5 the loop had only run partway through the 420 rows; it must stop there.
  expect(yields).toBe(5);
  expect(saved).toHaveLength(1); // saved for session-loop-a before the session changed

  await answer('signOut', [], ...params);
});

test('a newer request finishing during a yield prevents an older response from overwriting snapshot or cache', async () => {
  const olderRaw = makeMessages(10).map((m) => ({ ...m, id: `old-${m.id}`, event: `$old-${m.event}` }));
  const newerRaw = makeMessages(5).map((m) => ({ ...m, id: `new-${m.id}`, event: `$new-${m.event}` }));
  let releaseOlder!: (v: unknown) => void;
  const olderPending = new Promise((resolve) => { releaseOlder = resolve; });
  let reqCount = 0;
  let olderYielded = false;
  let startedSecond = false;
  const saved: string[] = [];

  const native = {
    available: true,
    watch: () => {},
    call: (req: { op: string }) => {
      if (req.op === 'keptLinkPreviews') return { items: [] };
      return { userId: '@me:server', store: 'store-race' };
    },
    later: async (req: { op: string; text?: string }) => {
      if (req.op === 'readSnapshot') return { text: '' };
      if (req.op === 'saveSnapshot') {
        saved.push(req.text ?? '');
        return {};
      }
      if (req.op === 'messages') {
        reqCount++;
        if (reqCount === 1) return olderPending;
        return { atStart: true, settling: false, firstUnread: '', messages: newerRaw };
      }
      if (req.op === 'linkPreviews') return { items: [] };
      return {};
    },
  };
  const params = [{} as never, {} as never, native as never] as const;

  g.scheduler = {
    yield: async () => {
      // On the older request's very first yield (right before saveSnapshot), run a newer request to completion.
      if (olderYielded && !startedSecond) {
        startedSecond = true;
        await answer('loadMessages', ['!race:server', false, 'Race', 0, 'matrix', 'thread'], ...params);
      }
    },
  };

  await answer('currentSession', [], ...params);
  const first = answer('loadMessages', ['!race:server', false, 'Race', 0, 'matrix', 'thread'], ...params);
  olderYielded = true;
  releaseOlder({ atStart: true, settling: false, firstUnread: '', messages: olderRaw });
  await first;

  // Only the newer request wrote the snapshot; the older request did not clobber it.
  expect(saved).toHaveLength(1);
  expect(JSON.parse(saved[0]).messages[0].id).toBe('new-m-0');

  // Re-opening on another screen reads the newer cached copy.
  const cached = await answer('loadMessages', ['!race:server', false, 'Race', 0, 'matrix', 'peek'], ...params);
  expect(cached.cached).toBe(true);
  expect(cached.messages[0].id).toBe('$new-$ev-0');

  await answer('signOut', [], ...params);
});

test('cached-snapshot path yields across a large snapshot and aborts without caching cards on session change', async () => {
  let store = 'store-cached-a';
  let yields = 0;
  let swapped = false;
  let keptCalls = 0;
  const raw = makeMessages(420);
  const native = {
    available: true,
    watch: () => {},
    call: (req: { op: string }) => {
      if (req.op === 'keptLinkPreviews') {
        keptCalls++;
        return { items: [{ url: 'https://example.com/item/0', title: 'Should not cache', image: '', width: 0, height: 0, state: 'ready' }] };
      }
      return { userId: '@me:server', store };
    },
    later: async (req: { op: string }) => {
      if (req.op === 'readSnapshot') {
        return { text: JSON.stringify({ atStart: false, settling: false, firstUnread: '', messages: raw }) };
      }
      return {};
    },
  };
  const params = [{} as never, {} as never, native as never] as const;

  g.scheduler = {
    yield: async () => {
      yields++;
      if (!swapped && yields === 4) {
        swapped = true;
        store = 'store-cached-b';
        await answer('currentSession', [], ...params);
      }
    },
  };

  await answer('currentSession', [], ...params);
  await expect(
    answer('loadMessages', ['!big-snap:server', false, 'Big', 0, 'matrix', 'thread'], ...params),
  ).rejects.toThrow('session changed');

  expect(yields).toBe(4);
  expect(keptCalls).toBe(0);

  await answer('signOut', [], ...params);
});

test('a saved row number gives way to the event key when there is no send identity', async () => {
  const messages = makeMessages(2);
  messages[0].id = '42';
  messages[0].body = 'plain';
  messages[0].presentationId = '';
  const native = {
    available: true, watch() {},
    call: () => ({ userId: '@me:server', store: 'old-rows' }),
    later: async () => ({ text: JSON.stringify({ messages, atStart: true }) }),
  };
  const params = [{} as never, {} as never, native as never] as const;
  await answer('currentSession', [], ...params);
  const thread = await answer('loadMessages', ['!old:server', false, 'Old', 0, 'matrix', 'thread'], ...params);
  await answer('signOut', [], ...params);
  expect(thread.cached).toBe(true);
  expect(thread.messages.map(m => m.presentationId)).toEqual(['$ev-0', 'm-1']);
});

test('a legacy failure waits for live confirmation while a saved permanent refusal stays failed', async () => {
  const messages = [{ ...makeMessages(1)[0], event: '', isOwn: true, state: 'failed', body: 'Queued text' }];
  let store = 'legacy-send-state';
  let distinguishesWaiting = false;
  const native = {
    available: true, watch() {},
    call: () => ({ userId: '@me:server', store }),
    later: async ({ op }: { op: string }) => op === 'readSnapshot'
      ? { text: JSON.stringify({ messages, atStart: true, distinguishesWaiting }) }
      : {},
  };
  const params = [{} as never, {} as never, native as never] as const;
  const open = async () => {
    await answer('currentSession', [], ...params);
    return answer('loadMessages', ['!send:server', true, 'Chat', 0, 'matrix', 'peek'], ...params);
  };
  const legacy = await open();
  expect(legacy.messages[0]).toMatchObject({ state: 'waiting', body: 'Queued text' });
  await answer('signOut', [], ...params);
  store = 'current-send-state';
  distinguishesWaiting = true;
  const current = await open();
  expect(current.messages[0]).toMatchObject({ state: 'failed', body: 'Queued text' });
  await answer('signOut', [], ...params);
});

test.skipIf(!Bun.which('xcrun'))('a native-warmed refusal stays failed when the app opens the cached transcript', async () => {
  const messages = [{ ...makeMessages(1)[0], event: '', isOwn: true, state: 'failed' }];
  const input = JSON.stringify({ atStart: true, atEnd: true, settling: false, firstUnread: '', messages });
  const swift = readFileSync(join(import.meta.dir, 'modules/apple/Matrix.swift'), 'utf8');
  const serializer = swift.match(/    private static func threadCopy\([\s\S]*?\n    }/)?.[0];
  expect(serializer).toBeDefined();
  const directory = mkdtempSync(join(tmpdir(), 'mux-warmed-thread-'));
  let text: string;
  try {
    const script = join(directory, 'copy.swift');
    writeFileSync(script, `
import Foundation
enum Warmer {
${serializer}
    static func run() throws {
        let input = Data(CommandLine.arguments[1].utf8)
        let record = try JSONSerialization.jsonObject(with: input) as! [String: Any]
        print(try threadCopy(record)!)
    }
}
try Warmer.run()
`);
    const run = Bun.spawnSync(['xcrun', '--sdk', 'macosx', 'swift', script, input]);
    expect(run.exitCode, run.stderr.toString()).toBe(0);
    text = run.stdout.toString();
  } finally {
    rmSync(directory, { recursive: true, force: true });
  }
  const native = {
    available: true, watch() {},
    call: () => ({ userId: '@me:server', store: 'native-warmed-refusal' }),
    later: async ({ op }: { op: string }) => op === 'readSnapshot' ? { text } : {},
  };
  const params = [{} as never, {} as never, native as never] as const;
  await answer('currentSession', [], ...params);
  const warmed = await answer('loadMessages', ['!warmed:server', true, 'Chat', 0, 'matrix', 'peek'], ...params);
  await answer('signOut', [], ...params);
  expect(warmed.cached).toBe(true);
  expect(warmed.messages[0]?.state).toBe('failed');
}, 15_000);

test('cached rows pick up a preview filled after the first batch without asking for kept cards', async () => {
  const url = 'https://example.com/mid-build';
  const messages = makeMessages(41);
  for (const m of messages) m.body = 'plain';
  messages[0].body = url;
  const native = {
    available: true,
    watch: () => {},
    call: ({ op }: { op: string }) => {
      if (op === 'keptLinkPreviews') throw new Error('all previews already known');
      return { userId: '@me:server', store: 'cached-links' };
    },
    later: async ({ op }: { op: string }) => {
      if (op === 'readSnapshot') return { text: JSON.stringify({ messages, atStart: true }) };
      if (op === 'linkPreviews') return { items: [{ url, title: 'Loaded mid-build' }] };
      return {};
    },
  };
  const params = [{} as never, {} as never, native as never] as const;
  await answer('currentSession', [], ...params);
  let yields = 0;
  g.scheduler = { yield: async () => {
    if (++yields === 2) await answer('loadLinkPreviews', ['!cached:server', [url], [url]], ...params);
  } };
  const thread = await answer('loadMessages', ['!cached:server', false, 'Cached', 0, 'matrix', 'thread'], ...params);
  expect(thread.cached).toBe(true);
  expect(thread.messages[0].card.title).toBe('Loaded mid-build');
  await answer('signOut', [], ...params);
});

test('a room switch aborts row construction at a rejected yield and the next room loads', async () => {
  const native = {
    available: true,
    watch: () => {},
    later: async ({ op }: { op: string }) => op === 'messages'
      ? { messages: makeMessages(81), atStart: true, firstUnread: '', settling: false }
      : { items: [] },
  };
  const load = (room: string) => answer('loadMessages', [room, false, 'Room', 0, 'matrix', 'thread'],
    {} as never, {} as never, native as never);
  const abort = new DOMException('room switched', 'AbortError');
  let yields = 0;
  g.scheduler = { yield: async () => {
    if (++yields === 3) throw abort;
  } };
  await expect(load('!before:server')).rejects.toBe(abort);
  expect((await load('!after:server')).room).toBe('!after:server');
});
