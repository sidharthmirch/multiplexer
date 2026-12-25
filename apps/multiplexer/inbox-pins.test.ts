import { expect, mock, test } from 'bun:test';
import { onDevice } from './native-stand-in.ts';

mock.module('@exact/clipboard', () => ({ ClipboardItem: class {}, write: async () => {} }));
mock.module('@exact/notifications', () => ({
  clearAppBadge: async () => {}, closeNotification: async () => {}, notificationStatus: async () => ({}),
  setAppBadge: async () => {}, showNotification: async () => {},
}));
const answer = onDevice((await import('./app')).answer);
const source = await Bun.file(new URL('./app.contract', import.meta.url)).text();

// The view's own expressions run here, so the test fails when app.contract changes, not a copy of it.
// They use only operators that map onto JavaScript's; anything else is a syntax error in `new Function`.
const js = (expression: string) =>
  expression.replace(/\band\b/g, '&&').replace(/\bor\b/g, '||').replace(/\bnot\s+/g, '!');
const only = (pattern: RegExp, name: string) => {
  const found = [...source.matchAll(pattern)];
  if (found.length !== 1) throw new Error(`${name} is in app.contract ${found.length} times`);
  return found[0];
};
const fn = (name: string) => {
  const [, params, body] = only(new RegExp(`^fn ${name}\\((.*?)\\): bool = (.*)$`, 'gm'), name);
  return `const ${name} = (${params.replace(/: \w+(\[\])?/g, '')}) => ${js(body)};`;
};
const derive = (name: string) => `const ${name} = ${js(only(new RegExp(`^  derive ${name} = (.*)$`, 'gm'), name)[1])};`;
const view = new Function('roomList', 'filter', 'network', 'spaceId', 'chatList', 'labelFilter', 'labelRoomIds', [
  ...['hasLabel', 'inChatList'].map(fn),
  ...['scopedRooms', 'scopedIds', 'shownPins', 'pinnedIds', 'listedRooms', 'gridShown'].map(derive),
  'return { rows: listedRooms.map(r => r.id), grid: gridShown ? shownPins.map(p => p.id) : [] };',
].join('\n'));

const filters = ['all', 'unread', 'unanswered', 'people', 'groups'] as const;
type Filter = (typeof filters)[number];
type Scope = { network?: string; spaceId?: string; chatList?: string; label?: string[] };

// by recency. `passes`: the filters besides All that keep the chat, as MatrixCore's passes() says.
const chat = (id: string, passes: Filter[], more = {}) =>
  ({ id, inboxHidden: false, numberLabel: '', name: id, passes, networks: ['signal'], spaces: ['home'], mergeRooms: [], archived: false, lowPriority: false, ...more });
const chats = [
  chat('pin-group', ['groups'], { networks: ['whatsapp'], spaces: [] }),
  chat('new', ['unread', 'unanswered', 'people']),
  chat('pin-merged', ['unread', 'people'], { networks: ['signal', 'whatsapp'], mergeRooms: [{ id: 'side', numberLabel: '' }] }),
  chat('side', [], { folded: true }),
  chat('team', ['unread', 'unanswered', 'groups'], { networks: ['whatsapp'], spaces: [] }),
  chat('pin-read', ['people']),
  chat('old', ['unread', 'unanswered', 'people'], { archived: true, inboxHidden: true }),
  chat('hidden', [], { inboxHidden: true, networks: ['quiet'], spaces: ['quiet'] }),
  chat('low', ['unread', 'unanswered', 'groups'], { lowPriority: true }),
];
// not the order by recency.
const pinned = ['pin-read', 'pin-group', 'pin-merged'];

async function inbox(filter: Filter, { network = '', spaceId = '', chatList = 'inbox', label }: Scope = {}) {
  const native = { available: true, watch() {}, later: async () => ({
    rooms: chats.map(({ passes, ...c }) => ({ ...c, listed: !('folded' in c) && (filter === 'all' || passes.includes(filter)) })),
    pinned, networks: [], communities: [], unread: 0, archiveUnread: 0, lowPriorityUnread: 0, reminders: 0,
  }) };
  const list = await answer('loadRoomsByRecency', ['owner', filter], {} as never, {} as never, native as never);
  const shown: { rows: string[]; grid: string[] } =
    view(list, filter, network, spaceId, chatList, label ? 'label' : '', label ?? []);
  const ids = [...shown.grid, ...shown.rows];
  expect(new Set(ids).size).toBe(ids.length);
  return shown;
}

