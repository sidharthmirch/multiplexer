import { expect, mock, test } from 'bun:test';

mock.module('@exact/clipboard', () => ({ ClipboardItem: class {}, write: async () => {} }));
mock.module('@exact/notifications', () => ({
  clearAppBadge: async () => {}, closeNotification: async () => {}, notificationStatus: async () => ({}),
  setAppBadge: async () => {}, showNotification: async () => {},
}));
const { answer } = await import('./app');

test('the chat gets a refused edit with its text, and withdraws it when asked', async () => {
  const asked: unknown[] = [];
  const refusedEdit = { message: 'row-1', text: '**new** text' };
  const native = { available: true, watch() {}, call: () => ({}), later: async (request: { op: string }) => {
    asked.push(request);
    return request.op === 'messages' ? { atStart: true, settling: false, firstUnread: '', messages: [], refusedEdit } : {};
  } } as never;
  const store = {} as never;
  const thread = await answer('loadMessages', ['!a', false, 'Chat', 0, '', 'thread'], store, store, native);
  expect(thread.refusedEdit).toEqual(refusedEdit);
  await answer('withdrawRefusedEdit', ['!a', 'row-1'], store, store, native);
  expect(asked.at(-1)).toEqual({ op: 'withdrawEdit', roomId: '!a', messageId: 'row-1' });
});
