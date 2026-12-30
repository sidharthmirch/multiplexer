import { expect, mock, test } from 'bun:test';
import { contract } from './contract-harness.ts';

mock.module('@exact/clipboard', () => ({ ClipboardItem: class {}, write: async () => {} }));
mock.module('@exact/notifications', () => ({
  clearAppBadge: async () => {}, closeNotification: async () => {}, notificationStatus: async () => ({}),
  setAppBadge: async () => {}, showNotification: async () => {},
}));
const { answer } = await import('./app.ts');

type Draft = { room: string; text: string; replyTo: string; replyName: string; replyBody: string; attachments: unknown[] };
const me = '@me:example.org';
const blank = (room: string): Draft => ({ room, text: '', replyTo: '', replyName: '', replyBody: '', attachments: [] });
const photo = (name: string) => ({ file: { path: `app:/tmp/picked/${name}.jpg`, name: `${name}.jpg`, type: 'image/jpeg', size: 9, width: 3, height: 2 }, photo: true });
const [a, b] = [photo('a'), photo('b')];

// the app with its chats' composers, from a launch: `kept` is what the disk held.
function launch(kept: Draft[] = [], room = '!a', text = '') {
  const composerOf = (all: Draft[], id: string) => all.find(c => c.room === id) ?? blank(id);
  const world: Record<string, unknown> = {
    openRoom: room, roomVisit: 'visit', composerReady: true, session: { userId: me }, editing: '', recording: 'idle', flying: false, replying: false,
    replyRoom: '', composerFocus: false, holdingSentDraft: false, tooLarge: '', roomList: { rooms: [] }, savedDraft: blank(''),
    composers: [{ ...blank(room), text }], composerOf, catchingUp: '',
    withComposer: (all: Draft[], c: Draft) => [...all.filter(x => x.room !== c.room), c],
    get composer() { return composerOf(this.composers as Draft[], this.openRoom as string); },
    Composer: (...parts: object[]) => Object.assign({}, ...parts), toEnd: () => {},
  };
  const app = contract(world, { keptUnsent: { value: { owner: me, items: kept, edits: [], returned: [] } }, savedUnsent: {}, sentMedia: {}, sent: {} });
  const composer = () => world.composer as Draft;
  const write = (change: Partial<Draft>) => app.set({ composers: (world.withComposer as Function)(world.composers, { ...composer(), ...change }) });
  app.set({});
  app.pass(10);
  // what the disk now holds.
  const disk = () => {
    // Let an in-progress backup finish so the queue answer can replace it.
    app.answer('savedUnsent', { ok: true, copies: [] });
    app.pass(10);
    return app.sends.filter(s => s.mutation === 'savedUnsent').at(-1)?.args[1] as Draft[] | undefined;
  };
  return { ...app, world, composer, write, disk };
}

// a text on its way: Send's flight has begun.
function sentText(text: string, instant = false) {
  const app = launch();
  app.act('editDraft', text);
  app.set({
    flightRoom: '!a', flightDraft: text, flightReply: '', flightVoice: false, time: {}, viewport: {}, shown: 1, flightSerial: 1, frame: () => ({}),
    ...(instant ? {
      composerSurface: { phone: true, desktop: false }, page: { visibilityState: 'visible' },
      thread: { room: '!a', atEnd: true, cached: false, messages: [] }, performanceNow: () => 0,
    } : { beginSendFlight: () => {} }),
  });
  app.act('post');
  expect(app.sends.at(-1)?.mutation).toBe('sent');
  return app;
}

