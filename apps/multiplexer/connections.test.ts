import { expect, test } from 'bun:test';
import { connectionNotice } from './connections.ts';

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

test('each inbox header receives the notice and only network rows show the accessible red mark', async () => {
  const contract = (name: string) => Bun.file(import.meta.dir + '/' + name + '.contract').text();
  const app = await contract('app');
  const sheet = await contract('sheet');
  const inbox = await contract('inbox');
  expect(app.match(/\bInboxHeader\(notice=roomList.connectionNotice/g)).toHaveLength(3);
  expect(inbox).toContain('if not selecting and notice != ""');
  expect(inbox).toContain('text notice role="status" font="-exact-footnote" color="-exact-system-red"');
  expect(inbox).toContain('testId="connection-notice"');
  expect(sheet).toContain('alert=n.disconnected');
  expect(sheet).not.toMatch(/SheetRow\((?!alert=(false|n\.disconnected))/);
  expect(sheet).toContain(', disconnected`');
  expect(sheet.match(/if alert\s+view width=8 height=8 border-radius=4 background-color="-exact-system-red" aria-hidden=true/g)).toHaveLength(2);
});
