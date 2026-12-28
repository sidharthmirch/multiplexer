import { expect, mock, test } from 'bun:test';
import { readFileSync } from 'node:fs';

mock.module('@exact/clipboard', () => ({ ClipboardItem: class {}, write: async () => {} }));
mock.module('@exact/notifications', () => ({
  clearAppBadge: async () => {}, closeNotification: async () => {}, notificationStatus: async () => ({}),
  setAppBadge: async () => {}, showNotification: async () => {},
}));
const { answer } = await import('./app');

const store = {} as never;
const refusedEdit = { message: 'row-1', text: '**new** text' };

function chat(extra: object) {
  const asked: { op: string }[] = [];
  const native = { available: true, watch() {}, call: () => ({ items: [] }), later: async (request: { op: string }) => {
    asked.push(request);
    return request.op === 'messages' ? { atStart: true, settling: false, firstUnread: '', messages: [], ...extra } : {};
  } } as never;
  const open = (room: string, screen: string) => answer('loadMessages', [room, false, 'Chat', 0, '', screen], store, store, native);
  return { asked, native, open };
}

test('the chat gets a refused edit with its text, and withdraws it when asked', async () => {
  const { asked, native, open } = chat({ refusedEdit });
  expect((await open('!a', 'thread')).refusedEdit).toEqual(refusedEdit);
  await answer('withdrawRefusedEdit', ['!a', 'row-1'], store, store, native);
  expect(asked).toContainEqual({ op: 'withdrawEdit', roomId: '!a', messageId: 'row-1' } as never);
});

test('a kept copy of a chat offers no refused edit, and the live answer after it does', async () => {
  const { open } = chat({ refusedEdit });
  await open('!kept', 'thread');
  const copy = await open('!kept', 'peek');
  expect(copy.cached).toBe(true);
  expect(copy.refusedEdit).toEqual({ message: '', text: '' });
  expect((await open('!kept', 'peek')).refusedEdit).toEqual(refusedEdit);
});

test('an answer with no refused edit gives an empty one', async () => {
  const { open } = chat({});
  expect((await open('!none', 'thread')).refusedEdit).toEqual({ message: '', text: '' });
});

const contract = readFileSync(`${import.meta.dir}/app.contract`, 'utf8');

test('a refused edit never takes over the composer, and only Discard withdraws it', () => {
  const blocks = Array.from(contract.matchAll(/^  (?:task|action) (\w+).*\n(?:    .*\n)*/gm));
  const touching = blocks.filter(([block]) => /refusedEdit/i.test(block));
  expect(touching.length).toBeGreaterThan(0);
  for (const [block] of touching) expect(block).not.toMatch(/^\s+(editing|editText|editOld|composers)\s*=|focus\(/m);
  const withdrawing = blocks.filter(([block]) => block.includes('withdrawRefusedEdit('));
  expect(withdrawing.map(([, name]) => name)).toEqual(['discardRefusedEdit']);
});

test('Discard waits while it runs, and says when it failed', () => {
  expect(contract.match(/^.*button press=discardRefusedEdit.*$/m)?.[0]).toContain('disabled=pending(withdrawnEdit)');
  expect(contract).toContain('if failed(withdrawnEdit)');
});