test('photos and a caption that did not go wait under a new draft, on disk, and come back once it is cleared', () => {
  for (const result of [undefined, { ok: false, queued: 1 }]) {
    const app = launch();
    app.write({ text: 'Our trip', replyTo: '$e', replyName: 'Ana', replyBody: 'Where?', attachments: [a, b] });
    app.act('post');
    app.write({ text: 'A new draft' });
    if (result) app.answer('sentMedia', result); else app.fail('sentMedia');
    app.pass(5000);
    expect(app.composer()).toMatchObject({ text: 'A new draft', attachments: [] });
    expect(app.calls.filter(c => c[0] === 'showModal')).toEqual([['showModal', 'send-via-refused']]);
    const kept = result ? { ...blank('!a'), text: 'Our trip', attachments: [b] }
      : { room: '!a', text: 'Our trip', replyTo: '$e', replyName: 'Ana', replyBody: 'Where?', attachments: [a, b] };
    expect(app.disk()).toEqual([kept]);

    app.write({ text: '' });
    app.pass(500);
    // clearing the field to type something else is not interrupted.
    app.write({ text: 'Other' });
    app.pass(5000);
    expect(app.composer().text).toBe('Other');
    app.write({ text: '' });
    app.answer('savedUnsent', { ok: true });
    app.pass(1100);
    expect(app.composer()).toEqual(kept);
    expect(app.sends.filter(s => s.source === 'saveDraft').at(-1)!.args).toEqual(['!a', kept.text, kept.replyTo]);
    expect(app.disk()).toEqual([]);
  }
});

test('queueing the first photo after a new draft was saved cannot clear it on disk', async () => {
  const app = launch();
  const gifs = [a, b].map(item => ({ ...item, file: { ...item.file, type: 'image/gif' } }));
  app.write({ text: 'Caption', attachments: gifs });
  app.act('post');
  const send = app.sends.find(s => s.mutation === 'sentMedia')!;
  app.act('editDraft', 'New');
  app.act('keepDraftNow');
  app.pass(10);
  app.answer('savedUnsent', { ok: true, copies: [] });
  app.pass(10);
  let saved = app.sends.find(s => s.source === 'saveDraft')!.args[1];
  let count = 0;
  const native = { later: async ({ keepDraft }: { keepDraft: boolean }) => {
    if (++count === 2) return { ok: false };
    // SendMedia.swift clears the room draft after each accepted attachment unless asked to keep it.
    if (!keepDraft) saved = '';
    return { ok: true };
  } };
  const result = await answer('sendMedia', send.args as never, {} as never, {} as never, native as never);
  expect(result).toMatchObject({ ok: false, queued: 1 });
  app.answer('sentMedia', result);
  app.pass(10);
  expect(app.disk()).toMatchObject([{ text: 'Caption', attachments: gifs.slice(1) }]);
  expect(saved).toBe('New');
});

test('a late photo failure saves its caption without taking the other chat’s draft timer', () => {
  const app = launch();
  app.write({ text: 'Caption', attachments: [a] });
  app.act('post');
  app.act('keepDraftNow');
  app.answer('keptDraft', { ok: true });
  app.set({ openRoom: '!b' });
  app.act('editDraft', 'Just typed');
  app.fail('sentMedia');
  app.pass(10);
  expect(app.read('unsaved')).toBe('!b');
  app.act('editDraft', 'Just typed more');
  app.act('keepDraftNow');
  expect(app.sends.filter(s => s.source === 'saveDraft').map(s => s.args)).toEqual([
    ['!a', 'Caption', ''], ['!b', 'Just typed more', ''],
  ]);
});

test('a late text failure saves its text without taking the other chat’s draft timer', () => {
  const app = sentText('Going');
  app.act('handOffSend');
  app.act('keepDraftNow');
  app.set({ openRoom: '!b' });
  app.act('editDraft', 'Just typed');
  app.fail('sent');
  app.pass(10);
  expect(app.read('unsaved')).toBe('!b');
  app.act('keepDraftNow');
  expect(app.sends.filter(s => s.source === 'saveDraft').map(s => s.args)).toEqual([
    ['!a', 'Going', ''], ['!a', 'Going', ''], ['!b', 'Just typed', ''],
  ]);
});

test('a text that did not go waits under a newer draft, on disk, and says so', () => {
  const app = sentText('Going');
  app.act('handOffSend');
  app.act('editDraft', 'Newer');
  app.fail('sent');
  app.pass(10);
  expect(app.composer().text).toBe('Newer');
  expect(app.disk()).toEqual([{ ...blank('!a'), text: 'Going' }]);
  expect(app.calls.filter(c => c[0] === 'showModal')).toEqual([['showModal', 'send-via-refused']]);
});

