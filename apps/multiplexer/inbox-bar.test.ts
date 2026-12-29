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
const labels = (of = [{ id: 'friends', name: 'Friends', rooms: ['whatsapp', 'old'] }]) => ({ owner: me, labels: of });
const launch = (kept: Record<string, unknown> = {}) =>
  contract({ session: { userId: me }, roomList: list(), labelList: labels(), ...kept }, {}, ['session']);
type App = ReturnType<typeof launch>;

// the bar as the view draws it, from the props app.contract hands it.
function bar(app: App, desktop = false) {
  const call = view('app.contract', 'BottomBar(');
  const component = view('inbox.contract', 'component BottomBar');
  const locals: Record<string, unknown> = {};
  for (const name of ['list', 'scoped', 'item']) locals[name] = app.eval(attr(call, name)!);
  for (const name of ['top', 'archive', 'reopen', 'sheet']) locals[name] = () => app.act(attr(call, name)!);
  Object.assign(locals, { desktop, filter: 'all', largeText: false, compact: false, dark: false });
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
  label: { pick: (app: App) => sheet(app, 'selectLabel', 'friends'), name: 'Friends', rows: ['whatsapp'], scope: ['inbox', '', '', 'friends'] },
};

test('the slot is hidden until something is picked', () => {
  const app = launch();
  expect(bar(app).ids).toEqual(['filter', 'inbox', 'archive', 'inboxes-button', 'search']);
  expect(bar(app).selected).toEqual(['inbox']);
});

for (const [kind, { pick, name, rows, scope: picked }] of Object.entries(picks)) {
  test(`a ${kind} from the sheet opens its normal chats, even from Archive, and fills the slot`, () => {
    const app = launch();
    app.act('toArchive');
    pick(app);
    expect(scope(app)).toEqual(picked);
    expect(listed(app)).toEqual(rows);
    expect(bar(app).ids).toEqual(['filter', 'inbox', 'archive', 'bar-item', 'inboxes-button', 'search']);
    expect(bar(app).selected).toEqual(['bar-item']);
    expect(bar(app).label('bar-item')).toBe(name);
  });

  test(`Inbox and Archive leave the ${kind} for every chat, and one tap on the slot returns to it`, () => {
    const app = launch();
    pick(app);
    bar(app).press('inbox');
    expect(scope(app)).toEqual(['inbox', '', '', '']);
    expect(listed(app)).toEqual(['signal', 'whatsapp', 'team']);
    expect(bar(app).selected).toEqual(['inbox']);
    expect(bar(app).label('bar-item')).toBe(name);
    bar(app).press('archive');
    expect(scope(app)).toEqual(['archive', '', '', '']);
    // every archived chat: no archive of one network, community or label.
    expect(listed(app)).toEqual(['old', 'old-signal', 'old-team']);
    expect(bar(app).selected).toEqual(['archive']);
    bar(app).press('bar-item');
    expect(scope(app)).toEqual(picked);
    expect(listed(app)).toEqual(rows);
    expect(bar(app).selected).toEqual(['bar-item']);
  });
}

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
  expect(bar(app).label('bar-item')).toBe('Label');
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
  ['a network kept over the Archive', { network: 'whatsapp', chatList: 'archive' }, 'WhatsApp'],
  ['a community kept over Low Priority', { community: '!s', chatList: 'lowPriority' }, 'Climbers'],
  ['a label kept by an older version', { activeLabel: 'friends', labelOwner: me }, 'Friends'],
])('%s becomes the slot\u2019s, in its normal chats', (_, kept, name) => {
  const app = launch(kept);
  app.set({});
  app.pass(10);
  expect(app.read('chatList')).toBe('inbox');
  expect(bar(app).selected).toEqual(['bar-item']);
  expect(bar(app).label('bar-item')).toBe(name);
});

test('at 375 points the four segments and both circles fit, and each target is 44 points or more', () => {
  const app = launch();
  const phone = view('inbox.contract', 'component BottomBar');
  const measure = () => {
    const shown = bar(app);
    const size = (d: Drawn, name: string) => Number(shown.value(d, name));
    const capsule = shown.drawn.find(d => shown.value(d, 'testId') === 'bar-capsule')!;
    const inCapsule = shown.ids.slice(1, -1).map(id => shown.button(id)!);
    for (const d of inCapsule) {
      expect(size(d, 'height')).toBeGreaterThanOrEqual(44);
      expect(size(d, 'min-width') || size(d, 'width')).toBeGreaterThanOrEqual(44);
    }
    const circles = ['filter', 'search'].map(id => size(shown.button(id)!, 'width'));
    for (const c of circles) expect(c).toBeGreaterThanOrEqual(44);
    const width = 2 * size(capsule, 'padding') + (inCapsule.length - 1) * size(capsule, 'gap')
      + inCapsule.reduce((sum, d) => sum + (size(d, 'min-width') || size(d, 'width')), 0);
    // the row's two 16-point margins, and the space left on each side of the capsule.
    return { width, space: (375 - 32 - circles[0]! - circles[1]! - width) / 2 };
  };
  expect(phone.children.length).toBeGreaterThan(0);
  expect(measure()).toEqual({ width: 188, space: 29.5 });
  app.act('chooseNetwork', 'whatsapp');
  // more than the 12 points at which the glass of neighbours merges (glassGroup=12).
  expect(measure()).toEqual({ width: 210, space: 18.5 });
});

test('the bar draws no text, so the largest text sizes change no width', () => {
  const app = launch();
  app.act('chooseNetwork', 'whatsapp');
  const component = view('inbox.contract', 'component BottomBar');
  const widths = component.children.filter(c => c.code.startsWith('derive segment'));
  expect(widths.map(c => c.code)).toEqual(['derive segment = item.name == "" ? 68 : 52']);
  expect(bar(app).drawn.filter(d => d.node.code.startsWith('text ') && !d.locals.f)).toEqual([]);
});
