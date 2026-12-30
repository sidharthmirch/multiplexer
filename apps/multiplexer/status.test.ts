import { expect, mock, test } from 'bun:test';
import { onDevice } from './native-stand-in.ts';
import { attr, content, contract as harness, draw, view } from './contract-harness.ts';
import type { Result, Write } from './app.contract.d.ts';

mock.module('@exact/clipboard', () => ({ ClipboardItem: class {}, write: async () => {} }));
mock.module('@exact/notifications', () => ({
  clearAppBadge: async () => {}, closeNotification: async () => {}, notificationStatus: async () => ({}),
  setAppBadge: async () => {}, showNotification: async () => {},
}));
const app = await import('./app.ts');
const answer = onDevice(app.answer);
const { overlay, statusOf } = app;
const own = { isOwn: true, state: 'sent', readers: [] as { name: string; time: number }[], isDelivered: false };
const ana = { name: 'Ana', time: 2000 }, ben = { name: 'Ben', time: 3000 };

test('an own message is sent until its delivery or a reader is known', () => {
  expect(statusOf(own, false)).toEqual({ status: 'Sent', statusTime: 0, ticks: 1 });
  expect(statusOf({ ...own, isDelivered: undefined }, false)).toEqual({ status: 'Sent', statusTime: 0, ticks: 1 });
});

test('a delivery report advances the receipt to delivered', () => {
  expect(statusOf({ ...own, isDelivered: true }, false)).toEqual({ status: 'Delivered', statusTime: 0, ticks: 2 });
  expect(statusOf({ ...own, isDelivered: true }, true)).toEqual({ status: 'Delivered', statusTime: 0, ticks: 2 });
});

test('a read own message has a read receipt, delivered or not', () => {
  expect(statusOf({ ...own, readers: [ana] }, false)).toEqual({ status: 'Read', statusTime: 2000, ticks: 3 });
  expect(statusOf({ ...own, isDelivered: true, readers: [ana, ben] }, false)).toEqual({ status: 'Read', statusTime: 3000, ticks: 3 });
  expect(statusOf({ ...own, readers: [ana, ben] }, true)).toEqual({ status: 'Seen by Ana and Ben', statusTime: 0, ticks: 3 });
});

test('an own pending message says sending with no receipt, even if delivery metadata is present', () => {
  expect(statusOf({ ...own, state: 'sending', isDelivered: true }, false)).toEqual({ status: 'Sending…', statusTime: 0, ticks: 0 });
});

test('a failed message leaves the status line empty for the retry controls', () => {
  expect(statusOf({ ...own, state: 'failed' }, false)).toEqual({ status: '', statusTime: 0, ticks: 0 });
});

test('waiting, blocked and permanently failed transcript rows use the baseline send actions', () => {
  const app = harness();
  const issue = view('app.contract', 'if canRetrySend(m.state)');
  const render = (m: { id: string; state: string }) => draw(
    { code: '', children: [issue] }, (src, locals) => app.eval(src, { holdsQueue: 'head', ...locals }), { m },
  ).map(({ node }) => node);

  for (const m of [{ id: 'head', state: 'waiting' }, { id: 'later', state: 'waiting' }, { id: 'refused', state: 'failed' }]) {
    const nodes = render(m);
    const label = nodes.find(node => node.code.startsWith('text sendIssueLabel'))!;
    expect(app.eval(content(label), { m })).toBe(m.state === 'failed' ? 'Failed' : 'Waiting to send');
    const buttons = nodes.filter(node => node.code.startsWith('button '));
    expect(buttons.map(node => [attr(node, 'press'), attr(node, 'disabled'), content(node.children[0]!)])).toEqual([
      ['retry(m.id)', 'pending(retried)', '"Try Again"'],
      ['discard(m.id)', 'pending(discarded)', '"Delete"'],
    ]);
    expect(attr(buttons[1]!, 'destructive')).toBe('true');

    const merged = harness({
      nav: [{ id: 1, name: 'home', params: [] }, { id: 2, name: 'room', params: { id: '!child:server' } }],
      roomList: { rooms: [{ id: '!child:server', foldedInto: 'merged' }, { id: 'merge:merged', mergeId: 'merged' }] },
    });
    merged.act('retry', m.id);
    merged.act('discard', m.id);
    expect(merged.sends.map(s => [s.source, ...s.args])).toEqual([
      ['retryMessage', '!child:server', m.id], ['discardMessage', '!child:server', m.id],
    ]);
  }
  expect(render({ id: 'sending', state: 'sending' })).toEqual([]);
  expect(render({ id: 'sent', state: 'sent' })).toEqual([]);
});

