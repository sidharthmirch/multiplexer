import { expect, test } from 'bun:test';
import { attr, contract as harness, paths, view } from './contract-harness.ts';

// The app's own history actions and tasks, run in the shared harness.
const loaded = (from: number, to: number, room = '!a') => ({
  room, atStart: false, atEnd: true, settling: false, cached: false, firstUnread: '', openAtUnread: false, refusedEdit: { message: '', text: '' },
  messages: Array.from({ length: to - from }, (_, i) => ({ id: `m${from + i}`, presentationId: `m${from + i}` })),
});

// every request: its mutation, source and room.
const loads = (count: number) => Array(count).fill({ mutation: 'older', source: 'loadOlderMessages', args: ['!a'] });

function history({ stuckScroll = false } = {}) {
  const world = {
    page: { visibilityState: 'visible' }, composerReady: false, roomList: { rooms: [] },
    // the rows' places: the one being read sits 40 points under the list's top.
    frame: (id: string) => ({ unavailable: false, y: id === 'transcript' ? 100 : 140, height: 50 }),
    openRoom: '!a',
  };
  const app = harness(world, { thread: { value: loaded(360, 364) } }, [], { stuckScroll });
  // the line's button calls its `retry` prop, which the app wires to an action.
  const retry = attr(view('app.contract', 'OlderLine('), 'retry')!;
  const [button] = paths(view('details.contract', 'component OlderLine'), code => code.includes('testId="retry-older"'))
    .map(path => path.at(-1)!);
  const offersRetry = () => app.eval(attr(view('app.contract', 'OlderLine('), 'failed')!, {}) as boolean;
  const scrolls = () => app.calls.filter(c => c[0] === 'scrollIntoView');
  const hold = () => [app.read('olderAsked'), app.read('olderFirst'), app.read('olderLanding')];
  const follows = () => app.eval(attr(view('app.contract', 'list id="transcript"'), 'scrollFollowEnd')!);
  app.act('sawOlder', true);
  app.pass(250);
  expect(app.sends).toEqual(loads(1));
  expect(hold()).toEqual([app.read('roomVisit'), 'm360', false]);
  return { app, world, retry: () => app.press(attr(button!, 'press')!, { retry: () => app.act(retry) }), offersRetry, scrolls, hold, follows };
}
const released = ['', '', false];

test.each(['the request', 'the refresh after it'])('a failed history load (%s) releases the hold, and Retry loads without losing the place', failure => {
  const { app, retry, offersRetry, scrolls, hold } = history();
  if (failure === 'the request') app.fail('older');
  else {
    app.answer('older', { ok: true });
    // still held while the thread refreshes.
    app.resource('thread', { value: loaded(360, 364), pending: true });
    app.pass(10);
    expect(app.sends).toEqual(loads(1));
    app.resource('thread', { value: loaded(360, 364), failed: true });
  }
  app.pass(1);
  expect(app.read('olderFirst')).toBe('');
  expect(app.read('olderLanding')).toBe(false);
  expect(app.read('olderHidden')).toBe(0);
  expect(app.read('olderEmpty')).toBe(0);
  expect(offersRetry()).toBe(true);
  // no retry by itself, with the line still on screen, nor by reaching the top again.
  app.pass(5_000);
  app.act('loadOlder');
  expect(app.sends).toEqual(loads(1));

  retry();
  expect(app.sends).toEqual(loads(2));
  expect(offersRetry()).toBe(false);
  expect(hold()).toEqual([app.read('roomVisit'), 'm360', false]);
  app.answer('older', { ok: true });
  app.resource('thread', { value: loaded(356, 364) });
  // the new rows stay hidden until the list is still, then show around the row being read.
  expect([app.read('olderLanding'), app.read('olderHidden')]).toEqual([true, 4]);
  expect(scrolls()).toEqual([]);
  app.pass(1);
  expect(scrolls()).toEqual([['scrollIntoView', 'transcript', 'm361', { offset: -40, behavior: 'instant' }]]);
  expect(hold()).toEqual(released);
  expect([app.read('olderHidden'), offersRetry()]).toEqual([0, false]);
});

test('a failed refresh releases the hold, and the next live refresh that works loads again by itself', () => {
  const { app, offersRetry } = history();
  app.answer('older', { ok: true });
  app.resource('thread', { value: loaded(360, 364), failed: true });
  app.pass(5);
  expect(app.read('olderFirst')).toBe('');
  expect(offersRetry()).toBe(true);
  app.resource('thread', { value: loaded(360, 364) });
  app.pass(250);
  expect(app.sends).toEqual(loads(2));
});

