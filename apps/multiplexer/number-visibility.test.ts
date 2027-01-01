import { expect, mock, test } from 'bun:test';
import { attr, content, contract, draw, view } from './contract-harness.ts';

mock.module('@exact/clipboard', () => ({ ClipboardItem: class {}, write: async () => {} }));
mock.module('@exact/notifications', () => ({
  clearAppBadge: async () => {}, closeNotification: async () => {}, notificationStatus: async () => ({}),
  setAppBadge: async () => {}, showNotification: async () => {},
}));
const { answer } = await import('./app.ts');

const line = {
  id: 'line', roomId: '!dm', label: 'Work', hasCustomName: true, inbox: 'none', mute: 'unmuted',
  includesPinned: false, chats: [{ id: '!dm', name: 'Test DM', hidden: true, pinned: false },
    { id: '!pin', name: 'Test Pin', hidden: false, pinned: true }],
};
const numbers = { owner: '@test:example.org', store: 'login-a', lines: [line], unresolvedGroups: 2 };

test('the WhatsApp switcher opens Manage Numbers with Include pinned off and sends one batch', () => {
  const app = contract({ session: { userId: numbers.owner }, managedNumbers: numbers });
  app.act('openInboxes');
  const button = view('sheet.contract', 'button press=openManageNumbers ');
  app.press(attr(button, 'press')!, { openManageNumbers: () => app.act('openManageNumbers') });
  expect(app.route()).toBe('manageNumbers');
  expect(app.read('includePinnedNumbers')).toBe(false);
  app.act('toggleNumberSelection', line.id);

  const sheet = view('number-visibility.contract', 'component NumberVisibilitySheet');
  const texts = (includePinned: boolean) => {
    const props: Record<string, unknown> = { numbers, selected: [line.id], includePinned, visibleLine: line.id };
    for (const node of sheet.children) {
      const derived = /^derive (\w+) = (.*)$/.exec(node.code);
      if (derived) props[derived[1]!] = app.eval(derived[2]!, props);
    }
    return draw(sheet.children.find(n => n.code === 'view')!, app.eval, props)
      .filter(({ node }) => node.code.startsWith('text '))
      .map(({ node, locals }) => app.eval(content(node), locals));
  };
  expect(texts(false)).toContain('1 pinned still visible');
  expect(texts(false)).toContain('Restore 1 DM');
  expect(texts(false)).toContain('Test DM');
  expect(texts(false)).toContain('2 WhatsApp groups have no confirmed number. Number rules apply to direct chats.');
  expect(texts(true)).toContain('Hide 1 DM');

  app.act('includeNumberPins', true);
  app.act('saveNumberVisibility', true);
  expect(app.sends.map(s => [s.source, s.args])).toEqual([
    ['setNumberVisibility', [numbers.owner, numbers.store, [line.id], true, true]],
  ]);
});

test('a stale selection cannot be sent to native after the same user signs into another store', async () => {
  const requests: unknown[] = [];
  let current = numbers.store;
  const native = {
    available: true, watch: () => {},
    call: () => ({ store: current }),
    later: async (request: { op: string }) => {
      requests.push(request);
      if (request.op === 'whatsAppLines') return { lines: numbers.lines, unresolvedGroups: 2 };
      throw new Error('offline');
    },
  } as never;
  const params = [{} as never, {} as never, native] as const;
  expect(await answer('loadManagedNumbers', [numbers.owner, true], ...params)).toEqual(numbers);
  const args = [numbers.owner, numbers.store, [line.id], true, false] as const;
  await expect(answer('setNumberVisibility', [...args], ...params)).rejects.toThrow('offline');
  expect(requests[1]).toEqual({
    op: 'setWhatsAppVisibility', owner: numbers.owner, store: numbers.store, ids: [line.id], hidden: true, includePinned: false,
  });
  current = 'login-b';
  await expect(answer('setNumberVisibility', [...args], ...params)).rejects.toThrow('session changed');
  expect(requests).toHaveLength(2);
});

test('a merge with a newly hidden default keeps the draft until the sender chooses a route', () => {
  const draft = { room: '!visible', text: 'Keep this draft', replyTo: '', attachments: [] };
  const app = contract({
    composer: draft, composerReady: true, editing: '', composerFocus: false,
    openRoom: draft.room, openRoomInfo: { numberHidden: false }, mergeRoute: 'merge:test',
    openMerge: { id: 'merge:test', mergeAlways: true, mergeDefault: '', mergeDefaultHidden: true, mergeRooms: [] },
  });
  expect(app.read('mergeNeedsChoice')).toBe(true);
  app.act('post');
  expect(app.sends).toEqual([]);
  expect(app.read('composer')).toEqual(draft);
  expect(app.read('sendViaProblem')).toContain('Choose an available chat');
});

test('a physical chat with a hidden number can open directly and stays outside automatic forward choices', () => {
  const hidden = { id: '!hidden', open: '!hidden', numberHidden: true, network: 'whatsapp', mergeRooms: [] };
  const visible = { id: '!visible', open: '!visible', numberHidden: false, network: 'signal', mergeRooms: [] };
  const app = contract({
    roomList: { rooms: [hidden, visible] }, waitingRows: [], prepareNavigation: () => {},
  });
  expect((app.read('forwardChats') as { room: string }[]).map(r => r.room)).toEqual(['!visible']);
  app.act('openChat', '!hidden');
  expect(app.read('mergeRoute')).toBe('');
  expect((app.read('nav') as { params: string[] }[]).at(-1)?.params).toEqual(['!hidden']);
});

test('a queued write carries its selected merge and leaves route refusal to the native check', async () => {
  const requests: unknown[] = [];
  const native = { later: async (request: unknown) => {
    requests.push(request);
    throw new Error('destination unavailable');
  } } as never;
  await expect(answer('sendMessage', ['!selected', 'Draft', '', 'local-id', numbers.owner, 0, true, 'merge:x', true],
    {} as never, {} as never, native)).rejects.toThrow('destination unavailable');
  expect(requests).toEqual([{ op: 'send', roomId: '!selected', text: 'Draft', replyTo: '', presentationId: 'local-id',
    keepDraft: true, merge: 'merge:x', useDefault: true }]);
});
