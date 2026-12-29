import { expect, test } from 'bun:test';
import { contract } from './contract-harness.ts';

type Badge = { unread: number; markedUnread: boolean; lastTime: number };
const messages = [{ id: 'm1', presentationId: 'm1', state: 'sent', isOwn: false }, { id: 'm2', presentationId: 'm2', state: 'sent', isOwn: false }];
const thread = { room: '!a', atStart: true, atEnd: true, group: false, firstUnread: '', openAtUnread: false, settling: false, cached: false,
  refusedEdit: { message: '', text: '' }, messages };
const list = (badge: Partial<Badge>) => ({ cached: false, unread: 0, rooms: [{ id: '!a', open: '!a', merge: '', mergeRooms: [], unread: 0, markedUnread: false, lastTime: 1, ...badge }] });

// MatrixCore's part, by hand: a read clears the badge at once, and a refused one brings it back.
function reading(badge: Partial<Badge>, more: Record<string, unknown> = {}) {
  const app = contract({ openRoom: '!a', page: { visibilityState: 'visible' }, replying: false, session: { userId: '@me' }, newLineRoom: '!a', thread, roomList: list(badge), ...more },
    { thread: { value: thread }, roomList: {} });
  return { app, reads: () => app.sends.filter(s => s.mutation === 'markedRead').map(s => s.args[0]), badge: (b: Partial<Badge>) => app.set({ roomList: list(b) }) };
}

test('a refused receipt is not asked again and again while the chat stays open', () => {
  const { app, reads, badge } = reading({ unread: 2 });
  app.set({});
  app.pass(1000);
  expect(reads()).toEqual(['!a']);
  badge({ unread: 0 });
  app.fail('markedRead');
  badge({ unread: 2 });
  app.pass(60_000);
  expect(reads()).toEqual(['!a']);
  // leaving asks once more.
  app.act('back');
  expect(reads()).toEqual(['!a', '!a']);
});

test('after a refused receipt, the next message, a call and the next visit ask again', () => {
  const next: [string, Partial<Badge>, Record<string, unknown>][] = [
    ['a message', { unread: 3, lastTime: 2 }, { thread: { ...thread, messages: [...messages, { ...messages[0], id: 'm3', presentationId: 'm3' }] } }],
    ['a call, which is no message of the chat', { unread: 2, lastTime: 2 }, {}],
  ];
  for (const [what, later, world] of next) {
    const { app, reads, badge } = reading({ unread: 2 });
    app.set({});
    app.pass(1000);
    badge({ unread: 0 });
    app.fail('markedRead');
    badge({ unread: 2 });
    app.set(world);
    badge(later);
    app.pass(1000);
    expect([what, reads()]).toEqual([what, ['!a', '!a']]);
  }
  const { app, reads } = reading({ unread: 2 }, { composerFocus: false });
  app.set({});
  app.pass(1000);
  app.fail('markedRead');
  app.act('prepareNavigation');
  app.set({ newLineRoom: '!a' });
  app.pass(1000);
  expect(reads()).toEqual(['!a', '!a']);
});

test('a read chat reads the next message too', () => {
  const { app, reads, badge } = reading({ unread: 1 });
  app.set({});
  app.pass(1000);
  app.answer('markedRead', { ok: true });
  badge({ unread: 0 });
  app.pass(5000);
  badge({ unread: 1, lastTime: 2 });
  app.pass(1000);
  expect(reads()).toEqual(['!a', '!a']);
});
