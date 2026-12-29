import { expect, test } from 'bun:test';
import { attr, contract, draw, view } from './contract-harness.ts';

type Row = { id: string; open: string; merge: string; mergeRooms: { id: string; network: string; numberLabel: string }[]; unread: number; markedUnread: boolean; lastTime: number };
const room = (id: string, more: Partial<Row> = {}): Row => ({ id, open: id, merge: '', mergeRooms: [], unread: 0, markedUnread: false, lastTime: 1, ...more });
const messages = ['m1', 'm2', 'm3'].map(id => ({ id, presentationId: id, state: 'sent', isOwn: false }));
const thread = (more: Record<string, unknown> = {}) => ({ room: '!a', atStart: true, atEnd: true, group: false, firstUnread: '', openAtUnread: false, settling: false,
  cached: false, refusedEdit: { message: '', text: '' }, messages, ...more });
const list = (...rooms: Row[]) => ({ cached: false, unread: 0, rooms });

function open(world: Record<string, unknown> = {}) {
  const app = contract({ openRoom: '!a', page: { visibilityState: 'visible' }, replying: false, session: { userId: '@me' }, composerFocus: false,
    frame: () => ({ unavailable: false, y: 700, height: 40 }), thread: thread(), roomList: list(room('!a', { unread: 2 })), ...world }, { thread: { value: 1 }, roomList: {} });
  app.set({});
  return { app, reads: () => app.sends.filter(s => s.mutation === 'markedRead').map(s => s.args[0]) };
}
const atNewLine = { thread: thread({ firstUnread: 'm2', openAtUnread: true }) };
const scrolledUp = (app: ReturnType<typeof contract>) =>
  app.act('scrolled', 0, 0, { scrollTop: 0, scrollHeight: 3000, clientHeight: 800, firstVisibleKey: undefined });

test('a chat that opens at its "New" line is read at once, and the line stays', () => {
  const { app, reads } = open(atNewLine);
  app.pass(1);
  scrolledUp(app);
  expect(app.read('away')).toBe(true);
  app.pass(20);
  expect(reads()).toEqual(['!a']);
  // the receipt moves past the line.
  app.set({ thread: thread(), roomList: list(room('!a')) });
  app.answer('markedRead', { ok: true });
  app.pass(5000);
  expect([app.read('newLine'), app.read('newLineRoom')]).toEqual(['m2', '!a']);
  expect(reads()).toEqual(['!a']);
});

test('a chat that opens on a message taller than the screen is read at once', () => {
  const { app, reads } = open({ away: true });
  app.pass(20);
  expect(reads()).toEqual(['!a']);
});

test('a chat marked unread by hand is read as it opens', () => {
  const { app, reads } = open({ away: true, roomList: list(room('!a', { markedUnread: true })) });
  app.pass(20);
  expect(reads()).toEqual(['!a']);
});

test('a message that comes below the reader after opening stays unread, until it is seen', () => {
  for (const before of [2, 0]) {
    const { app, reads } = open({ roomList: list(room('!a', { unread: before })) });
    app.pass(20);
    const opened = before > 0 ? ['!a'] : [];
    expect(reads()).toEqual(opened);
    app.set({ roomList: list(room('!a')) });
    scrolledUp(app);
    app.set({ roomList: list(room('!a', { unread: 1, lastTime: 2 })) });
    app.pass(60_000);
    expect(reads()).toEqual(opened);
    app.act('scrolled', 0, 2200, { scrollTop: 2200, scrollHeight: 3000, clientHeight: 800, firstVisibleKey: undefined });
    app.pass(1000);
    expect(reads()).toEqual([...opened, '!a']);
  }
});

test('a preview, a hidden app, a chat behind another screen and a kept copy read nothing', () => {
  const live = { ...atNewLine, peek: thread() };
  const home = [{ id: 1, name: 'home', params: [] }];
  const cases: [string, Record<string, unknown>, Record<string, unknown> | undefined][] = [
    ['a preview', { ...live, openRoom: '', nav: home, aimed: '!a', peeking: true, menuOpen: true }, undefined],
    ['a hidden app', { ...live, page: { visibilityState: 'hidden' } }, { page: { visibilityState: 'visible' } }],
    ['a photo over the chat', { ...live, nav: [...home, { id: 2, name: 'room', params: ['!a'] }, { id: 3, name: 'photo', params: ['!a', 'm1'] }] }, undefined],
    ['a kept copy', { thread: thread({ cached: true, settling: true }) }, { thread: thread({ firstUnread: 'm2' }) }],
    ['another chat\'s messages', { thread: thread({ room: '!b' }) }, { thread: thread() }],
  ];
  for (const [what, world, then] of cases) {
    const { app, reads } = open(world);
    app.pass(60_000);
    app.act('readLeaving');
    expect([what, reads()]).toEqual([what, []]);
    if (!then) continue;
    app.set(then);
    app.pass(20);
    expect([what, reads()]).toEqual([what, ['!a']]);
  }
});

