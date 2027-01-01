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
  let store = 'store-a';
  const native = {
    available: true, watch: (topic: string) => { watched.push(topic); },
    call: () => ({ store }),
    later: async (request: unknown) => { calls.push(request); return reply(); },
  };
  return { native, calls, watched, switchStore: () => { store = 'store-b'; } };
};
const load = (userId: string, active: boolean, native: unknown) =>
  answer('loadPersonLinkReview', [userId, active, '!anchor', ''], {} as never, {} as never, native as never);
const save = (native: unknown) => answer('savePersonLink', ['me', '42', 'merge', ['!a', '!b'], '!b', '', true],
  {} as never, {} as never, native as never);

test('suggestions are read only for a signed-in account while the sheet is open', async () => {
  const good = { name: 'Ana', defaultRoom: '!b', rooms: ['!b', '!a'] };
  const { native, calls, watched } = nativeWith(() => ({ suggestions: [good] }));
  expect(await load('me', true, native)).toMatchObject({ owner: 'me', suggestions: [good], problem: '' });
  expect(calls).toEqual([{ op: 'personLinkReview', owner: 'me', store: 'store-a', anchor: '!anchor', query: '' }]);
  expect(watched).toEqual(['rooms', 'contacts']);
  expect(await load('me', false, native)).toMatchObject({ owner: 'me', suggestions: [] });
  expect(await load('', true, native)).toMatchObject({ owner: '', suggestions: [] });
  expect(calls.length).toBe(1);
  expect(await load('me', true, { available: false })).toMatchObject({ owner: 'me', suggestions: [] });
  expect(await load('me', true, undefined)).toMatchObject({ owner: 'me', suggestions: [] });
});

test('a failing request is no suggestion', async () => {
  const failing = nativeWith(() => { throw new Error('offline'); });
  expect(await load('me', true, failing.native)).toMatchObject({ owner: 'me', suggestions: [], problem: expect.any(String) });
});

test('a changed store discards contact data and cannot report a successful write', async () => {
  const reading = nativeWith(() => {
    reading.switchStore();
    return { linked: [{ id: 'local', name: 'Private Name', rooms: ['!a', '!b'] }] };
  });
  expect(await load('me', true, reading.native)).toMatchObject({ linked: [], suggestions: [] });
  const writing = nativeWith(() => {
    writing.switchStore();
    return { id: 'new-link', problem: '' };
  });
  expect(await save(writing.native)).toMatchObject({ owner: 'me', visit: '42', id: '', problem: expect.any(String) });
  expect(writing.calls).toEqual([{ op: 'changePersonLink', owner: 'me', store: 'store-a', action: 'merge',
    rooms: ['!a', '!b'], defaultRoom: '!b', linkId: '', suggested: true }]);
});

test('an uncertain merge retains the confirmed local link for retry', async () => {
  const partial = nativeWith(() => ({ id: 'local-link', problem: 'The contact is linked on this device. The merge couldn’t be confirmed. Try again.' }));
  expect(await save(partial.native)).toMatchObject({ owner: 'me', visit: '42', id: 'local-link',
    problem: 'The contact is linked on this device. The merge couldn’t be confirmed. Try again.' });
});

test('suggestion review passes only the checked rooms and requires a separate choice to dismiss', () => {
  const suggestion = { name: 'Local Name', defaultRoom: '!a', rooms: ['!a', '!b', '!c'] };
  const app = harness({ session: { userId: 'me' }, mergeSuggestionsShown: [suggestion],
    personEligible: suggestion.rooms, roomList: { rooms: [] } });
  app.act('openPersonReview', '!a');
  app.act('pickMergeSuggestion', '!a');
  app.act('toggleMergePick', '!c');
  expect(app.sends).toEqual([]);
  app.act('changePersonLink', 'dismiss');
  const visit = String((app.read('nav') as { id: number }[]).at(-1)!.id);
  expect(app.sends).toEqual([{ mutation: 'personLinkChanged', source: 'savePersonLink',
    args: ['me', visit, 'dismiss', ['!a', '!b'], '!a', '', true] }]);
});

test('Link Contact groups locally and requests no account-wide merge', async () => {
  const rooms = ['!a', '!b'];
  const suggestion = { name: 'Local Name', defaultRoom: rooms[0]!, rooms };
  const app = harness({ session: { userId: 'me' }, mergeSuggestionsShown: [suggestion],
    personEligible: rooms, roomList: { rooms: [] } });
  app.act('openPersonReview', '');
  app.act('pickMergeSuggestion', rooms[0]);
  app.act('chooseMergeDefault', rooms[1]);
  expect(app.sends).toEqual([]);

  const footer = view('merge.contract', 'text "Linking groups these chats');
  expect(app.eval(content(footer))).toBe('Linking groups these chats in your inbox on this device. Merging groups them on all your devices.');
  const link = view('merge.contract', 'button press=changeLink("link")');
  app.press(attr(link, 'press')!, { changeLink: (action: string) => app.act('changePersonLink', action) });
  const visit = String((app.read('nav') as { id: number }[]).at(-1)!.id);
  const args = ['me', visit, 'link', rooms, rooms[1]!, '', true] as const;
  expect(app.sends).toEqual([{ mutation: 'personLinkChanged', source: 'savePersonLink', args: [...args] }]);
  const { native, calls } = nativeWith(() => ({ id: 'local', problem: '' }));
  expect(await answer('savePersonLink', [...args], {} as never, {} as never, native as never))
    .toMatchObject({ id: 'local', problem: '' });
  expect(calls).toEqual([{ op: 'changePersonLink', owner: 'me', store: 'store-a', action: 'link',
    rooms, defaultRoom: rooms[1], linkId: '', suggested: true }]);
});

test('a searched email stays out of recent search storage', () => {
  const app = harness({ recentSearches: [] });
  app.act('typeSearch', 'Alias@example.test');
  app.act('rememberSearch');
  expect(app.read('recentSearches')).toEqual([]);
  app.act('typeSearch', 'Local Name');
  app.act('rememberSearch');
  expect(app.read('recentSearches')).toEqual(['Local Name']);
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
  expect(members).toContain('resource mergeSuggestionList = loadPersonLinkReview(session.userId, top(nav).name == "merge", personAnchor, "")');
  const call = view('app.contract', 'MergeSheet(');
  expect([attr(call, 'suggestions'), attr(call, 'pickSuggestion')]).toEqual(['mergeSuggestionsShown', 'pickMergeSuggestion']);
});

test('merge candidate badges have room outside the clipped avatar', async () => {
  const sheet = await contract('merge');
  const start = sheet.indexOf('testId=`merge-pick-${c.id}`');
  const candidate = sheet.slice(start, sheet.indexOf('if privateReview', start));
  const wrapper = candidate.match(/view position="relative" flex-shrink=0\n((?: {16,}[^\n]+\n)+)/)?.[1] ?? '';
  expect(wrapper).toContain('padding-right=(c.network != "matrix" ? 6 : 0) padding-bottom=(c.network != "matrix" ? 6 : 0)');
  expect(wrapper).toMatch(/Face\(picture=c.avatar, initials=c.initials, size=36\)\s+if c.network != "matrix"\s+NetworkBadge\(network=c.network, identifier=`merge-network-\$\{c.id\}`\)/);
});
