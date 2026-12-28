import { expect, test } from 'bun:test';

// a chosen label replaces the list. the signed-out contract tests have no network or space rows to
// tap, so this checks the actions' source.
const contracts = (await Promise.all(['app.contract', 'spaces-members.contract'].map(
  file => Bun.file(new URL(file, import.meta.url)).text(),
))).join('\n');

test.each(['chooseNetwork', 'chooseCommunity', 'newSpaceDone', 'afterSignIn'])('%s leaves the chosen label', (name) => {
  const action = contracts.split(`\n  action ${name}`)[1]!.split('\n  action ')[0]!;
  expect(action).toContain('activeLabel = ""');
});
