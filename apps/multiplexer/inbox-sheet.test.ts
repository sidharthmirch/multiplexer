import { expect, mock, test } from 'bun:test';
import { attr, content, contract, draw, paths, view } from './contract-harness.ts';

mock.module('@exact/clipboard', () => ({ ClipboardItem: class {}, write: async () => {} }));
mock.module('@exact/notifications', () => ({
  clearAppBadge: async () => {}, closeNotification: async () => {}, notificationStatus: async () => ({}),
  setAppBadge: async () => {}, showNotification: async () => {},
}));
const { answer } = await import('./app.ts');

const label = (id: string, name: string, rooms: string[] = []) => ({ id, name, rooms, unread: 0 });
const space = (id: string, name: string, isMine: boolean) => ({ id, name, isMine, avatar: '', unread: 0 });
const network = (id: string) => ({ network: id, disconnected: false, unread: 0 });
const setting = (kind: string, id: string, order: string, hidden = false) => ({ kind, id, order, hidden, icon: '', color: '' });

function filterApp(settings: ReturnType<typeof setting>[] = [], extraCommunities: ReturnType<typeof space>[] = []) {
  const list = { value: { owner: 'owner', labels: [label('z', 'zulu'), label('a', 'Alpine')], rows: settings }, pending: false };
  const app = contract({
    session: { userId: 'owner' }, scopeNetwork: '', scopeCommunity: '', scheduledShown: [], requestsShown: [],
    roomList: {
      owner: 'owner', rooms: [], pinned: [], inboxOverrides: [], networks: [network('whatsapp'), network('matrix')],
      communities: [space('joined', 'A Bridge', false), space('owned', 'beacon', true), space('group', 'Beta Bridge', false), ...extraCommunities],
      unread: 0, archiveUnread: 0, reminders: 0, lowPriorityUnread: 0,
    },
  }, { labelList: list });
  return { app, list };
}

function drawSheet(app: ReturnType<typeof contract>) {
  const component = view('sheet.contract', 'component InboxSheet');
  const bound = view('app.contract', 'InboxSheet(');
  const props: Record<string, unknown> = { largeText: false };
  for (const prop of ['labels', 'networks', 'communities', 'orderedDestinations', 'settings', 'scopeProblem', 'visibilityProblem', 'hiddenExpanded']) {
    props[prop] = app.eval(attr(bound, prop)!);
  }
  for (const node of component.children) {
    const derived = /^derive (\w+) = (.*)$/.exec(node.code);
    if (derived) props[derived[1]!] = app.eval(derived[2]!, props);
  }
  const drawn = draw(component.children.find(node => node.code === 'view')!, (code, more) => app.eval(code, { ...props, ...more }));
  return { drawn, props };
}

