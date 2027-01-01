import { expect, mock, test } from 'bun:test';
import { contract, memoryFs } from './contract-harness.ts';

mock.module('@exact/clipboard', () => ({ ClipboardItem: class {}, write: async () => {} }));
mock.module('@exact/notifications', () => ({
  clearAppBadge: async () => {}, closeNotification: async () => {}, notificationStatus: async () => ({}),
  setAppBadge: async () => {}, showNotification: async () => {},
}));
const { answer } = await import('./app.ts');

const me = '@me:example.org';
type Photo = { file: { path: string; name: string; type: string; size: number; width: number; height: number }; photo: boolean };
type Draft = { room: string; text: string; replyTo: string; replyName: string; replyBody: string; attachments: Photo[] };
const photo = (name: string): Photo => ({ file: { path: `app:/tmp/picked/${name}.jpg`, name: `${name}.jpg`, type: 'image/jpeg', size: 9, width: 3, height: 2 }, photo: true });
const [a, b] = [photo('1-1'), photo('1-2')];

// the phone: the app's folder, and the SDK's store with each chat's draft.
function phone() {
  const { files, fs: folder } = memoryFs<unknown>(), drafts = new Map<string, string>();
  let copies = 0, full = false;
  const room = () => { if (full) throw Object.assign(new Error('full'), { code: 'ENOSPC' }); };
  const fs = {
    ...folder,
    // a missing file is told as missing, also on a full disk.
    copyFile: async (from: string, to: string) => {
      if (files.has(from)) room();
      await folder.copyFile(from, to);
      copies++;
    },
    atomicWriteFile: async (p: string, bytes: unknown) => { room(); await folder.atomicWriteFile(p, bytes); },
  };
  const replies = new Map<string, string>();
  const native = { available: true, later: async ({ op, roomId, text, replyTo }: { replyTo: string; op: string; roomId: string; text: string }) => {
    if (op === 'draft') return { room: roomId, text: drafts.get(roomId) ?? '', replyTo: replies.get(roomId) ?? '', replyName: replies.get(roomId) ? 'Ana' : '', replyBody: replies.get(roomId) ? `Photo ${replies.get(roomId)}` : '' };
    if (op === 'saveDraft') { drafts.set(roomId, text); replies.set(roomId, replyTo); }
    return { ok: true };
  } };
  const ask = (source: string, ...args: unknown[]) => answer(source as never, args as never, {} as never, { fs } as never, native as never) as Promise<any>;
  for (const p of [a, b]) files.set(p.file.path, `pixels of ${p.file.name}`);
  const pixels = () => [...files].filter(([p, v]) => p.startsWith('app:/data/unsent/') && String(v).startsWith('pixels')).map(([, v]) => v);
  return { files, drafts, ask, pixels, copies: () => copies, fill: (on: boolean) => { full = on; } };
}
type Phone = ReturnType<typeof phone>;

