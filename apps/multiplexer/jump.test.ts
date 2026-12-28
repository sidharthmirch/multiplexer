import { expect, mock, test } from 'bun:test';

mock.module('@exact/clipboard', () => ({ ClipboardItem: class {}, write: async () => {} }));
mock.module('@exact/notifications', () => ({
  clearAppBadge: async () => {}, closeNotification: async () => {}, notificationStatus: async () => ({}),
  setAppBadge: async () => {}, showNotification: async () => {},
}));
const { attr, contract, paths, view } = await import('./contract-harness.ts');
const { answer } = await import('./app');

// a chat opened from its kept copy asks for the live answer once: if that fails, the jump waits for it.
test('a failed refresh of a kept chat offers a retry, and the jump goes once it answers', () => {
  const kept = { room: '!a', cached: true, atStart: true, atEnd: true, messages: [], refusedEdit: { message: '' } };
  const app = contract({ openRoom: '!a', jumpRoom: '!a', jumpEvent: '$found' }, { thread: { value: kept } });
  const bar = view('app.contract', 'column inert=(held != "") flex-shrink=0 position="relative" role="toolbar"');
  // the Retry under the composer bar, if its conditions draw it.
  const retry = () => paths(bar, code => code.includes('testId="thread-refresh-retry"'))
    .filter(path => path.every(node => !node.code.startsWith('if ') || app.eval(node.code.slice(3))))
    .map(path => path.at(-1)!);

  app.set({});
  app.pass(1);
  expect(app.refreshed).toEqual(['thread']);
  app.resource('thread', { value: kept, pending: true });
  expect(retry()).toEqual([]);
  app.resource('thread', { value: kept, failed: true });
  app.pass(60_000);
  expect(app.sends).toEqual([]);
  expect(retry()).toHaveLength(1);

  app.act(attr(retry()[0]!, 'press')!);
  expect(app.refreshed).toEqual(['thread', 'thread']);
  app.resource('thread', { value: { ...kept, cached: false } });
  expect(retry()).toEqual([]);
  app.pass(1);
  expect(app.sends.map(s => [s.source, ...s.args])).toEqual([['showMessage', '!a', '$found']]);
});

test('a jump always gets an answer, which tells a failure from a message further back', async () => {
  const jump = (later: () => Promise<unknown>) =>
    answer('showMessage', ['!room', '$event'], {} as never, {} as never, { available: true, later } as never);
  expect(await jump(async () => ({ id: 'message-1' }))).toEqual({ id: 'message-1', failed: false });
  expect(await jump(async () => ({ id: '' }))).toEqual({ id: '', failed: false });
  expect(await jump(async () => { throw new Error('offline'); })).toEqual({ id: '', failed: true });
});