function sheet(settings: ReturnType<typeof setting>[] = [], extraCommunities: ReturnType<typeof space>[] = []) {
  const { app } = filterApp(settings, extraCommunities);
  const { drawn, props } = drawSheet(app);
  const row = view('sheet.contract', 'component FilterSheetRow');
  const rowView = row.children.find(n => n.code === 'view')!;
  const rowContents = drawn.filter(d => d.node.code.startsWith('FilterSheetRow(')).flatMap(d =>
    draw(rowView, app.eval, {
      ...props, ...d.locals, hasMenu: app.eval(attr(d.node, 'hasMenu')!, { ...props, ...d.locals }),
    }));
  const rows = rowContents.filter(d => d.node.code.startsWith('SheetRow('));
  const value = (row: typeof rows[number], prop: string) => app.eval(attr(row.node, prop)!, { ...props, ...row.locals });
  return {
    names: rows.map(row => value(row, 'name')),
    ranks: (props.destinations as { group: string }[]).map(r => r.group),
    looks: rows.filter(row => value(row, 'kind') === 'label').map(row => [value(row, 'picture'), value(row, 'color')]),
    options: rowContents.filter(d => attr(d.node, 'width') === '44' && attr(d.node, 'height') === '44')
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

test('network and shared space rules use only the current account’s overrides', () => {
  const sheet = view('app.contract', 'ScopeRulesSheet(');
  for (const [kind, id] of [['network', 'whatsapp'], ['space', 'joined']]) {
    for (const [owner, expected] of [
      ['owner', ['dms', 'unmuted']],
      ['previous-owner', ['default', 'inherit']],
    ] as const) {
      const app = contract({
        session: { userId: 'owner' },
        roomList: { owner, inboxOverrides: [{ kind, id, mode: 'dms', mute: 'unmuted' }] },
      });
      app.act('openInboxes');
      app.act('openScopeRules', kind, id);
      expect(app.route()).toBe('scopeRules');
      const locals = { e: { params: { kind, scope: id } } };
      expect(['current', 'currentMute'].map(prop => app.eval(attr(sheet, prop)!, locals))).toEqual(expected);
    }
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

test('Edit opens the large arrange sheet with Inbox locked above the ranked rows', () => {
  const { app } = filterApp([setting('label', 'z', 'ab', true)]);
  const switcher = view('sheet.contract', 'component InboxSheet');
  const bound = view('app.contract', 'InboxSheet(');
  const edit = byId(switcher, 'inboxes-edit');
  const footer = paths(switcher, code => code === edit.code)[0]!.at(-2)!;
  expect(footer.children.map(n => attr(n, 'aria-label'))).toEqual(['"Settings"', '"New Space"', '"Edit"']);
  expect(footer.children.map(n => attr(n, 'min-height'))).toEqual(['46', '46', '46']);
  expect(app.eval(attr(footer, 'flex-direction')!, { largeText: true })).toBe('column');
  app.act('openInboxes');
  app.press(attr(edit, 'press')!, { openArrange: () => app.act(attr(bound, 'openArrange')!) });
  expect(app.route()).toBe('arrangeSpaces');
  const sheet = view('labels.contract', 'component ArrangeSheet');
  const locked = byId(sheet, 'arrange-inbox');
  expect(attr(byId(sheet, 'arrange-sheet'), 'navigationDetent')).toBe('"large"');
  expect(paths(sheet, code => code.startsWith('text "Edit Spaces"'))).toHaveLength(1);
  expect(locked.children.map(n => content(n))).toEqual(['"Inbox"', '"symbol:lock"']);
  expect(paths(locked, code => code.startsWith('button') || code.includes('reorderFor='))).toEqual([]);
  const route = view('app.contract', 'ArrangeSheet(');
  const rows = app.eval(attr(route, 'rows')!) as { key: string; hidden: boolean }[];
  expect(rows.slice(0, 3).map(r => r.key)).toEqual(['label:z', 'list:archive', 'label:a']);
  expect(rows[0]!.hidden).toBe(true);
  expect(rows.some(r => r.key === 'list:inbox')).toBe(false);
  app.press(attr(byId(sheet, 'arrange-done'), 'press')!, { close: () => app.act(attr(route, 'close')!) });
  expect(app.route()).toBe('inboxes');
});

test('Move Up, Move Down and drag send the smallest rank edits through the native order action', async () => {
  const { app, list } = filterApp();
  const bound = view('app.contract', 'ArrangeSheet(');
  const collection = view('labels.contract', 'list id="arrange-rows"');
  app.act('openInboxes');
  app.act('openArrangeSpaces');
  const rows = () => app.eval(attr(bound, 'rows')!) as { key: string }[];
  const button = (id: string) => {
    const shown = rows(), keys = shown.map(r => r.key);
    return draw(collection, app.eval, { rows: shown, keys, saving: app.eval(attr(bound, 'saving')!) })
      .find(({ node, locals }) => node.code.startsWith('button') && app.eval(attr(node, 'testId')!, locals) === id)!;
  };
  const nativeWrites: Record<string, unknown>[] = [];
  const native = { later: async (request: Record<string, unknown>) => {
    nativeWrites.push(request);
    return { ok: true, id: request.id, error: '' };
  } };
  const save = async (id: string, order: string) => {
    const sent = app.sends.at(-1)!;
    expect([sent.mutation, sent.source]).toEqual(['rowsOrdered', 'saveRowOrder']);
    const result = await answer(sent.source as never, sent.args as never, {} as never, {} as never, native as never);
    expect(nativeWrites.splice(0)).toEqual([{ op: 'label', action: 'order', owner: 'owner', kind: 'label', id, order }]);
    list.pending = true;
    app.answer(sent.mutation, result);
    const down = button('arrange-down-label:a');
    expect(app.eval(attr(down.node, 'disabled')!, down.locals)).toBe(true);
    list.value.rows = list.value.rows.filter(r => r.id !== id).concat(setting('label', id, order));
    list.pending = false;
  };
  for (const [direction, order, index] of [['up', 'an', 0], ['down', 'bn', 1]] as const) {
    const { node, locals } = button(`arrange-${direction}-label:a`);
    expect([attr(node, 'width'), attr(node, 'height'), app.eval(attr(node, 'disabled')!, locals)]).toEqual(['44', '44', false]);
    app.press(attr(node, 'press')!, { ...locals, move: (...args: unknown[]) => app.act(attr(bound, 'move')!, ...args) });
    expect(rows()[index]!.key).toBe('label:a');
    await save('a', order);
    expect(rows()[index]!.key).toBe('label:a');
  }
  expect(attr(collection, 'virtualized')).toBe('true');
  const drop = view('labels.contract', `action ${attr(collection, 'reorderdrop')}(`);
  app.press(drop.children[0]!.code, {
    key: 'label:a', before: 'list:archive', dropRow: (...args: unknown[]) => app.act(attr(bound, 'dropRow')!, ...args),
  });
  expect(rows()[0]!.key).toBe('label:a');
  await save('a', 'an');
  expect(app.sends).toHaveLength(3);
});

test('an interrupted rebalance stops sending and lets the arrange sheet reload the saved ranks', async () => {
  const { app } = filterApp();
  const writes: Record<string, unknown>[] = [];
  const native = { later: async (request: Record<string, unknown>) => {
    writes.push(request);
    if (writes.length === 2) throw new Error('interrupted');
    return { ok: true, id: request.id, error: '' };
  } };
  app.act('openInboxes');
  app.act('openArrangeSpaces');
  app.act('dropArrangeRow', 'list:reminders', 'label:z');
  const sent = app.sends.at(-1)!;
  expect(sent.source).toBe('saveRowOrder');
  const result = await answer(sent.source as never, sent.args as never, {} as never, {} as never, native as never);
  expect(writes.map(w => [w.action, w.id])).toEqual([['order', 'reminders'], ['order', 'z']]);
  app.answer(sent.mutation, result);
  expect(app.read('arrangeProblem')).toBe('Couldn’t finish changing the order. Try again.');
  expect(app.read('showArrangedOrder')).toBe(false);
  expect(view('labels-members.contract', 'mutation rowsOrdered').code).toContain('refreshes labelList');
});

test('arrange Hide and Show update visibility only and reject Inbox', async () => {
  const { app, list } = filterApp();
  const route = view('app.contract', 'ArrangeSheet(');
  const collection = view('labels.contract', 'list id="arrange-rows"');
  const nativeWrites: Record<string, unknown>[] = [];
  const native = { later: async (request: Record<string, unknown>) => {
    nativeWrites.push(request);
    return { ok: true, id: request.id, error: '' };
  } };
  app.act('openInboxes');
  app.act('openArrangeSpaces');
  for (const hidden of [false, true]) {
    const props = { rows: app.eval(attr(route, 'rows')!), saving: false, savingVisibility: false };
    const toggle = draw(collection, app.eval, props).find(({ node, locals }) =>
      node.code.startsWith('button') && app.eval(attr(node, 'testId')!, locals) === 'arrange-visibility-list:archive')!;
    expect([attr(toggle.node, 'width'), attr(toggle.node, 'height')]).toEqual(['44', '44']);
    expect(app.eval(attr(toggle.node, 'aria-label')!, toggle.locals)).toBe(hidden ? 'Show Archive' : 'Hide Archive');
    app.press(attr(toggle.node, 'press')!, {
      ...toggle.locals, setHidden: (...args: unknown[]) => app.act(attr(route, 'setHidden')!, ...args),
    });
    const sent = app.sends.at(-1)!;
    expect(sent).toEqual({ mutation: 'rowHidden', source: 'updateRowVisibility', args: ['owner', 'list', 'archive', !hidden] });
    app.answer(sent.mutation, await answer(sent.source as never, sent.args as never, {} as never, {} as never, native as never));
    list.value.rows = [setting('list', 'archive', '', !hidden)];
  }
  app.act('setRowHidden', 'list', 'inbox', true);
  expect(app.sends).toHaveLength(2);
  expect(app.sends.filter(s => s.source === 'setScope')).toEqual([]);
  expect(nativeWrites).toEqual([true, false].map(hidden =>
    ({ op: 'label', action: 'hide', owner: 'owner', kind: 'list', id: 'archive', hidden })));
});

test('Hidden starts collapsed on each open and reveals selectable rows and their Show menu', () => {
  const settings = [setting('list', 'archive', '', true), setting('label', 'a', '', true)];
  const { app, list } = filterApp(settings);
  const sheet = view('sheet.contract', 'component InboxSheet');
  const bound = view('app.contract', 'InboxSheet(');
  const disclosure = byId(sheet, 'inboxes-hidden');
  const ancestors = paths(sheet, code => code === disclosure.code)[0]!;
  expect(ancestors.filter(n => n.code.startsWith('scroll')).map(n => attr(n, 'id'))).toEqual(['"inboxes"']);
  const expand = () => app.press(attr(disclosure, 'press')!, { toggleHidden: () => app.act(attr(bound, 'toggleHidden')!) });
  const drawnRow = (id: string) => drawSheet(app).drawn.find(d =>
    d.node.code.startsWith('FilterSheetRow(') && (d.locals.r as { id: string }).id === id);

  app.act('openInboxes');
  const collapsed = drawSheet(app);
  expect(app.eval(attr(disclosure, 'aria-expanded')!, collapsed.props)).toBe(false);
  expect(app.eval(content(byId(sheet, 'inboxes-hidden-count')), collapsed.props)).toBe('2');
  expect(drawnRow('archive')).toBeUndefined();
  expect(drawnRow('a')).toBeUndefined();
  expand();
  const archive = drawnRow('archive')!;
  expect(drawnRow('a')).toBeDefined();
  expect(attr(archive.node, 'hasMenu')).toBe('true');
  const renderedRow = view('sheet.contract', 'component FilterSheetRow');
  const menu = paths(renderedRow, code => code.startsWith('button popovertarget='))[0]!.at(-1)!;
  expect(app.eval(attr(menu, 'popovertarget')!, archive.locals)).toBe('list-menu-archive');
  const choice = view('sheet.contract', 'component ScopeVisibilityChoice');
  const toggle = view('sheet.contract', 'button press=setRowHidden(');
  const visibility = { kind: 'list', scopeId: 'archive', settings };
  const hidden = app.eval(choice.children.find(n => n.code.startsWith('derive hidden = '))!.code.slice('derive hidden = '.length), visibility);
  expect(app.eval(content(toggle.children[0]!), { hidden })).toBe('Show');
  app.press(attr(toggle, 'press')!, {
    ...visibility, hidden, setRowHidden: (...args: unknown[]) => app.act(attr(bound, 'setRowHidden')!, ...args),
  });
  expect(app.sends).toEqual([{ mutation: 'rowHidden', source: 'updateRowVisibility', args: ['owner', 'list', 'archive', false] }]);
  app.answer('rowHidden', { ok: true, id: 'archive', error: '' });
  list.value.rows = settings.slice(1);

  const hiddenRow = drawnRow('a')!;
  const row = view('sheet.contract', 'SheetRow(alert=r.alert');
  const rowButton = view('sheet.contract', 'button appearance="none" press=choose(kind, value)');
  const pick = view('sheet.contract', 'action pick(kind: string, id: string)');
  const selectLabel = paths(pick, code => code === 'chooseLabel(id)')[0]!.at(-1)!;
  app.press(attr(rowButton, 'press')!, {
    kind: app.eval(attr(row, 'kind')!, hiddenRow.locals), value: app.eval(attr(row, 'value')!, hiddenRow.locals),
    choose: (kind: string, id: string) => {
      expect(app.eval(pick.children[0]!.code.slice('if '.length), { kind })).toBe(true);
      app.press(selectLabel.code, { id, chooseLabel: (key: string) => app.act(attr(bound, 'chooseLabel')!, key) });
    },
  });
  expect(app.read('activeLabel')).toBe('a');
  expect(app.route()).toBe('room');
  app.act('openInboxes');
  expect(app.read('hiddenDestinationsExpanded')).toBe(false);
  expect(drawnRow('a')).toBeUndefined();
});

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
  expect(paths(byId(hub, 'space-settings-chats'), code => code.startsWith('text "Chats"'))).toHaveLength(1);
  expect(paths(hub, code => code === 'text "Inbox & Notifications"')).toHaveLength(1);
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
      expect(app.sends.pop()).toEqual({ mutation: 'scopeChanged', source: 'setScope', args: ['label', 'trip', field, mode, '', ''] });
      app.answer('scopeChanged', { problem: '' });
    }
  }
});

test('space chat search and checkboxes add and remove individual rooms while the list catches up', () => {
  const { app, list } = spaceApp();
  const component = view('labels.contract', 'component SpaceChatsSheet');
  const bound = view('app.contract', 'SpaceChatsSheet(');
  const listView = view('labels.contract', 'list id="private-space-chats"');
  app.act('openPrivateSpaceChats');
  expect(app.route()).toBe('privateSpaceChats');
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