// the app from a launch, in a chat. As iOS's launch does, what was picked before is gone.
async function launch(on: Phone, { room = '!a', user = me, picked = false } = {}) {
  if (!picked) for (const p of [...on.files.keys()]) if (p.startsWith('app:/tmp/')) on.files.delete(p);
  const world: Record<string, unknown> = {
    openRoom: room, roomVisit: 'visit', session: { userId: user }, page: { visibilityState: 'visible' }, threadShown: true,
    thread: { messages: [], refusedEdit: { message: '', text: '' } }, recording: 'idle', flying: false, replying: false, replyRoom: '',
    composerFocus: false, holdingSentDraft: false, roomList: { rooms: [] }, reading: false, toEnd: () => {},
    Composer: (...parts: object[]) => Object.assign({}, ...parts),
  };
  const kept = await on.ask('loadUnsent', user);
  const app = contract(world, { keptUnsent: { value: kept }, savedDraft: { value: await on.ask('loadDraft', room, user) }, savedUnsent: {}, sentMedia: {}, sent: {} }, ['returned']);
  app.set({});
  app.pass(10);
  let done = 0;
  // what the app asked to be saved reaches the phone.
  const save = async () => {
    for (; app.sends[done]; done++) {
      const { mutation, source, args } = app.sends[done]!;
      if (source === 'saveDraft') await on.ask(source, ...args);
      if (source !== 'saveUnsent') continue;
      const reply = await on.ask(source, ...args).catch(() => undefined);
      if (reply) app.answer(mutation, reply); else app.fail(mutation);
      app.pass(10);
    }
  };
  const composer = () => app.read('composer') as Draft;
  // Send, which the queue refuses after `queued` of them.
  const refuse = async (queued = 0) => {
    app.act('post');
    app.act('keepDraftNow');
    app.pass(10);
    app.answer('sentMedia', { ok: false, queued });
    app.pass(10);
    app.act('keepDraftNow');
    await save();
  };
  return { ...app, save, composer, refuse };
}
// photos with a caption that did not go, back in the field.
async function returned(on: Phone, queued = 0) {
  const app = await launch(on, { picked: true });
  app.act('attachPhotos', [a, b]);
  app.act('editDraft', 'Our trip');
  await app.refuse(queued);
  expect(app.composer()).toMatchObject({ text: 'Our trip', attachments: [a, b].slice(queued) });
  return app;
}
const names = (d: Draft) => d.attachments.map(p => p.file.name);

test('photos that came back to the field are there with their caption after a restart, once', async () => {
  for (const queued of [0, 1]) {
    const on = phone();
    await returned(on, queued);
    const left = ['1-1.jpg', '1-2.jpg'].slice(queued);
    for (let restarts = 0; restarts < 2; restarts++) {
      const next = await launch(on);
      expect(next.composer()).toMatchObject({ room: '!a', text: 'Our trip' });
      expect(names(next.composer())).toEqual(left);
      expect(next.composer().attachments.map(p => on.files.get(p.file.path))).toEqual(left.map(n => `pixels of ${n}`));
      next.pass(5000);
      expect(next.read('unsentHere')).toEqual([]);
      await next.save();
      // another chat has none of it.
      expect((await launch(on, { room: '!b' })).composer().attachments).toEqual([]);
    }
  }
});

test('photos that waited under a newer draft are kept once they are back in the field', async () => {
  const on = phone();
  const app = await launch(on, { picked: true });
  app.act('attachPhotos', [a]);
  app.act('post');
  app.act('editDraft', 'Newer');
  app.answer('sentMedia', { ok: false, queued: 0 });
  app.pass(10);
  await app.save();
  app.act('editDraft', '');
  app.pass(1100);
  await app.save();
  expect(names(app.composer())).toEqual(['1-1.jpg']);
  expect(names((await launch(on)).composer())).toEqual(['1-1.jpg']);
  expect(on.copies()).toBe(1);
});

test('a photo taken out by hand, or sent, leaves the disk at once, but not before the queue has it', async () => {
  for (const restarted of [false, true]) {
    const on = phone();
    let app = await returned(on);
    if (restarted) app = await launch(on);
    app.act('unpick', app.composer().attachments[0]!.file.path);
    app.pass(10);
    await app.save();
    expect(on.pixels()).toEqual(['pixels of 1-2.jpg']);
    app.act('post');
    app.pass(10);
    await app.save();
    const [going] = app.sends.filter(s => s.source === 'sendMedia').at(-1)!.args[1] as Photo[];
    expect(on.files.get(going!.file.path)).toBe('pixels of 1-2.jpg');
    app.answer('sentMedia', { ok: true, queued: 1 });
    app.pass(10);
    await app.save();
    expect(on.pixels()).toEqual([]);
    expect(names((await launch(on)).composer())).toEqual([]);
  }
});

