import { expect, test } from 'bun:test';
import { readFileSync } from 'node:fs';
import { attr, contract, draw, view, type Drawn } from './contract-harness.ts';

const me = '@me:x';
const room = (id: string, more = {}) => ({ id, archived: false, lowPriority: false, listed: true, inboxHidden: false,
  networks: ['signal'], spaces: [] as string[], mergeRooms: [] as { id: string }[], ...more });
const rooms = [room('signal'), room('whatsapp', { networks: ['whatsapp'] }), room('old', { networks: ['whatsapp'], archived: true }),
  room('old-signal', { archived: true }), room('team', { spaces: ['!s'] }), room('old-team', { spaces: ['!s'], archived: true }),
  room('later', { lowPriority: true })];
const list = (communities = [{ id: '!s', name: 'Climbers', avatar: '' }]) => ({ owner: me, rooms, pinned: [], communities });
const labels = (of = [{ id: 'friends', name: 'Friends', rooms: ['whatsapp', 'old'] }]) => ({ owner: me, labels: of, rows: [] });
const launch = (kept: Record<string, unknown> = {}) =>
  contract({ session: { userId: me }, roomList: list(), labelList: labels(), viewport: { width: 375 }, ...kept }, {}, ['session']);
type App = ReturnType<typeof launch>;

// the bar as the view draws it, from the props app.contract hands it.
function bar(app: App, desktop = false, largeText = false) {
  const call = view('app.contract', 'BottomBar(');
  const component = view('inbox.contract', 'component BottomBar');
  const locals: Record<string, unknown> = {};
  for (const name of ['list', 'scoped', 'archiveName', 'narrow', 'item']) locals[name] = app.eval(attr(call, name)!);
  for (const name of ['top', 'archive', 'reopen', 'sheet']) locals[name] = () => app.act(attr(call, name)!);
  Object.assign(locals, { desktop, filter: 'all', largeText, compact: false, dark: false });
  for (const line of component.children) {
    const derive = /^derive (\w+) = (.+)$/.exec(line.code);
    if (derive) locals[derive[1]!] = app.eval(derive[2]!, locals);
  }
  const drawn = draw(component.children.find(c => c.code === 'view')!, (src, more) => app.eval(src, { ...locals, ...more }));
  const value = (d: Drawn, name: string) => {
    const src = attr(d.node, name);
    return src === undefined ? undefined : app.eval(src, { ...locals, ...d.locals });
  };
  // the bar's own buttons, not the filter menu's choices.
  const buttons = drawn.filter(d => d.node.code.startsWith('button ') && attr(d.node, 'testId') && !d.node.code.includes('menuitemradio'));
  const button = (id: string) => buttons.find(d => value(d, 'testId') === id);
  return { drawn, value, button,
    ids: buttons.map(d => value(d, 'testId') as string),
    selected: buttons.filter(d => value(d, 'aria-selected') === true).map(d => value(d, 'testId') as string),
    label: (id: string) => value(button(id)!, 'aria-label'),
    press: (id: string) => (locals[attr(button(id)!.node, 'press')!] as () => void)(),
  };
}
const listed = (app: App) => (app.read('listedRooms') as { id: string }[]).map(r => r.id);
const scrolls = (app: App) => app.calls.filter(c => c[0] === 'scrollIntoView').length;
const scope = (app: App) => ['chatList', 'network', 'community', 'labelFilter'].map(app.read);

// a row of the filter sheet, which is open when it is chosen.
const sheet = (app: App, action: string, value: string) => { app.act('openInboxes'); app.act(action, value); };
const picks = {
  network: { pick: (app: App) => sheet(app, 'chooseNetwork', 'whatsapp'), name: 'WhatsApp', rows: ['whatsapp'], scope: ['inbox', 'whatsapp', '', ''] },
  community: { pick: (app: App) => sheet(app, 'chooseCommunity', '!s'), name: 'Climbers', rows: ['team'], scope: ['inbox', '', '!s', ''] },
  // a label's chats include its archived ones.
  label: { pick: (app: App) => sheet(app, 'selectLabel', 'friends'), name: 'Friends', rows: ['whatsapp', 'old'], scope: ['inbox', '', '', 'friends'] },
};