test.each(['accepted', 'refused'] as const)('instant text is backed up until %s and preserves newer typing', outcome => {
  const text = 'First line\nSecond line';
  const app = sentText(text, true);
  expect(app.read('instantTextSend')).toBe(true);
  expect(app.composer().text).toBe('');
  expect(app.sends.find(s => s.mutation === 'sent')?.args.at(-1)).toBe(true);
  app.pass(10);
  expect(app.sends.filter(s => s.source === 'saveUnsent').at(-1)?.args[6]).toEqual([{ ...blank('!a'), text }]);

  app.act('editDraft', 'Newer typing');
  if (outcome === 'accepted') app.answer('sent', { ok: true, id: 'native-1', room: '!a' });
  else app.fail('sent');
  app.pass(10);
  const kept = app.disk();
  expect(app.composer().text).toBe('Newer typing');
  expect(app.sends.filter(s => s.source === 'saveDraft').at(-1)?.args).toEqual(['!a', 'Newer typing', '']);
  expect(app.sends.filter(s => s.source === 'saveUnsent').at(-1)?.args[6]).toEqual([]);
  expect(kept).toEqual(outcome === 'accepted' ? [] : [{ ...blank('!a'), text }]);
});

test('a text still going at sign-out never reaches the next account', () => {
  const app = sentText('Private');
  app.act('handOffSend');
  app.act('signOut');
  app.fail('sent');
  app.pass(10);
  expect((app.world.composers as Draft[]).map(c => c.text).join()).toBe('');
  expect([app.read('unsaved'), app.read('unsent')]).toEqual(['', []]);
});

test('two failed sends come back one at a time, oldest first, each to its own chat', () => {
  const app = launch();
  for (const [text, item] of [['First', a], ['Second', b]] as const) {
    app.write({ text, attachments: [item] });
    app.act('post');
    app.write({ text: 'New' });
    app.fail('sentMedia');
    app.pass(10);
    if (text === 'First') app.answer('savedUnsent', { ok: true });
  }
  app.answer('savedUnsent', { ok: true });
  app.set({ openRoom: '!b' });
  app.pass(5000);
  expect(app.composer()).toEqual(blank('!b'));
  app.set({ openRoom: '!a' });
  app.write({ text: '' });
  app.pass(1100);
  expect(app.composer()).toMatchObject({ text: 'First', attachments: [a] });
  app.pass(5000);
  expect(app.disk()).toMatchObject([{ text: 'Second' }]);
  app.write({ text: '', attachments: [] });
  app.pass(1100);
  expect(app.composer()).toMatchObject({ text: 'Second', attachments: [b] });
});

test('in a merged chat it returns only to the member chat it was written in', () => {
  const app = launch([], '!wa');
  const members = [{ id: '!wa', network: 'whatsapp', numberLabel: '' }, { id: '!sig', network: 'signal', numberLabel: '' }];
  app.set({ openMerge: { mergeRooms: members, mergeDefault: '', mergeAlways: false } });
  app.write({ text: 'Our trip', attachments: [a] });
  app.act('post');
  app.write({ text: 'New' });
  app.fail('sentMedia');
  app.pass(10);
  // the other member's empty composer, then back.
  app.set({ openRoom: '!sig' });
  app.pass(5000);
  expect(app.composer()).toEqual(blank('!sig'));
  expect(app.read('unsentHere')).toEqual([]);
  app.set({ openRoom: '!wa' });
  app.write({ text: '' });
  app.pass(1100);
  expect(app.composer()).toMatchObject({ room: '!wa', text: 'Our trip', attachments: [a] });
});

test('after a relaunch it still waits under the chat\'s draft, and a failure before the disk is read is added to it', () => {
  const old = { ...blank('!a'), text: 'Before', attachments: [a] };
  const app = launch([old], '!a', 'New draft');
  app.pass(5000);
  expect(app.composer().text).toBe('New draft');
  app.write({ text: '' });
  app.pass(1100);
  expect(app.composer()).toEqual(old);

  const early = contract({ session: { userId: me }, openRoom: '', unsent: [{ ...old, text: 'Early' }], unsentChanged: true },
    { keptUnsent: { pending: true, value: { owner: '', items: [], edits: [], returned: [] } }, savedUnsent: {} });
  early.set({});
  early.pass(5000);
  expect(early.sends).toEqual([]);
  early.resource('keptUnsent', { value: { owner: me, items: [old], edits: [], returned: [] } });
  early.pass(10);
  expect(early.sends.at(-1)!.args.slice(0, 2)).toMatchObject([me, [{ text: 'Before' }, { text: 'Early' }]]);
});