test('photos refused again after a restart are still kept', async () => {
  const on = phone();
  await returned(on);
  await (await launch(on)).refuse(1);
  const last = await launch(on);
  expect([last.composer().text, names(last.composer())]).toEqual(['Our trip', ['1-2.jpg']]);
  expect(on.pixels()).toEqual(['pixels of 1-2.jpg']);
});

test('each photo is copied once, however often the list is saved', async () => {
  const on = phone();
  const app = await returned(on);
  expect(on.copies()).toBe(2);
  for (const file of [photo('1-3'), photo('1-4')]) {
    on.files.set(file.file.path, `pixels of ${file.file.name}`);
    app.act('attachPhotos', [file]);
    app.pass(10);
    await app.save();
  }
  expect(on.copies()).toBe(4);
  expect(on.pixels()).toHaveLength(4);
  // a restart gives the picker's names again, for other photos.
  const next = await launch(on);
  on.files.set(a.file.path, 'pixels of another');
  next.act('attachPhotos', [a]);
  next.pass(10);
  await next.save();
  expect((await launch(on)).composer().attachments.map(p => on.files.get(p.file.path)).at(-1)).toBe('pixels of another');
});

test('photos of a chat not opened since the restart stay when another chat saves', async () => {
  const on = phone();
  await returned(on);
  const other = await launch(on, { room: '!b', picked: true });
  other.act('attachPhotos', [photo('gone')]);
  await other.refuse();
  expect(names((await launch(on)).composer())).toEqual(['1-1.jpg', '1-2.jpg']);
});

test('a full disk or a missing file keeps the caption and what else there is', async () => {
  const on = phone();
  on.files.delete(a.file.path);
  await returned(on);
  const next = await launch(on);
  expect([next.composer().text, names(next.composer())]).toEqual(['Our trip', ['1-2.jpg']]);

  const packed = phone();
  packed.fill(true);
  const app = await returned(packed);
  expect(names(app.composer())).toEqual(['1-1.jpg', '1-2.jpg']);
  packed.fill(false);
  app.act('unpick', a.file.path);
  app.pass(10);
  await app.save();
  expect(names((await launch(packed)).composer())).toEqual(['1-2.jpg']);
});

test('signing out, or another account, deletes the photos', async () => {
  for (const leave of ['signOut', 'other']) {
    const on = phone();
    const app = await returned(on);
    if (leave === 'signOut') {
      app.act('signOut');
      await on.ask('signOut');
      app.pass(1000);
      await app.save();
      expect(on.pixels()).toEqual([]);
    }
    on.drafts.clear();
    const next = await launch(on, { user: '@other:example.org' });
    expect(next.composer().attachments).toEqual([]);
    expect(on.pixels()).toEqual([]);
  }
});

test('an unreadable list does not take the chat\'s draft', async () => {
  const on = phone();
  on.drafts.set('!a', 'A draft');
  on.files.set('app:/data/unsent/list.json', new TextEncoder().encode('{'));
  expect(await on.ask('loadDraft', '!a', me)).toMatchObject({ text: 'A draft', attachments: [] });
});

test('photos that Send Via could not send are kept as well', async () => {
  const on = phone();
  const app = await launch(on, { picked: true });
  app.act('attachPhotos', [a, b]);
  app.set({ sendViaLabel: 'Signal', sendViaRoom: '!a', sendViaAttachments: [a, b] });
  app.act('finishSendVia', false, 1);
  app.pass(10);
  await app.save();
  expect(names((await launch(on)).composer())).toEqual(['1-2.jpg']);
});

test('kept photos sent again are kept with their caption until the queue has them', async () => {
  for (const restarted of [false, true]) {
    const on = phone();
    let app = await returned(on);
    if (restarted) app = await launch(on);
    app.act('post');
    app.pass(10);
    app.act('keepDraftNow');
    await app.save();
    expect(app.composer()).toMatchObject({ text: '', attachments: [] });
    // the app ends before the queue answers.
    const next = await launch(on);
    next.pass(1100);
    expect([next.composer().text, names(next.composer())]).toEqual(['Our trip', ['1-1.jpg', '1-2.jpg']]);
    expect(on.copies()).toBe(2);
  }
});