test("another person's message never has an outgoing receipt", () => {
  expect(statusOf({ ...own, isOwn: false, isDelivered: true }, false)).toEqual({ status: '', statusTime: 0, ticks: 0 });
  expect(statusOf({ ...own, isOwn: false, readers: [ana] }, true)).toEqual({ status: 'Seen by Ana', statusTime: 0, ticks: 0 });
});

test('a direct reply keeps the outgoing marker and a fast acknowledgement transfers it once', async () => {
  const raw = (id: string, isOwn: boolean) => ({
    ...own, id, event: id, sender: isOwn ? 'me' : 'other', senderName: 'Name', isOwn, time: 4000,
    body: 'Message', audio: {}, video: {}, file: {}, reply: {},
  });
  const first = { ...raw('first', true), isDelivered: true };
  const second = { ...raw('second', true), state: 'sending', event: '' };
  const messages = [first, raw('reply', false)];
  const native = { available: true, watch: () => {}, later: async () => ({ atStart: true, settling: false, firstUnread: '', messages }) };
  const statuses = async () => (await answer('loadMessages', ['markers', true, 'Name', 0, 'signal', 'thread'],
    {} as never, {} as never, native as never)).messages.map(m => m.status);
  expect(await statuses()).toEqual(['Delivered', '']);
  messages.push(second);
  expect(await statuses()).toEqual(['Delivered', '', 'Sending…']);
  second.state = 'failed';
  expect(await statuses()).toEqual(['Delivered', '', '']);
  second.state = 'sent';
  second.event = 'second';
  expect(await statuses()).toEqual(['', '', 'Sent']);
  messages.push(raw('next', false));
  expect(await statuses()).toEqual(['', '', 'Sent', '']);
});

test('leaving the foreground stops the typing listener without sending a typing notice', async () => {
  const watch = mock((_key: string) => {});
  const later = mock(async ({ roomId }: { op: string; roomId: string }) => ({ room: roomId, active: roomId !== '' }));
  const load = (room: string) => answer('loadTyping', [room], {} as never, {} as never, { available: true, watch, later } as never);
  expect(await load('room')).toEqual({ room: 'room', active: true });
  expect(await load('')).toEqual({ room: '', active: false });
  expect(watch.mock.calls).toEqual([['typing']]);
  expect(later.mock.calls).toEqual([[{ op: 'typing', roomId: 'room' }], [{ op: 'typing', roomId: '' }]]);
});

const raw = (id: string, isOwn = true) => ({
  ...own, id, event: id, isOwn, sender: isOwn ? 'me' : 'other', senderName: isOwn ? 'Me' : 'Ana',
  time: 4000, isDelivered: isOwn, body: 'Hello', audio: {}, video: {}, file: {}, reply: {},
});
const transcript = (room: string, messages: ReturnType<typeof raw>[], direct = true) => {
  const native = { available: true, watch() {}, later: async () => ({ atStart: true, settling: false, firstUnread: '', messages }) };
  return async () => (await answer('loadMessages', [room, direct, direct ? 'Ana' : 'Study group', 0, 'signal', 'thread'],
    {} as never, {} as never, native as never)).messages;
};

test('a direct read marker separates runs until the newer message is read', async () => {
  const first = { ...raw('a'), readers: [ana] };
  const next = raw('b');
  const load = transcript('read-boundary', [first, next]);
  expect(await load()).toMatchObject([
    { status: 'Read', statusTime: ana.time, ticks: 3, endsRun: true, readBreak: true },
    { status: 'Delivered', ticks: 2, readBreak: false },
  ]);
  next.readers = [{ ...ana, time: 5000 }];
  expect(await load()).toMatchObject([
    { status: '', endsRun: false, readBreak: false },
    { status: 'Read', statusTime: 5000, ticks: 3, readBreak: false },
  ]);
});

test('incoming messages leave the direct read and delivery markers on their own rows', async () => {
  const first = { ...raw('first'), readers: [ana] };
  const next = raw('next');
  const incoming = { ...raw('reply', false), readers: [ben] };
  const load = transcript('interleaved', [first, incoming, next, raw('latest', false)]);
  expect(await load()).toMatchObject([
    { status: 'Read', ticks: 3, endsRun: true, readBreak: false },
    { status: '', ticks: 0, readBreak: false },
    { status: 'Delivered', ticks: 2, endsRun: true, readBreak: false },
    { status: '', ticks: 0, readBreak: false },
  ]);
  next.readers = [{ ...ana, time: 5400 }];
  expect((await load()).map(m => m.status)).toEqual(['', '', 'Read', '']);
});