test('loads that add nothing release the hold, try again after 250ms, and stop at Retry after 3 rounds', () => {
  const { app, retry, offersRetry, hold } = history();
  for (let round = 1; round <= 3; round++) {
    expect(app.sends).toEqual(loads(round));
    app.answer('older', { ok: true });
    app.resource('thread', { value: loaded(360, 364), pending: true });
    app.pass(5);
    // reaching the top during the refresh must not send a second request.
    app.act('loadOlder');
    expect(app.sends).toEqual(loads(round));
    app.resource('thread', { value: loaded(360, 364) });
    app.pass(5);
    expect(hold()).toEqual(released);
    expect(app.read('olderEmpty')).toBe(round);
    app.pass(244);
    expect(app.sends).toEqual(loads(round));
    app.pass(6);
  }
  expect(app.read('olderStalled')).toBe(true);
  expect(offersRetry()).toBe(true);
  app.pass(5_000);
  expect(app.sends).toEqual(loads(3));
  retry();
  expect(app.sends).toEqual(loads(4));
  expect(app.read('olderEmpty')).toBe(0);
});

test('older messages that landed show although no scrollend comes', () => {
  const { app, hold } = history({ stuckScroll: true });
  app.answer('older', { ok: true });
  app.resource('thread', { value: loaded(340, 364) });
  app.pass(500);
  expect(app.read('olderFirst')).toBe('m360');
  app.pass(600);
  expect(hold()).toEqual(released);
});

test('reaching the top while the thread refreshes loads nothing, with no hold in hand', () => {
  const { app, hold } = history();
  app.answer('older', { ok: true });
  app.resource('thread', { value: loaded(356, 364) });
  app.pass(10);
  expect(hold()).toEqual(released);
  app.resource('thread', { value: loaded(356, 364), pending: true });
  app.act('loadOlder');
  expect(app.sends).toEqual(loads(1));
  expect(hold()).toEqual(released);
  app.resource('thread', { value: loaded(356, 364) });
  app.act('loadOlder');
  expect(app.sends).toEqual(loads(2));
});

test('older messages showing while the request is in flight neither release the hold nor allow a second one', () => {
  const { app, hold } = history();
  app.resource('thread', { value: loaded(350, 364) });
  app.pass(2_000);
  expect(hold()).toEqual([app.read('roomVisit'), 'm360', true]);
  app.act('loadOlder');
  expect(app.sends).toEqual(loads(1));
  app.answer('older', { ok: true });
  // answered but not yet cleared: the hold alone stops a second request.
  app.act('loadOlder');
  expect(app.sends).toEqual(loads(1));
  app.pass(10);
  expect(hold()).toEqual(released);
});

test('the start of the chat releases the hold and loads no more', () => {
  const { app, hold } = history();
  app.answer('older', { ok: true });
  app.resource('thread', { value: { ...loaded(360, 364), atStart: true } });
  app.pass(10);
  expect(hold()).toEqual(released);
  expect([app.read('olderEmpty'), app.read('canLoadOlder')]).toEqual([0, false]);
});

test('a thread refresh that fails with no history load in hand offers no Retry', () => {
  const { app, offersRetry } = history();
  app.answer('older', { ok: true });
  app.resource('thread', { value: loaded(356, 364) });
  app.pass(10);
  app.resource('thread', { value: loaded(356, 364), failed: true });
  app.pass(10);
  expect([app.read('olderFailed'), offersRetry()]).toEqual([false, false]);
});

test('older messages landing in a chat resting at its end do not make it follow the end', () => {
  const { app, follows } = history();
  // still loading: a message that arrives now is followed.
  expect(follows()).toBe(true);
  // the refreshed thread can show the older messages before or after the request itself is done.
  app.resource('thread', { value: loaded(340, 364) });
  expect(follows()).toBe(false);
  app.answer('older', { ok: true });
  expect(follows()).toBe(false);
  app.pass(10);
  expect(app.read('olderFirst')).toBe('');
  expect(follows()).toBe(true);
});

test.each(['answers', 'fails'])('leaving a chat releases its history hold, and the old request that then %s holds nothing', outcome => {
  const { app, world, hold, offersRetry, scrolls } = history();
  const before = app.read('roomVisit');
  app.act('openChat', '!b');
  world.openRoom = '!b';
  app.resource('thread', { value: loaded(0, 4, '!b') });
  expect(app.read('roomVisit')).not.toBe(before);
  expect(hold()).toEqual(released);
  if (outcome === 'fails') app.fail('older');
  else app.answer('older', { ok: true });
  app.pass(5_000);
  expect(hold()).toEqual(released);
  expect([app.read('olderHidden'), offersRetry(), scrolls()]).toEqual([0, false, []]);
  expect(app.sends).toEqual(loads(1));
});

test('a room change the chat did not ask for does not show the old hold in the new room', () => {
  const { app, world, follows } = history();
  // no action clears the hold here: the visit alone must keep it out of the next room.
  app.set({ nav: [{ id: 0, name: 'home', params: [] }, { id: 99, name: 'room', params: ['!b'] }] });
  world.openRoom = '!b';
  app.resource('thread', { value: loaded(0, 4, '!b') });
  expect(app.read('olderFirst')).toBe('m360');
  expect([app.read('olderLanding'), app.read('olderHidden'), app.read('canLoadOlder'), follows()]).toEqual([false, 0, true, true]);
});