test('a pending reply survives a restart once, even under the next draft', async () => {
  for (const newer of ['', 'Next']) {
    const on = phone();
    const app = await launch(on);
    app.set({ composers: [{ ...app.composer(), text: 'First', replyTo: '$one' }], unsaved: '!a',
      flightRoom: '!a', flightDraft: 'First', flightReply: '$one', flightVoice: false, beginSendFlight: () => {},
      viewport: { prefersReducedMotion: true }, shown: 1, flightSerial: 1 });
    app.act('keepDraftNow');
    await app.save();
    app.act('post');
    expect(app.composer().text).toBe('');
    if (newer) app.act('editDraft', newer);
    app.pass(700);
    app.act('keepDraftNow');
    await app.save();
    const next = await launch(on);
    if (newer) {
      expect(next.composer().text).toBe(newer);
      next.act('editDraft', '');
    }
    next.pass(1100);
    expect(next.composer()).toMatchObject({ text: 'First', replyTo: '$one' });
    next.act('editDraft', '');
    next.pass(1100);
    expect(next.composer().text).toBe('');
    app.answer('sent', { ok: true, room: '!a', id: '1' });
    app.pass(10);
    await app.save();
    const accepted = await launch(on);
    accepted.pass(1100);
    expect(accepted.composer().text).toBe(newer);
    expect(accepted.read('unsent')).toEqual([]);
  }
});

test('a fresh photo and its caption stay until the queue accepts them', async () => {
  const on = phone();
  const app = await launch(on, { picked: true });
  app.act('attachPhotos', [a]);
  app.act('editDraft', 'Trip');
  app.act('post');
  app.act('keepDraftNow');
  app.pass(10);
  await app.save();
  const next = (await launch(on)).composer();
  expect([next.text, names(next), on.pixels()]).toEqual(['Trip', ['1-1.jpg'], ['pixels of 1-1.jpg']]);
  app.answer('sentMedia', { ok: true, queued: 1 });
  app.pass(10);
  await app.save();
  expect((await launch(on)).composer()).toMatchObject({ text: '', attachments: [] });
  expect(on.pixels()).toEqual([]);
});

test('a refused text under immediate typing comes back once after restart', async () => {
  const on = phone();
  const app = await launch(on);
  app.set({ flightRoom: '!a', flightDraft: 'First', flightReply: '', flightVoice: false,
    beginSendFlight: () => {}, viewport: { prefersReducedMotion: true }, shown: 1, flightSerial: 1 });
  app.act('editDraft', 'First');
  app.act('post');
  app.pass(10);
  await app.save();
  app.act('editDraft', 'Next');
  app.fail('sent');
  app.pass(10);
  await app.save();
  const next = await launch(on);
  expect(next.composer().text).toBe('Next');
  next.act('editDraft', '');
  next.pass(1100);
  expect(next.composer().text).toBe('First');
  expect(next.read('unsent')).toEqual([]);
});

test('a text refused before it left the field does not return beside what the person made of it', async () => {
  const on = phone();
  const app = await launch(on);
  app.set({ flightRoom: '!a', flightDraft: 'First', flightReply: '', flightVoice: false, flightPhase: 1,
    beginSendFlight: () => {}, viewport: {}, frame: () => ({}), shown: 1, flightSerial: 1 });
  app.act('editDraft', 'First');
  app.act('post');
  app.pass(10);
  await app.save();
  app.fail('sent');
  app.pass(10);
  expect(app.composer().text).toBe('First');
  app.act('editDraft', 'First, corrected');
  app.act('keepDraftNow');
  app.pass(10);
  await app.save();
  const next = await launch(on);
  expect(next.composer().text).toBe('First, corrected');
  expect(next.read('unsent')).toEqual([]);
});