test('group readers stay on the latest outgoing and incoming messages without a direct read break', async () => {
  const old = { ...raw('old'), readers: [ana] };
  const latest = raw('latest');
  const incoming = { ...raw('incoming', false), readers: [ben] };
  const load = transcript('group-readers', [old, latest, incoming], false);
  expect(await load()).toMatchObject([
    { status: '', ticks: 0, endsRun: false, readBreak: false },
    { status: 'Delivered', ticks: 2, readBreak: false },
    { status: 'Seen by Ben', ticks: 0, readBreak: false },
  ]);
  latest.readers = [ana, ben];
  const read = await load();
  expect(read).toMatchObject([
    { status: '', ticks: 0, endsRun: false, readBreak: false },
    { status: 'Seen by Ana and Ben', ticks: 3, readBreak: false },
    { status: 'Seen by Ben', ticks: 0, readBreak: false },
  ]);
  expect(read.map(m => [m.focusStatus, m.focusTime, m.focusTicks])).toEqual(read.map(m => [m.status, m.statusTime, m.ticks]));
});

test('each focused exchange keeps its own read and confirmed messages independently of the main receipts', async () => {
  const root = { ...raw('a'), readers: [ana] };
  const delivered = { ...raw('b'), reply: { event: 'a' } };
  const newer = { ...raw('other'), readers: [ben] };
  const load = transcript('focus-read', [
    root, { ...raw('middle'), reply: { event: 'a' } }, delivered,
    { ...raw('incoming', false), reply: { event: 'b' }, readers: [ben] },
    { ...raw('standalone'), isDelivered: false }, newer, raw('latest'),
  ]);
  const rows = await load();
  expect(rows.map(m => m.status)).toEqual(['', '', '', '', '', 'Read', 'Delivered']);
  expect(rows.map(m => [m.focusStatus, m.focusTime, m.focusTicks])).toEqual([
    ['Read', ana.time, 3], ['', 0, 0], ['Delivered', 0, 2], ['', 0, 0],
    ['Sent', 0, 1], ['Read', ben.time, 3], ['Delivered', 0, 2],
  ]);
  delivered.readers = [{ ...ana, time: 5000 }];
  expect((await load()).slice(0, 3).map(m => [m.focusStatus, m.focusTime])).toEqual([['', 0], ['', 0], ['Read', 5000]]);
  delivered.readers = [];
  root.readers = [];
  expect((await load()).slice(0, 3).map(m => m.focusStatus)).toEqual(['', '', 'Delivered']);
});

test('pending replies keep only the newest pending label per exchange through overlays and echoes', async () => {
  const a = { ...raw('a'), readers: [ana] };
  const b = raw('b');
  const root = await transcript('focus-send', [a, b])();
  const base: Result<'loadMessages'> = {
    room: 'focus-send', atStart: true, group: false, firstUnread: '', openAtUnread: false, settling: false, cached: false, refusedEdit: { message: '', text: '' }, messages: root,
  };
  const send = (id: number, parent: string): Write => ({
    id, mutation: 'sent', source: 'sendMessage', args: [base.room, 'Yes', parent, 'send-' + id, 'me', 4100],
    answered: false, keep() {},
  });
  const writes = [send(1, 'a'), send(2, 'a'), send(3, 'b')];
  const project = (thread: typeof base) => overlay('loadMessages', [base.room, true, 'Ana', 0, 'signal', 'thread'], thread, writes) ?? thread;
  const pending = project(base);
  expect(pending.messages.map(m => m.status)).toEqual(['Read', 'Delivered', '', '', 'Sending…']);
  expect(pending.messages.map(m => m.focusStatus)).toEqual(['Read', 'Delivered', '', 'Sending…', 'Sending…']);
  const echo = { ...raw('native'), presentationId: 'send-1', reply: { event: 'a' } };
  const messages = await transcript('focus-send', [a, b, echo])();
  expect(project({ ...base, messages }).messages.map(m => m.focusStatus)).toEqual(['Read', 'Delivered', 'Delivered', 'Sending…', 'Sending…']);
  expect(root.map(m => m.focusStatus)).toEqual(['Read', 'Delivered']);
});
