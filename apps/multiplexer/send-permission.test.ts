import { expect, mock, test } from 'bun:test';
import { attr, contract, draw, view } from './contract-harness.ts';
import { onDevice } from './native-stand-in.ts';

mock.module('@exact/clipboard', () => ({ ClipboardItem: class {}, write: async () => {} }));
mock.module('@exact/notifications', () => ({
  clearAppBadge: async () => {}, closeNotification: async () => {}, notificationStatus: async () => ({}),
  setAppBadge: async () => {}, showNotification: async () => {},
}));
const app = await import('./app.ts');
const answer = onDevice(app.answer);

const owner = '@test:example.org';
const room = '!channel:example.org';
const discussion = '!discussion:example.org';

test('a denial replaces the composer only in its own room and preserves the draft when lifted', () => {
  const draft = { room, text: 'Keep these words', replyTo: '$post', attachments: [] };
  const ui = contract({ session: { userId: owner }, openRoom: room, savedDraft: draft, composers: [],
    sendPermission: { owner, room, denied: false } });
  const composer = view('app.contract', 'ComposerRow(ready=composerReady');
  const row = view('attach.contract', 'component ComposerRow').children.find(node => node.code === 'view')!;
  const render = () => draw(row, (src, locals) => ui.eval(src, locals), {
    ready: ui.read('composerReady'), readOnly: ui.eval(attr(composer, 'readOnly')!), groupedGlass: true,
  }).map(({ node }) => node.code);

  expect(ui.read('composerWritable')).toBe(true);
  expect(render()).toContain('children');
  ui.set({ sendPermission: { owner, room, denied: true } });
  expect(ui.read('composerWritable')).toBe(false);
  expect(render().join(' ')).toContain('testId="read-only-chat"');
  expect(render()).not.toContain('children');
  ui.act('post');
  expect(ui.sends).toEqual([]);
  expect(ui.read('composer')).toEqual(draft);

  ui.set({ openRoom: discussion, savedDraft: { ...draft, room: discussion, text: 'Discussion reply' } });
  expect(ui.read('composerWritable')).toBe(true);
  expect(render()).toContain('children');
  ui.set({ openRoom: room, savedDraft: draft, sendPermission: { owner, room, denied: false } });
  expect(ui.read('composerWritable')).toBe(true);
  expect(ui.read('composer')).toEqual(draft);
});

test('the permission source rejects stale accounts, stale rooms and unavailable reads', async () => {
  const watcher = mock((_topic: string) => {});
  let next = { owner, room, denied: true };
  const native = { available: true, watch: watcher, async later() { return next; } };
  const load = (bridge = native) => answer('loadSendPermission', [owner, room], {} as never, {} as never, bridge as never);
  expect(await load()).toEqual(next);
  next = { ...next, owner: '@former:example.org' };
  expect(await load()).toEqual({ owner, room, denied: false });
  next = { owner, room: discussion, denied: true };
  expect(await load()).toEqual({ owner, room, denied: false });
  expect(await load({ ...native, async later() { throw new Error('offline'); } })).toEqual({ owner, room, denied: false });
  expect(watcher.mock.calls.every(([topic]) => topic === 'sendPermission')).toBe(true);
});

test('a denied merge tab retains its draft until an available destination can be chosen', () => {
  const draft = { room, text: 'Keep this draft', replyTo: '', attachments: [] };
  const ui = contract({ session: { userId: owner }, openRoom: room, composer: draft, composerReady: true,
    canSendVia: true, sendViaBusy: false, sendViaTargetIds: [discussion],
    openRoomInfo: { numberHidden: false }, mergeRoute: 'merge:test',
    openMerge: { id: 'merge:test', mergeAlways: true, mergeDefault: '', mergeDefaultHidden: true, mergeRooms: [] },
    sendPermission: { owner, room, denied: true } });
  expect(ui.read('mergeNeedsChoice')).toBe(true);
  ui.act('post');
  ui.act('sendVia', discussion, 'Discussion');
  expect(ui.sends).toEqual([]);
  expect(ui.read('sendViaProblem')).toBe('');
  expect(ui.read('composer')).toEqual(draft);

  ui.set({ sendPermission: { owner, room, denied: false } });
  ui.act('post');
  expect(ui.sends).toEqual([]);
  expect(ui.read('sendViaProblem')).toContain('Choose an available chat');
  expect(ui.read('composer')).toEqual(draft);
});
