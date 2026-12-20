import { expect, test } from 'bun:test';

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
