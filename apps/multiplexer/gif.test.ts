import { expect, mock, test } from 'bun:test';

mock.module('@exact/clipboard', () => ({ ClipboardItem: class {}, write: async () => {} }));
mock.module('@exact/notifications', () => ({
  clearAppBadge: async () => {}, closeNotification: async () => {}, notificationStatus: async () => ({}),
  setAppBadge: async () => {}, showNotification: async () => {},
}));

// a query makes Bun evaluate the module again, so its state starts over, as in a new JS realm.
const realm = async () => (await import(`./app.ts?realm=${crypto.randomUUID()}`)).answer as typeof import('./app.ts').answer;

test('a GIF picked in a fresh JS realm stages the send file from the grid', async () => {
  const key = process.env.KLIPY_KEY;
  const original = globalThis.fetch;
  const file = { url: 'https://static.klipy.com/send.gif', size: 123, width: 320, height: 200 };
  const gif = { type: 'gif', slug: 'wave', file: {
    hd: { gif: { ...file, size: 5000000 } }, md: { gif: file },
    sm: { webp: { ...file, url: 'preview', width: 80, height: 50 } },
  } };
  try {
    process.env.KLIPY_KEY = 'fixture';
    const load = await realm(), pick = await realm();
    expect(load).not.toBe(pick);
    globalThis.fetch = (async () => Response.json({ data: { data: [gif] } })) as typeof fetch;
    const grid = await load('loadGifs', [true, ''], {} as never, {} as never, undefined);
    const item = JSON.parse(JSON.stringify(grid.items[0]));
    expect(item.preview).toBe('preview');
    const path = 'app:/tmp/gifs/wave.gif';
    globalThis.fetch = (async (url, options) => {
      expect(url).toBe(file.url);
      expect(options).toEqual({ exactBodyTo: path });
      return new Response();
    }) as typeof fetch;
    const storage = { fs: { mkdir: async () => {} } };
    expect(await pick('stageGif', [item.id, item.file], {} as never, storage as never, undefined))
      .toEqual({ path, name: 'wave.gif', type: 'image/gif', size: 123, width: 320, height: 200 });
  } finally {
    globalThis.fetch = original;
    if (key === undefined) delete process.env.KLIPY_KEY;
    else process.env.KLIPY_KEY = key;
  }
});