test('what a send left on its way still comes back when the disk is full', async () => {
  const on = phone();
  const app = await launch(on, { picked: true });
  app.act('attachPhotos', [a]);
  app.act('editDraft', 'Trip');
  app.act('post');
  app.pass(10);
  await app.save();
  on.fill(true);
  const next = await launch(on);
  expect([next.composer().text, names(next.composer())]).toEqual(['Trip', ['1-1.jpg']]);
});

test('two accepted texts leave neither draft, including acceptance before animation handoff', async () => {
  const on = phone();
  const app = await launch(on);
  for (const text of ['First', 'Second']) {
    app.set({ flightRoom: '!a', flightDraft: text, flightReply: '', flightVoice: false, flightPhase: 1,
      beginSendFlight: () => {}, viewport: {}, frame: () => ({}), shown: 1, flightSerial: 1 });
    app.act('editDraft', text);
    app.act('post');
    app.pass(10);
    await app.save();
    expect(on.drafts.get('!a')).toBe(text);
    app.answer('sent', { ok: true, room: '!a', id: text });
    app.act('handOffSend');
    app.pass(10);
    await app.save();
    expect(app.composer().text).toBe('');
  }
  const next = await launch(on);
  next.pass(1100);
  expect(next.composer().text).toBe('');
  expect(next.read('unsent')).toEqual([]);
});

test('clearing a recovered text does not bring it back on another launch', async () => {
  const on = phone();
  const app = await launch(on);
  app.set({ flightRoom: '!a', flightDraft: 'First', flightReply: '', flightVoice: false,
    beginSendFlight: () => {}, viewport: { prefersReducedMotion: true }, shown: 1, flightSerial: 1 });
  app.act('editDraft', 'First');
  app.act('post');
  app.pass(10);
  await app.save();
  const next = await launch(on);
  expect(next.composer().text).toBe('First');
  next.act('editDraft', '');
  next.act('keepDraftNow');
  next.pass(10);
  await next.save();
  const last = await launch(on);
  last.pass(1100);
  expect(last.composer().text).toBe('');
});

test('leaving before the backup lands cannot overwrite the only saved copy', async () => {
  const on = phone();
  on.drafts.set('!a', 'First');
  const app = await launch(on);
  app.set({ flightRoom: '!a', flightDraft: 'First', flightReply: '', flightVoice: false,
    beginSendFlight: () => {}, viewport: { prefersReducedMotion: true }, shown: 1, flightSerial: 1 });
  app.act('post');
  app.act('editDraft', 'Next');
  app.act('keepDraftNow');
  await app.save();
  expect(on.drafts.get('!a')).toBe('First');
  app.set({ openRoom: '!b' });
  app.pass(10);
  await app.save();
  expect(on.drafts.get('!a')).toBe('Next');
  expect((await on.ask('loadUnsent', me)).items).toMatchObject([{ room: '!a', text: 'First' }]);
});

for (const phase of [1, 2, 3, 4, 0]) for (const next of ['again', 'new']) {
  test(`append ${next} in phase ${phase} survives acceptance and relaunch`, async () => {
    const on = phone(), app = await launch(on);
    app.set({ flightRoom: '!a', flightDraft: 'again', flightReply: '', flightVoice: false, flightPhase: 1,
      beginSendFlight: () => {}, viewport: {}, frame: () => ({}), shown: 1, flightSerial: 1 });
    app.act('editDraft', 'again');
    app.act('post');
    app.pass(10);
    await app.save();
    expect(on.drafts.get('!a')).toBe('again');
    if (phase !== 1) app.act('handOffSend');
    app.set({ flightPhase: phase });
    app.act('editDraft', app.composer().text + next);
    app.answer('sent', { ok: true, room: '!a', id: 'first' });
    if (phase === 1) app.act('handOffSend');
    app.pass(1100);
    await app.save();
    const reopened = await launch(on);
    expect([app.composer().text, reopened.composer().text]).toEqual([next, next]);
  });
}

