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
