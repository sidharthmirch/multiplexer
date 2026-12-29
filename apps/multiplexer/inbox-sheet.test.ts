import { expect, test } from 'bun:test';
import { attr, contract, draw, view } from './contract-harness.ts';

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
    community: '', list: 'inbox', settings, scopeProblem: '', largeText: false,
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
    looks: rows.filter(row => value(row, 'kind') === 'label').map(row => [value(row, 'picture'), value(row, 'color')]),
    options: drawn.filter(d => attr(d.node, 'width') === '44' && attr(d.node, 'height') === '44')
      .map(d => app.eval(attr(d.node, 'testId')!, d.locals)),
  };
}

test('the sheet interleaves labels and owned spaces by name between Archive and Reminders', () => {
  const drawn = sheet();
  expect(drawn.names).toEqual(['Inbox', 'Archive', 'Alpine', 'beacon', 'zulu', 'Reminders', 'Send Later', 'Bookmarks',
    'Requests', 'Low Priority', 'Create Label', 'WhatsApp', 'Matrix', 'A Bridge', 'Beta Bridge']);
  expect(drawn.options).toEqual(['label-menu-button-a', 'space-menu-button-owned', 'label-menu-button-z',
    'space-menu-button-joined', 'space-menu-button-group']);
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
