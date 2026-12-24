import { expect, mock, test } from 'bun:test';

mock.module('@exact/clipboard', () => ({ ClipboardItem: class {}, write: async () => {} }));
mock.module('@exact/notifications', () => ({
  clearAppBadge: async () => {}, closeNotification: async () => {}, notificationStatus: async () => ({}),
  setAppBadge: async () => {}, showNotification: async () => {},
}));

// a query makes Bun evaluate the module again, so its state starts over, as in a new JS realm.
const realm = async (name: string) => (await import(`./app.ts?realm=${name}`)) as typeof import('./app.ts');

/** The temp paths one realm writes for a photo message and then a space's picture. */
async function paths(app: typeof import('./app.ts')) {
  const folders: string[] = [];
  const files: string[] = [];
  const storage = { fs: {
    mkdir: async (path: string) => { folders.push(path); },
    compressImage: async (_from: string, to: string) => {
      files.push(to);
      return { path: to, type: 'image/jpeg', size: 1, width: 1, height: 1 };
    },
    rm: async () => {},
  } };
  const native = { available: true, later: async () => ({ id: '!space:server' }) };
  const file = { path: 'app:/tmp/picked/1.jpg', name: 'IMG_0001.jpg', type: 'image/jpeg', size: 10, width: 1, height: 1 };
  await app.answer('stageMedia', [[{ file, photo: true }]], {} as never, storage as never, native as never);
  await app.answer('createSpace', ['Space', [file]], {} as never, storage as never, native as never);
  const [full, thumbnail, space] = files;
  return { folder: folders[0]!, full: full!, thumbnail: thumbnail!, space: space! };
}

test('a new JS realm does not reuse an earlier one\'s temp paths', async () => {
  const one = await realm('one'), two = await realm('two');
  expect(one.answer).not.toBe(two.answer);
  const a = await paths(one), b = await paths(two);
  for (const p of [a, b]) {
    expect(p.folder).toStartWith('app:/tmp/upload/');
    expect(p.full).toBe(`${p.folder}/IMG_0001.jpg`);
    expect(p.thumbnail).toBe(`${p.folder}/thumbnail.jpg`);
    expect(p.space).toStartWith('app:/tmp/upload/space/');
  }
  expect(b.folder).not.toBe(a.folder);
  expect(b.space).not.toBe(a.space);
});
