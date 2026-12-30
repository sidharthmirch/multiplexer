import { expect, test } from 'bun:test';
import { connectionNotice } from './connections.ts';
import { attr, content, contract, draw, paths, view } from './contract-harness.ts';

test('connection notices identify affected accounts and handle unknown network keys', () => {
  const work = { network: 'whatsapp', label: 'Work', status: 'disconnected' };
  const signal = { network: 'signal', label: '', status: 'signedOut' };
  const suffix = ' is disconnected. Messages won’t send or arrive until it’s signed in again.';
  expect(connectionNotice([])).toBe('');
  expect(connectionNotice([work])).toBe('WhatsApp (Work)' + suffix);
  expect(connectionNotice([signal])).toBe('Signal' + suffix);
  expect(connectionNotice([{ ...signal, network: 'constructor' }])).toBe('constructor' + suffix);
  expect(connectionNotice([work, signal])).toBe('2 accounts are disconnected: WhatsApp (Work), Signal.');
});

test('each inbox header receives the notice and only network rows show the accessible red mark', () => {
  const app = contract();
  const headers = paths(view('app.contract', 'main '), code => code.startsWith('InboxHeader(')).map(p => p.at(-1)!);
  expect(headers.map(h => attr(h, 'notice'))).toEqual(Array(3).fill('roomList.connectionNotice'));

  const header = paths(view('inbox.contract', 'component InboxHeader'), code => code === 'view')[0]!.at(-1)!;
  const notice = paths(header, code => code.startsWith('if not selecting and notice'))[0]!.at(-1)!;
  const shown = (selecting: boolean, text: string) => app.eval(notice.code.slice(3), { selecting, notice: text })
    ? draw(notice, app.eval, { notice: text }).filter(d => d.node.code.startsWith('text '))
      .map(d => [app.eval(content(d.node), { notice: text }), attr(d.node, 'role'), attr(d.node, 'color'), attr(d.node, 'testId')]) : [];
  expect(shown(false, 'Signal is disconnected.'))
    .toEqual([['Signal is disconnected.', '"status"', '"-exact-system-red"', '"connection-notice"']]);
  expect(shown(true, 'Signal is disconnected.')).toEqual([]);
  expect(shown(false, '')).toEqual([]);

  const filterRow = view('sheet.contract', 'component FilterSheetRow');
  const alerts = paths(filterRow, code => code.startsWith('SheetRow(')).map(p => attr(p.at(-1)!, 'alert'));
  expect(alerts).toEqual(['r.alert']);
  const network = { network: 'signal', unread: 0 };
  expect(app.eval('networkDestination(n, "").alert', { n: { ...network, disconnected: true } })).toBe(true);
  expect(app.eval('networkDestination(n, "").alert', { n: { ...network, disconnected: false } })).toBe(false);
  expect(app.eval('labelDestination({ id: "x" }, "").alert')).toBe(false);
  expect(app.eval('spaceDestination({ id: "x" }, "").alert')).toBe(false);
  const row = paths(view('sheet.contract', 'component SheetRow'), code => code === 'view')[0]!.at(-1)!;
  for (const largeText of [false, true]) for (const alert of [false, true]) {
    const props = { alert, largeText, logo: true, rounded: false, unread: 0, description: 'Signal' };
    const drawn = draw(row, app.eval, props);
    const button = drawn.find(d => d.node.code.startsWith('button '))!.node;
    expect(app.eval(attr(button, 'aria-label')!, props)).toBe(alert ? 'Signal, disconnected' : 'Signal');
    const dots = drawn.filter(d => attr(d.node, 'background-color') === '"-exact-system-red"');
    expect(dots.map(d => attr(d.node, 'aria-hidden'))).toEqual(alert ? ['true'] : []);
  }
});
