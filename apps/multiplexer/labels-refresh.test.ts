import { expect, test } from 'bun:test';
import { attr, content, contract, draw, paths, view } from './contract-harness.ts';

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

// An editor opened from the picker or from New Space, up to the create's answer.
const creating = (from: 'pick' | '', look = false) => {
  const list = { value: { owner: 'me', labels: [] as { id: string; name: string; rooms: string[] }[] }, pending: false };
  const session = { userId: 'me' };
  const app = contract({ session, roomList: { rooms: [], pinned: [], communities: [] }, aimed: 'one', activeLabel: '', labelOwner: '' }, { labelList: list });
  if (from === 'pick') app.act('labelAimed');
  app.act('newLabel', from);
  app.act('typeLabelName', '  Trip  ');
  if (look) {
    app.act('chooseLabelIcon', 'star');
    app.act('chooseLabelColor', 'blue');
  }
  app.act('saveLabel');
  const sent = (source: string) => app.sends.filter(s => s.source === source).map(s => s.args);
  const haptics = () => app.calls.filter(c => c[0] === 'haptic').length;
  return { app, list, session, sent, haptics };
};
const made = { ok: true, id: 'trip', error: '' };

test('the picker keeps its rows in place and shows Saving… in a footer below all choices', () => {
  const app = contract();
  const list = view('labels.contract', 'list id="label-picker"');
  const label = { id: 'trip', name: 'Trip', rooms: [] };
  const render = (saving: boolean) => draw(list, app.eval, {
    saving, labels: [label], chatCount: 1, loaded: true, loadFailed: false, problem: '',
  });
  const idle = render(false), saving = render(true);
  expect(saving.map(d => d.node)).toEqual(idle.map(d => d.node));
  const status = paths(list, code => code.startsWith('text (saving ? "Saving…"'))[0]!;
  expect(status.at(-2)?.code).toBe('footer');
  expect(status.at(-3)).toBe(list.children.at(-1));
  expect(status.at(-3)?.children[0]?.code).toContain('testId="labels-create"');
  const message = content(status.at(-1)!);
  expect(app.eval(message, { saving: true, problem: '' })).toBe('Saving…');
  expect(app.eval(message, { saving: false, problem: '' })).toContain('Changes save as you choose');
});

test('a label created in the picker gets the chat by its returned id', () => {
  const { app, sent, haptics } = creating('pick');
  expect(picker).toContain('press=create("pick")');
  app.answer('labelEdited', made);
  expect(app.route()).toBe('labelPick');
  expect(sent('assignLabel')).toEqual([['trip', ['one'], true]]);
  expect(haptics()).toBe(0);
  app.answer('labelAssigned', made);
  expect(haptics()).toBe(1);
});

