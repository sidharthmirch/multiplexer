import { afterEach, expect, mock, test } from 'bun:test';
import { onDevice } from './native-stand-in.ts';
import { contract, draw, view } from './contract-harness.ts';

mock.module('@exact/clipboard', () => ({ ClipboardItem: class {}, write: async () => {} }));
mock.module('@exact/notifications', () => ({
  clearAppBadge: async () => {}, closeNotification: async () => {}, notificationStatus: async () => ({}),
  setAppBadge: async () => {}, showNotification: async () => {},
}));
const app = await import('./app.ts');
const answer = onDevice(app.answer);

type Card = { url: string; title: string; image: string; width: number; height: number; state: string };

const card = (url: string, state: 'ready' | 'none' = 'ready'): Card => ({
  url, title: state === 'ready' ? `Title ${url}` : '', image: '', width: 0, height: 0, state,
});

const message = (id: string, body: string, time = 1000) => ({
  id, event: `$${id}`, sender: '@other:example.org', senderName: 'Other', isOwn: false, time,
  state: 'sent', body, audio: {}, video: {}, file: {}, reply: {}, readers: [],
});

const signOut = () => answer('signOut', [], {} as never, {} as never, {
  available: true,
  watch() {},
  later: async () => ({ ok: true }),
} as never);

const startSession = (store = 'store-1') => answer('currentSession', [], {} as never, {} as never, {
  available: true,
  call: () => ({ userId: '@test:example.org', store }),
} as never);

afterEach(async () => {
  await signOut();
});

test('only the matching event uses its attached card and keeps the authored destination', async () => {
  const url = 'https://example.com/article', other = 'https://example.com/other';
  const attached = { url, title: 'Attached article', summary: 'A summary', imageKey: 'image-1', width: 279, height: 147 };
  const rows = [
    { ...message('linked', `Read ${url}`), articlePreviews: [attached] },
    { ...message('same-url', url) },
    { ...message('mismatch', other), articlePreviews: [attached] },
    { ...message('multiple', `${other} ${url}`), articlePreviews: [attached] },
    { ...message('named', 'Read the article'),
      textSpans: [{ kind: 'link', text: 'Read the article', href: url }], articlePreviews: [attached] },
    { ...message('deceptive', 'https://another.example'),
      textSpans: [{ kind: 'link', text: 'https://another.example', href: url }], articlePreviews: [attached] },
  ];
  const thread = app.threadOf({ atStart: true, firstUnread: '', settling: false, messages: rows } as never,
    '!room:example.org', true, 'Other', 0, 'matrix', false);
  expect(thread.messages.map(m => m.hasAttachedCard)).toEqual([true, false, false, false, true, false]);
  expect(thread.messages[0]).toMatchObject({ card: attached, previewUrl: url, linkOnly: false, displayBody: `Read ${url}` });
  expect(thread.messages[1].linkOnly).toBe(true);
  expect(thread.messages[4].runs[0]).toMatchObject({ href: url, text: 'Read the article', confirm: false });
  expect(thread.messages[5].runs[0]).toMatchObject({ href: url, confirm: true });
});

test('a matched attachment skips the device URL preview lookup', async () => {
  const url = 'https://example.com/article';
  const ops: string[] = [];
  const native = {
    available: true, watch() {},
    async later({ op }: { op: string }) {
      ops.push(op);
      return op === 'messages' ? { atStart: true, settling: false, firstUnread: '', messages: [
        { ...message('attached', url), articlePreviews: [{ url, title: 'Article', summary: '', imageKey: '', width: 0, height: 0 }] },
      ] } : {};
    },
  };
  const thread = await answer('loadMessages', ['!article:example.org', true, 'Other', 0, 'matrix', 'thread'],
    {} as never, {} as never, native as never);
  expect(thread.messages[0]).toMatchObject({ linkOnly: true, hasAttachedCard: true, card: { title: 'Article' } });
  expect(ops).not.toContain('linkPreviews');
});