test('the slot is hidden until something is picked', () => {
  const app = launch();
  expect(bar(app).ids).toEqual(['filter', 'inbox', 'archive', 'inboxes-button', 'search']);
  expect(bar(app).selected).toEqual(['inbox']);
});

for (const [kind, { pick, name, rows, scope: picked }] of Object.entries(picks)) {
  test(`a ${kind} from the sheet opens its chats, even from Archive, and fills the slot`, () => {
    const app = launch();
    app.act('toArchive');
    pick(app);
    expect(scope(app)).toEqual(picked);
    expect(listed(app)).toEqual(rows);
    expect(bar(app).ids).toEqual(['filter', 'inbox', 'archive', 'bar-item', 'inboxes-button', 'search']);
    expect(bar(app).selected).toEqual(['bar-item']);
    expect(bar(app).label('bar-item')).toBe(name);
  });

  test(`Inbox leaves the ${kind} for every chat, and one tap on the slot returns to it`, () => {
    const app = launch();
    pick(app);
    bar(app).press('inbox');
    expect(scope(app)).toEqual(['inbox', '', '', '']);
    expect(listed(app)).toEqual(['signal', 'whatsapp', 'team']);
    expect(bar(app).selected).toEqual(['inbox']);
    expect(bar(app).label('bar-item')).toBe(name);
    bar(app).press('archive');
    expect(scope(app)).toEqual(['archive', '', '', '']);
    expect(listed(app)).toEqual(['old', 'old-signal', 'old-team']);
    expect(bar(app).selected).toEqual(['archive']);
    expect(bar(app).label('archive')).toBe('Archive');
    bar(app).press('bar-item');
    expect(scope(app)).toEqual(picked);
    expect(listed(app)).toEqual(rows);
    expect(bar(app).selected).toEqual(['bar-item']);
  });
}

for (const [kind, archived, title] of [['network', ['old'], 'WhatsApp Archive'], ['community', ['old-team'], 'Climbers Archive']] as const) {
  const { pick, rows, scope: picked } = picks[kind];
  const open = () => {
    const app = launch();
    pick(app);
    bar(app).press('archive');
    return app;
  };

  test(`Archive keeps the open ${kind}: only its archived chats, named by the title and VoiceOver`, () => {
    const app = open();
    expect(scope(app)).toEqual(['archive', picked[1], picked[2], '']);
    expect(listed(app)).toEqual([...archived]);
    for (const desktop of [false, true]) {
      expect(bar(app, desktop).selected).toEqual(['archive']);
      expect(bar(app, desktop).label('archive')).toBe(title);
    }
    expect(app.eval('listTitle(chatList, scopeName)')).toBe(title);
    const before = scrolls(app);
    bar(app).press('archive');
    expect(scrolls(app)).toBe(before + 1);
    expect(listed(app)).toEqual([...archived]);
    bar(app).press('bar-item');
    expect(scope(app)).toEqual(picked);
    expect(listed(app)).toEqual(rows);
  });

  test(`from the ${kind}\u2019s Archive, Inbox, the sheet\u2019s Archive and Show Every Network reach every chat`, () => {
    const inbox = open();
    bar(inbox).press('inbox');
    expect(scope(inbox)).toEqual(['inbox', '', '', '']);
    bar(inbox).press('archive');
    const row = open();
    sheet(row, 'chooseList', 'archive');
    const button = open();
    const every = view('app.contract', 'button press=chooseNetwork("")');
    expect(attr(every, 'testId')).toBe('"show-every-network"');
    button.act('chooseNetwork', '');
    for (const app of [inbox, row, button]) {
      expect(scope(app)).toEqual(['archive', '', '', '']);
      expect(listed(app)).toEqual(['old', 'old-signal', 'old-team']);
      expect(bar(app).selected).toEqual(['archive']);
      expect(bar(app).label('bar-item')).toBe(picks[kind].name);
    }
  });
}

test('Archive from a label shows every archived chat', () => {
  const app = launch();
  picks.label.pick(app);
  bar(app).press('archive');
  expect(scope(app)).toEqual(['archive', '', '', '']);
  expect(listed(app)).toEqual(['old', 'old-signal', 'old-team']);
  expect(bar(app).label('archive')).toBe('Archive');
});

