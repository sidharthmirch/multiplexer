import { expect, test } from 'bun:test';
import { contract } from './contract-harness.ts';

const read = (name: string) => Bun.file(new URL(`./${name}`, import.meta.url)).text();
const [app, picker] = await Promise.all([read('app.contract'), read('labels.contract')]);

// Run the picker's expressions from the contracts; the actions run in the contract harness.
const js = (expression: string) =>
  expression.replace(/\band\b/g, '&&').replace(/\bor\b/g, '||').replace(/\bnot\s+/g, '!');
const pickerCall = app.match(/^ +LabelPicker\(.*\n +loadFailed=.*\n +saving=.*$/m)![0];
const pickerValue = (prop: string) => pickerCall.match(new RegExp(`\\b${prop}=(.*?),`))?.[1] ?? 'false';
const rowSaving = picker.match(/LabelChoice\(label=l, rooms=rooms, saving=(.+), choose=toggle\)/)![1];
const [, press, disabled] = picker.match(/button press=(choose\(label\.id\)) disabled=(\w+) testId=`label-pick-/)!;
const rowDisabled = new Function('pending', 'failed', 'labelList', 'labelAssigned', `
  const saving = ${js(pickerValue('saving'))};
  const refreshing = ${js(pickerValue('refreshing'))};
  const loadFailed = ${js(pickerValue('loadFailed'))};
  return (saving => ${disabled})(${js(rowSaving)});
`);

const pressRow = new Function('label', 'choose', press);

test.each([
  { rooms: [], included: true },
  { rooms: ['one'], included: true },
  { rooms: ['one', 'two'], included: false },
])('label membership dispatches included=$included during refresh with members $rooms', ({ rooms, included }) => {
  const labelRooms = ['one', 'two'];
  const label = { id: 'friends', rooms };
  const listSlot = { value: { owner: 'me', labels: [label] }, pending: true, failed: false };
  const contracts = contract({ session: { userId: 'me' }, activeLabel: '', labelOwner: '', labelRooms }, { labelList: listSlot });
  const labelList = listSlot;
  const labelAssigned = { pending: false, failed: false };
  const pending = (state: typeof labelList) => state.pending;
  const failed = (state: typeof labelList) => state.failed;
  const choose = (id: string) => {
    contracts.act('toggleLabel', id);
    labelAssigned.pending = true;
  };
  const writes = () => contracts.sends.map(send => send.args);
  const disabled = () => rowDisabled(pending, failed, labelList, labelAssigned);

  expect(pickerCall).toContain('toggle=toggleLabel');
  expect(disabled()).toBe(false);
  pressRow(label, choose);
  expect(writes()).toEqual([[label.id, labelRooms, included]]);

  // A refresh landing during the write must leave the dispatched intent and save guard intact.
  labelList.pending = false;
  label.rooms = included ? labelRooms : [];
  expect(disabled()).toBe(true);
  pressRow(label, choose);
  expect(writes()).toEqual([[label.id, labelRooms, included]]);
});

const picked = (rooms: string[]) => {
  const list = { value: { owner: 'me', labels: [{ id: 'friends', rooms }, { id: 'work', rooms: [] as string[] }] }, pending: false };
  const app = contract({ session: { userId: 'me' }, roomList: { rooms: [] }, aimed: 'one', activeLabel: '', labelOwner: '' }, { labelList: list });
  app.act('labelAimed');
  // tap a label and let its write answer; the list's refresh has not landed, so it shows the old rooms.
  const tap = (id: string) => {
    app.act('toggleLabel', id);
    app.answer('labelAssigned', { ok: true, error: '' });
    list.pending = true;
  };
  const sent = () => app.sends.map(send => [send.args[0], send.args[2]]);
  return { app, list, tap, sent };
};

test.each([
  { rooms: [], first: true },
  { rooms: ['one'], first: false },
])('a second tap before the list refreshes undoes the first (from members $rooms)', ({ rooms, first }) => {
  const { tap, sent } = picked(rooms);
  tap('friends');
  tap('work');
  tap('friends');
  tap('friends');
  expect(sent()).toEqual([['friends', first], ['work', true], ['friends', !first], ['friends', first]]);
});

test('an unrelated refresh cannot revive a label write superseded by another device', () => {
  const { list, tap, sent } = picked([]);
  tap('friends');
  list.pending = false; // friends is off again in the fresh list
  tap('work');
  tap('friends');
  expect(sent()).toEqual([['friends', true], ['work', true], ['friends', true]]);
});

test('a later refresh cannot revive a label write that an earlier one settled', () => {
  const { app, list, tap, sent } = picked([]);
  tap('friends');
  app.set({});
  list.pending = false; // another device took the label off before this read.
  app.set({});
  app.pass(10);
  list.pending = true; // a new message reads the list again.
  app.set({});
  tap('friends');
  expect(sent()).toEqual([['friends', true], ['friends', true]]);
});

test('once the list has landed, it decides what a tap does', () => {
  const { list, tap, sent } = picked([]);
  tap('friends');
  list.pending = false; // another device took the label off before this read.
  tap('friends');
  expect(sent()).toEqual([['friends', true], ['friends', true]]);
});

test.each(['refused', 'answered with an error'])('a write %s is tried again, not undone', how => {
  const { app, list, sent } = picked([]);
  app.act('toggleLabel', 'friends');
  if (how === 'refused') app.fail('labelAssigned');
  else app.answer('labelAssigned', { ok: false, error: 'no' });
  list.pending = true;
  app.act('toggleLabel', 'friends');
  expect(sent()).toEqual([['friends', true], ['friends', true]]);
});

const labelled = (labels = [{ id: 'friends', name: 'Friends', rooms: ['old', 'new'], unread: 0 }]) =>
  ({ owner: '@me:x', labels, problem: '' });
const room = (id: string, archived: boolean) =>
  ({ id, archived, listed: true, inboxHidden: archived, lowPriority: false, networks: ['signal'], spaces: [], mergeRooms: [] });
const fromArchive = () => {
  const app = contract({
    session: { userId: '@me:x' }, labelList: labelled(),
    roomList: { rooms: [room('new', false), room('old', true), room('other', true)], pinned: [], communities: [] },
  });
  app.act('chooseList', 'archive');
  app.act('selectLabel', 'friends');
  // the label shows its archived chats beside the others, and no other archived chat.
  expect(app.read('labelFilter')).toBe('friends');
  expect((app.read('listedRooms') as { id: string }[]).map(r => r.id)).toEqual(['new', 'old']);
  return app;
};
const inInbox = (app: ReturnType<typeof fromArchive>) => {
  expect(app.read('labelFilter')).toBe('');
  expect(app.read('chatList')).toBe('inbox');
  expect((app.read('listedRooms') as { id: string }[]).map(r => r.id)).toEqual(['new']);
};

test('deleting a label chosen from Archive leaves the list in Inbox', () => {
  const app = fromArchive();
  app.act('askDeleteLabel', 'friends');
  app.act('deleteLabel');
  app.answer('labelDeleted', { ok: true, error: '' });
  inInbox(app);
});

test('a label chosen from Archive and deleted on another device leaves the list in Inbox', () => {
  const app = fromArchive();
  app.set({ labelList: labelled([]) });
  inInbox(app);
});

test.each([['chooseNetwork', ''], ['chooseNetwork', 'signal']])('clearing a label chosen from Archive with %s "%s" leaves the list in Inbox', (action, scope) => {
  const app = fromArchive();
  app.act(action, scope);
  inInbox(app);
});

// New Label from the picker or the filter sheet, up to the create's answer.
const creating = (from: 'pick' | '') => {
  const list = { value: { owner: 'me', labels: [] as { id: string; name: string; rooms: string[] }[] }, pending: false };
  const session = { userId: 'me' };
  const app = contract({ session, roomList: { rooms: [], pinned: [], communities: [] }, aimed: 'one', activeLabel: '', labelOwner: '' }, { labelList: list });
  if (from === 'pick') app.act('labelAimed');
  app.act('newLabel', from);
  app.act('typeLabelName', 'Trip');
  app.act('saveLabel');
  const sent = (source: string) => app.sends.filter(s => s.source === source).map(s => s.args);
  const haptics = () => app.calls.filter(c => c[0] === 'haptic').length;
  return { app, list, session, sent, haptics };
};
const made = { ok: true, id: 'trip', error: '' };

test('the picker and the filter sheet say where a new label comes from', async () => {
  expect(picker).toContain('press=create("pick")');
  const sheet = await read('sheet.contract');
  expect(sheet).toContain('kind="create", id="create-label", name="Create Label"');
  expect(sheet).toMatch(/else if kind == "create"\s+createLabel\(""\)/);
});

test('a label created in the picker gets the chat by its returned id', () => {
  const { app, sent, haptics } = creating('pick');
  app.answer('labelEdited', made);
  expect(app.route()).toBe('labelPick');
  expect(sent('assignLabel')).toEqual([['trip', ['one'], true]]);
  expect(haptics()).toBe(0);
  app.answer('labelAssigned', made);
  expect(haptics()).toBe(1);
});

test('a label created from the filter sheet gets no chat', () => {
  const { app, sent, haptics } = creating('');
  app.answer('labelEdited', made);
  expect(sent('assignLabel')).toEqual([]);
  expect(haptics()).toBe(1);
});

test.each(['refused', 'answered with an error'])('a create %s assigns nothing', how => {
  const { app, sent } = creating('pick');
  if (how === 'refused') app.fail('labelEdited');
  else app.answer('labelEdited', { ok: false, id: '', error: 'no' });
  expect(app.route()).toBe('labelEdit');
  expect(sent('assignLabel')).toEqual([]);
});

test.each(['another account', 'another screen'])('a create answered in %s assigns nothing', where => {
  const { app, session, sent } = creating('pick');
  if (where === 'another account') session.userId = 'you';
  else app.act('selectLabel', 'other');
  app.answer('labelEdited', made);
  expect(sent('assignLabel')).toEqual([]);
});

test.each([[[]], [['one']]])('a failed assignment is retried with the new label, never removed or recreated (rooms %j)', rooms => {
  const { app, list, sent, haptics } = creating('pick');
  app.answer('labelEdited', made);
  app.fail('labelAssigned');
  expect(app.read('labelAssignError')).toBe('Couldn’t add the chat to the new label. Tap the label to try again.');
  // the write can have landed and only the mute refresh failed: the row then shows checked.
  list.value = { owner: 'me', labels: [{ id: 'trip', name: 'Trip', rooms }] };
  app.act('toggleLabel', 'trip');
  expect(sent('assignLabel')).toEqual([['trip', ['one'], true], ['trip', ['one'], true]]);
  expect(sent('editLabel').length).toBe(1);
  app.answer('labelAssigned', made);
  expect(haptics()).toBe(1);
  // done: the next tap takes it off again.
  list.value = { owner: 'me', labels: [{ id: 'trip', name: 'Trip', rooms: ['one'] }] };
  app.act('toggleLabel', 'trip');
  expect(sent('assignLabel').at(-1)).toEqual(['trip', ['one'], false]);
});