// the app's folder. `launch` empties what the picker copied, as iOS's launch does.
function disk() {
  const files = new Map<string, unknown>();
  const missing = () => Object.assign(new Error('missing'), { code: 'ENOENT' });
  const fs = {
    mkdir: async () => {},
    readFile: async (p: string) => { if (!files.has(p)) throw missing(); return files.get(p); },
    readdir: async (d: string) => [...files.keys()].filter(p => p.startsWith(`${d}/`)).map(p => p.slice(d.length + 1)),
    copyFile: async (from: string, to: string) => { if (!files.has(from)) throw missing(); files.set(to, files.get(from)); },
    atomicWriteFile: async (p: string, bytes: unknown) => { files.set(p, bytes); },
    rm: async (p: string) => { files.delete(p); },
  };
  const ask = (source: string, ...args: unknown[]) => answer(source as never, args as never, {} as never, { fs } as never, { later: async () => ({}) } as never) as Promise<any>;
  return { files, ask, relaunch: () => { for (const p of [...files.keys()]) if (p.startsWith('app:/tmp/')) files.delete(p); } };
}

test('the files survive a relaunch, a missing one leaves the caption and the others, and old copies go', async () => {
  const { files, ask, relaunch } = disk();
  files.set(a.file.path, 'pixels of a');
  await ask('saveUnsent', me, [{ ...blank('!a'), text: 'Our trip', attachments: [a, b] }], [], [], [], []);
  relaunch();
  const { items } = await ask('loadUnsent', me);
  expect(items).toMatchObject([{ room: '!a', text: 'Our trip', attachments: [{ file: { name: 'a.jpg' }, photo: true }] }]);
  const [{ file }] = items[0].attachments;
  expect(files.get(file.path)).toBe('pixels of a');
  // saved again as it is, then gone to its composer and sent: its copy stays until the queue has it.
  await ask('saveUnsent', me, items, [], [], [], []);
  expect((await ask('loadUnsent', me)).items).toEqual(items);
  await ask('saveUnsent', me, [], [], [], [], [{ file, photo: true }]);
  expect(files.has(file.path)).toBe(true);
  await ask('saveUnsent', me, [], [], [], [], []);
  expect((await ask('loadUnsent', me)).items).toEqual([]);
  expect(files.has(file.path)).toBe(false);
});

test('signing out, or another account, leaves nothing of it', async () => {
  for (const leave of ['signOut', 'other']) {
    const { files, ask } = disk();
    files.set(a.file.path, 'pixels of a');
    await ask('saveUnsent', me, [{ ...blank('!a'), text: 'Our trip', attachments: [a] }], [], [], [], []);
    if (leave === 'signOut') await ask('signOut');
    expect((await ask('loadUnsent', leave === 'signOut' ? me : '@other:example.org')).items).toEqual([]);
    expect([...files.values()].filter(v => v === 'pixels of a')).toHaveLength(1);
  }
});

test('a voice flight in another chat cannot take a refused text with it', () => {
  const app = sentText('First');
  app.act('handOffSend');
  app.set({ openRoom: '!b', flightRoom: '!b', flightVoice: true, flightDraft: '' });
  app.fail('sent');
  app.pass(10);
  expect(app.composer().text).toBe('');
  app.set({ openRoom: '!a' });
  expect(app.composer().text).toBe('First');
});

test('one input that begins with the sent text is kept whole', () => {
  const app = sentText('ok');
  app.set({ flying: true, flightPhase: 1, flightHold: true });
  for (const typed of ['okay', 'ok']) {
    app.act('editDraft', typed);
    expect(app.composer().text).toBe(typed);
    app.act('editDraft', '');
  }
});

test('a refused text waits under an identical new draft', () => {
  const app = sentText('Going');
  app.set({ flying: true, flightPhase: 1 });
  app.act('editDraft', 'Going');
  app.fail('sent');
  app.pass(10);
  expect(app.composer().text).toBe('Going');
  expect(app.disk()).toEqual([{ ...blank('!a'), text: 'Going' }]);
});
