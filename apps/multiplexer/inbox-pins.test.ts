import { expect, mock, test } from 'bun:test';
import { attr, content, contract, draw, view } from './contract-harness.ts';
import { onDevice } from './native-stand-in.ts';

mock.module('@exact/clipboard', () => ({ ClipboardItem: class {}, write: async () => {} }));
mock.module('@exact/notifications', () => ({
  clearAppBadge: async () => {}, closeNotification: async () => {}, notificationStatus: async () => ({}),
  setAppBadge: async () => {}, showNotification: async () => {},
}));
const { answer: loadRaw } = await import('./app');
const answer = onDevice(loadRaw);

const filters = ['all', 'unread', 'unanswered', 'people', 'groups'] as const;
type Filter = (typeof filters)[number];
type Scope = { network?: string; spaceId?: string; chatList?: string; label?: string[] };

// by recency. `passes`: the filters besides All that keep the chat, as MatrixCore's passes() says.
const chat = (id: string, passes: Filter[], more = {}) =>
  ({ id, inboxHidden: false, numberHidden: false, numberLabel: '', avatar: '', name: id, passes, networks: ['signal'], spaces: ['home'], mergeRooms: [],
    archived: false, lowPriority: false, unread: 0, mentions: 0, markedUnread: false, muted: false, lastIsOwn: false, lastKind: '', lastMessage: '', ...more });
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

async function loadInbox(filter: Filter, records = chats, pinOrder = pinned) {
  const native = { available: true, watch() {}, later: async () => ({
    rooms: records.map(({ passes, ...c }) => ({ ...c, listed: !('folded' in c) && (filter === 'all' || passes.includes(filter)) })),
    pinned: pinOrder, networks: [], communities: [], unread: 0, archiveUnread: 0, lowPriorityUnread: 0, reminders: 0,
  }) };
  return await answer('loadRoomsByRecency', ['owner', filter], {} as never, {} as never, native as never);
}

