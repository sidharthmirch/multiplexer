import { expect, test } from 'bun:test';
import { attr, content, contract, draw, paths, view } from './contract-harness.ts';

const label = (id: string, name: string, rooms: string[] = []) => ({ id, name, rooms, unread: 0 });
const space = (id: string, name: string, isMine: boolean) => ({ id, name, isMine, avatar: '', unread: 0 });
const network = (id: string) => ({ network: id, disconnected: false, unread: 0 });
const setting = (kind: string, id: string, order: string, hidden = false) => ({ kind, id, order, hidden, icon: '', color: '' });

function sheet(settings: ReturnType<typeof setting>[] = [], extraCommunities: ReturnType<typeof space>[] = []) {
  const app = contract();
  const component = view('sheet.contract', 'component InboxSheet');
  const props: Record<string, unknown> = {
    labels: [label('z', 'zulu'), label('a', 'Alpine')], activeLabel: '',
    networks: [network('whatsapp'), network('matrix')], chosen: '',
    communities: [space('joined', 'A Bridge', false), space('owned', 'beacon', true), space('group', 'Beta Bridge', false), ...extraCommunities],
    community: '', list: 'inbox', settings, scopeProblem: '', visibilityProblem: '', largeText: false,
    unread: 0, archiveUnread: 0, reminders: 0, scheduled: 0, requests: 0, lowPriorityUnread: 0,
  };
  for (const node of component.children) {
    const derived = /^derive (\w+) = (.*)$/.exec(node.code);
    if (derived) props[derived[1]!] = app.eval(derived[2]!, props);
  }
  const drawn = draw(component.children.find(node => node.code === 'view')!, (code, more) => app.eval(code, { ...props, ...more }));
  const rows = drawn.filter(d => d.node.code.startsWith('SheetRow('));
  const value = (row: typeof rows[number], prop: string) => app.eval(attr(row.node, prop)!, { ...props, ...row.locals });
  return {
    names: rows.map(row => value(row, 'name')),
    ranks: (props.destinations as { group: string }[]).map(r => r.group),
    looks: rows.filter(row => value(row, 'kind') === 'label').map(row => [value(row, 'picture'), value(row, 'color')]),
    options: drawn.filter(d => attr(d.node, 'width') === '44' && attr(d.node, 'height') === '44')
      .map(d => app.eval(attr(d.node, 'testId')!, d.locals)),
  };
}

test('the sheet interleaves labels and owned spaces by name between Archive and Reminders', () => {
  const drawn = sheet();
  expect(drawn.names).toEqual(['Inbox', 'Archive', 'Alpine', 'beacon', 'zulu', 'Reminders', 'Send Later', 'Bookmarks',
    'Requests', 'Low Priority', 'WhatsApp', 'Matrix', 'A Bridge', 'Beta Bridge']);
  expect(drawn.ranks).toEqual(['a', 'b', 'c', 'c', 'c', 'd', 'e', 'f', 'g', 'h', 'i', 'i', 'j', 'j']);
  expect(drawn.options).toEqual(['label-menu-button-a', 'space-menu-button-owned', 'label-menu-button-z',
    'network-menu-button-whatsapp', 'network-menu-button-matrix', 'space-menu-button-joined', 'space-menu-button-group']);
});

test('compact menus open Space Settings for private spaces and keep the network and community rules', () => {
  const call = view('app.contract', 'InboxSheet(');
  const component = view('sheet.contract', 'component InboxSheet');
  const press = (handlerName: string, start: string, locals: Record<string, unknown>) => {
    const app = contract({ session: { userId: 'owner' }, labelList: { owner: 'owner', labels: [label('a', 'Alpine')], rows: [] } });
    const button = paths(component, code => code.startsWith(`button press=${start}`))[0]!.at(-1)!;
    const handler = (...args: unknown[]) => app.act(attr(call, handlerName)!, ...args);
    app.act('openInboxes');
    app.press(attr(button, 'press')!, { ...locals, [handlerName]: handler });
    return app;
  };
  const settings = press('openSpaceSettings', 'openSpaceSettings(', { l: label('a', 'Alpine') });
  expect(settings.route()).toBe('spaceSettings');
  expect(settings.read('spaceSettingsLabel')).toEqual(label('a', 'Alpine'));
  for (const [kind, id, locals] of [
    ['space', 'joined', { c: space('joined', 'Bridge', false) }],
    ['network', 'whatsapp', { n: network('whatsapp') }],
  ] as const) {
    const app = press('openScopeRules', `openScopeRules("${kind}",`, locals);
    const nav = app.read('nav') as { name: string; params: string[] }[];
    expect(nav.slice(-2).map(e => [e.name, ...e.params])).toEqual([['inboxes'], ['scopeRules', kind, id]]);
  }
});