test('text moves below the card while notices and old snapshots keep their order', () => {
  const url = 'https://example.com/article';
  const rows = [
    { ...message('text', `Read ${url}`), isText: true },
    { ...message('notice', `Read ${url}`), isText: false },
    message('cached', `Read ${url}`),
  ];
  const thread = app.threadOf({ atStart: true, firstUnread: '', settling: false, messages: rows } as never,
    '!room:example.org', true, 'Other', 0, 'matrix', false);
  expect(thread.messages.map(row => row.articleFirst)).toEqual([true, false, false]);

  const ui = contract();
  const layout = view('details.contract', 'column position="relative" gap=6 width=(articleFirst');
  const visible = (articleFirst: boolean, linkOnly = false) =>
    draw(layout, (src, locals) => ui.eval(src, locals), { articleFirst, linkOnly, preview: card(url) })
      .map(({ node }) => node.code.startsWith('LinkBalloonBody(') ? 'text' : node.code.includes('testId=`card-${identifier}`') ? 'card' : '')
      .filter(Boolean);
  expect(visible(true)).toEqual(['card', 'text']);
  expect(visible(false)).toEqual(['text', 'card']);
  expect(visible(true, true)).toEqual(['card']);
});

test('completing a visible link preview updates only linkPreviews without reloading the chat', async () => {
  await startSession('store-links-1');
  const cachedUrls = Array.from({ length: 100 }, (_, i) => `https://example.com/cached-${i}?ref=a`);
  const newUrl = 'https://example.org/new-page/?x=1#top';
  const disk = new Map<string, Card>(cachedUrls.map((u) => [u, card(u)]));
  const messages = [...cachedUrls, newUrl].map((u, i) => message(`m-${i}`, u, 1000 + i));
  const counts = { messages: 0, saveSnapshot: 0, linkPreviews: 0, lookedUpUrls: 0, fetchedUrls: 0 };
  const watchers = new Map<string, Set<string>>();

  const makeNative = (source: string) => ({
    available: true,
    watch(topic: string) {
      if (!watchers.has(topic)) watchers.set(topic, new Set());
      watchers.get(topic)!.add(source);
    },
    async later(req: { op: string; known?: string[]; fetch?: string[] }) {
      if (req.op === 'messages') {
        counts.messages++;
        return { atStart: true, settling: false, firstUnread: '', messages };
      }
      if (req.op === 'saveSnapshot') {
        counts.saveSnapshot++;
        return { ok: true };
      }
      if (req.op === 'linkPreviews') {
        counts.linkPreviews++;
        counts.lookedUpUrls += req.known?.length ?? 0;
        counts.fetchedUrls += req.fetch?.length ?? 0;
        return { items: (req.known ?? []).map((u) => disk.get(u)).filter(Boolean) };
      }
      return {};
    },
  });

  const visible = [...cachedUrls.slice(-12), newUrl];
  const initialThread = await answer('loadMessages', ['!room-1:example.org', true, 'Other', 0, 'matrix', 'thread'],
    {} as never, {} as never, makeNative('loadMessages') as never);
  expect(initialThread.messages[0].card.state).toBe('ready');
  expect(initialThread.messages.at(-1)!.card.state).toBe('');
  expect(watchers.get('links')).toBeUndefined();

  // the view passes the loaded links that came without a ready card: only the new one.
  const cardless = [newUrl];
  const initialPreviews = await answer('loadLinkPreviews', ['!room-1:example.org', visible, cardless],
    {} as never, {} as never, makeNative('loadLinkPreviews') as never);
  expect(initialPreviews.items).toHaveLength(12);
  expect(counts).toEqual({ messages: 1, saveSnapshot: 1, linkPreviews: 2, lookedUpUrls: 102, fetchedUrls: 1 });
  expect([...(watchers.get('links') ?? [])]).toEqual(['loadLinkPreviews']);

  // The visible fetch finishes and emits topic "links".
  disk.set(newUrl, card(newUrl));
  const notified = [...(watchers.get('links') ?? [])];
  expect(notified).toEqual(['loadLinkPreviews']);

  const updated = await answer('loadLinkPreviews', ['!room-1:example.org', visible, cardless],
    {} as never, {} as never, makeNative('loadLinkPreviews') as never);
  expect(updated.items.find((c) => c.url === newUrl)).toEqual(card(newUrl));
  expect(counts).toEqual({ messages: 1, saveSnapshot: 1, linkPreviews: 3, lookedUpUrls: 103, fetchedUrls: 2 });

  // A subsequent transcript refresh skips all 101 already-ready cached URLs.
  await answer('loadMessages', ['!room-1:example.org', true, 'Other', 0, 'matrix', 'thread'],
    {} as never, {} as never, makeNative('loadMessages') as never);
  expect(counts).toEqual({ messages: 2, saveSnapshot: 2, linkPreviews: 3, lookedUpUrls: 103, fetchedUrls: 2 });
});

