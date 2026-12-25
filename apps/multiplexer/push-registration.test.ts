import { expect, mock, test } from 'bun:test';

mock.module('@exact/clipboard', () => ({ ClipboardItem: class {}, write: async () => {} }));
mock.module('@exact/notifications', () => ({
  clearAppBadge: async () => {}, closeNotification: async () => {}, notificationStatus: async () => ({}),
  setAppBadge: async () => {}, showNotification: async () => {},
}));

import { updatePush } from './push-registration.ts';

test('a failed token or server registration stays retryable and a later attempt connects', async () => {
  let calls = 0;
  const native = { available: true, later: async () => { if (++calls === 1) throw new Error('offline'); return { registered: true }; } };
  expect(await updatePush('@test1', 'granted', true, false, 'visible', native)).toEqual({ registered: false, retry: true });
  expect(await updatePush('@test1', 'granted', true, false, 'visible', native)).toEqual({ registered: true, retry: false });
});

test('a token timeout returned as false is retryable too', async () => {
  expect(await updatePush('@test1', 'granted', true, false, 'visible',
    { available: true, later: async () => ({ registered: false }) })).toEqual({ registered: false, retry: true });
});

test('unknown permission and backgrounding preserve the server pusher', async () => {
  const ops: string[] = [];
  const native = { available: true, later: async ({ op }: { op: string }) => { ops.push(op); return { registered: true }; } };
  await updatePush('@test1', 'unknown', true, false, 'visible', native);
  await updatePush('@test1', 'granted', true, false, 'hidden', native);
  expect(ops).toEqual([]);
  await updatePush('@test1', 'granted', true, false, 'visible', native);
  expect(ops).toEqual(['registerPush']);
});

test('failed deletion retries', async () => {
  const native = { available: true, later: async () => { throw new Error('offline'); } };
  expect(await updatePush('@test1', 'granted', false, false, 'visible', native)).toEqual({ registered: false, retry: true });
});

test('signed out, desktop and unavailable native contexts never register', async () => {
  const native = { available: true, later: async () => { throw new Error('must not call'); } };
  for (const [user, desktop] of [['', false], ['@test1', true]] as const) {
    expect(await updatePush(user, 'granted', true, desktop, 'visible', native)).toEqual({ registered: false, retry: false });
  }
});

test('fresh JS copies submit push changes to native in order across sign-out', async () => {
  const realm = async () => (await import(`./app.ts?realm=${crypto.randomUUID()}`)).answer as typeof import('./app.ts').answer;
  const first = await realm(), second = await realm();
  expect(first).not.toBe(second);
  const ops: string[] = [];
  let finish!: () => void;
  const waiting = new Promise<void>(resolve => { finish = resolve; });
  const native = { available: true, later: async ({ op }: { op: string }) => {
    ops.push(op);
    await waiting;
    return { registered: true };
  } };
  const push = (answer: typeof first, enabled: boolean) =>
    answer('registerPush', ['@test1', 'granted', enabled, false, 'visible'], {} as never, {} as never, native as never);
  const calls = [push(first, true), push(second, false),
    first('signOut', [], {} as never, {} as never, native as never), push(second, true)];
  finish();
  await Promise.all(calls);
  expect(ops).toEqual(['registerPush', 'unregisterPush', 'signOut', 'registerPush']);
});