test('a press on the list shown scrolls it to the top and stays', () => {
  const app = launch();
  app.act('chooseNetwork', 'whatsapp');
  for (const id of ['bar-item', 'inbox', 'inbox', 'archive', 'archive']) {
    bar(app).press(id);
    const before = scrolls(app);
    bar(app).press(id);
    expect(scrolls(app)).toBe(before + 1);
    expect(bar(app).selected).toEqual([id]);
  }
});

test.each(['reminders', 'lowPriority'])('%s from the sheet selects neither Inbox nor the slot, which keeps its item', (to) => {
  const app = launch();
  app.act('selectLabel', 'friends');
  app.act('chooseList', to);
  expect(scope(app)).toEqual([to, '', '', '']);
  expect(bar(app).selected).toEqual([]);
  expect(bar(app).label('bar-item')).toBe('Friends');
  bar(app).press('bar-item');
  expect(bar(app).selected).toEqual(['bar-item']);
});

test('an empty list\u2019s Show All Chats leaves the slot\u2019s item', () => {
  const app = launch();
  app.act('chooseNetwork', 'whatsapp');
  app.act('chooseNetwork', '');
  expect(bar(app).selected).toEqual(['inbox']);
  expect(bar(app).label('bar-item')).toBe('WhatsApp');
});

test('a space made from the sheet fills the slot', () => {
  const app = launch({ roomList: list([{ id: '!s', name: 'Climbers', avatar: '' }, { id: '!new', name: 'Choir', avatar: 'choir.jpg' }]) });
  app.act('openNewSpace', '');
  app.act('typeSpaceName', 'Choir');
  app.act('saveNewSpace');
  app.answer('spaceCreated', { id: '!new' });
  expect(bar(app).selected).toEqual(['bar-item']);
  expect(bar(app).label('bar-item')).toBe('Choir');
});

test('Inbox is always the tray and Inbox; the slot shows its item\u2019s own icon', () => {
  const app = launch({ roomList: list([{ id: '!s', name: 'Climbers', avatar: 'climbers.jpg' }]) });
  for (const desktop of [false, true]) {
    const icons = () => {
      const shown = bar(app, desktop);
      return shown.drawn.filter(d => d.node.code.startsWith('image '))
        .map(d => app.eval(d.node.code.split(' ')[1]!, { item: app.read('slotItem'), ...d.locals }));
    };
    for (const [pick, icon] of [['network', 'assets/networks/whatsapp.png'], ['community', 'climbers.jpg'], ['label', 'symbol:icon.tag']] as const) {
      picks[pick].pick(app);
      expect(bar(app, desktop).label('inbox')).toBe('Inbox');
      expect(icons()).toEqual(['symbol:filter', 'symbol:icon.tray', 'symbol:icon.archive', icon, 'symbol:chooser', 'symbol:search']);
    }
  }
});

test('the persistent label slot uses its saved icon and colour on phone and Mac', () => {
  const rows = [{ kind: 'label', id: 'friends', icon: 'star', color: 'blue', order: '', hidden: false }];
  const app = launch({ labelList: { ...labels(), rows } });
  picks.label.pick(app);
  app.act('toInbox');
  for (const desktop of [false, true]) {
    const shown = bar(app, desktop);
    const icon = shown.drawn.find(d => d.node.code.startsWith('image item.symbol'))!;
    expect(shown.value(icon, 'color')).toBe('label.blue');
    expect(app.eval('slotItem.symbol')).toBe('symbol:star');
    expect(shown.label('bar-item')).toBe('Friends');
  }
});

test('the Mac bar has the same segments, selection and names as the phone\u2019s', () => {
  const app = launch();
  const same = () => {
    const [phone, mac] = [bar(app), bar(app, true)];
    expect(mac.ids).toEqual(phone.ids);
    expect(mac.selected).toEqual(phone.selected);
    for (const id of ['inbox', 'archive', 'bar-item']) if (phone.button(id)) expect(mac.label(id)).toBe(phone.label(id));
  };
  same();
  app.act('selectLabel', 'friends');
  same();
  bar(app, true).press('archive');
  same();
  bar(app, true).press('bar-item');
  expect(bar(app, true).selected).toEqual(['bar-item']);
  app.act('chooseList', 'reminders');
  same();
});

