import { expect, mock, test } from 'bun:test';

mock.module('@exact/clipboard', () => ({ ClipboardItem: class {}, write: async () => {} }));
mock.module('@exact/notifications', () => ({
  clearAppBadge: async () => {}, setAppBadge: async () => {},
  notificationStatus: async () => ({ state: 'granted' }),
  showNotification: async () => {}, closeNotification: async () => {},
}));
const { answer } = await import('./app');

const account = '@test1:example.org';

test('opening Settings reads only status, and signed-out or hidden Settings make no native request', async () => {
  const calls: object[] = [];
  const args = [{} as never, {} as never, {
    available: true,
    later: async (request: object) => { calls.push(request); return { available: true, state: 'off' }; },
  } as never] as const;
  expect(await answer('webPushStatus', ['', true], ...args)).toEqual({ available: false, state: '' });
  expect(await answer('webPushStatus', [account, false], ...args)).toEqual({ available: false, state: '' });
  expect(await answer('webPushStatus', [account, true], ...args)).toEqual({ available: true, state: 'off' });
  expect(calls).toEqual([{ op: 'webPushStatus', userID: account }]);
});

test('the pairing UI gets confirmation details only and a refused write stays retryable', async () => {
  const calls: object[] = [];
  const confirmation = { ticket: 'fixture-ticket', account, gateway: 'https://example.org/_matrix/push/v1/notify' };
  const args = [{} as never, {} as never, {
    available: true,
    later: async (request: { op: string }) => {
      calls.push(request);
      if (request.op === 'prepareWebPush') return { ...confirmation, pushkey: 'fixture-private-data' };
      throw new Error('fixture error');
    },
  } as never] as const;
  expect(await answer('prepareWebPush', [account], ...args)).toEqual(confirmation);
  expect(await answer('changeWebPush', [account, 'confirm', confirmation.ticket], ...args)).toEqual({ ok: false });
  expect(await answer('changeWebPush', [account, 'disable', ''], ...args)).toEqual({ ok: false });
  expect(calls).toEqual([
    { op: 'prepareWebPush', userID: account },
    { op: 'changeWebPush', userID: account, action: 'confirm', ticket: confirmation.ticket },
    { op: 'changeWebPush', userID: account, action: 'disable', ticket: '' },
  ]);
});

test('sign-out reports possible remaining web push without refusing sign-out', async () => {
  const native = { later: async () => ({ ok: true, webPushCleanupPending: true }) } as never;
  expect(await answer('signOut', [], {} as never, {} as never, native))
    .toEqual({ ok: true, webPushCleanupPending: true });
});
