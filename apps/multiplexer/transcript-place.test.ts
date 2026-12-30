import { expect, test } from 'bun:test';
import { attr, contract, view } from './contract-harness.ts';

type Row = { id: string; presentationId: string; state?: string; isOwn?: boolean; senderName?: string; startsGroup?: boolean; showName?: boolean };
const row = (id: string, more: Partial<Row> = {}): Row => ({ id, presentationId: id, state: 'sent', isOwn: false, senderName: 'Ada', startsGroup: false, showName: false, ...more });
const rows = (from: number, to: number) => Array.from({ length: to - from + 1 }, (_, i) => row(`m${from + i}`));

const screen = (thread: Record<string, unknown> = {}, more: Record<string, unknown> = {}) => ({
  openRoom: '!a', page: { visibilityState: 'visible' }, showingDots: false, replying: false,
  viewport: { prefersReducedMotion: false, accessibilityTextSize: false }, composerSurface: { desktop: false }, openMerge: undefined,
  thread: { room: '!a', group: false, atStart: false, atEnd: true, firstUnread: '', openAtUnread: false, settling: false, cached: false, refusedEdit: { message: '', text: '' }, messages: rows(21, 40), ...thread },
  frame: () => ({ unavailable: true }), ...more,
});
const scrolls = (app: ReturnType<typeof contract>) => app.calls.filter(c => c[0] === 'scrollIntoView');

type ComposerOptions = {
  draft?: string;
  thread?: Record<string, unknown>;
  world?: Record<string, unknown>;
  compose?: { replyTo?: string; attachments?: unknown[] };
};

function textComposer(message: Row | undefined, options: ComposerOptions = {}) {
  type Draft = { room: string; text: string; replyTo: string; attachments: unknown[] };
  const draft: Draft = { room: '!a', text: options.draft ?? 'See you at 9', replyTo: '', attachments: [], ...options.compose };
  const frames: string[] = [];
  const app = contract({
    ...screen({ messages: message ? [message] : [], ...options.thread }), get composer() { return this.composers[0]!; }, composers: [draft], savedDraft: draft, recording: 'idle',
    frame: (id: string) => { frames.push(id); return { unavailable: false, provisional: false, x: 0, y: 700, width: 300, height: 48 }; },
    composerOf: (all: Draft[], room: string) => all.find(c => c.room === room),
    withComposer: (all: Draft[], next: Draft) => all.map(c => c.room === next.room ? next : c),
    performanceNow: () => 0, composerReady: true, editing: '', replyRoom: '', composerFocus: false,
    session: { userId: '@me:example.org' }, shown: 1, flightSerial: 0, roomList: { rooms: [] }, heldId: '',
    ...options.world,
  }, { sent: {}, keptDraft: {} }, ['sentAway']);
  return { app, frames, draft, text: () => (app.read('composers') as Draft[])[0]!.text };
}

function sending(message: Row | undefined) {
  const fixture = textComposer(message);
  const { app, draft } = fixture;
  app.act('post');
  expect(app.read('flightDraft')).toBe(draft.text);
  return fixture;
}

test('a send the server refuses at once empties the composer: its bubble has the text', () => {
  const { app, text } = sending(row('txn', { presentationId: 'send-1-1', state: 'failed', isOwn: true }));
  app.act('animateSend');
  expect(text()).toBe('');
  expect(app.read('flying')).toBe(false);
});

test('a send that never became a bubble keeps its text in the composer', () => {
  const { app, text } = sending(undefined);
  app.resource('sent', { failed: true });
  app.act('animateSend');
  app.pass(10);
  expect(text()).toBe('See you at 9');
});

const phone = { phone: true, desktop: false };
const firstSend = row('send-1-1', { state: 'sending', isOwn: true });
const secondSend = row('send-1-2', { state: 'sending', isOwn: true });
const transcript = view('app.contract', 'list id="transcript"');
const messageRow = view('app.contract', 'column id=`row-${m.id}`');
const textBubble = view('app.contract', 'box id=`bubble-${m.id}`');
const paint = (app: ReturnType<typeof contract>, m: Row) => ({
  opacity: app.eval(attr(textBubble, 'opacity')!, { m }),
  translate: app.eval(attr(messageRow, 'translate')!, { m }),
  transition: app.eval(attr(messageRow, 'transition')!, { m }),
});
const scrollBehavior = (app: ReturnType<typeof contract>) => app.eval(attr(transcript, 'scroll-behavior')!);
const instantAt = (m: Row) => ['scrollIntoView', 'transcript', m.presentationId, { offset: 1000000, behavior: 'instant' }];