// what survives a relaunch: the states app.contract keeps on the device, and nothing else.
const persisted = () => ['app.contract', 'labels-members.contract'].flatMap(file =>
  [...readFileSync(`${import.meta.dir}/${file}`, 'utf8').matchAll(/^  state (\w+)\b.* persist$/gm)].map(m => m[1]!));

test('the slot survives a relaunch, from this device alone', () => {
  const app = launch();
  app.act('chooseNetwork', 'whatsapp');
  app.act('toInbox');
  const names = persisted();
  expect(names).toContain('slotKind');
  expect(names).toContain('slotId');
  const next = launch(Object.fromEntries(names.filter(n => ['slotKind', 'slotId'].includes(n)).map(n => [n, app.read(n)])));
  expect(bar(next).label('bar-item')).toBe('WhatsApp');
  expect(bar(next).selected).toEqual(['inbox']);
  // no request to the account carries it.
  expect(app.sends).toEqual([]);
});

test('deleting the slot\u2019s label hides the slot', () => {
  const app = launch();
  app.act('selectLabel', 'friends');
  app.act('toInbox');
  app.set({ labelList: labels([]) });
  expect(bar(app).button('bar-item')).toBeUndefined();
  expect(bar(app).selected).toEqual(['inbox']);
});

test('a community that was left or deleted hides the slot, and the list falls back to every chat', () => {
  const app = launch();
  app.act('chooseCommunity', '!s');
  app.set({ roomList: list([]) });
  expect(bar(app).button('bar-item')).toBeUndefined();
  expect(bar(app).selected).toEqual(['inbox']);
});

test('a kept label shows before the labels load, under a plain name', () => {
  const app = launch({ slotKind: 'label', slotId: 'friends', labelList: { owner: '', labels: [] } });
  expect(bar(app).label('bar-item')).toBe('Space');
});

test.each([['signOut'], ['afterSignIn']])('%s clears the slot', (action) => {
  const app = launch({ refusal: '' });
  app.act('chooseNetwork', 'whatsapp');
  app.act(action);
  app.pass(10);
  expect([app.read('slotKind'), app.read('slotId'), app.read('network')]).toEqual(['', '', '']);
  expect(bar(app).button('bar-item')).toBeUndefined();
});

test.each([
  ['a network kept by an older version', { network: 'whatsapp' }, 'WhatsApp'],
  ['a community kept by an older version', { community: '!s' }, 'Climbers'],
  ['a label kept by an older version', { activeLabel: 'friends', labelOwner: me }, 'Friends'],
])('%s becomes the slot\u2019s', (_, kept, name) => {
  const app = launch(kept);
  app.set({});
  app.pass(10);
  expect(app.read('chatList')).toBe('inbox');
  expect(bar(app).selected).toEqual(['bar-item']);
  expect(bar(app).label('bar-item')).toBe(name);
});

test('a network kept over the Archive stays there and becomes the slot\u2019s', () => {
  const app = launch({ network: 'whatsapp', chatList: 'archive' });
  app.set({});
  app.pass(10);
  expect(app.read('chatList')).toBe('archive');
  expect(listed(app)).toEqual(['old']);
  expect(bar(app).selected).toEqual(['archive']);
  expect(bar(app).label('bar-item')).toBe('WhatsApp');
});

// The capsule fills the space between the two fixed side surfaces and their gaps.
function measure(app: App, screen: number, largeText = false) {
  app.set({ viewport: { width: screen } });
  const shown = bar(app, false, largeText);
  const size = (d: Drawn, name: string) => Number(shown.value(d, name));
  const node = (id: string) => shown.drawn.find(d => shown.value(d, 'testId') === id)!;
  const capsule = node('bar-capsule');
  const inCapsule = shown.ids.slice(1, -1).map(id => shown.button(id)!);
  const circles = ['filter', 'search'].map(id => size(shown.button(id)!, 'width'));
  const outer = node('bottom-bar');
  const margin = parseInt((shown.value(outer, 'padding') as string).split(' ')[1]!);
  const gap = size(outer, 'gap');
  const inner = parseInt((shown.value(capsule, 'padding') as string).split(' ')[1]!);
  const width = screen - 2 * margin - 2 * gap - circles[0]! - circles[1]!;
  expect(shown.value(outer, 'glassGroup')).toBeUndefined();
  expect(size(capsule, 'flex')).toBe(1);
  expect(size(capsule, 'height')).toBe(48);
  const slotWidth = (width - 2 * inner) / inCapsule.length;
  for (const target of inCapsule) {
    expect(shown.value(target, 'flex')).toBe('1 1 0%');
    expect(size(target, 'height')).toBe(44);
    expect(size(target, 'min-width')).toBe(44);
    expect(slotWidth).toBeGreaterThanOrEqual(44);
  }
  expect(circles.every(side => side >= 44)).toBe(true);
  return { margin, width, gap, side: circles[0], slots: inCapsule.length };
}