test('Hide and Show toggle the existing row setting with the current account', () => {
  const component = view('sheet.contract', 'component ScopeVisibilityChoice');
  const app = contract({ session: { userId: 'owner' } });
  for (const [kind, hidden] of [['label', false], ['space', false], ['network', true]] as const) {
    const locals: Record<string, unknown> = { kind, scopeId: 'row', settings: [setting(kind, 'row', '', hidden)], saving: false };
    locals.hidden = app.eval(component.children.find(n => n.code.startsWith('derive hidden = '))!.code.split(' = ')[1]!, locals);
    const button = view('sheet.contract', 'button press=setRowHidden(');
    expect(app.eval(content(button.children[0]!), locals)).toBe(hidden ? 'Show' : 'Hide');
    app.press(attr(button, 'press')!, { ...locals, setRowHidden: (...args: unknown[]) => app.act('setRowHidden', ...args) });
    expect(app.sends.pop()).toEqual({
      mutation: 'rowHidden', source: 'updateRowVisibility', args: ['owner', kind, 'row', !hidden],
    });
    app.answer('rowHidden', { ok: true, id: 'row', error: '' });
  }
});

test('the sheet displays custom label looks and preserves the default tag', () => {
  const drawn = sheet([{ ...setting('label', 'a', ''), icon: 'star', color: 'blue' }]);
  expect(drawn.looks).toEqual([['symbol:star', 'label.blue'], ['symbol:icon.tag', '-exact-label']]);
});

test('Name & Icon can clear the colour without renaming or overwriting the icon', () => {
  const app = contract({ session: { userId: 'owner' }, labelList: { owner: 'owner', labels: [label('a', 'Alpine')],
    rows: [{ ...setting('label', 'a', ''), icon: 'star', color: 'blue' }] } });
  app.act('openInboxes');
  app.act('openSpaceSettings', 'a');
  app.act('editSpaceNameAndIcon', 'a');
  expect([app.route(), app.read('labelIconDraft'), app.read('labelColorDraft')]).toEqual(['labelEdit', 'star', 'blue']);
  app.act('saveLabel');
  expect(app.sends).toHaveLength(0);
  app.act('chooseLabelColor', '');
  app.act('saveLabel');
  expect(app.sends).toEqual([{ mutation: 'labelLookSaved', source: 'updateLabelLook', args: ['owner', 'a', undefined, ''] }]);
  app.answer('labelLookSaved', { ok: true, id: 'a', error: '' });
  expect(app.route()).toBe('spaceSettings');
});

test('saved ranks and hidden settings apply even to a community that arrives later, with Inbox fixed', () => {
  const settings = [setting('label', 'z', 'ab'), setting('network', 'whatsapp', '', true),
    setting('space', 'later', 'bq'), setting('list', 'inbox', 'z', true)];
  const first = sheet(settings);
  expect(first.names.slice(0, 5)).toEqual(['Inbox', 'zulu', 'Archive', 'Alpine', 'beacon']);
  expect(first.names).not.toContain('WhatsApp');
  const settled = sheet(settings, [space('later', 'Late Bridge', false)]);
  expect(settled.names.slice(0, 6)).toEqual(['Inbox', 'zulu', 'Archive', 'Late Bridge', 'Alpine', 'beacon']);
});

const spaceApp = () => {
  const chats = ['one', 'two', 'three', 'four', 'five', 'other'].map(id => ({
    id, name: `Chat ${id}`, avatar: `avatar-${id}`, initials: id[0], mergeRooms: [],
  }));
  const trip = label('trip', 'Trip', ['one', 'two', 'three', 'four', 'five']);
  const list = { value: { owner: 'owner', labels: [trip], rows: [{ ...setting('label', 'trip', ''), icon: 'star', color: 'blue' }] }, pending: false };
  const app = contract({
    session: { userId: 'owner' }, slotKind: '', network: '', community: '',
    roomList: { owner: 'owner', rooms: chats, inboxOverrides: [{ kind: 'label', id: 'trip', mode: 'dms', mute: 'unmuted' }] },
  }, { labelList: list });
  app.act('openInboxes');
  app.act('openSpaceSettings', trip.id);
  return { app, list, trip };
};

const byId = (component: ReturnType<typeof view>, testId: string) =>
  paths(component, code => code.includes(`testId="${testId}"`))[0]!.at(-1)!;