test('an iPhone live-end text uses the real row immediately and settles only that row', () => {
  const old = { ...row('old', { isOwn: true }), ticks: 2, status: 'Delivered', statusTime: 800 };
  const { app, frames, text } = textComposer(undefined, {
    draft: 'Line one\nLine two', world: { composerSurface: phone }, thread: { messages: [old] },
  });
  app.act('post');
  const thread = app.read('thread') as object;
  app.set({ thread: { ...thread, messages: [old, firstSend] } });

  expect(app.sends.filter(send => send.mutation === 'sent')).toEqual([{
    mutation: 'sent', source: 'sendMessage', args: ['!a', 'Line one\nLine two', '', firstSend.presentationId, '@me:example.org', 1, true],
  }]);
  expect(text()).toBe('');
  expect(app.read('flightPhase')).toBe(0);
  expect(app.read('flying')).toBe(false);
  expect(app.read('flightHoldsField')).toBe(false);
  expect(app.read('flightOriginId')).toBe('');
  expect(frames).toEqual([]);
  expect(app.calls.filter(c => c[0] === 'focus' || c[0] === 'blur')).toEqual([]);
  expect(app.read('retainReceipt')).toBe(true);
  expect(app.read('priorReceipt')).toBe('old');
  expect(scrollBehavior(app)).toBe('auto');
  expect(paint(app, firstSend)).toEqual({ opacity: 1, translate: '0px 4px', transition: 'background-color 600ms ease, translate 110ms ease-out' });
  expect(paint(app, old)).toEqual({ opacity: 1, translate: '0px 0px', transition: 'background-color 600ms ease' });
  expect(attr(textBubble, 'translate')).toBeUndefined();
  expect(scrolls(app)).toEqual([]);

  app.pass(1);
  expect(scrolls(app)).toEqual([instantAt(firstSend)]);
  expect(paint(app, firstSend)).toMatchObject({ opacity: 1, translate: '0px 0px' });
  expect(scrollBehavior(app)).toBe('smooth');

  app.answer('sent', { ok: true, room: '!a', id: 'native-1' });
  const echo = { ...firstSend, id: 'native-1', state: 'sent' };
  for (const messages of [[old, echo], [old], [old, echo]]) {
    app.set({ thread: { ...thread, messages } });
    app.pass(120);
    expect(paint(app, echo)).toMatchObject({ translate: '0px 0px' });
    expect(scrolls(app)).toEqual([instantAt(firstSend)]);
  }
});

test('Reduce Motion keeps the iPhone send and positioning instant with no settle', () => {
  const { app } = textComposer(undefined, {
    world: { composerSurface: phone, viewport: { prefersReducedMotion: true }, composerFocus: true },
  });
  app.act('post');
  app.set({ thread: { ...screen().thread, messages: [firstSend] } });
  expect(app.read('flightOriginId')).toBe('');
  expect(paint(app, firstSend)).toEqual({ opacity: 1, translate: '0px 0px', transition: 'background-color 600ms ease' });
  expect(app.calls.filter(c => c[0] === 'focus')).toEqual([['focus', 'composer']]);
  app.pass(1);
  expect(scrolls(app)).toEqual([instantAt(firstSend)]);
});

test('instant positioning waits for the matching row, even after local acceptance', () => {
  const old = { ...row('old', { isOwn: true }), ticks: 2, status: 'Delivered', statusTime: 800 };
  const { app } = textComposer(undefined, { world: { composerSurface: phone }, thread: { messages: [old] } });
  app.act('post');
  app.answer('sent', { ok: true, room: '!a', id: 'native-1' });
  app.pass(500);
  expect(scrolls(app)).toEqual([]);
  expect(scrollBehavior(app)).toBe('auto');
  const echo = { ...firstSend, id: 'native-1', state: 'sent' };
  app.set({ thread: { ...screen().thread, messages: [old, echo, row('incoming')] } });
  expect(app.read('retainReceipt')).toBe(true);
  app.pass(1);
  expect(scrolls(app)).toEqual([instantAt(echo)]);
  expect(app.read('retainReceipt')).toBe(false);
});