test.each([
  [393, { margin: 16, width: 253, gap: 8, side: 46 }],
  [375, { margin: 16, width: 235, gap: 8, side: 46 }],
  [320, { margin: 6, width: 208, gap: 6, side: 44 }],
])('at %i points the segments and both circles fit, with 44-point targets', (screen, expected) => {
  const app = launch();
  expect(measure(app, screen)).toEqual({ ...expected, slots: 3 });
  app.act('chooseNetwork', 'whatsapp');
  expect(measure(app, screen)).toEqual({ ...expected, slots: 4 });
});

test('the bar draws no text, so the largest text sizes change no width', () => {
  const app = launch();
  app.act('chooseNetwork', 'whatsapp');
  expect(measure(app, 320, true)).toEqual(measure(app, 320));
  expect(bar(app).drawn.filter(d => d.node.code.startsWith('text ') && !d.locals.f)).toEqual([]);
});

// a new launch: what app.contract keeps on the device, over lists as given.
const relaunch = (app: App, lists: Record<string, unknown> = {}) =>
  launch({ ...Object.fromEntries(persisted().filter(n => n !== 'nav').map(n => [n, app.read(n)])), ...lists });
const unloaded = { labelList: { owner: '', labels: [], rows: [] } };
const slot = (app: App) => [app.read('slotKind'), app.read('slotId')];

test('deleting the slot\u2019s label clears it: no plain \u201cSpace\u201d on the next launch', () => {
  const app = launch();
  app.act('selectLabel', 'friends');
  app.act('askDeleteLabel', 'friends');
  app.act('deleteLabel');
  app.answer('labelDeleted', { ok: true, id: 'friends', error: '' });
  expect(slot(app)).toEqual(['', '']);
  expect(bar(relaunch(app, unloaded)).button('bar-item')).toBeUndefined();
});

test('deleting another label keeps a newer slot', () => {
  const app = launch();
  app.act('selectLabel', 'friends');
  app.act('askDeleteLabel', 'friends');
  app.act('deleteLabel');
  expect(app.eval('pending(labelDeleted)')).toBe(true);
  app.act('chooseNetwork', 'whatsapp');
  app.answer('labelDeleted', { ok: true, id: 'friends', error: '' });
  expect(slot(app)).toEqual(['network', 'whatsapp']);
  expect(listed(app)).toEqual(['whatsapp']);
});

test('a label deleted elsewhere clears the slot once a loaded list lacks it', () => {
  const app = launch();
  app.act('selectLabel', 'friends');
  app.pass(10);
  app.set({ labelList: labels([]) });
  app.pass(10);
  expect(slot(app)).toEqual(['', '']);
});

test('a missing community row keeps the slot when the server still lists it as joined', () => {
  const app = launch();
  app.act('chooseCommunity', '!s');
  app.pass(10);
  app.set({ roomList: list([]) });
  expect(app.read('missingCommunitySlot')).toBe('!s');
  app.resource('communityMembership', { value: { owner: me, id: '!s', joined: true } });
  app.pass(10);
  expect(slot(app)).toEqual(['community', '!s']);
  app.set({ roomList: list() });
  expect(bar(app).selected).toEqual(['bar-item']);
});

