import { expect, test } from 'bun:test';
import { contract } from './contract-harness.ts';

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

function sending(message: Row | undefined) {
  type Draft = { room: string; text: string; replyTo: string; attachments: unknown[] };
  const draft: Draft = { room: '!a', text: 'See you at 9', replyTo: '', attachments: [] };
  const app = contract({
    ...screen({ messages: message ? [message] : [] }), get composer() { return this.composers[0]!; }, composers: [draft], savedDraft: draft, recording: 'idle',
    frame: () => ({ unavailable: false, provisional: false, x: 0, y: 700, width: 300, height: 48 }),
    composerOf: (all: Draft[], room: string) => all.find(c => c.room === room),
    withComposer: (all: Draft[], next: Draft) => all.map(c => c.room === next.room ? next : c),
    performanceNow: () => 0, composerReady: true, editing: '', replyRoom: '', composerFocus: false,
    session: { userId: '@me:example.org' }, shown: 1, flightSerial: 0, roomList: { rooms: [] },
  }, { sent: {}, keptDraft: {} });
  app.act('post');
  expect(app.read('flightDraft')).toBe(draft.text);
  return { app, text: () => (app.read('composers') as Draft[])[0]!.text };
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
  expect(app.sends).toMatchObject([{ mutation: 'markedRead', args: ['!a', ''] }]);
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
