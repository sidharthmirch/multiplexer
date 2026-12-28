import { expect, mock, test } from 'bun:test';

mock.module('@exact/clipboard', () => ({ ClipboardItem: class {}, write: async () => {} }));
mock.module('@exact/notifications', () => ({
  clearAppBadge: async () => {}, closeNotification: async () => {}, notificationStatus: async () => ({}),
  setAppBadge: async () => {}, showNotification: async () => {},
}));
const { answer } = await import('./app');

test('the long-press preview watches only its thread and asks for no link cards', async () => {
  const asked: string[] = [], watched: string[] = [];
  let during = async () => {};
  const native = {
    available: true,
    watch: (topic: string) => { watched.push(topic); },
    call: ({ op }: { op: string }) => { asked.push(op); return { userId: 'owner', store: 'device', items: [] }; },
    later: async ({ op, roomId }: { op: string; roomId?: string }) => {
      asked.push(op);
      if (op !== 'messages') return { text: '', items: [] };
      await during();
      const message = { id: '1', senderName: 'Ana', body: 'see https://example.com', time: 1, video: {}, audio: {}, file: {}, reply: {}, readers: [] };
      return { room: roomId, atStart: true, settling: false, firstUnread: '', messages: [message] };
    },
  };
  const params = [{} as never, {} as never, native as never] as const;
  const load = (roomId: string, screen: string) => answer('loadMessages', [roomId, true, 'Ana', 0, 'matrix', screen], ...params);
  const previews = () => asked.filter((op) => op === 'linkPreviews' || op === 'keptLinkPreviews');
  await answer('currentSession', [], ...params);

  // live, then the kept copy that a reopened preview answers from.
  for (const cached of [false, true]) {
    watched.length = 0;
    expect(await load('!room', 'peek')).toMatchObject({ room: '!room', cached });
    expect(watched).toEqual(['thread:!room']);
    expect(previews()).toEqual([]);
    asked.length = watched.length = 0;
    expect(await load('', 'peek')).toMatchObject({ room: '', messages: [] });
    expect([asked, watched]).toEqual([[], []]);
  }

  // a chat closed while its messages were on the way asks for no cards either.
  await load('!room', 'thread');
  during = async () => { during = async () => {}; await load('', 'thread'); };
  asked.length = 0;
  await load('!room', 'thread');
  expect(asked).toContain('messages');
  expect(asked).not.toContain('linkPreviews');
});
