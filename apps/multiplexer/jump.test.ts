import { expect, mock, test } from 'bun:test';

mock.module('@exact/clipboard', () => ({ ClipboardItem: class {}, write: async () => {} }));
mock.module('@exact/notifications', () => ({
  clearAppBadge: async () => {}, closeNotification: async () => {}, notificationStatus: async () => ({}),
  setAppBadge: async () => {}, showNotification: async () => {},
}));
const { answer } = await import('./app');

test('a jump always gets an answer, which tells a failure from a message further back', async () => {
  const jump = (later: () => Promise<unknown>) =>
    answer('showMessage', ['!room', '$event'], {} as never, {} as never, { available: true, later } as never);
  expect(await jump(async () => ({ id: 'message-1' }))).toEqual({ id: 'message-1', failed: false });
  expect(await jump(async () => ({ id: '' }))).toEqual({ id: '', failed: false });
  expect(await jump(async () => { throw new Error('offline'); })).toEqual({ id: '', failed: true });
});