async function inbox(filter: Filter, { network = '', spaceId = '', chatList = 'inbox', label }: Scope = {}) {
  const list = await loadInbox(filter);
  const view = contract({ roomList: list, filter, network, spaceId, chatList, labelFilter: label ? 'label' : '', labelRoomIds: label ?? [] });
  const idsOf = (name: string) => (view.read(name) as { id: string }[]).map(r => r.id);
  const shown = { rows: idsOf('listedRooms'), grid: view.read('gridShown') ? idsOf('shownPins') : [] };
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

test('opening a pin outside the grid scope keeps its unpin actions', () => {
  function actions(roomList: object, network: string, spaceId: string, openChatId: string, aimed: string, chosenIds: string[]) {
    const view = contract({ roomList, network, spaceId, openChatId, aimed, chosenIds });
    return ['pinnedIds', 'openPinned', 'aimedPinned', 'chosenPinned'].map(view.read);
  }
  const rooms = { rooms: chats, pinned: pinned.map(id => ({ id })) };
  const archived = { rooms: chats, pinned: [...rooms.pinned, { id: 'old' }] };
  expect(actions(archived, '', '', 'old', 'old', ['old'])).toEqual([pinned, true, true, true]);
  expect(actions(rooms, 'signal', '', 'pin-group', 'pin-group', ['pin-group']))
    .toEqual([['pin-read', 'pin-merged'], true, true, true]);
  expect(actions(rooms, '', 'home', 'new', 'new', ['pin-group', 'new']))
    .toEqual([['pin-read', 'pin-merged'], false, false, false]);
});

const pinnedGrid = view('inbox.contract', 'row id="pinned"');
const tileExpression = view('inbox.contract', 'derive tiles = ').code.slice('derive tiles = '.length);
const livePreviews = attr(view('app.contract', 'PinnedGrid(rooms=shownPins'), 'previews')!;

function renderPins(list: Awaited<ReturnType<typeof loadInbox>>, { desktop = false, selecting = false, waiting = [] as string[] } = {}) {
  const app = contract({ roomList: list, session: { userId: 'owner' }, listOnTop: true });
  const inputs = { desktop, selecting, waiting, rooms: app.read('shownPins'), summaries: list.rooms, previews: app.eval(livePreviews) };
  const nodes = draw(pinnedGrid, app.eval, { ...inputs, tiles: app.eval(tileExpression, inputs) });
  const attrs = (name: string) => nodes.flatMap(({ node, locals }) => {
    const value = attr(node, name);
    return value ? [app.eval(value, locals)] : [];
  });
  return {
    ids: attrs('testId'),
    labels: attrs('aria-label'),
    text: nodes.filter(({ node }) => node.code.startsWith('text ')).map(({ node, locals }) => app.eval(content(node), locals)),
    collages: nodes.filter(({ node }) => node.code.startsWith('MemberCollage('))
      .map(({ locals }) => app.eval('r.memberAvatars', locals)),
  };
}

test('pins, rows and search share only the visible group’s live pictures', async () => {
  const photos = ['app:/cache/one-avatar.jpg', 'app:/cache/two-avatar.jpg', 'app:/cache/three-avatar.jpg'];
  const group = { chatKind: 'group', isDirect: false, memberAvatars: photos };
  const list = await loadInbox('all', [
    chat('group', ['groups'], group),
    chat('art', ['groups'], { ...group, avatar: 'app:/cache/art.jpg' }),
    chat('unknown', ['groups'], { ...group, chatKind: '' }),
    chat('direct', ['people'], { ...group, isDirect: true }),
    chat('folded', ['groups'], { ...group, merge: 'merge:other' }),
    chat('scope-hidden', ['groups'], { ...group, inboxHidden: true }),
    chat('number-hidden', ['groups'], { ...group, numberHidden: true }),
  ], ['group', 'art', 'unknown', 'direct', 'folded', 'scope-hidden', 'number-hidden']);
  expect(list.rooms.map(r => r.memberAvatars)).toEqual([photos, [], [], [], [], [], []]);
  expect(renderPins(list).collages).toEqual([photos]);
  const find = (roomList: typeof list, userId = 'owner') =>
    contract({ roomList, session: { userId }, searching: true }).eval('searchMemberAvatars(searchCollageRooms, "group")');
  expect(find(list)).toEqual(photos);
  expect(find({ ...list, cached: true })).toEqual([]);
  expect(find(list, 'another-owner')).toEqual([]);
  const revoked = { ...list, rooms: list.rooms.map(r => ({ ...r, numberHidden: true })) };
  expect(find(revoked)).toEqual([]);
  expect(renderPins(revoked).collages).toEqual([]);
  const app = contract();
  const avatar = view('app.contract', 'view width=(desktop ? 34 : 46)');
  const collagePaints = (r: (typeof list.rooms)[number]) =>
    draw(avatar, app.eval, { r, desktop: false }).some(({ node }) => node.code.startsWith('MemberCollage('));
  expect(list.rooms.map(collagePaints)).toEqual([true, false, false, false, false, false, false]);
});

test('a warm inbox snapshot carries initials while membership and visibility are revalidated', async () => {
  const photos = ['app:/cache/one-avatar.jpg', 'app:/cache/two-avatar.jpg'];
  const list = await loadInbox('all', [chat('group', ['groups'], {
    chatKind: 'group', isDirect: false, memberAvatars: photos,
  })], ['group']);
  let opening = false;
  let snapshot = '';
  const native = {
    available: true, watch() {},
    call: () => ({ store: 'collage-fixture', opening }),
    later: async ({ op, text }: { op: string; text?: string }) => {
      if (op === 'rooms') return { ...list, pinned: ['group'] };
      if (op === 'saveSnapshot') snapshot = text ?? '';
      if (op === 'readSnapshot') return { text: snapshot };
      return {};
    },
  };
  const load = () => loadRaw('loadRoomsByRecency', ['owner', 'all'], {} as never, {} as never, native as never);
  expect((await load()).rooms[0].memberAvatars).toEqual(photos);
  expect(JSON.parse(snapshot).rooms[0].memberAvatars).toEqual([]);
  // A snapshot from an older projection cannot revive member thumbnails.
  const prior = JSON.parse(snapshot);
  prior.rooms[0].memberAvatars = photos;
  snapshot = JSON.stringify(prior);
  opening = true;
  const cached = await load();
  expect(cached.cached).toBe(true);
  expect(cached.rooms[0].memberAvatars).toEqual([]);
});

test('pin counts distinguish reads, mentions and manual unread and speak the full count', async () => {
  const list = await loadInbox('all', [
    chat('mentioned', [], { name: 'A very long muted group name 🎨', unread: 123, mentions: 2, muted: true }),
    chat('quiet', [], { unread: 7, muted: true }),
    chat('manual', [], { markedUnread: true }),
    chat('read', []),
  ], ['mentioned', 'quiet', 'manual', 'read']);
  const rendered = renderPins(list);
  expect(rendered.ids).toEqual(['pinned-mentioned', 'pinned-unread-mentioned', 'pinned-quiet', 'pinned-unread-quiet',
    'pinned-manual', 'pinned-unread-manual', 'pinned-read']);
  expect(rendered.text).toContain('@ 99+');
  expect(rendered.text).toContain('7');
  expect(rendered.labels).toContain('A very long muted group name 🎨, 123 unread, 2 mentions, muted');
  expect(rendered.labels).toContain('manual, marked unread');
});

test('eligible pins show only media labels and clear them on read, selection or cached launch', async () => {
  const list = await loadInbox('all', [
    chat('photo', [], { unread: 2, lastKind: 'photo', lastMessage: 'Synthetic photo caption', muted: true }),
    chat('voice', [], { unread: 1, lastKind: 'voice', lastMessage: 'Synthetic voice transcript' }),
    chat('read-photo', [], { unread: 0, lastKind: 'photo', lastMessage: 'Photo', markedUnread: true }),
    chat('outgoing', [], { unread: 2, lastKind: 'file', lastMessage: 'Synthetic filename', lastIsOwn: true }),
    chat('unavailable', [], { unread: 1, lastKind: 'video' }),
    chat('redacted', [], { unread: 1, lastMessage: 'Message deleted' }),
    chat('protected', [], { unread: 1, lastMessage: 'Encrypted message' }),
  ], ['photo', 'voice', 'read-photo', 'outgoing', 'unavailable', 'redacted', 'protected']);
  const balloons = (shown: ReturnType<typeof renderPins>) => shown.ids.filter(id => String(id).startsWith('pinned-preview-'));
  const live = renderPins(list);
  expect(balloons(live)).toEqual(['pinned-preview-photo', 'pinned-preview-voice']);
  expect(live.text).toContain('Photo');
  expect(live.text).toContain('Voice note');
  expect(JSON.stringify(live)).not.toContain('Synthetic');
  const afterRead = { ...list, rooms: list.rooms.map(r => r.id === 'photo' ? { ...r, unread: 0 } : r) };
  expect(balloons(renderPins(afterRead))).toEqual(['pinned-preview-voice']);
  expect(balloons(renderPins(list, { waiting: ['photo'] }))).toEqual(['pinned-preview-voice']);
  expect(balloons(renderPins(list, { selecting: true }))).toEqual([]);
  expect(balloons(renderPins(list, { desktop: true }))).toEqual([]);
  const cached = renderPins({ ...list, cached: true });
  expect(balloons(cached)).toEqual([]);
  expect(cached.ids).toContain('pinned-unread-photo');
});

test('a hidden number contributes neither a pin nor the displayed status of its visible merge', async () => {
  const hidden = chat('hidden-line', [], {
    numberHidden: true, inboxHidden: true, networks: ['whatsapp'], unread: 75, mentions: 21, lastKind: 'photo', lastMessage: 'Hidden caption',
  });
  // The native fold supplies the visible summary with only the eligible route's count and media kind.
  const merge = chat('merge:friend', [], {
    mergeRooms: [{ id: 'visible-line', numberLabel: '' }], unread: 2, lastKind: 'video', lastMessage: 'Video',
  });
  const list = await loadInbox('all', [hidden, merge], ['hidden-line', 'merge:friend']);
  expect(list.pinned.map(p => p.id)).toEqual(['merge:friend']);
  expect(renderPins(await loadInbox('all', [hidden], ['hidden-line'])).ids).toEqual([]);
  const app = contract();
  const stalePin = { ...list.pinned[0], id: 'hidden-line', unread: true };
  expect(app.eval('pinTile(pin, summaries, true)', { pin: stalePin, summaries: list.rooms })).toMatchObject({
    count: 0, mentions: 0, preview: '',
  });
  const hiddenCached = { ...list, cached: true, pinned: [stalePin, ...list.pinned] };
  expect(renderPins(hiddenCached).ids).toEqual(['pinned-merge:friend', 'pinned-unread-merge:friend']);
  const visible = renderPins(list);
  expect(visible.ids).toEqual(['pinned-merge:friend', 'pinned-preview-merge:friend', 'pinned-unread-merge:friend']);
  expect(visible.labels).toContain('merge:friend, 2 unread, Video');
  expect(visible.text).toContain('2');
  expect(visible.text).not.toContain('Photo');
});