test('Space Settings presents a named hero, capped chat avatars, rules and the chat-preserving delete dialog', () => {
  const { app, trip } = spaceApp();
  const hub = view('labels.contract', 'component SpaceSettings');
  const bound = view('app.contract', 'SpaceSettings(');
  const locals = { l: trip, e: { id: 2 } };
  const value = (prop: string) => app.eval(attr(bound, prop)!, locals);
  const hero = byId(hub, 'space-settings-hero');
  const badge = hero.children[0]!;
  expect(attr(byId(hub, 'space-settings'), 'navigationPresentation')).toBe('"modal"');
  expect(byId(hub, 'space-settings-done').children[0]?.code).toBe('text "Done"');
  expect([attr(hero, 'align-items'), attr(badge, 'size'), value('icon'), value('color')]).toEqual(['"center"', '64', 'star', 'blue']);
  const name = byId(hub, 'space-settings-name');
  expect([attr(name, 'font'), attr(name, 'font-weight'), app.eval(content(name), { label: trip })])
    .toEqual(['"-exact-title2"', '700', 'Trip']);
  const memberIds = value('memberIds');
  const rooms = value('rooms');
  const count = byId(hub, 'space-settings-chat-count');
  expect(app.eval(content(count), { memberIds })).toBe('5 chats');
  expect(app.eval(content(count), { memberIds: ['one'] })).toBe('1 chat');
  const avatars = hub.children.find(n => n.code.startsWith('derive avatars = '))!.code.slice('derive avatars = '.length);
  const faces = draw(byId(hub, 'space-settings-avatars'), app.eval, { avatars: app.eval(avatars, { rooms, memberIds }) })
    .filter(d => d.node.code.startsWith('Face('));
  expect(faces.map(d => app.eval(attr(d.node, 'picture')!, d.locals))).toEqual(['avatar-one', 'avatar-two', 'avatar-three']);
  expect(paths(hub, code => /^text "(Chats|Inbox & Notifications)"$/.test(code))).toHaveLength(3);
  expect(paths(hub, code => /Snooze|Active Hours/i.test(code))).toEqual([]);

  const press = (testId: string, prop: string) => app.press(attr(byId(hub, testId), 'press')!, {
    label: trip, [prop]: (...args: unknown[]) => app.act(attr(bound, prop)!, ...args),
  });
  press('space-settings-edit', 'edit');
  expect([app.route(), app.read('labelDraft')]).toEqual(['labelEdit', 'Trip']);
  app.act('closeLabelEditor');
  press('space-settings-chats', 'manageChats');
  expect(app.route()).toBe('privateSpaceChats');
  app.act('closeSpaceChats');
  press('space-settings-delete', 'deleteLabel');
  expect(app.calls).toContainEqual(['showModal', 'delete-label']);
  const dialog = view('app.contract', 'dialog id="delete-label"');
  expect(attr(dialog, 'aria-label')).toBe('"Delete Space?"');
  expect(byId(dialog, 'delete-space-message').code).toContain('Your chats and messages are kept.');
  const confirm = byId(dialog, 'label-delete-confirm');
  expect(confirm.children[0]?.code).toBe('text "Delete Space"');
  app.act(attr(confirm, 'press')!);
  expect(app.sends.at(-1)).toEqual({ mutation: 'labelDeleted', source: 'removeLabel', args: ['trip'] });
  app.answer('labelDeleted', { ok: true, id: 'trip', error: '' });
  expect(app.route()).toBe('inboxes');
});

test('Space Settings shows all inbox and mute modes and forwards explicit Off to the scope action', () => {
  const { app, trip } = spaceApp();
  const hub = view('labels.contract', 'component SpaceSettings');
  const bound = view('app.contract', 'SpaceSettings(');
  for (const [field, names, modes, current] of [
    ['inbox', ['Default', 'All', 'DMs', 'None'], ['default', 'all', 'dms', 'none'], 'dms'],
    ['mute', ['Default', 'On', 'Off'], ['inherit', 'muted', 'off'], 'off'],
  ] as const) {
    const select = byId(hub, `space-settings-${field}`);
    expect(select.children.map(n => app.eval(content(n)))).toEqual([...names]);
    expect(select.children.map(n => app.eval(attr(n, 'value')!))).toEqual([...modes]);
    const shown = app.eval(attr(bound, field)!, { l: trip });
    expect(app.eval(attr(select, 'value')!, { [field]: shown })).toBe(current);
    const action = view('labels.contract', `action ${attr(select, 'change')}(`);
    for (const mode of modes) {
      app.eval(action.children[0]!.code, {
        label: trip, mode, changeScope: (...args: unknown[]) => app.act(attr(bound, 'changeScope')!, ...args),
      });
      expect(app.sends.pop()).toEqual({ mutation: 'scopeChanged', source: 'setScope', args: ['label', 'trip', field, mode] });
      app.answer('scopeChanged', { problem: '' });
    }
  }
});

