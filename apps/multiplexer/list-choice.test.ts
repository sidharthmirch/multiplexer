import { expect, test } from 'bun:test';

// The signed-out contract tests have no label, network or space rows to tap.
const contracts = (await Promise.all(['app', 'labels-members', 'spaces-members', 'select-members'].map(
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

test('rows and empty states wait for the selected filter and labels, independent of capsule and refresh', () => {
  const gate = contracts.split('  derive roomsShown = ')[1].split('\n')[0];
  expect(gate).toContain('roomsLoaded');
  expect(gate).toContain('roomList.filter == filter');
  expect(gate).toContain('(labelFilter == "" or labelsLoaded)');
  expect(gate).not.toContain('chatList');
  expect(gate).not.toContain('pending');
});

test('pin actions include chats outside the visible grid', () => {
  const derive = (name: string) => contracts.split('  derive ' + name + ' = ')[1].split('\n')[0].replaceAll(' and ', ' && ').replaceAll('not ', '!');
  const actions = new Function('roomList', 'shownPins', 'openChatId', 'aimed', 'chosenIds', `
    const pinnedIds = ${derive('pinnedIds')};
    return [${derive('openPinned')}, ${derive('aimedPinned')}, ${derive('chosenPinned')}];
  `);
  const list = { pinned: [{ id: 'outside' }] };
  expect(actions(list, [], 'outside', 'outside', ['outside'])).toEqual([true, true, true]);
  expect(actions(list, [], 'other', 'other', ['outside', 'other'])).toEqual([false, false, false]);
});
