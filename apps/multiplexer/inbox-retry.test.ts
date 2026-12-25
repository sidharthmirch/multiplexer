import { expect, test } from 'bun:test';

const source = await Bun.file(new URL('./app.contract', import.meta.url)).text();

// Runs each task the contract starts while its condition holds, with the action it names.
const js = (expression: string) =>
  expression.replace(/\band\b/g, '&&').replace(/\bor\b/g, '||').replace(/\bnot\s+/g, '!');
const tasks = [...source.matchAll(/^  task \w+ when (.+)\n    every\((\d+), (\w+)\)$/gm)];
const body = (action: string) => source.match(new RegExp(`^  action ${action}\\(?\\)?\\n((?:    .*\\n)+)`, 'm'))![1]!;

type Slot = { failed: boolean; pending: boolean };
function reloads(state: { userId?: string; visible?: boolean; rooms: Slot; signingOut?: boolean }, forMs: number) {
  const idle: Slot = { failed: false, pending: false };
  let count = 0;
  const scope: Record<string, unknown> = {
    session: { userId: state.userId ?? '@test1:example.org' }, page: { visibilityState: state.visible === false ? 'hidden' : 'visible' },
    roomList: state.rooms, signedOut: { failed: false, pending: state.signingOut === true }, labelLoadFailed: false, retryLabels: () => {},
    composerSurface: { desktop: false }, push: { ...idle, retry: false },
    failed: (slot: Slot) => slot.failed, pending: (slot: Slot) => slot.pending, reloadRooms: () => { count++; },
  };
  for (const [, when, every, action] of tasks) {
    const statements = body(action!);
    if (!statements.includes('reloadRooms()')) continue;
    if (!new Function(...Object.keys(scope), `return ${js(when!)}`)(...Object.values(scope))) continue;
    const run = new Function(...Object.keys(scope), statements.replace(/^    if (.+)\n((?:      .+\n)+)/gm, (_, guard, then) => `if (${js(guard)}) { ${then} }\n`));
    for (let at = Number(every); at <= forMs; at += Number(every)) run(...Object.values(scope));
  }
  return count;
}

test('a failed inbox asks again by itself while it is on screen', () => {
  // the network was away at launch: the kept list shows, with no error and no button.
  expect(reloads({ rooms: { failed: true, pending: false } }, 30_000)).toBeGreaterThanOrEqual(2);
});

test('the inbox asks only when it failed, and only for a signed-in account on screen', () => {
  expect(reloads({ rooms: { failed: false, pending: false } }, 30_000)).toBe(0);
  expect(reloads({ rooms: { failed: true, pending: true } }, 30_000)).toBe(0);
  expect(reloads({ rooms: { failed: true, pending: false }, visible: false }, 30_000)).toBe(0);
  expect(reloads({ rooms: { failed: true, pending: false }, userId: '' }, 30_000)).toBe(0);
  expect(reloads({ rooms: { failed: true, pending: false }, signingOut: true }, 30_000)).toBe(0);
});