test('a newer instant send supersedes an armed scroll and settles only its own row', () => {
  const { app, draft } = textComposer(undefined, { world: { composerSurface: phone } });
  app.act('post');
  app.set({ thread: { ...screen().thread, messages: [firstSend] } });
  app.answer('sent', { ok: true, room: '!a', id: 'native-1' });
  app.set({ composers: [draft] });
  app.act('post');
  app.pass(1);
  expect(scrolls(app)).toEqual([]);
  app.set({ thread: { ...screen().thread, messages: [firstSend, secondSend] } });
  expect(app.sends.filter(send => send.mutation === 'sent').map(send => send.args[3])).toEqual(['send-1-1', 'send-1-2']);
  expect(paint(app, firstSend)).toMatchObject({ translate: '0px 0px' });
  expect(paint(app, secondSend)).toMatchObject({ translate: '0px 4px' });
  app.pass(1);
  expect(scrolls(app)).toEqual([instantAt(secondSend)]);
});

test('an instant send cannot position or settle after leaving its route', () => {
  const { app } = textComposer(undefined, { world: { composerSurface: phone } });
  app.act('post');
  app.set({ thread: { ...screen().thread, messages: [firstSend] } });
  const nav = app.read('nav') as object[];
  app.set({ nav: [...nav, { id: 42, name: 'forward', params: [] }] });
  app.act('toSent');
  app.pass(1);
  app.set({ nav });
  app.pass(150);
  expect(scrolls(app)).toEqual([]);
  expect(paint(app, firstSend)).toMatchObject({ translate: '0px 0px' });
  expect(app.read('flightOriginId')).toBe('');
});

test('an immediate refusal cancels placement and restores the phone draft', () => {
  const { app, text, draft } = textComposer(undefined, { world: { composerSurface: phone } });
  app.act('post');
  app.fail('sent');
  app.pass(10);
  expect(text()).toBe(draft.text);
  expect(app.read('sentAway')).toBe('');
  expect(app.read('flightOriginId')).toBe('');
  expect(scrolls(app)).toEqual([]);
});

test('a failed row after local acceptance stays in the transcript with Try Again', () => {
  const { app, text } = textComposer(undefined, { world: { composerSurface: phone } });
  app.act('post');
  app.answer('sent', { ok: true, room: '!a', id: 'native-1' });
  const failed = { ...firstSend, id: 'native-1', state: 'failed' };
  app.set({ thread: { ...screen().thread, messages: [failed] } });
  app.pass(10);
  expect(text()).toBe('');
  expect(app.read('flightMessage')).toEqual(failed);
  expect(scrolls(app)).toEqual([instantAt(failed)]);
  const retry = view('app.contract', 'button press=retry(m.id)');
  expect(retry.children[0]?.code).toBe('text "Try Again"');
  app.eval(attr(retry, 'press')!, { m: failed, retry: (id: string) => app.act('retry', id) });
  expect(app.sends.at(-1)).toMatchObject({ mutation: 'retried', args: ['!a', failed.id] });
});

test.each([
  ['iPad', { world: { composerSurface: { phone: false, desktop: false } } }],
  ['desktop', { world: { composerSurface: { phone: false, desktop: true } } }],
  ['reply target without the focused composer', { compose: { replyTo: '$reply' } }],
  ['focused reply', { compose: { replyTo: '$reply' }, world: { replying: true, replyHeight: 240 } }],
  ['edit', { world: { editing: '$edit' } }],
  ['attachment', { compose: { attachments: [{}] } }],
  ['alternate route', { world: { replyRoom: '!other' } }],
  ['forwarding route', { world: { nav: [{ id: 3, name: 'forward', params: [] }] } }],
  ['off-end reader', { world: { atTranscriptEnd: false } }],
  ['off-end loaded thread', { thread: { atEnd: false } }],
  ['cached thread', { thread: { cached: true } }],
  ['stale thread', { thread: { room: '!other' } }],
  ['hidden chat', { world: { page: { visibilityState: 'hidden' } } }],
  ['voice draft', { world: { recording: 'draft' } }],
  ['voice send', { voice: true }],
] satisfies [string, ComposerOptions & { voice?: boolean }][])(
  '%s keeps the existing flight path when it starts a flight', (_name, options) => {
    const { app, frames } = textComposer(undefined, { ...options, world: { composerSurface: phone, ...options.world } });
    app.act('beginSendFlight', firstSend.presentationId, options.voice ?? false);
    expect(app.read('instantTextSend')).toBe(false);
    expect(app.read('flightPhase')).toBe(1);
    expect(app.read('flightOriginId')).toBe(firstSend.presentationId);
    expect(frames.slice(0, 2)).toEqual(['conversation', 'composer-glass']);
  },
);