test('a private space created with only a name gets no chat assignment or appearance write', () => {
  const { app, sent, haptics } = creating('');
  expect(sent('editLabel')).toEqual([['', 'Trip']]);
  app.answer('labelEdited', made);
  expect(sent('assignLabel')).toEqual([]);
  expect(sent('updateLabelLook')).toEqual([]);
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

test.each(['refused', 'answered with an error'])('a create retries only its appearance when the second step is %s', how => {
  const { app, sent, haptics } = creating('', true);
  expect(sent('editLabel')).toEqual([['', 'Trip']]);
  expect(sent('updateLabelLook')).toEqual([]);
  app.act('saveLabel');
  expect(sent('editLabel')).toHaveLength(1);
  app.answer('labelEdited', made);
  expect(app.read('labelEditing')).toBe('trip');
  expect(sent('updateLabelLook')).toEqual([['me', 'trip', 'star', 'blue']]);
  if (how === 'refused') app.fail('labelLookSaved');
  else app.answer('labelLookSaved', { ok: false, id: '', error: 'Write failed' });
  expect(app.route()).toBe('labelEdit');
  expect(app.read('labelLookError')).not.toBe('');
  expect(app.read('labelEditCanSave')).toBe(true);
  expect(haptics()).toBe(0);
  app.act('saveLabel');
  expect(sent('editLabel')).toEqual([['', 'Trip']]);
  expect(sent('updateLabelLook')).toEqual([['me', 'trip', 'star', 'blue'], ['me', 'trip', 'star', 'blue']]);
  app.answer('labelLookSaved', made);
  expect(app.route()).toBe('room');
  expect(haptics()).toBe(1);
});

test('the picker waits for the appearance write before assigning the created space', () => {
  const { app, sent } = creating('pick', true);
  app.answer('labelEdited', made);
  expect(app.route()).toBe('labelEdit');
  expect(sent('assignLabel')).toEqual([]);
  app.answer('labelLookSaved', made);
  expect(app.route()).toBe('labelPick');
  expect(sent('assignLabel')).toEqual([['trip', ['one'], true]]);
});

test('a create that answers after the account changes starts no appearance write', () => {
  const { app, session, sent } = creating('', true);
  session.userId = 'other';
  app.answer('labelEdited', made);
  expect(sent('updateLabelLook')).toEqual([]);
});

test('renaming and recolouring a space writes only the changed appearance field after the rename', () => {
  const app = contract({ session: { userId: 'me' }, labelList: {
    owner: 'me', labels: [{ id: 'trip', name: 'Trip', rooms: [] }],
    rows: [{ kind: 'label', id: 'trip', icon: 'star', color: 'blue' }],
  } });
  app.act('openSpaceSettings', 'trip');
  app.act('editSpaceNameAndIcon', 'trip');
  expect(app.read('labelEditCanSave')).toBe(false);
  app.act('typeLabelName', ' Trip ');
  app.act('chooseLabelIcon', 'heart');
  app.act('chooseLabelIcon', 'star');
  expect(app.read('labelEditCanSave')).toBe(false);
  app.act('typeLabelName', '  Holiday ');
  app.act('chooseLabelColor', 'green');
  app.act('saveLabel');
  expect(app.sends.map(s => [s.source, s.args])).toEqual([['editLabel', ['trip', 'Holiday']]]);
  app.answer('labelEdited', made);
  expect(app.sends.at(-1)).toEqual({
    mutation: 'labelLookSaved', source: 'updateLabelLook', args: ['me', 'trip', undefined, 'green'],
  });
  app.answer('labelLookSaved', made);
  expect(app.route()).toBe('spaceSettings');
});

test('Name & Icon uses a pill input and displays 42 icons and 9 swatches in five columns', () => {
  const app = contract();
  const editor = view('labels.contract', 'component NameAndIconSheet');
  const input = paths(editor, code => code.startsWith('input value=draft'))[0]!.at(-1)!;
  expect(['border-radius', 'padding', 'background-color', 'autocapitalize'].map(prop => attr(input, prop)))
    .toEqual(['999', '"10px 16px"', '"-exact-tertiary-fill"', '"words"']);
  const preview = paths(editor, code => code.includes('testId="name-and-icon-preview"'))[0]!.at(-1)!;
  const badge = preview.children[0]!;
  expect(['icon', 'color', 'size'].map(prop => attr(badge, prop))).toEqual(['icon', 'color', '56']);
  const title = paths(editor, code => code.includes('testId="name-and-icon-title"'))[0]!.at(-1)!;
  expect(['', 'trip'].map(labelId => app.eval(content(title), { labelId }))).toEqual(['New Space', 'Name & Icon']);
  const iconChoices = app.eval('labelIcons()') as { id: string; value: string }[];
  expect(new Set(iconChoices.map(c => c.id)).size).toBe(42);
  expect(new Set(iconChoices.map(c => c.value)).size).toBe(42);
  for (const { id, value } of iconChoices) {
    expect(app.eval('labelIcon(id)', { id })).toBe(value);
  }
  expect(app.eval('labelIcon("")')).toBe('symbol:icon.tag');
  expect(app.eval('labelIcon("futureicon")')).toBe('symbol:icon.tag');
  const groups = paths(editor, code => code.includes('role="radiogroup"'));
  const [icons, colors] = groups.map(path => draw(path.at(-1)!, app.eval, {
    icons: iconChoices, colors: [{ id: '', name: 'Default', value: '-exact-label' }, ...(app.eval('labelColors()') as object[])],
    selectedIcon: 'star', color: 'blue',
  }).filter(d => attr(d.node, 'role') === '"radio"'));
  expect(icons).toHaveLength(42);
  expect(colors).toHaveLength(9);
  for (const { node } of [...icons!, ...colors!]) {
    expect([attr(node, 'width'), attr(node, 'min-height')]).toEqual(['"20%"', '44']);
  }
  const selected = icons!.find(d => app.eval(attr(d.node, 'aria-checked')!, { ...d.locals, selectedIcon: 'star' }))!;
  expect(app.eval(attr(selected.node.children[0]!, 'background-color')!, { ...selected.locals, selectedIcon: 'star' })).toBe('-exact-secondary-fill');
  expect(app.eval(attr(selected.node.children[0]!.children[0]!, 'color')!, { ...selected.locals, selectedIcon: 'star', color: 'blue' })).toBe('label.blue');
});
