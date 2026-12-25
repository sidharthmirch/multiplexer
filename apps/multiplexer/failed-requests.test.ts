import { expect, test } from 'bun:test';
import { contract } from './contract-harness.ts';

const chat = (more: Record<string, unknown> = {}) => ({
  openRoom: '!a', composerReady: true, canLater: true, composer: { room: '!a', text: 'See you at 9', replyTo: '', attachments: [] },
  composers: [], ...more,
});

test('a message sent later from the menu leaves the composer after Change Time was used', () => {
  const app = contract({ ...chat(), clearComposer: () => { cleared++; } });
  let cleared = 0;
  app.act('changeLaterTime', 'waiting-1');
  app.act('closeLater');
  app.act('sendLaterAt', 'tomorrow');
  expect(app.sends.at(-1)).toMatchObject({ mutation: 'scheduledSend', args: ['!a', 'See you at 9', '', 'tomorrow'] });
  app.answer('scheduledSend', { id: 's', at: 1, problem: '' });
  expect(cleared).toBe(1);
});

test('a group edit after a refused one is not refused before it is made, and closes when it is done', () => {
  const app = contract({ openRoom: '!a', infoShown: { roomName: 'Trip' } });
  app.act('editGroup');
  app.act('typeInfoName', 'Trip to Rome');
  app.act('saveGroup');
  app.fail('renamed');
  expect(app.read('groupRefused')).toBe(true);
  app.act('closeInfo');

  app.act('editGroup');
  app.act('picturePicked', [{ path: 'app:/tmp/picked/a.jpg' }]);
  app.act('saveGroup');
  expect(app.read('groupRefused')).toBe(false);
  app.answer('pictured', { ok: true });
  expect(app.read('groupRefused')).toBe(false);
  expect(app.route()).toBe('room');
});