const unread = { id: '!a', unread: 30, markedUnread: false };
const opened = (thread: Record<string, unknown>, more: Record<string, unknown> = {}) =>
  contract(screen(thread, { roomList: { rooms: [unread] }, ...more }), { thread: { value: undefined } });

test('a chat that showed its kept copy opens at its "New" line', () => {
  const app = opened({ cached: true, settling: true });
  expect(app.read('awaitingNew')).toBe(true);
  app.set({ thread: { ...screen().thread, firstUnread: 'm41', messages: rows(21, 70) } });
  app.act('keepNewLine');
  expect(scrolls(app)).toEqual([['scrollIntoView', 'transcript', 'm41', { offset: -202, behavior: 'instant' }]]);
  expect(app.read('newLine')).toBe('m41');
  expect(app.read('awaitingNew')).toBe(false);
});

test('a reader who left the end of the kept copy stays there when the "New" line arrives', () => {
  const app = opened({ firstUnread: 'm41', messages: rows(21, 70) }, { atTranscriptEnd: false });
  app.act('keepNewLine');
  expect(scrolls(app)).toEqual([]);
  expect(app.read('newLine')).toBe('m41');
});

test('a chat opened at a found message does not move to its "New" line', () => {
  const app = opened({ firstUnread: 'm41', messages: rows(21, 70) }, { jumpRoom: '!a', jumpedTo: 'm25', jumpEvent: '' });
  app.act('keepNewLine');
  expect(scrolls(app).filter(c => c[2] === 'm41')).toEqual([]);
});

test('a chat is not marked read before its "New" line is known', () => {
  const app = opened({ settling: true }, { frame: () => ({ unavailable: false, y: 700, height: 40 }) });
  app.set({ newLineRoom: '' });
  app.pass(5000);
  app.act('scrolled', 0, 900, { scrollTop: 900, scrollHeight: 2000, clientHeight: 800, firstVisibleKey: undefined });
  expect(app.sends).toEqual([]);
  app.act('scrolled', 0, 1200, { scrollTop: 1200, scrollHeight: 2000, clientHeight: 800, firstVisibleKey: undefined });
  app.set({ newLineRoom: '!a' });
  app.pass(1000);
  expect(app.sends).toMatchObject([{ mutation: 'markedRead', args: ['!a'] }]);
});

// the reader rests at the top of m21..m40 when m1..m20 land above.
function landed(more: Record<string, unknown> = {}) {
  const app = contract(screen({ atStart: true, messages: rows(1, 40) }, { roomVisit: 'v/!a', olderFirst: 'm21', olderAsked: 'v/!a', newLineRoom: '!a', ...more }));
  return { app, ids: () => (app.read('transcriptRows') as Row[]).map(m => m.id) };
}

test('older messages stay out of the transcript until the messages being read can keep their place', () => {
  const y: Record<string, number> = { transcript: -62, 'row-~older': 100, 'row-m21': 140, 'row-m22': 200 };
  const { app, ids } = landed({ frame: (id: string) => id in y ? { unavailable: false, y: y[id], height: 40 } : { unavailable: true } });
  expect(ids().slice(0, 3)).toEqual(['~older', 'm21', 'm22']);
  // the first message shown looks as it did: its day header goes only with the move.
  expect((app.read('transcriptRows') as Row[])[1]).toMatchObject({ startsGroup: true });
  app.act('keepPlace');
  expect(ids().slice(0, 3)).toEqual(['~older', 'm1', 'm2']);
  // m22 is 262 under the list's top before and after.
  expect(scrolls(app)).toEqual([['scrollIntoView', 'transcript', 'm22', { offset: -262, behavior: 'instant' }]]);
});

test('older messages that land while a found message is highlighted wait for the highlight to end', () => {
  const { app, ids } = landed({ jumpRoom: '!a', jumpedTo: 'm30' });
  expect(ids()[1]).toBe('m21');
  app.act('clearJump');
  expect(ids()[1]).toBe('m21');
  expect(app.read('olderFirst')).toBe('m21');
});

test('a message found among older messages that just landed shows, and stays when its highlight ends', () => {
  const { app, ids } = landed({ jumpRoom: '!a', jumpedTo: 'm10' });
  expect(ids()[1]).toBe('m1');
  app.act('clearJump');
  expect(ids()[1]).toBe('m1');
});

test('older messages show at once when the first message asked from is gone', () => {
  const { ids } = landed({ olderFirst: 'gone' });
  expect(ids()[1]).toBe('m1');
});