test('a complete membership answer drops a legacy community slot before rejoin', () => {
  const app = launch({ slotKind: 'community', slotId: '!s', community: '!s' });
  // left while the app was closed: the next launch's live list lacks it.
  const next = relaunch(app, { roomList: list([]) });
  next.set({});
  next.pass(10);
  expect(slot(next)).toEqual(['community', '!s']);
  next.resource('communityMembership', { value: { owner: me, id: '!s', joined: false } });
  next.pass(10);
  expect(slot(next)).toEqual(['', '']);
  next.set({ roomList: list() });
  next.pass(10);
  expect(next.read('community')).toBe('');
  expect(bar(next).button('bar-item')).toBeUndefined();
});

test('a loaded label list drops a legacy deleted label before another launch', () => {
  const app = launch({ slotKind: 'label', slotId: 'friends', activeLabel: 'friends', labelOwner: me, ...unloaded });
  expect(bar(app).label('bar-item')).toBe('Space');
  app.set({ labelList: labels([]) });
  app.pass(10);
  expect(slot(app)).toEqual(['', '']);
  expect(app.read('activeLabel')).toBe('');
  expect(bar(relaunch(app, unloaded)).button('bar-item')).toBeUndefined();
});

test.each([
  ['label', 'friends', 'labelList', labels([])],
  ['community', '!s', 'roomList', list([])],
] as const)('pending and failed %s refreshes keep a slot with retained owner data', (kind, id, resource, value) => {
  const data = { roomList: list(), labelList: labels(), [resource]: value };
  const app = contract({ session: { userId: me }, slotKind: kind, slotId: id, slotOwner: me }, {
    roomList: { value: data.roomList },
    labelList: { value: data.labelList },
    communityMembership: { value: { owner: me, id, joined: false } },
    [resource]: { value, pending: true },
  }, ['session']);
  app.set({});
  app.pass(10);
  expect(slot(app)).toEqual([kind, id]);
  app.resource(resource, { value, failed: true });
  app.pass(10);
  expect(slot(app)).toEqual([kind, id]);
  app.resource(resource, { value });
  app.pass(10);
  expect(slot(app)).toEqual(['', '']);
});

test('pending and failed membership checks keep the slot until a complete answer arrives', () => {
  const app = launch({ slotKind: 'community', slotId: '!s', slotOwner: me, roomList: list([]) });
  const value = { owner: me, id: '!s', joined: false };
  app.resource('communityMembership', { value, pending: true });
  app.pass(10);
  expect(slot(app)).toEqual(['community', '!s']);
  app.resource('communityMembership', { value, failed: true });
  app.pass(10);
  expect(slot(app)).toEqual(['community', '!s']);
  app.resource('communityMembership', { value });
  app.pass(10);
  expect(slot(app)).toEqual(['', '']);
});

test.each([
  ['a cached community list', 'chooseCommunity', '!s', { roomList: { ...list([]), cached: true } }],
  ['rooms still loading', 'chooseCommunity', '!s', { roomList: { ...list([]), owner: '' } }],
  ['labels still loading', 'selectLabel', 'friends', unloaded],
])('%s keeps the saved slot', (_, pick, id, lists) => {
  const app = launch();
  app.act(pick, id);
  app.pass(10);
  app.set(lists);
  app.pass(10);
  expect(app.read('slotId')).toBe(id);
});

test.each([
  ['reminders', 'network', 'whatsapp'], ['reminders', 'community', '!s'],
  ['lowPriority', 'network', 'whatsapp'], ['lowPriority', 'community', '!s'],
])('Archive from a kept %s list with a %s opens whole and keeps the slot', (chatList, kind, id) => {
  const app = launch({ chatList, [kind]: id, slotKind: kind, slotId: id });
  bar(app).press('archive');
  expect(scope(app)).toEqual(['archive', '', '', '']);
  expect(listed(app)).toEqual(['old', 'old-signal', 'old-team']);
  expect(slot(app)).toEqual([kind, id]);
});

test.each([
  ['chooseNetwork', 'whatsapp'], ['chooseCommunity', '!s'], ['selectLabel', 'friends'],
])('%s during a sign-out saves no slot, during it or after', (pick, id) => {
  const app = launch();
  app.act('signOut');
  app.act(pick, id);
  app.pass(10);
  expect(slot(app)).toEqual(['', '']);
  expect([app.read('network'), app.read('community'), app.read('activeLabel')]).toEqual(['', '', '']);
  app.answer('signedOut', { ok: true });
  app.pass(10);
  expect(slot(app)).toEqual(['', '']);
  expect([app.read('network'), app.read('community'), app.read('activeLabel')]).toEqual(['', '', '']);
});

