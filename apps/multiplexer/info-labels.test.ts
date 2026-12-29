import { expect, test } from 'bun:test';
import { attr, content, contract, draw, view } from './contract-harness.ts';

const work = (rooms: string[]) => ({ id: 'w', name: 'Work', rooms });
const family = (rooms: string[]) => ({ id: 'f', name: 'Family', rooms });
// the open chat ("!a"), alone or merged with "!b".
const open = (labels: object[], { merged = false, list = {} as object } = {}) =>
  contract({ session: { userId: 'me' }, openRoom: '!a', roomList: { rooms: merged ? [{ id: 'm', mergeRooms: [{ id: '!a' }, { id: '!b' }] }] : [] } },
    { labelList: { value: { owner: 'me', labels }, ...list } });

test.each([
  { name: 'no labels', app: open([work(['!x'])]), names: '', status: '' },
  { name: 'labeled', app: open([family(['!a']), work(['!a'])]), names: 'Family, Work', status: '' },
  { name: 'merged, partial', app: open([family(['!a', '!b']), work(['!b'])], { merged: true }), names: 'Family, Work (some chats)', status: '' },
  { name: 'another account’s list', app: open([work(['!a'])], { list: { value: { owner: 'you', labels: [] } } }), names: '', status: 'Loading…' },
  { name: 'unavailable', app: open([], { list: { failed: true } }), names: '', status: 'Unavailable' },
])('chat info labels: $name', ({ app, names, status }) => {
  expect(app.read('openLabelNames')).toBe(names);
  expect(app.read('openLabelStatus')).toBe(status);
});

test.each([
  { merged: false, rooms: ['!a'] },
  { merged: true, rooms: ['!a', '!b'] },
])('chat info opens the label picker for every room (merged=$merged)', ({ merged, rooms }) => {
  const app = open([], { merged });
  app.act('labelOpen');
  expect(app.route()).toBe('labelPick');
  expect(app.read('labelRooms')).toEqual(rooms);
});

test.each([
  { detail: '', title: 'Add to Label', largeText: false, direction: 'row' },
  { detail: 'Family', title: 'Labels', largeText: false, direction: 'row' },
  { detail: 'Family', title: 'Labels', largeText: true, direction: 'column' },
  { detail: 'Unavailable', title: 'Labels', largeText: true, direction: 'column' },
])('the row shows $title "$detail" (large text $largeText)', ({ detail, title, largeText, direction }) => {
  const app = contract();
  const row = view('info.contract', 'button press=labelChat');
  const locals = { labelDetail: detail, largeText };
  const drawn = draw(row, app.eval, locals).map(d => d.node);
  const texts = drawn.filter(n => n.code.startsWith('text ')).map(n => app.eval(content(n), locals));
  expect(texts).toEqual(detail ? [title, detail] : [title]);
  expect(app.eval(attr(drawn.find(n => n.code.startsWith('view '))!, 'flex-direction')!, locals)).toBe(direction);
});