test('an in-flight preview that finishes after scrolling stays checked via known without refetching', async () => {
  const firstUrl = 'https://example.com/first';
  const nextUrl = 'https://example.com/next';
  // neither message came with a ready card, so the view passes both until the chat reloads.
  const cardless = [firstUrl, nextUrl];
  const disk = new Map<string, Card>([[nextUrl, card(nextUrl)]]);
  const requests: { known: string[]; fetch: string[] }[] = [];
  const native = {
    available: true,
    watch() {},
    async later(req: { op: string; known: string[]; fetch: string[] }) {
      requests.push({ known: req.known, fetch: req.fetch });
      return { items: req.known.map((u) => disk.get(u)).filter(Boolean) };
    },
  };

  const started = await answer('loadLinkPreviews', ['!room-scroll:example.org', [firstUrl], cardless],
    {} as never, {} as never, native as never);
  expect(started.items).toEqual([card(nextUrl)]);
  expect(requests).toEqual([{ known: [firstUrl, nextUrl], fetch: [firstUrl] }]);

  // Scroll moves firstUrl out of the visible window before its fetch completes.
  const scrolled = await answer('loadLinkPreviews', ['!room-scroll:example.org', [nextUrl], cardless],
    {} as never, {} as never, native as never);
  expect(scrolled.items).toEqual([card(nextUrl)]);
  expect(requests[1]).toEqual({ known: [firstUrl], fetch: [] });

  // firstUrl finishes: next refresh picks it up via known without passing it in fetch.
  disk.set(firstUrl, card(firstUrl));
  const finished = await answer('loadLinkPreviews', ['!room-scroll:example.org', [nextUrl], cardless],
    {} as never, {} as never, native as never);
  expect(finished.items.map((c) => c.url)).toEqual([firstUrl, nextUrl]);
  expect(requests[2]).toEqual({ known: [firstUrl], fetch: [] });

  // Once ready, scrolling again makes zero native calls and preserves both cards.
  const cached = await answer('loadLinkPreviews', ['!room-scroll:example.org', [nextUrl], cardless],
    {} as never, {} as never, native as never);
  expect(cached.items.map((c) => c.url)).toEqual([firstUrl, nextUrl]);
  expect(requests).toHaveLength(3);
});

test('room switching isolates preview lists and ignores stale completions from the previous room', async () => {
  const urlA = 'https://example.com/room-a';
  const urlB = 'https://example.com/room-b';
  let resolveA!: (value: { items: Card[] }) => void;
  const requests: { known: string[]; fetch: string[] }[] = [];
  const native = {
    available: true,
    watch() {},
    later(req: { op: string; known: string[]; fetch: string[] }) {
      requests.push({ known: req.known, fetch: req.fetch });
      if (req.known.includes(urlA)) {
        return new Promise<{ items: Card[] }>((resolve) => { resolveA = resolve; });
      }
      return Promise.resolve({ items: [card(urlB)] });
    },
  };

  const pendingA = answer('loadLinkPreviews', ['!room-a:example.org', [urlA], [urlA]],
    {} as never, {} as never, native as never);
  const switchedB = await answer('loadLinkPreviews', ['!room-b:example.org', [urlB], [urlB]],
    {} as never, {} as never, native as never);
  expect(switchedB.items).toEqual([card(urlB)]);
  expect(requests[1]).toEqual({ known: [urlB], fetch: [urlB] });

  resolveA({ items: [card(urlA)] });
  await pendingA;

  // Room B still only exposes Room B's cards, and switching back to Room A reuses cached urlA.
  const stillB = await answer('loadLinkPreviews', ['!room-b:example.org', [urlB], [urlB]],
    {} as never, {} as never, native as never);
  expect(stillB.items).toEqual([card(urlB)]);
  expect(requests).toHaveLength(2);

  const backToA = await answer('loadLinkPreviews', ['!room-a:example.org', [urlA], [urlA]],
    {} as never, {} as never, native as never);
  expect(backToA.items).toEqual([card(urlA)]);
  expect(requests).toHaveLength(2);
});

