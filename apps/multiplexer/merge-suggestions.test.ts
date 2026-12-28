import { attr, content, contract as harness, draw, paths, view } from './contract-harness.ts';
import { expect, mock, test } from 'bun:test';

mock.module('@exact/clipboard', () => ({ ClipboardItem: class {}, write: async () => {} }));
mock.module('@exact/notifications', () => ({
  clearAppBadge: async () => {}, closeNotification: async () => {}, notificationStatus: async () => ({}),
  setAppBadge: async () => {}, showNotification: async () => {},
}));
const { answer } = await import('./app');
const contract = (name: string) => Bun.file(new URL(`./${name}.contract`, import.meta.url)).text();

const nativeWith = (reply: () => unknown) => {
  const calls: unknown[] = [], watched: string[] = [];
  const native = {
    available: true, watch: (topic: string) => { watched.push(topic); },
    later: async (request: unknown) => { calls.push(request); return reply(); },
  };
  return { native, calls, watched };
};
const load = (userId: string, active: boolean, native: unknown) =>
  answer('loadMergeSuggestions', [userId, active], {} as never, {} as never, native as never);

test('suggestions are read only for a signed-in account while the sheet is open', async () => {
  const good = { name: 'Ana', defaultRoom: '!b', rooms: ['!b', '!a'] };
  const { native, calls, watched } = nativeWith(() => ({ suggestions: [good] }));
  expect(await load('me', true, native)).toEqual({ owner: 'me', suggestions: [good] });
  expect(calls).toEqual([{ op: 'mergeSuggestions' }]);
  expect(watched).toEqual(['rooms']);
  expect(await load('me', false, native)).toEqual({ owner: 'me', suggestions: [] });
  expect(await load('', true, native)).toEqual({ owner: '', suggestions: [] });
  expect(calls.length).toBe(1);
  expect(await load('me', true, { available: false })).toEqual({ owner: 'me', suggestions: [] });
  expect(await load('me', true, undefined)).toEqual({ owner: 'me', suggestions: [] });
});

test('a failing request is no suggestion', async () => {
  const failing = nativeWith(() => { throw new Error('offline'); });
  expect(await load('me', true, failing.native)).toEqual({ owner: 'me', suggestions: [] });
});

test('the sheet lists suggestions at the top and tapping one only fills it in', async () => {
  const section = view('merge.contract', 'if suggestions.length > 0');
  const suggestion = { name: 'Ana', defaultRoom: '!b', rooms: ['!a', '!b'] };
  const form = harness({ mergeSuggestionsShown: [suggestion] });
  for (const name of ['', 'My title']) {
    form.act('typeMergeName', name);
    form.act('pickMergeSuggestion', '!b');
    expect(form.read('mergePicked')).toEqual(suggestion.rooms);
    expect(form.read('mergeDefault')).toBe('!b');
    expect(form.read('mergeName')).toBe(name || 'Ana');
    form.act('pickMergeSuggestion', '!b');
    expect(form.read('mergePicked')).toEqual([]);
    expect(form.read('mergeDefault')).toBe('');
    expect(form.read('mergeName')).toBe(name);
  }
  expect(form.sends).toEqual([]);

  // what the section draws, and what a tap on its row sends the form.
  const chats = [{ id: '!a', network: 'whatsapp' }, { id: '!b', network: 'signal' }];
  const locals = () => ({ suggestions: [suggestion], query: '', chats, picked: form.read('mergePicked'),
    pickSuggestion: (room: string) => form.act('pickMergeSuggestion', room) });
  const offered = (query: string) => form.eval(section.code.slice(3), { ...locals(), query });
  expect([offered(''), offered('  '), offered('ana')]).toEqual([true, true, false]);
  const row = () => {
    const drawn = draw(section, form.eval, locals());
    const button = drawn.find(d => d.node.code.startsWith('button '))!;
    const value = (name: string) => form.eval(attr(button.node, name)!, button.locals);
    return {
      press: () => form.press(attr(button.node, 'press')!, button.locals), role: value('role'), checked: value('aria-checked'), label: value('aria-label'),
      selected: attr(button.node, 'aria-selected'), networks: drawn.filter(d => d.node.code.startsWith('text suggestionNetworks('))
        .map(d => form.eval(content(d.node), d.locals)),
      marks: drawn.filter(d => d.node.code.startsWith('image "symbol:checkmark"')).map(d => attr(d.node, 'aria-hidden')),
    };
  };
  expect(row()).toMatchObject({ role: 'checkbox', checked: false, label: 'Ana, WhatsApp, Signal', selected: undefined,
    networks: ['WhatsApp, Signal'], marks: [] });
  row().press();
  expect(row()).toMatchObject({ checked: true, marks: ['true'] });
  row().press();
  expect(row()).toMatchObject({ checked: false, marks: [] });

  // the section comes before the default-network and chat sections.
  const list = paths(view('merge.contract', 'component MergeSheet'), code => code.startsWith('if suggestions.length > 0'))[0]!.at(-2)!.children;
  const at = (match: string) => list.findIndex(n => paths(n, code => code.includes(match)).length > 0);
  expect(at('testId="merge-name"')).toBeLessThan(at('text "Suggested"'));
  expect(at('text "Suggested"')).toBeLessThan(at('aria-label="Default Network"'));
  // wiring the harness cannot run: the read's arguments, and the sheet's props.
  const members = await contract('merge-members');
  expect(members).toContain('resource mergeSuggestionList = loadMergeSuggestions(session.userId, top(nav).name == "merge")');
  const call = view('app.contract', 'MergeSheet(');
  expect([attr(call, 'suggestions'), attr(call, 'pickSuggestion')]).toEqual(['mergeSuggestionsShown', 'pickMergeSuggestion']);
});

test('merge candidate badges have room outside the clipped avatar', async () => {
  const sheet = await contract('merge');
  const candidate = sheet.slice(sheet.indexOf('testId=`merge-pick-${c.id}`'), sheet.indexOf('text "Pick two or more'));
  const wrapper = candidate.match(/view position="relative" flex-shrink=0\n((?: {16,}[^\n]+\n)+)/)?.[1] ?? '';
  expect(wrapper).toContain('padding-right=(c.network != "matrix" ? 6 : 0) padding-bottom=(c.network != "matrix" ? 6 : 0)');
  expect(wrapper).toMatch(/Face\(picture=c.avatar, initials=c.initials, size=36\)\s+if c.network != "matrix"\s+NetworkBadge\(network=c.network, identifier=`merge-network-\$\{c.id\}`\)/);
});
