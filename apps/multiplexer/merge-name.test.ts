import { contract } from './contract-harness.ts';
import { expect, test } from 'bun:test';

// a merge's name goes into the account's data. a name the sheet filled in by itself may be a contact's,
// so it is sent as "": the merged chat then takes its default chat's name on each device.
const rooms = [{ id: 'a', name: 'Ana Contact', merge: '' }, { id: 'b', name: 'Ben Contact', merge: '' },
  { id: 'c', name: 'Cleo Contact', merge: '' }, { id: 'd', name: 'Dee Contact', merge: '' }];
const suggestions = [{ name: 'Ana Contact', defaultRoom: 'a', rooms: ['a', 'b'] }, { name: 'Cleo Contact', defaultRoom: 'c', rooms: ['c', 'd'] }];
const sheet = () => contract({ roomList: { rooms }, mergeSuggestionsShown: suggestions, chosenRooms: rooms.slice(0, 2) });
type Sheet = ReturnType<typeof sheet>;
const saved = (app: Sheet) => {
  app.act('saveMerge');
  const sent = app.sends.at(-1)!;
  expect(sent).toMatchObject({ mutation: 'merged' });
  return sent.args[0];
};

test('a picked chat that was unpicked leaves no name behind', () => {
  const app = sheet();
  app.act('openMergeSheet');
  for (const id of ['a', 'b', 'c', 'a']) app.act('toggleMergePick', id);
  expect(app.read('mergeName')).toBe('Ana Contact');
  expect(saved(app)).toBe('');
});

test('another suggestion replaces the name the first one filled in', () => {
  const app = sheet();
  app.act('openMergeSheet');
  app.act('pickMergeSuggestion', 'a');
  app.act('pickMergeSuggestion', 'c');
  expect(app.read('mergeName')).toBe('Cleo Contact');
  expect(saved(app)).toBe('');
});

test('a suggestion replaces a name a picked chat filled in', () => {
  const app = sheet();
  app.act('openMergeSheet');
  app.act('toggleMergePick', 'b');
  app.act('pickMergeSuggestion', 'c');
  expect(app.read('mergeName')).toBe('Cleo Contact');
  expect(saved(app)).toBe('');
});

test("Select Chats' Merge Chats sends no name of its own filling", () => {
  const app = sheet();
  app.act('mergeChosen');
  expect(app.read('mergeName')).toBe('Ana Contact');
  expect(saved(app)).toBe('');
});

test('a typed name is sent, and stays through a suggestion', () => {
  const app = sheet();
  app.act('mergeChosen');
  app.act('typeMergeName', '  Family ');
  app.act('pickMergeSuggestion', 'c');
  expect(saved(app)).toBe('Family');
});

test('the filled-in name typed back is not sent', () => {
  const app = sheet();
  app.act('openMergeSheet');
  app.act('toggleMergePick', 'a');
  app.act('typeMergeName', 'Family');
  app.act('typeMergeName', ' Ana Contact ');
  expect(saved(app)).toBe('');
});

test('a sheet opened again forgets the name it filled in before', () => {
  const app = sheet();
  app.act('mergeChosen');
  app.act('openMergeSheet');
  app.act('typeMergeName', 'Ana Contact');
  expect(saved(app)).toBe('Ana Contact');
});