test('a cold start waits for the live list to say what is unread', () => {
  const { app, reads } = open({ away: true, roomList: { ...list(room('!a')), cached: true } });
  app.pass(5000);
  expect(reads()).toEqual([]);
  app.set({ roomList: list(room('!a', { unread: 4 })) });
  app.pass(20);
  expect(reads()).toEqual(['!a']);
});

test('a chat left before its "New" line is known is read as it is left', () => {
  const { app, reads } = open({ away: true, thread: thread({ settling: true }) });
  app.pass(500);
  expect(reads()).toEqual([]);
  app.act('back');
  expect(reads()).toEqual(['!a']);
});

test('leaving reads no message that came below the reader, and Mark as Unread reads nothing', () => {
  const { app, reads } = open();
  app.pass(20);
  app.set({ roomList: list(room('!a')) });
  scrolledUp(app);
  app.set({ roomList: list(room('!a', { unread: 1, lastTime: 2 })) });
  app.act('back');
  expect(reads()).toEqual(['!a']);
  const marked = open({ thread: thread({ settling: true }) });
  marked.app.act('markUnreadOpen');
  expect(marked.reads()).toEqual([]);
});

const tabs = ['!a', '!b', '!c'].map(id => ({ id, network: { '!a': 'whatsapp', '!b': 'signal', '!c': 'instagram' }[id]!, numberLabel: '' }));
const pair = (a: number, b: number, c: number, time = 1) => list(room('merge:p', { open: '!a', mergeRooms: tabs, unread: a + b + c }),
  room('!a', { unread: a, merge: 'merge:p', lastTime: time }), room('!b', { unread: b, merge: 'merge:p' }), room('!c', { unread: c, merge: 'merge:p' }));

test('a merged chat reads the tab shown and no other, and the others keep their dot', () => {
  const { app, reads } = open({ ...atNewLine, roomList: pair(2, 1, 0) });
  app.pass(20);
  expect(reads()).toEqual(['!a']);
  app.set({ roomList: pair(0, 1, 0) });
  app.answer('markedRead', { ok: true });
  app.pass(5000);
  expect(reads()).toEqual(['!a']);
  expect(app.read('unreadTabs')).toEqual(['!b']);
  app.act('switchTab', '!b');
  app.set({ openRoom: '!b', thread: thread({ room: '!b', firstUnread: 'm3', openAtUnread: true }), roomList: pair(0, 1, 3) });
  app.pass(20);
  expect(reads()).toEqual(['!a', '!b']);
  expect(app.read('newLine')).toBe('m3');
  expect(app.read('unreadTabs')).toEqual(['!c']);
});

// a call adds to the count, but no message to the chat.
test('a call that comes in as the tabs are switched leaves no badge behind', () => {
  const { app, reads } = open({ ...atNewLine, roomList: pair(1, 0, 0) });
  app.pass(1000);
  app.set({ roomList: pair(0, 0, 0) });
  app.answer('markedRead', { ok: true });
  app.set({ away: false, roomList: pair(1, 0, 0, 2) });
  app.act('switchTab', '!b');
  expect(reads()).toEqual(['!a', '!a']);
  app.act('switchTab', '!a');
  const same = open({ ...atNewLine, roomList: pair(1, 0, 0) });
  same.app.act('switchTab', '!a');
  expect(same.reads()).toEqual([]);
});

test('an unread tab has a dot, and says so', () => {
  const app = contract();
  const bar = view('chat.contract', 'component ChatBar');
  const props = { desktop: false, solid: true, dark: false, focused: false, merged: true, largeText: false, name: 'Ana', numberLabel: '', network: 'signal', unread: 0,
    labelSize: 17, sendViaToast: '', pinned: false, muted: false, covered: false, tabs, shown: '!a', unreadTabs: ['!b'] };
  for (const desktop of [false, true]) {
    const locals = { ...props, desktop };
    const drawn = draw(bar.children.find(c => c.code === 'view')!, (src, more) => app.eval(src, { ...locals, ...more }));
    const dots = drawn.filter(d => attr(d.node, 'testId')?.includes('merge-unread-')).map(d => app.eval(attr(d.node, 'testId')!, { ...locals, ...d.locals }));
    expect([desktop, dots]).toEqual([desktop, ['merge-unread-!b']]);
    const names = drawn.filter(d => d.node.code.startsWith('button') && d.node.code.includes('role="tab"')).map(d => app.eval(attr(d.node, 'aria-label')!, { ...locals, ...d.locals }));
    expect(names).toEqual(['WhatsApp', 'Signal, unread', 'Instagram']);
  }
});

// reading a tab changes which room the merged chat opens next, not which row is open.
test('the open chat\'s row stays marked, whichever tab it would open', async () => {
  const app = await Bun.file(new URL('./app.contract', import.meta.url)).text();
  expect(app).not.toContain('openRoom == r.open');
  expect(app).toContain('aria-current=(openChatId == r.id ? "page" : "false")');
});
