import { expect, test } from 'bun:test';
import { attr, content, contract, draw, paths, view } from './contract-harness.ts';

const label = (id: string, name: string) => ({ id, name, unread: 0 });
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
    'Requests', 'Low Priority', 'Create Label', 'WhatsApp', 'Matrix', 'A Bridge', 'Beta Bridge']);
  expect(drawn.ranks).toEqual(['a', 'b', 'c', 'c', 'c', 'd', 'e', 'f', 'g', 'h', 'hz', 'i', 'i', 'j', 'j']);
  expect(drawn.options).toEqual(['label-menu-button-a', 'space-menu-button-owned', 'label-menu-button-z',
    'network-menu-button-whatsapp', 'network-menu-button-matrix', 'space-menu-button-joined', 'space-menu-button-group']);
});

test('compact menu shortcuts open the existing label editor and the network and community rules sheet', () => {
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
  const labelEditor = press('renameLabel', 'renameLabel(', { l: label('a', 'Alpine') });
  expect([labelEditor.route(), labelEditor.read('labelDraft')]).toEqual(['labelEdit', 'Alpine']);
  const actions = view('app.contract', 'LabelEditor(');
  expect([attr(actions, 'editLook'), attr(actions, 'deleteLabel')]).toEqual(['editLabelLook', 'askDeleteLabel']);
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

test('the label appearance picker saves only the selected field, including clearing it', () => {
  const app = contract({ session: { userId: 'owner' }, labelList: { owner: 'owner', labels: [label('a', 'Alpine')],
    rows: [{ ...setting('label', 'a', ''), icon: 'star', color: 'blue' }] } });
  app.act('openInboxes');
  app.act('editLabelLook', 'a');
  expect([app.route(), app.read('labelIconShown'), app.read('labelColorShown')]).toEqual(['labelLook', 'star', 'blue']);
  app.act('saveLabelLook');
  expect(app.sends).toHaveLength(0);
  app.act('chooseLabelColor', '');
  app.act('saveLabelLook');
  expect(app.sends).toEqual([{ mutation: 'labelLookSaved', source: 'updateLabelLook', args: ['owner', 'a', undefined, ''] }]);
  app.answer('labelLookSaved', { ok: true, id: 'a', error: '' });
  expect(app.route()).toBe('inboxes');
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
