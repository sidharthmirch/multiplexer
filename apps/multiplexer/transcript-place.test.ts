import { expect, test } from 'bun:test';
import { contract } from './contract-harness.ts';

type Row = { id: string; presentationId: string; state?: string; isOwn?: boolean; senderName?: string; startsGroup?: boolean; showName?: boolean };
const row = (id: string, more: Partial<Row> = {}): Row => ({ id, presentationId: id, state: 'sent', isOwn: false, senderName: 'Ada', startsGroup: false, showName: false, ...more });
const rows = (from: number, to: number) => Array.from({ length: to - from + 1 }, (_, i) => row(`m${from + i}`));

const screen = (thread: Record<string, unknown> = {}, more: Record<string, unknown> = {}) => ({
  openRoom: '!a', page: { visibilityState: 'visible' }, showingDots: false, replying: false,
  viewport: { prefersReducedMotion: false, accessibilityTextSize: false }, composerSurface: { desktop: false }, openMerge: undefined,
  thread: { room: '!a', group: false, atStart: false, atEnd: true, firstUnread: '', openAtUnread: false, settling: false, cached: false, messages: rows(21, 40), ...thread },
  frame: () => ({ unavailable: true }), ...more,
});
const scrolls = (app: ReturnType<typeof contract>) => app.calls.filter(c => c[0] === 'scrollIntoView');

function sending(message: Row | undefined) {
  type Draft = { room: string; text: string; replyTo: string };
  const draft: Draft = { room: '!a', text: 'See you at 9', replyTo: '' };
  const app = contract({
    ...screen({ messages: message ? [message] : [] }), composer: draft, composers: [draft], savedDraft: draft, recording: 'idle',
    frame: () => ({ unavailable: false, provisional: false, x: 0, y: 700, width: 300, height: 48 }),
    composerOf: (all: Draft[], room: string) => all.find(c => c.room === room),
    withComposer: (all: Draft[], next: Draft) => all.map(c => c.room === next.room ? next : c),
    performanceNow: () => 0,
  });
  app.act('beginSendFlight', 'send-1', false);
  return { app, text: () => (app.read('composers') as Draft[])[0]!.text };
}

test('a send the server refuses at once empties the composer: its bubble has the text', () => {
  const { app, text } = sending(row('txn', { presentationId: 'send-1', state: 'failed', isOwn: true }));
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