// Send, and the app ends before the queue answers.
async function ended(on: Phone, replyTo: string, files: Photo[]) {
  const app = await launch(on, { picked: true });
  app.act('attachPhotos', files);
  app.set({ composers: [{ ...app.composer(), replyTo, replyName: 'Ana', replyBody: `Photo ${replyTo}` }] });
  app.act('post');
  app.pass(10);
  await app.save();
  return app;
}

test('a captionless photo reply keeps its target over a restart, on its way or given back', async () => {
  for (const refused of [false, true]) {
    const on = phone();
    const app = await ended(on, '$a', [a]);
    if (refused) {
      app.answer('sentMedia', { ok: false, queued: 0 });
      app.pass(10);
      await app.save();
    }
    for (let restarts = 0; restarts < 2; restarts++) {
      const next = await launch(on);
      expect(next.composer()).toMatchObject({ text: '', replyTo: '$a', replyName: 'Ana', replyBody: 'Photo $a' });
      expect(names(next.composer())).toEqual(['1-1.jpg']);
      await next.save();
    }
  }
});

test('one captionless photo reply does not take the other one\'s target', async () => {
  const on = phone();
  await ended(on, '$a', [a]);
  // a second one's draft is in the store: the Mac keeps an empty reply.
  await on.ask('saveDraft', '!a', '', '$b');
  const next = await launch(on);
  expect(next.composer()).toMatchObject({ replyTo: '$b', attachments: [] });
  expect(next.read('unsentHere')).toMatchObject([{ text: '', replyTo: '$a', attachments: [{ file: { name: '1-1.jpg' } }] }]);
});

test('a reply cancelled on photos given back stays cancelled after a restart', async () => {
  const on = phone();
  const app = await ended(on, '$a', [a]);
  app.answer('sentMedia', { ok: false, queued: 0 });
  app.pass(10);
  await app.save();
  app.act('cancelReply');
  // the draft's timer, which the harness does not run.
  app.act('keepDraftNow');
  app.pass(1000);
  await app.save();
  expect((await launch(on)).composer()).toMatchObject({ replyTo: '', attachments: [{ file: { name: '1-1.jpg' } }] });
});

test('closing a focused reply keeps its text and target in that room', async () => {
  const on = phone();
  const app = await launch(on);
  app.set({
    replying: true, replyVisit: 'visit',
    composers: [{ ...app.composer(), text: 'Sounds good', replyTo: '$a', replyName: 'Ana', replyBody: 'See you there?' }],
    unsaved: '!a',
  });

  app.act('closeReply');
  expect(app.read('replyVisit')).toBe('');
  expect(app.composer()).toMatchObject({ text: 'Sounds good', replyTo: '$a', replyName: 'Ana', replyBody: 'See you there?' });
  app.act('keepDraftNow');
  await app.save();

  expect((await launch(on, { room: '!b' })).composer()).toMatchObject({ text: '', replyTo: '' });
  const reopened = await launch(on);
  expect(reopened.composer()).toMatchObject({ text: 'Sounds good', replyTo: '$a' });
  reopened.act('cancelReply');
  reopened.act('keepDraftNow');
  await reopened.save();
  expect((await launch(on)).composer()).toMatchObject({ text: 'Sounds good', replyTo: '' });
});

test('showing the original keeps a focused reply draft', async () => {
  const app = await launch(phone());
  app.set({
    replying: true, replyVisit: 'visit',
    composers: [{ ...app.composer(), text: 'Draft', replyTo: '$a' }],
  });
  app.act('revealOriginal', '$a');
  expect(app.read('jumpEvent')).toBe('$a');
  expect(app.read('replyVisit')).toBe('');
  expect(app.composer()).toMatchObject({ text: 'Draft', replyTo: '$a' });
});