const rows: Record<Filter, string[]> = {
  all: ['new', 'team'], unread: ['new', 'team'], unanswered: ['new', 'team'], people: ['new'], groups: ['team'],
};
for (const filter of filters) {
  test(`${filter}: every pin stays in the grid in pin order, and no pin is a row`, async () => {
    expect(await inbox(filter)).toEqual({ grid: pinned, rows: rows[filter] });
  });

  test(`${filter}: a network or a community keeps only its own pins and rows`, async () => {
    const within = (ids: string[]) => rows[filter].filter(id => ids.includes(id));
    expect(await inbox(filter, { network: 'signal' })).toEqual({ grid: ['pin-read', 'pin-merged'], rows: within(['new']) });
    expect(await inbox(filter, { network: 'whatsapp' })).toEqual({ grid: ['pin-group', 'pin-merged'], rows: within(['team']) });
    expect(await inbox(filter, { spaceId: 'home' })).toEqual({ grid: ['pin-read', 'pin-merged'], rows: within(['new']) });
    expect(await inbox(filter, { network: 'telegram' })).toEqual({ grid: [], rows: [] });
  });

  test(`${filter}: a label, Archive and Low Priority have no grid`, async () => {
    const passing = (ids: string[]) =>
      ids.filter(id => filter === 'all' || chats.find(c => c.id === id)!.passes.includes(filter));
    // a label lists its pinned chats as rows, by recency; `side` is the merged chat's room.
    expect(await inbox(filter, { label: ['pin-read', 'side', 'new', 'old'] }))
      .toEqual({ grid: [], rows: passing(['new', 'pin-merged', 'pin-read', 'old']) });
    expect(await inbox(filter, { chatList: 'archive' })).toEqual({ grid: [], rows: passing(['old']) });
    expect(await inbox(filter, { chatList: 'lowPriority' })).toEqual({ grid: [], rows: passing(['low']) });
  });
}

test('inboxHidden suppresses only unscoped Inbox rows', async () => {
  expect((await inbox('all')).rows).not.toContain('hidden');
  for (const scope of [{ network: 'quiet' }, { spaceId: 'quiet' }, { label: ['hidden'] }]) {
    expect((await inbox('all', scope)).rows).toEqual(['hidden']);
  }
  expect((await inbox('all', { chatList: 'archive' })).rows).toEqual(['old']);
});

test('opening a pin outside the grid scope keeps its unpin actions', async () => {
  const select = await Bun.file(new URL('./select-members.contract', import.meta.url)).text();
  const chosen = select.match(/^  derive chosenPinned = (.*)$/m)![1];
  const actions = new Function('roomList', 'network', 'spaceId', 'openChatId', 'aimed', 'chosenIds', [
    ...['scopedRooms', 'scopedIds', 'shownPins', 'pinnedIds'].map(derive),
    derive('allPinnedIds'),
    derive('openPinned'), derive('aimedPinned'),
    `return [pinnedIds, openPinned, aimedPinned, ${js(chosen)}];`,
  ].join('\n'));
  const rooms = { rooms: chats, pinned: pinned.map(id => ({ id })) };
  const archived = { rooms: chats, pinned: [...rooms.pinned, { id: 'old' }] };
  expect(actions(archived, '', '', 'old', 'old', ['old'])).toEqual([pinned, true, true, true]);
  expect(actions(rooms, 'signal', '', 'pin-group', 'pin-group', ['pin-group']))
    .toEqual([['pin-read', 'pin-merged'], true, true, true]);
  expect(actions(rooms, '', 'home', 'new', 'new', ['pin-group', 'new']))
    .toEqual([['pin-read', 'pin-merged'], false, false, false]);
});
