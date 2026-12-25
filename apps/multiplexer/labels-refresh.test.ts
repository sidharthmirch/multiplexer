import { expect, test } from 'bun:test';
import { contract } from './contract-harness.ts';

const read = (name: string) => Bun.file(new URL(`./${name}`, import.meta.url)).text();
const [app, picker, members] = await Promise.all([
  read('app.contract'), read('labels.contract'), read('labels-members.contract'),
]);

// Run the relevant picker and action expressions from the contracts.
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

const [, guard, findLabel, assignment] = members.match(
  /^  action toggleLabel\(id: string\)\n    if (.+)\n      let members = match first\((.+)\) \{ case some\(l\) => l\.rooms, case none => \[\] \}\n      observe\(.+\)\n      send labelAssigned = (assignLabel\(.+\))$/m,
)!;
const toggle = new Function('pending', 'failed', 'labelList', 'labelAssigned', 'id', 'labelsShown', 'labelRooms', 'assignLabel', `
  if (${js(guard)}) {
    const members = (${findLabel})[0]?.rooms ?? [];
    ${assignment};
  }
`);
const pressRow = new Function('label', 'choose', press);

test.each([
  { rooms: [], included: true },
  { rooms: ['one'], included: true },
  { rooms: ['one', 'two'], included: false },
])('label membership dispatches included=$included during refresh with members $rooms', ({ rooms, included }) => {
  const labelRooms = ['one', 'two'];
  const label = { id: 'friends', rooms };
  const labelList = { pending: true, failed: false };
  const labelAssigned = { pending: false, failed: false };
  const pending = (state: typeof labelList) => state.pending;
  const failed = (state: typeof labelList) => state.failed;
  const writes: [string, string[], boolean][] = [];
  const choose = (id: string) => toggle(pending, failed, labelList, labelAssigned, id, [label], labelRooms,
    (...args: [string, string[], boolean]) => {
      writes.push(args);
      labelAssigned.pending = true;
    });
  const disabled = () => rowDisabled(pending, failed, labelList, labelAssigned);

  expect(pickerCall).toContain('toggle=toggleLabel');
  expect(disabled()).toBe(false);
  pressRow(label, choose);
  expect(writes).toEqual([[label.id, labelRooms, included]]);

  // A refresh landing during the write must leave the dispatched intent and save guard intact.
  labelList.pending = false;
  label.rooms = included ? labelRooms : [];
  expect(disabled()).toBe(true);
  pressRow(label, choose);
  expect(writes).toEqual([[label.id, labelRooms, included]]);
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
