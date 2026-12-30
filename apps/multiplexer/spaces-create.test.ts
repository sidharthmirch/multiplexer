import { expect, test } from 'bun:test';
import { contract } from './contract-harness.ts';

const read = (name: string) => Bun.file(new URL(`./${name}`, import.meta.url)).text();

// Shared space creation from Add to Space or the private space editor, up to the create's answer.
const creating = (from: 'chat' | 'new') => {
  const session = { userId: 'me' };
  const app = contract({ session, roomList: { rooms: [], communities: [] } });
  if (from === 'chat') app.act('openAddToSpace', '!a');
  app.act('openNewSpace', from);
  app.act('typeSpaceName', 'Trip');
  app.act('saveNewSpace');
  const sent = (source: string) => app.sends.filter(s => s.source === source).map(s => s.args);
  const haptics = () => app.calls.filter(c => c[0] === 'haptic').length;
  return { app, session, sent, haptics };
};

test('Add to Space and the private space editor pass the right shared space origin', async () => {
  expect(await read('spaces.contract')).toContain('press=create("chat")');
  expect(await read('sheet.contract')).toContain('press=newSpace("")');
  expect(await read('labels.contract')).toContain('press=sharedSpace("new")');
});

test('a space created from a chat adds that chat by its returned id', () => {
  const { app, sent, haptics } = creating('chat');
  app.answer('spaceCreated', { id: '!s' });
  expect(app.route()).toBe('addSpace');
  expect(sent('addToSpace')).toEqual([['!a', '!s']]);
  expect(haptics()).toBe(0);
  app.answer('spaceAdded', { ok: true });
  expect(haptics()).toBe(1);
});

test('a space created from the filter sheet opens and adds nothing', () => {
  const { app, sent } = creating('new');
  app.answer('spaceCreated', { id: '!s' });
  expect(app.route()).toBe('home');
  expect(app.read('community')).toBe('!s');
  expect(sent('addToSpace')).toEqual([]);
});

test('a failed create adds nothing', () => {
  const { app, sent } = creating('chat');
  app.fail('spaceCreated');
  expect(app.route()).toBe('newSpace');
  expect(sent('addToSpace')).toEqual([]);
});

test('a create answered in another account adds nothing', () => {
  const { app, session, sent } = creating('chat');
  session.userId = 'you';
  app.answer('spaceCreated', { id: '!s' });
  expect(sent('addToSpace')).toEqual([]);
});

test('a failed add is retried without creating the space again', () => {
  const { app, sent, haptics } = creating('chat');
  app.answer('spaceCreated', { id: '!s' });
  app.fail('spaceAdded');
  expect(haptics()).toBe(0);
  app.act('retrySpaceChoices');
  expect(sent('addToSpace')).toEqual([['!a', '!s'], ['!a', '!s']]);
  expect(sent('createSpace').length).toBe(1);
  app.answer('spaceAdded', { ok: true });
  expect(haptics()).toBe(1);
});

test('Retry after a load failure only reads the list again', () => {
  const { app, sent } = creating('chat');
  app.answer('spaceCreated', { id: '!s' });
  app.fail('spaceAdded');
  app.resource('spaceChoices', { failed: true });
  app.act('retrySpaceChoices');
  expect(sent('addToSpace').length).toBe(1);
  expect(app.refreshed).toEqual(['spaceChoices']);
});
