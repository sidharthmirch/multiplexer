import { contract as harness } from './contract-harness.ts';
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
  const [sheet, members, app] = await Promise.all([contract('merge'), contract('merge-members'), contract('app')]);
  expect(sheet).toContain('shape MergeSuggestion\n  name: string\n  defaultRoom: string\n  rooms: string[]');
  // the section comes before the default-network and chat sections and hides while searching.
  const suggested = sheet.indexOf('if suggestions.length > 0 and query.trim() == ""');
  expect(suggested).toBeGreaterThan(sheet.indexOf('testId="merge-name"'));
  expect(suggested).toBeLessThan(sheet.indexOf('aria-label="Default Network"'));
  expect(sheet).toContain('text "Suggested"');
  const row = sheet.slice(sheet.indexOf('for s in suggestions'), sheet.indexOf('text "Chats that share'));
  expect(row).toContain('role="checkbox" aria-checked=(suggestionTaken(s, picked)) press=pickSuggestion(s.defaultRoom) testId=`merge-suggestion-${s.defaultRoom}`');
  expect(row).not.toContain('aria-selected');
  expect(row).toMatch(/aria-label=`\$\{s\.name\}, \$\{suggestionNetworks\(s, chats\)\}`/);
  expect(row).toMatch(/view display="flex" min-width=0\n\s+text suggestionNetworks\(s, chats\)/);
  expect(row).toMatch(/if suggestionTaken\(s, picked\)\n\s+image "symbol:checkmark" .*aria-hidden=true/);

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
  expect(members).toContain('resource mergeSuggestionList = loadMergeSuggestions(session.userId, top(nav).name == "merge")');
  expect(app).toContain('suggestions=mergeSuggestionsShown');
  expect(app).toContain('pickSuggestion=pickMergeSuggestion');
});

test('merge candidate badges have room outside the clipped avatar', async () => {
  const sheet = await contract('merge');
  const candidate = sheet.slice(sheet.indexOf('testId=`merge-pick-${c.id}`'), sheet.indexOf('text "Pick two or more'));
  const wrapper = candidate.match(/view position="relative" flex-shrink=0\n((?: {16,}[^\n]+\n)+)/)?.[1] ?? '';
  expect(wrapper).toContain('padding-right=(c.network != "matrix" ? 6 : 0) padding-bottom=(c.network != "matrix" ? 6 : 0)');
  expect(wrapper).toMatch(/Face\(picture=c.avatar, initials=c.initials, size=36\)\s+if c.network != "matrix"\s+NetworkBadge\(network=c.network, identifier=`merge-network-\$\{c.id\}`\)/);
});