test('space chat search and checkboxes add and remove individual rooms while the list catches up', () => {
  const { app, list } = spaceApp();
  const component = view('labels.contract', 'component SpaceChatsSheet');
  const bound = view('app.contract', 'SpaceChatsSheet(');
  const listView = view('labels.contract', 'list id="private-space-chats"');
  app.act('openSpaceChats');
  app.act(attr(bound, 'typeQuery')!, '  OTHER  ');
  const roomChoices = () => {
    const props = Object.fromEntries(['rooms', 'memberIds', 'query', 'saving', 'available', 'loadFailed', 'problem']
      .map(prop => [prop, app.eval(attr(bound, prop)!)]));
    const results = component.children.find(n => n.code.startsWith('derive results = '))!.code.slice('derive results = '.length);
    const rows = draw(listView, app.eval, { ...props, results: app.eval(results, props) })
      .filter(d => attr(d.node, 'role') === '"checkbox"');
    expect(rows.map(d => app.eval(attr(d.node, 'testId')!, d.locals))).toEqual(['space-chat-other']);
    return rows[0]!;
  };
  const press = (choice: ReturnType<typeof roomChoices>) => app.press(attr(choice.node, 'press')!, {
    ...choice.locals, toggle: (...args: unknown[]) => app.act(attr(bound, 'toggle')!, ...args),
  });
  const first = roomChoices();
  expect(app.eval(attr(first.node, 'aria-checked')!, first.locals)).toBe(false);
  press(first);
  expect(app.sends.at(-1)).toEqual({ mutation: 'spaceChatAssigned', source: 'assignLabel', args: ['trip', ['other'], true] });
  expect(app.eval(attr(first.node, 'disabled')!, roomChoices().locals)).toBe(true);
  list.pending = true;
  app.answer('spaceChatAssigned', { ok: true, id: 'trip', error: '' });
  const selected = roomChoices();
  expect(app.eval(attr(selected.node, 'aria-checked')!, selected.locals)).toBe(true);
  press(selected);
  expect(app.sends.at(-1)).toEqual({ mutation: 'spaceChatAssigned', source: 'assignLabel', args: ['trip', ['other'], false] });
});

test('New Space opens private creation and Shared Space… reaches the existing Matrix create flow', () => {
  const app = contract({ session: { userId: 'owner' } });
  const sheet = view('sheet.contract', 'component InboxSheet');
  const bound = view('app.contract', 'InboxSheet(');
  expect(paths(sheet, code => /Create Label|create-label/.test(code))).toEqual([]);
  app.act('openInboxes');
  app.press(attr(byId(sheet, 'inboxes-new-space'), 'press')!, {
    newSpace: (...args: unknown[]) => app.act(attr(bound, 'newSpace')!, ...args),
  });
  expect(app.route()).toBe('labelEdit');
  expect(app.read('labelEditing')).toBe('');
  const editor = view('labels.contract', 'component NameAndIconSheet');
  const route = view('app.contract', 'NameAndIconSheet(');
  app.act(attr(route, 'typeName')!, 'Private');
  app.act(attr(route, 'save')!);
  expect(app.sends.pop()).toEqual({ mutation: 'labelEdited', source: 'editLabel', args: ['', 'Private'] });
  app.answer('labelEdited', { ok: true, id: 'private', error: '' });
  expect(app.route()).toBe('inboxes');

  app.act(attr(bound, 'newSpace')!, '');
  const shared = byId(editor, 'new-shared-space');
  expect(shared.children[0]?.code).toBe('text "Shared Space…"');
  app.press(attr(shared, 'press')!, { sharedSpace: (...args: unknown[]) => app.act(attr(route, 'sharedSpace')!, ...args) });
  expect(app.route()).toBe('newSpace');
  const sharedForm = view('app.contract', 'NewSpaceSheet(title=');
  expect(app.eval(attr(sharedForm, 'title')!)).toBe('Shared Space');
  app.act(attr(sharedForm, 'type')!, 'Shared');
  app.act(attr(sharedForm, 'save')!);
  expect(app.sends.pop()).toEqual({ mutation: 'spaceCreated', source: 'createSpace', args: ['Shared', []] });
});
