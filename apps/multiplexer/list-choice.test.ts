import { expect, test } from 'bun:test';

// The signed-out contract tests have no label, network or space rows to tap.
const contracts = (await Promise.all(['app', 'labels-members', 'spaces-members'].map(
  name => Bun.file(new URL(`./${name}.contract`, import.meta.url)).text(),
))).join('\n');

for (const [action, choice] of [
  ['selectLabel', 'activeLabel'], ['chooseNetwork', 'network'],
  ['chooseCommunity', 'community'], ['newSpaceDone', 'community'],
]) {
  test(`${action} clears both other list choices`, () => {
    const body = contracts.split(`  action ${action}`)[1].split(/\n  \S/)[0];
    for (const field of ['activeLabel', 'network', 'community']) {
      if (field !== choice) expect(body).toContain(`${field} = ""`);
    }
  });
}

test('rows and empty states wait for the selected scope, independent of capsule and refresh', () => {
  const gate = contracts.split('  derive roomsShown = ')[1].split('\n')[0];
  for (const [field, choice] of [['filter', 'filter'], ['network', 'network'], ['community', 'community'], ['label', 'labelFilter']]) {
    expect(gate).toContain(`roomList.${field} == ${choice}`);
  }
  expect(gate).not.toContain('chatList');
  expect(gate).not.toContain('pending');
});