test('failed previews stay out of ready items and defer to native negative-cache expiry', async () => {
  const badUrl = 'https://example.com/broken';
  const disk = new Map<string, Card>();
  const requests: { known: string[]; fetch: string[] }[] = [];
  const native = {
    available: true,
    watch() {},
    async later(req: { op: string; known: string[]; fetch: string[] }) {
      requests.push({ known: req.known, fetch: req.fetch });
      return { items: req.known.map((u) => disk.get(u)).filter(Boolean) };
    },
  };

  await answer('loadLinkPreviews', ['!room-fail:example.org', [badUrl], [badUrl]],
    {} as never, {} as never, native as never);
  disk.set(badUrl, card(badUrl, 'none'));

  // Negative cache returns state "none": omitted from ready items and no longer checked off screen.
  const failed = await answer('loadLinkPreviews', ['!room-fail:example.org', [badUrl], [badUrl]],
    {} as never, {} as never, native as never);
  expect(failed.items).toEqual([]);

  // Moving offscreen does not keep polling the failed URL.
  const offscreen = await answer('loadLinkPreviews', ['!room-fail:example.org', [], [badUrl]],
    {} as never, {} as never, native as never);
  expect(offscreen.items).toEqual([]);
  expect(requests).toHaveLength(2);

  // If native expires the negative cache after 24h and later returns a ready preview, it updates.
  disk.set(badUrl, card(badUrl, 'ready'));
  const recovered = await answer('loadLinkPreviews', ['!room-fail:example.org', [badUrl], [badUrl]],
    {} as never, {} as never, native as never);
  expect(recovered.items).toEqual([card(badUrl, 'ready')]);
});

test('sign-out discards an in-flight preview response without repopulating the cache', async () => {
  await startSession('store-links-2');
  const url = 'https://example.com/late-after-signout';
  let resolveLate!: (value: { items: Card[] }) => void;
  const native = {
    available: true,
    watch() {},
    later: () => new Promise<{ items: Card[] }>((resolve) => { resolveLate = resolve; }),
  };

  const pending = answer('loadLinkPreviews', ['!room-late:example.org', [url], [url]],
    {} as never, {} as never, native as never);
  await signOut();
  resolveLate({ items: [card(url)] });
  await expect(pending).rejects.toThrow('session changed');

  // After signing back in, the old session's card is not reused.
  await startSession('store-links-3');
  let called = 0;
  const emptyNative = {
    available: true,
    watch() {},
    async later() { called++; return { items: [] }; },
  };
  const fresh = await answer('loadLinkPreviews', ['!room-late:example.org', [url], [url]],
    {} as never, {} as never, emptyNative as never);
  expect(fresh.items).toEqual([]);
  expect(called).toBe(1);
});

test('a fresh realm keeps a card that finished after it scrolled away, from the view\'s links alone', async () => {
  // Exact 3 runs each data call in a new JavaScript realm: nothing in app.ts survives between calls.
  const fresh = async () => (await import(`./app.ts?realm=${crypto.randomUUID()}`)).answer as typeof answer;
  const url = 'https://example.com/fresh-realm';
  const disk = new Map<string, Card>();
  const requests: { known: string[]; fetch: string[] }[] = [];
  const native = {
    available: true,
    watch() {},
    call: () => ({ store: 'realm' }),
    async later(req: { op: string; known: string[]; fetch: string[] }) {
      requests.push({ known: req.known, fetch: req.fetch });
      return { items: req.known.map((u) => disk.get(u)).filter(Boolean) };
    },
  };

  // the two calls below really run in separate module copies, not the one imported above.
  const copy = await fresh();
  expect(copy).not.toBe(answer);
  expect(await fresh()).not.toBe(copy);

  const started = await copy('loadLinkPreviews', ['!room-realm:example.org', [url], [url]],
    {} as never, {} as never, native as never);
  expect(started.items).toEqual([]);

  // Its fetch ends after the reader scrolled away; the next call is a new realm with no `cards`.
  disk.set(url, card(url));
  const away = await (await fresh())('loadLinkPreviews', ['!room-realm:example.org', [], [url]],
    {} as never, {} as never, native as never);
  expect(away.items).toEqual([card(url)]);
  expect(requests).toEqual([{ known: [url], fetch: [url] }, { known: [url], fetch: [] }]);
});
