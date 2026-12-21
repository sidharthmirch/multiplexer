import { expect, mock, test } from 'bun:test';
import type { Answer } from './app.contract.d.ts';

mock.module('@exact/clipboard', () => ({ ClipboardItem: class {}, write: async () => {} }));
mock.module('@exact/notifications', () => ({
  clearAppBadge: async () => {}, closeNotification: async () => {}, notificationStatus: async () => ({}),
  setAppBadge: async () => {}, showNotification: async () => {},
}));
const { answer } = await import('./app.ts');
const room = '!room:example.org', owner = '@test1:example.org';
const resolveTarget = (tag: string, userId: string, available = true) => {
  const native = { available, call: () => ({ userId }) } as unknown as Parameters<Answer>[4];
  return answer('resolveNotification', [tag, room], {} as Parameters<Answer>[2], {} as Parameters<Answer>[3], native);
};

test('a tap resolves against the current account without needing the inbox', () => {
  expect(resolveTarget(`chat:${owner}:${room}`, owner)).toEqual({ owner, room });
});

test('old account and signed-out banners cannot open a chat', () => {
  expect(resolveTarget(`chat:${owner}:${room}`, '@test2:example.org')).toEqual({ owner: '@test2:example.org', room: '' });
  expect(resolveTarget(`chat:${owner}:${room}`, '')).toEqual({ owner: '', room: '' });
  expect(resolveTarget(`chat:${owner}:${room}`, owner, false)).toEqual({ owner: '', room: '' });
});

test('existing local reminder destinations keep working', () => {
  expect(resolveTarget(`reminder-${room}`, owner)).toEqual({ owner, room });
});

test('opening a visible chat clears delivered notifications without waiting for unread messages', async () => {
  const requests: unknown[] = [];
  const watches: string[] = [];
  const native = { available: true, watch: (topic: string) => watches.push(topic),
    later: async (request: unknown) => { requests.push(request); return { count: 2 }; } } as unknown as Parameters<Answer>[4];
  const clear = (userId: string, roomId: string, visible: boolean, reading = false) =>
    answer('clearChatNotifications', [userId, roomId, visible, 'visit', reading], {} as Parameters<Answer>[2], {} as Parameters<Answer>[3], native);
  expect(await clear(owner, room, true)).toEqual({ count: 2 });
  await clear(owner, room, true, true);
  expect(requests).toEqual([{ op: 'clearChatNotifications', owner, roomId: room, reading: false },
    { op: 'clearChatNotifications', owner, roomId: room, reading: true }]);
  await clear(owner, room, false);
  await clear('', room, true);
  await clear(owner, '', true);
  expect(requests.slice(2)).toEqual(Array(3).fill({ op: 'clearChatNotifications' }));
  expect(watches).toEqual(['chat-notifications', 'chat-notifications']);
});

test('notification taps distinguish server ports and preserve grouped desktop destinations', () => {
  expect(resolveTarget(`chat:${owner}:8448:${room}`, owner)).toEqual({ owner, room: '' });
  expect(resolveTarget(`chat:${owner}:!other:example.org`, owner)).toEqual({ owner, room: '' });
  expect(resolveTarget(`chat:${owner}:merge:pair`, owner)).toEqual({ owner, room });
});
