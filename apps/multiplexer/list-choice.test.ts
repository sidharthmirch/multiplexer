import { expect, test } from 'bun:test';

// a chosen label replaces the list, and the signed-out contract tests have no rows to tap: run the
// actions' own statements against a stand-in state instead.
const contracts = (await Promise.all(['app', 'spaces-members'].map(
  name => Bun.file(new URL(`./${name}.contract`, import.meta.url)).text(),
))).join('\n');

function run(action: string, state: Record<string, unknown>, ...given: unknown[]) {
  const found = new RegExp(`\\n  action ${action}(?:\\((.*?)\\))?\\n((?:    .*\\n|\\s*\\n)+)`).exec(contracts)!;
  const params = (found[1] ?? '').split(',').map(p => p.split(':')[0]!.trim()).filter(Boolean);
  const lines = found[2]!.split('\n').filter(line => line.trim() && !line.trim().startsWith('//'));
  const open: number[] = [], out: string[] = [];
  for (const line of lines) {
    const indent = line.search(/\S/);
    while (open.length && indent <= open.at(-1)!) { open.pop(); out.push('}'); }
    const code = line.trim().replaceAll(' and ', ' && ')
      .replace(/match (\w+) \{ case some\((\w+)\) => (.+?), case none => (.+?) \}/, '$1 ? (($2) => $3)($1) : $4');
    if (code.startsWith('if ')) { open.push(indent); out.push(`if (${code.slice(3)}) {`); }
    else if (code === 'else') { open.push(indent); out.push('else {'); }
    else out.push(code);
  }
  out.push('}'.repeat(open.length));
  new Function('$s', ...params, `with ($s) { ${out.join('\n')} }`)(state, ...given);
}

const labelled = () => ({
  activeLabel: 'work', network: '', community: '', chatList: 'inbox', nav: [] as unknown[], password: 'x', problem: '',
  refusal: '', spaceVisit: '1', spaceCreated: { id: '!space' },
  top: () => ({ name: 'newSpace', id: 1 }), path: (name: string) => name, go: () => [], back: () => [],
  observe() {}, haptic() {}, toTop() {}, allowNotifications() {},
});

test.each([
  ['chooseNetwork', ['signal'], { network: 'signal', community: '' }],
  ['chooseCommunity', ['!space'], { network: '', community: '!space' }],
  ['newSpaceDone', [], { network: '', community: '!space' }],
  ['afterSignIn', [], { network: '', community: '' }],
])('%s leaves the chosen label', (action, given, choice) => {
  const state = labelled();
  run(action, state, ...given);
  expect(state).toMatchObject({ activeLabel: '', ...choice });
});