test.each([
  ['chooseNetwork', 'whatsapp'], ['chooseCommunity', '!s'], ['selectLabel', 'friends'],
])('%s during a failed sign-out leaves no scope to adopt', (pick, id) => {
  const app = launch();
  app.act('signOut');
  app.act(pick, id);
  app.fail('signedOut');
  app.pass(10);
  expect(slot(app)).toEqual(['', '']);
  expect([app.read('network'), app.read('community'), app.read('activeLabel')]).toEqual(['', '', '']);
});

test('a new community requested during sign-out cannot write a late slot', () => {
  const app = launch();
  app.act('signOut');
  app.act('openNewSpace', 'new');
  app.act('typeSpaceName', 'Fixture');
  app.act('saveNewSpace');
  const creates = app.sends.filter(s => s.source === 'createSpace');
  app.set({ session: { userId: '' } });
  app.answer('signedOut', { ok: true });
  app.answer('spaceCreated', { id: '!new' });
  expect(slot(app)).toEqual(['', '']);
  expect([app.read('community'), app.read('slotOwner')]).toEqual(['', '']);
  expect(creates).toEqual([]);
});

test('sign-out invalidates a space creation already in flight', () => {
  const app = launch();
  app.act('openNewSpace', 'new');
  app.act('typeSpaceName', 'Fixture');
  app.act('saveNewSpace');
  expect(app.read('spaceNewOwner')).toBe(me);
  app.act('signOut');
  expect(app.read('spaceNewOwner')).toBe('');
  app.answer('signedOut', { ok: true });
  app.answer('spaceCreated', { id: '!new' });
  expect(slot(app)).toEqual(['', '']);
});

test('a space creation answer cannot apply after the session is gone', () => {
  const app = launch();
  app.act('openNewSpace', 'new');
  app.act('typeSpaceName', 'Fixture');
  app.act('saveNewSpace');
  expect(app.eval('pending(spaceCreated)')).toBe(true);
  app.set({ session: { userId: '' } });
  app.answer('spaceCreated', { id: '!new' });
  expect(slot(app)).toEqual(['', '']);
  expect([app.read('community'), app.read('slotOwner')]).toEqual(['', '']);
});

test('the upgrade keeps and adopts the slot', () => {
  const app = launch({ slotKind: 'label', slotId: 'friends' });
  app.set({});
  app.pass(10);
  expect(app.read('slotOwner')).toBe(me);
  expect(slot(app)).toEqual(['label', 'friends']);
  expect(bar(app).label('bar-item')).toBe('Friends');
});

test.each([
  ['network', 'whatsapp', 'whatsapp'],
  ['community', '!s', 'team'],
])('the upgrade adopts an active %s slot and keeps its scope', (kind, id, row) => {
  const app = launch({ slotKind: kind, slotId: id, [kind]: id });
  app.set({});
  app.pass(10);
  expect(app.read('slotOwner')).toBe(me);
  expect(bar(app).selected).toEqual(['bar-item']);
  expect(listed(app)).toEqual([row]);
});

test.each([
  ['network', 'whatsapp', { network: 'whatsapp' }],
  ['community', '!s', { community: '!s' }],
  ['label', 'friends', { activeLabel: 'friends', labelOwner: '@b:x' }],
] as const)('another account sees the full inbox with a persisted %s slot and scope', (kind, id, kept) => {
  const app = launch({
    slotKind: kind, slotId: id, slotOwner: '@a:x', session: { userId: '@b:x' },
    roomList: { ...list(), owner: '@b:x', filter: 'all' }, labelList: { ...labels(), owner: '@b:x' },
    ...kept,
  });
  expect(app.read('roomsShown')).toBe(true);
  expect(listed(app)).toEqual(['signal', 'whatsapp', 'team']);
  app.set({});
  app.pass(10);
  expect(listed(app)).toEqual(['signal', 'whatsapp', 'team']);
  expect(bar(app).button('bar-item')).toBeUndefined();
  expect(bar(app).selected).toEqual(['inbox']);
  expect(app.read('slotOwner')).toBe('@a:x');
});
