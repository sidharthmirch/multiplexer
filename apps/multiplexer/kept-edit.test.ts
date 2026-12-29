import { expect, mock, test } from 'bun:test';
import { contract, memoryFs } from './contract-harness.ts';

mock.module('@exact/clipboard', () => ({ ClipboardItem: class {}, write: async () => {} }));
mock.module('@exact/notifications', () => ({
  clearAppBadge: async () => {}, closeNotification: async () => {}, notificationStatus: async () => ({}),
  setAppBadge: async () => {}, showNotification: async () => {},
}));
const { answer } = await import('./app.ts');

const me = '@me:example.org';
type Row = { id: string; event: string; editText: string; isDeleted?: boolean };
const row = (n: number, editText: string, more: { event?: string } & Record<string, unknown> = {}): Row => {
  const event = more.event ?? `$${n}`;
  return { id: event || `row${n}`, presentationId: `row${n}`, event, editText, isDeleted: false, editUntil: 0, state: 'sent', transaction: '', ...more } as Row;
};
const noEdit = { message: '', text: '' };
const blank = (room: string, text = '') => ({ room, text, replyTo: '', replyName: '', replyBody: '', attachments: [] as unknown[] });
const thread = (messages: Row[], more: object = {}) => ({ messages, refusedEdit: noEdit, settling: false, atEnd: true, cached: false, ...more });

// the app's folder.
function disk() {
  const { files, fs } = memoryFs<Uint8Array>();
  const ask = (source: string, ...args: unknown[]) => answer(source as never, args as never, {} as never, { fs } as never, { later: async () => ({}) } as never) as Promise<any>;
  return { files, ask };
}

// the app from a launch, with what `store` holds; `save` lets each list the app asked for reach the disk.
async function launch(store = disk(), { room = '!a', messages = [row(1, 'Original')], draft = '', user = me }: { room?: string; messages?: Row[]; draft?: string; user?: string } = {}) {
  const world: Record<string, unknown> = {
    openRoom: room, openNetwork: 'matrix', roomVisit: 'visit', session: { userId: user }, page: { visibilityState: 'visible' }, threadShown: true, thread: thread(messages),
    recording: 'idle', flying: false, replying: false, replyRoom: '', composerFocus: false, holdingSentDraft: false, shown: 1, roomList: { rooms: [] },
    composers: ['!a', '!b'].map(r => blank(r, r === room ? draft : '')), savedDraft: blank(''), reading: false,
    Composer: (...parts: object[]) => Object.assign({}, ...parts), KeptEdit: (parts: object) => parts,
  };
  const app = contract(world, { keptUnsent: { value: await store.ask('loadUnsent', user) }, savedUnsent: {}, editFound: {}, withdrawnEdit: {} }, ['editing']);
  app.set({});
  app.pass(10);
  let saved = 0;
  const save = async () => {
    for (let s = app.sends.filter(x => x.mutation === 'savedUnsent'); s[saved]; s = app.sends.filter(x => x.mutation === 'savedUnsent')) {
      app.answer('savedUnsent', await store.ask('saveUnsent', ...s[saved++]!.args));
      app.pass(10);
    }
  };
  const field = () => [app.read('editing'), app.read('editOld'), app.read('editText')];
  const alerts = () => app.calls.filter(c => c[0] === 'showModal').map(c => c[1]);
  const type = (id: string, text: string) => {
    app.set({ held: id });
    app.act('startEdit');
    app.act('editDraft', text);
  };
  return { ...app, world, store, save, field, alerts, type };
}
type App = Awaited<ReturnType<typeof launch>>;
const composerText = (app: App) => (app.read('composer') as { text: string }).text;

test('an unfinished edit comes back after a restart, on its message, beside the chat\'s draft', async () => {
  const app = await launch(undefined, { draft: 'A draft' });
  app.type('row1', '**Changed**');
  app.pass(300);
  app.act('editDraft', '**Changed** more');
  app.pass(300);
  // as a draft: only once typing stops.
  expect(app.sends.filter(s => s.mutation === 'savedUnsent')).toEqual([]);
  app.pass(700);
  await app.save();
  // the rows get new ids at each launch.
  const next = await launch(app.store, { messages: [row(7, 'Other'), { ...row(8, 'Original'), event: '$1' }], draft: 'A draft' });
  expect(next.field()).toEqual(['$1', 'Original', '**Changed** more']);
  expect(next.sends.some(s => s.mutation === 'editFound')).toBe(false);
  expect(next.alerts()).toEqual([]);
  next.act('dropEdit');
  expect(composerText(next)).toBe('A draft');
});

test('going to the background keeps the edit at once', async () => {
  const app = await launch();
  app.type('row1', 'Changed');
  app.set({ page: { visibilityState: 'hidden' } });
  app.pass(10);
  await app.save();
  expect((await launch(app.store)).field()).toEqual(['$1', 'Original', 'Changed']);
});

test('sending, cancelling or discarding the edit takes it off the disk at once', async () => {
  for (const end of ['post', 'dropEdit', 'discardEdit', 'undo']) {
    const app = await launch();
    app.type('row1', 'Changed');
    app.pass(700);
    await app.save();
    if (end === 'undo') { app.act('editDraft', 'Original'); app.pass(700); } else app.act(end);
    if (end === 'post') app.answer('edited', { ok: true });
    app.pass(10);
    await app.save();
    expect((await app.store.ask('loadUnsent', me)).edits).toEqual([]);
    expect(app.sends.filter(s => s.mutation === 'edited')).toHaveLength(end === 'post' ? 1 : 0);
    expect((await launch(app.store)).field()).toEqual(['', '', '']);
  }
});

test('a notification, a link, another tab or Mark as Unread leaves the edit waiting in its own chat', async () => {
  for (const leave of ['follow', 'markUnreadOpen', 'openChat', 'switchMerged']) {
    const app = await launch();
    app.type('row1', 'Changed');
    app.act(leave, '!b');
    app.set({ openRoom: '!b', thread: thread([row(2, 'Second')]) });
    app.pass(10);
    expect(app.field()).toEqual(['', '', '']);


    app.type('row2', 'Second, changed');
    app.pass(700);
    await app.save();
    for (const [room, message, back] of [['!a', row(1, 'Original'), ['$1', 'Original', 'Changed']], ['!b', row(2, 'Second'), ['$2', 'Second', 'Second, changed']]] as const)
      expect((await launch(app.store, { room, messages: [message] })).field()).toEqual([...back]);
  }
});

test('a message deleted meanwhile gives the text back to the field and says so', async () => {
  for (const when of ['before', 'after']) {
    for (const draft of ['', 'A draft']) {
      const app = await launch();
      app.type('row1', 'Changed');
      app.pass(700);
      await app.save();
      const next = await launch(app.store, { messages: [row(1, when === 'before' ? '' : 'Original', { isDeleted: when === 'before' })], draft });
      if (when === 'after') {
        expect(next.field()[0]).toBe('$1');
        next.set({ thread: thread([row(1, '', { isDeleted: true })]) });
      }
      next.pass(2000);
      expect(next.field()[0]).toBe('');
      expect(next.alerts()).toEqual(['edit-overtaken']);
      expect(next.read('sendViaProblem')).toContain('deleted');
      expect(composerText(next)).toBe(draft || 'Changed');
      if (draft) { next.act('editDraft', ''); next.pass(2000); expect(composerText(next)).toBe('Changed'); }
      await next.save();
      await confirm(next);
      expect(await next.store.ask('loadUnsent', me)).toMatchObject({ edits: [], items: [] });
    }
  }
});

test('a message edited on another device meanwhile says so once, and keeps the text', async () => {
  const app = await launch();
  app.type('row1', 'Mine');
  app.pass(700);
  await app.save();
  const next = await launch(app.store);
  next.set({ thread: thread([row(1, 'Theirs')]) });
  next.pass(1000);
  expect(next.field()).toEqual(['$1', 'Theirs', 'Mine']);
  expect(next.alerts()).toEqual(['edit-overtaken']);
  expect(next.read('sendViaProblem')).toContain('changed');
  await next.save();
  const again = await launch(app.store, { messages: [row(1, 'Theirs')] });
  again.pass(1000);
  expect([again.field(), again.alerts()]).toEqual([['$1', 'Theirs', 'Mine'], []]);
});

test('an older message is loaded first; one that cannot be found gives the text back', async () => {
  for (const id of ['row1', '']) {
    const app = await launch();
    app.type('row1', 'Changed');
    app.pass(700);
    await app.save();
    const next = await launch(app.store, { messages: [row(9, 'Newest')] });
    expect(next.sends.filter(s => s.source === 'findMessage').map(s => s.args)).toEqual([['!a', '$1', 'matrix', '']]);
    expect(next.field()[0]).toBe('');
    next.answer('editFound', { room: '!a', messages: id ? [row(1, 'Original')] : [] });
    next.pass(2000);
    expect(next.field()).toEqual(id ? ['$1', 'Original', 'Changed'] : ['', '', '']);
    expect([composerText(next), next.alerts()]).toEqual(id ? ['', []] : ['Changed', ['edit-overtaken']]);
    expect(next.sends.filter(s => s.source === 'findMessage')).toHaveLength(1);
  }
});

test('an edit the server refused is told first and comes back once', async () => {
  const refused = { refusedEdit: { message: '$1', text: 'Refused' } };
  const app = await launch();
  app.set({ thread: thread([row(1, 'Refused')], refused) });
  app.pass(400);
  expect([app.field(), app.alerts()]).toEqual([['$1', '', 'Refused'], ['edit-refused']]);
  app.act('editDraft', 'Refused, fixed');
  app.pass(700);
  await app.save();
  // the app ends under the alert.
  const next = await launch(app.store, { messages: [] });
  next.set({ thread: thread([row(1, 'Refused')], refused) });
  next.pass(1000);
  expect([next.alerts(), next.field()[0]]).toEqual([['edit-refused'], '']);
  next.act('closeRefusedEdit');
  next.answer('withdrawnEdit', { ok: true });
  next.set({ thread: thread([row(1, 'Original')]) });
  next.pass(1000);
  expect(next.field()).toEqual(['$1', 'Original', 'Refused, fixed']);
  expect(next.alerts()).toEqual(['edit-refused']);
});

test('signing out, or another account, leaves nothing of the edit', async () => {
  for (const leave of ['signOut', 'other']) {
    const app = await launch();
    app.type('row1', 'Private');
    app.pass(700);
    await app.save();
    if (leave === 'signOut') {
      app.act('signOut');
      await app.store.ask('signOut');
      app.pass(1000);
      await app.save();
      expect([app.field()[0], app.read('edits')]).toEqual(['', []]);
      expect([...app.store.files]).toEqual([]);
    }
    const next = await launch(app.store, { user: '@other:example.org' });
    expect(next.field()).toEqual(['', '', '']);
    expect(next.read('edits')).toEqual([]);
  }
});

test('a list from before edits were kept still loads', async () => {
  const store = disk();
  store.files.set('app:/data/unsent/list.json', new TextEncoder().encode(JSON.stringify({ owner: me, items: [blank('!a', 'Waits')] })));
  expect(await store.ask('loadUnsent', me)).toMatchObject({ items: [{ text: 'Waits' }], edits: [] });
});

test('an answer that comes once another chat is open does not end that chat\'s edit', async () => {
  const app = await launch();
  app.type('row1', 'In a');
  app.act('follow', '!b');
  app.set({ openRoom: '!b', roomVisit: 'other', thread: thread([row(2, 'Second')]) });
  app.type('row2', 'In b');
  app.pass(700);
  await app.save();
  const next = await launch(app.store, { messages: [row(9, 'Newest')] });
  next.act('follow', '!b');
  next.set({ openRoom: '!b', roomVisit: 'other', thread: thread([row(9, 'Newest')], { settling: true }) });
  next.answer('editFound', { room: '!a', messages: [] });
  next.pass(1000);
  expect(next.alerts()).toEqual([]);
  expect((next.read('edits') as { text: string }[]).map(e => e.text)).toEqual(['In a', 'In b']);
});

test('an edit is kept for its message also once the chat no longer shows it', async () => {
  const app = await launch();
  app.type('row1', 'Changed');
  app.pass(700);
  app.set({ thread: thread([row(9, 'Newest')]) });
  app.act('editDraft', 'Changed more');
  app.pass(700);
  await app.save();
  expect((await app.store.ask('loadUnsent', me)).edits).toEqual([{ room: '!a', message: '$1', local: '$1', transaction: '', old: 'Original', text: 'Changed more' }]);
});

test('a message still being sent gets its edit back by the event it gets meanwhile', async () => {
  const app = await launch(undefined, { messages: [row(1, 'Original', { event: '' })] });
  app.type('row1', 'Changed');
  app.pass(700);
  app.set({ thread: thread([row(1, 'Original')]) });
  app.pass(700);
  await app.save();
  expect((await launch(app.store)).field()).toEqual(['$1', 'Original', 'Changed']);
});

test('an edit stays kept until the send queue has it', async () => {
  const saving = async () => {
    const app = await launch();
    app.type('row1', 'Changed');
    app.pass(700);
    app.act('post');
    app.pass(10);
    await app.save();
    expect(app.field()[0]).toBe('');
    return app;
  };
  // the app ends before the queue answers.
  expect((await launch((await saving()).store)).field()).toEqual(['$1', 'Original', 'Changed']);

  // the queue has it, and the app ends before the list says so.
  const queued = await launch((await saving()).store, { messages: [row(1, 'Changed')] });
  await queued.save();
  expect([queued.field()[0], queued.alerts(), (await queued.store.ask('loadUnsent', me)).edits]).toEqual(['', [], []]);

  const accepted = await saving();
  accepted.answer('edited', { ok: true });
  accepted.pass(10);
  await accepted.save();
  expect((await accepted.store.ask('loadUnsent', me)).edits).toEqual([]);
});

test('an edit the queue refuses while another chat is open waits in its own chat', async () => {
  const app = await launch();
  app.type('row1', 'Changed');
  app.act('post');
  app.act('follow', { name: 'room', params: ['!b'] });
  app.set({ openRoom: '!b', roomVisit: 'other', thread: thread([row(2, 'Second')]) });
  app.fail('edited');
  app.pass(10);
  expect([app.alerts(), app.field()[0]]).toEqual([['edit-refused'], '']);
  app.act('closeRefusedEdit');
  app.act('follow', { name: 'room', params: ['!a'] });
  app.set({ openRoom: '!a', roomVisit: 'again', thread: thread([row(1, 'Original')]) });
  app.pass(10);
  expect(app.field()).toEqual(['$1', 'Original', 'Changed']);
});

test('an edit that comes back waits while a person types in the field', async () => {
  const app = await launch();
  app.type('row1', 'Changed');
  app.pass(700);
  await app.save();
  // the message is still being looked for.
  const next = await launch(app.store, { messages: [row(9, 'Newest')] });
  next.act('composerFocused');
  next.act('editDraft', 'Hel');
  next.answer('editFound', { room: '!a', messages: [row(1, 'Original')] });
  next.pass(1000);
  next.act('editDraft', 'Hello');
  expect([next.field()[0], composerText(next)]).toEqual(['', 'Hello']);
  next.act('composerBlurred');
  next.pass(10);
  expect(next.field()).toEqual(['$1', 'Original', 'Changed']);
  next.act('dropEdit');
  expect(composerText(next)).toBe('Hello');
});

test('an edit whose message cannot be looked for now, as offline, stays kept', async () => {
  const app = await launch();
  app.type('row1', 'Changed');
  app.pass(700);
  await app.save();
  const next = await launch(app.store, { messages: [row(9, 'Newest')] });
  const { source, args } = next.sends.find(s => s.mutation === 'editFound')!;
  const offline = { later: async () => { throw new Error('offline'); } };
  await (answer(source as never, args as never, {} as never, {} as never, offline as never) as Promise<unknown>)
    .then(found => next.answer('editFound', found), () => next.fail('editFound'));
  next.pass(2000);
  await next.save();
  expect([next.alerts(), composerText(next)]).toEqual([[], '']);
  expect(next.sends.filter(s => s.mutation === 'editFound')).toHaveLength(1);
  // the next visit looks again.
  expect((await launch(app.store)).field()).toEqual(['$1', 'Original', 'Changed']);
});

test('saving the same correction on a second message keeps the first unfinished edit', async () => {
  const app = await launch(undefined, { messages: [row(1, 'Original'), row(2, 'Original')] });
  app.act('composerFocused');
  app.type('row1', 'Changed');
  app.pass(700);
  app.type('row2', 'Changed');
  app.act('post');
  app.answer('edited', { ok: true });
  app.pass(10);
  await app.save();
  expect((await app.store.ask('loadUnsent', me)).edits.map((e: { message: string }) => e.message)).toEqual(['$1']);
});

test('restoring and saving an edit outside the page leaves a search jump alone', async () => {
  const app = await launch();
  app.type('row1', 'Mine');
  app.pass(700);
  await app.save();
  const next = await launch(app.store, { messages: [row(9, 'Newest')] });
  const request = next.sends.find(s => s.mutation === 'editFound')!;
  const ops: string[] = [];
  const native = { later: async ({ op }: { op: string }) => {
    ops.push(op);
    return thread([row(1, 'Theirs', { id: '$1', body: 'Theirs', senderName: 'Me', isOwn: true, time: 1,
      readers: [], file: {}, audio: {}, video: {}, reply: {}, reactions: [] })]);
  } };
  const found = await answer(request.source as never, request.args as never, {} as never, {} as never, native as never);
  expect(ops).toEqual(['editTarget']);
  const search = thread([row(6, 'Search result')], { atEnd: false });
  next.set({ thread: search });
  next.answer('editFound', found);
  next.pass(20);
  expect(next.field()).toEqual(['$1', 'Theirs', 'Mine']);
  expect(next.alerts()).toEqual(['edit-overtaken']);
  expect(next.read('thread')).toEqual(search);
  next.act('post');
  expect(next.sends.find(s => s.mutation === 'edited')?.args).toEqual(['!a', '$1', 'Mine']);
});

test('a stalled lookup expires for this visit and a late answer cannot replace a new visit', async () => {
  const app = await launch();
  app.type('row1', 'Mine');
  app.pass(700);
  await app.save();
  const next = await launch(app.store, { messages: [row(9, 'Newest')] });
  next.pass(16000);
  next.answer('editFound', { room: '!a', messages: [row(1, 'Original')] });
  next.pass(20);
  expect(next.field()[0]).toBe('');
  expect(next.sends.filter(s => s.mutation === 'editFound')).toHaveLength(1);
  next.set({ roomVisit: 'again', thread: thread([row(6, 'Saved place')], { atEnd: false }) });
  next.pass(20);
  expect(next.sends.filter(s => s.mutation === 'editFound')).toHaveLength(2);
  next.answer('editFound', { room: '!a', messages: [row(1, '', { isDeleted: true })] });
  next.pass(2000);
  expect(composerText(next)).toBe('Mine');
  expect(next.read('sendViaProblem')).toContain('deleted');
});

test('leaving a merged room or signing out forgets an in-flight edit lookup', async () => {
  const app = await launch();
  app.type('row1', 'Mine');
  app.pass(700);
  await app.save();
  for (const leave of ['switchMerged', 'signOut']) {
    const next = await launch(app.store, { messages: [row(9, 'Newest')] });
    next.act(leave, '!b');
    next.answer('editFound', { room: '!a', messages: [row(1, 'Original')] });
    next.pass(20);
    expect(next.read('editFound')).toBeUndefined();
    expect(next.field()[0]).toBe('');
  }
});

test('a restored edit saves to its event once the chat has dropped the row it came back on', async () => {
  const app = await launch();
  app.type('row1', 'Changed');
  app.pass(700);
  await app.save();
  const next = await launch(app.store, { messages: [row(12, 'Original', { event: '$1' })] });
  // the sync brings a gap: the chat starts over from its newest messages.
  next.set({ thread: thread([row(428, 'Newest')]) });
  next.pass(1000);
  next.act('post');
  expect(next.sends.filter(s => s.mutation === 'edited').map(s => s.args)).toEqual([['!a', '$1', 'Changed']]);
  next.fail('edited');
  next.pass(10);
  next.act('closeRefusedEdit');
  expect(next.field().slice(1)).toEqual(['Original', 'Changed']);
  next.act('post');
  expect(next.sends.filter(s => s.mutation === 'edited').map(s => s.args[1])).toEqual(['$1', '$1']);
});

test('an edit begun on the chat\'s kept copy goes to its own message once the live chat is here', async () => {
  const mine = { isEditable: true, isOwn: true };
  const live = thread([row(12, 'Another of mine', { ...mine, event: '$other' }), row(30, 'Original', { ...mine, event: '$1' })]);
  const app = await launch(undefined, { messages: [row(12, 'Original', { ...mine, event: '$1' })] });
  app.set({ thread: { ...app.world.thread as object, cached: true } });
  app.type('$1', 'Changed');
  app.set({ thread: live });
  app.pass(1000);
  expect([app.field().slice(1), app.alerts()]).toEqual([['Original', 'Changed'], []]);
  app.act('post');
  expect(app.sends.filter(s => s.mutation === 'edited').map(s => s.args)).toEqual([['!a', '$1', 'Changed']]);
});

test('an edit begun before its message was sent saves to the event it has by then', async () => {
  for (const [event, target] of [['', 'row1'], ['$1', '$1']]) {
    const app = await launch(undefined, { messages: [row(1, 'Original', { event: '' })] });
    app.type('row1', 'Changed');
    app.set({ held: 'row1', thread: thread([row(1, 'Original', { event })]) });
    // its open menu still means it.
    expect(app.read('heldMessage')).toMatchObject({ event });
    app.act('post');
    expect(app.sends.filter(s => s.mutation === 'edited').map(s => s.args)).toEqual([['!a', target, 'Changed']]);
  }
});

test('editing a second unsent message keeps the first one\'s unfinished edit', async () => {
  const pending = () => [row(1, 'One', { event: '' }), row(2, 'Two', { event: '' }), row(3, 'Three')];
  const kept = (app: App) => (app.read('edits') as { local: string; text: string }[]).map(e => [e.local, e.text]);
  const app = await launch(undefined, { messages: pending() });
  app.type('row1', 'One, changed');
  app.pass(700);
  app.type('row2', 'Two, changed');
  app.pass(700);
  app.type('$3', 'Three, changed');
  app.pass(700);
  expect(kept(app)).toEqual([['row1', 'One, changed'], ['row2', 'Two, changed'], ['row3', 'Three, changed']]);
  // cancelling one, or typing it back as it was, takes only that one.
  app.act('dropEdit');
  app.type('row2', 'Two');
  app.pass(700);
  expect(kept(app)).toEqual([['row1', 'One, changed']]);
  app.act('dropEdit');
  // the first comes back on its own message, also once that has its event, and leaves one entry.
  app.pass(10);
  expect(app.field()).toEqual(['row1', 'One', 'One, changed']);
  app.set({ thread: thread([row(1, 'One'), ...pending().slice(1)]) });
  app.act('editDraft', 'One, changed more');
  app.pass(700);
  await app.save();
  expect((await app.store.ask('loadUnsent', me)).edits).toEqual([{ room: '!a', message: '$1', local: 'row1', transaction: '', old: 'One', text: 'One, changed more' }]);
});

// an unsent message: `send-…` in the launch that sent it, and the sdk's transaction after a restart.
const unsent = (n: number, text: string, id: string, transaction: string, more: Record<string, unknown> = {}) =>
  row(n, text, { event: '', id, presentationId: id, transaction, state: 'sending', ...more });
const relaunched = (n: number, text: string, transaction: string) => unsent(n, text, transaction, transaction);
const keptTexts = (app: App) => (app.read('edits') as { text: string }[]).map(e => e.text);
const edited = (app: App) => app.sends.filter(s => s.mutation === 'edited').map(s => s.args);
async function editedUnsent(messages = [unsent(1, 'alpha', 'send-1-1', 'txn-a')], id = 'send-1-1') {
  const app = await launch(undefined, { messages });
  app.type(id, 'alpha DRAFTA');
  app.pass(700);
  await app.save();
  return app;
}
// the chat has no such message, so its event-less lookup answers nothing.
const missing = (app: App) => { app.answer('editFound', { room: '!a', messages: [] }); app.pass(2000); };

test('an unsent message\'s edit comes back on it after a restart, offline too, and saves to it', async () => {
  const next = await launch((await editedUnsent()).store, { messages: [relaunched(5, 'alpha', 'txn-a')] });
  next.pass(2000);
  expect(next.sends.some(s => s.mutation === 'editFound')).toBe(false);
  expect([next.field(), next.alerts(), composerText(next)]).toEqual([['txn-a', 'alpha', 'alpha DRAFTA'], [], '']);
  next.act('editDraft', 'alpha DRAFTA more');
  next.pass(700);
  expect(keptTexts(next)).toEqual(['alpha DRAFTA more']);
  next.act('post');
  expect(edited(next)).toEqual([['!a', 'txn-a', 'alpha DRAFTA more']]);
});

test('of two identical unsent texts only the edited one gets the edit back, also when its send id is used again', async () => {
  const app = await editedUnsent([unsent(1, 'alpha', 'send-1-1', 'txn-a'), unsent(2, 'alpha', 'send-1-2', 'txn-b')], 'send-1-2');
  // a send in the same minute of the next launch takes the same send id.
  const next = await launch(app.store, { messages: [relaunched(5, 'alpha', 'txn-a'), relaunched(6, 'alpha', 'txn-b'), unsent(7, 'alpha', 'send-1-2', 'txn-c')] });
  next.pass(2000);
  expect(next.field()).toEqual(['txn-b', 'alpha', 'alpha DRAFTA']);

  const gone = await launch(app.store, { messages: [relaunched(5, 'alpha', 'txn-a'), unsent(7, 'alpha', 'send-1-2', 'txn-c')] });
  gone.pass(20);
  missing(gone);
  expect([gone.field()[0], edited(gone)]).toEqual(['', []]);
  expect(gone.alerts()).toEqual(['edit-overtaken']);
});

test('an unsent message sent before the restart, or during it, keeps its edit on its event', async () => {
  // it got its event while the edit was open.
  const app = await editedUnsent();
  app.set({ thread: thread([row(1, 'alpha', { presentationId: 'send-1-1', transaction: 'txn-a' })]) });
  app.pass(700);
  await app.save();
  const next = await launch(app.store, { messages: [row(5, 'alpha', { event: '$1', id: '$1' })] });
  next.pass(2000);
  expect(next.field()).toEqual(['$1', 'alpha', 'alpha DRAFTA']);

  // it was sent after the restart, before the edit came back: the chat still names it by its transaction.
  const sent = await launch((await editedUnsent()).store, { messages: [row(5, 'alpha', { event: '$1', id: '$1', presentationId: 'txn-a', transaction: 'txn-a' })] });
  sent.pass(2000);
  expect(sent.field()).toEqual(['$1', 'alpha', 'alpha DRAFTA']);
  sent.pass(700);
  expect(keptTexts(sent)).toEqual(['alpha DRAFTA']);
});

test('a draft beside a restored unsent edit stays, and cancelling the edit leaves only it', async () => {
  const app = await editedUnsent();
  const next = await launch(app.store, { messages: [relaunched(5, 'alpha', 'txn-a')], draft: 'A draft' });
  next.pass(2000);
  expect(next.field()).toEqual(['txn-a', 'alpha', 'alpha DRAFTA']);
  next.act('dropEdit');
  next.pass(2000);
  expect([next.field()[0], composerText(next), keptTexts(next), edited(next), next.alerts()]).toEqual(['', 'A draft', [], [], []]);
  await next.save();
  expect((await launch(app.store, { messages: [relaunched(5, 'alpha', 'txn-a')] })).field()).toEqual(['', '', '']);
});

test('an unsent message that is gone after a restart is told truthfully, and nothing is sent', async () => {
  for (const draft of ['', 'A draft']) {
    const app = await editedUnsent();
    const next = await launch(app.store, { messages: [row(9, 'Newest')], draft });
    missing(next);
    const told = next.read('sendViaProblem') as string;
    expect(next.alerts()).toEqual(['edit-overtaken']);
    expect(told).toContain('new message');
    // what the alert says is where the text is.
    if (draft) {
      expect([composerText(next), told.includes('comes back'), told.includes('is in the message field')]).toEqual([draft, true, false]);
      next.act('editDraft', '');
      next.pass(2000);
    } else expect([composerText(next), told.includes('comes back'), told.includes('is in the message field')]).toEqual(['alpha DRAFTA', false, true]);
    await confirm(next);
    expect([composerText(next), edited(next), next.sends.filter(s => s.mutation === 'sent'), keptTexts(next)]).toEqual(['alpha DRAFTA', [], [], []]);
  }
});

test('an unsent message\'s edit kept before transactions were kept still loads', async () => {
  const store = disk();
  store.files.set('app:/data/unsent/list.json', new TextEncoder().encode(JSON.stringify({ owner: me, items: [], edits: [{ room: '!a', message: '$1', local: 'row1', old: 'Original', text: 'Changed' }] })));
  expect((await store.ask('loadUnsent', me)).edits[0].transaction).toBe('');
  expect((await launch(store)).field()).toEqual(['$1', 'Original', 'Changed']);
});

// the native lookup, as MatrixCore answers it: by event, else by transaction among all the live chat's rows.
async function looked(app: App, live: Row[]) {
  const request = app.sends.filter(s => s.mutation === 'editFound').at(-1)!;
  const native = { later: async ({ eventId, transaction }: { eventId: string; transaction?: string }) => thread(live
    .filter(m => eventId ? m.event === eventId : !!transaction && (m as { transaction?: string }).transaction === transaction)
    .map(m => ({ ...m, body: m.editText, senderName: 'Me', isOwn: true, time: 1, readers: [], file: {}, audio: {}, video: {}, reply: {}, reactions: [] }))) };
  app.answer('editFound', await answer(request.source as never, request.args as never, {} as never, {} as never, native as never));
  app.pass(2000);
}
const lookups = (app: App) => app.sends.filter(s => s.mutation === 'editFound').length;
const confirm = async (app: App) => { app.answer('handedDraft', { ok: true }); app.pass(20); await app.save(); };

test('the oldest of more than twenty queued messages gets its edit back, and two missing edits are each told in the same visit', async () => {
  const queued = Array.from({ length: 25 }, (_, i) => relaunched(100 + i, `queued ${i}`, `txn-${i}`));
  const app = await launch(undefined, { messages: [unsent(1, 'queued 0', 'send-1-1', 'txn-0')] });
  app.type('send-1-1', 'oldest, changed');
  app.pass(700);
  await app.save();
  const next = await launch(app.store, { messages: queued.slice(-20) });
  await looked(next, queued);
  expect([next.field(), next.alerts()]).toEqual([['txn-0', 'queued 0', 'oldest, changed'], []]);
  next.act('post');
  expect(edited(next)).toEqual([['!a', 'txn-0', 'oldest, changed']]);

  const store = disk();
  store.files.set('app:/data/unsent/list.json', new TextEncoder().encode(JSON.stringify({ owner: me, items: [], edits: [
    { room: '!a', message: '', local: 'send-1-1', transaction: 'gone-1', old: 'one', text: 'first lost' },
    { room: '!a', message: '', local: 'send-1-2', transaction: 'gone-2', old: 'two', text: 'second lost' },
  ] })));
  const gone = await launch(store, { messages: queued.slice(-20) });
  await looked(gone, queued);
  expect(lookups(gone)).toBe(2);
  await looked(gone, queued);
  expect(gone.alerts()).toEqual(['edit-overtaken', 'edit-overtaken']);
  expect([composerText(gone), edited(gone), lookups(gone)]).toEqual(['first lost', [], 2]);
  // the second waits for the field.
  await confirm(gone);
  gone.act('editDraft', '');
  gone.pass(2000);
  expect(composerText(gone)).toBe('second lost');
  await confirm(gone);
  expect((await store.ask('loadUnsent', me)).edits).toEqual([]);
});

test('an edit kept without a transaction never takes a newer message that reuses its send id', async () => {
  const store = disk();
  store.files.set('app:/data/unsent/list.json', new TextEncoder().encode(JSON.stringify({ owner: me, items: [], edits: [
    { room: '!a', message: '', local: 'send-1-1', old: 'alpha', text: 'alpha DRAFTA' }] })));
  const newer = [unsent(7, 'alpha', 'send-1-1', 'txn-c')];
  const next = await launch(store, { messages: newer });
  next.pass(2000);
  expect([next.field()[0], lookups(next)]).toEqual(['', 1]);
  // editing the newer message leaves the old record alone.
  next.type('send-1-1', 'newer, changed');
  next.pass(700);
  expect(keptTexts(next).sort()).toEqual(['alpha DRAFTA', 'newer, changed']);
  next.act('dropEdit');
  next.set({ roomVisit: 'again' });
  next.pass(20);
  await looked(next, newer);
  expect([next.alerts(), composerText(next), edited(next)]).toEqual([['edit-overtaken'], 'alpha DRAFTA', []]);
});

test('a recovered text stays kept until the chat\'s draft has it', async () => {
  for (const draft of ['', 'A draft']) {
    const app = await editedUnsent();
    const next = await launch(app.store, { messages: [row(9, 'Newest')], draft });
    await looked(next, []);
    await next.save();
    const kept = async () => (await next.store.ask('loadUnsent', me)).edits.map((e: { text: string }) => e.text);
    expect(await kept()).toEqual(['alpha DRAFTA']);
    if (draft) { next.act('editDraft', ''); next.pass(2000); await next.save(); expect(await kept()).toEqual(['alpha DRAFTA']); }
    expect(composerText(next)).toBe('alpha DRAFTA');
    // the draft is refused, and the app ends: the text is offered again.
    next.fail('handedDraft');
    next.pass(20);
    await next.save();
    const again = await launch(app.store, { messages: [row(9, 'Newest')] });
    await looked(again, []);
    expect([composerText(again), again.alerts(), edited(again)]).toEqual(['alpha DRAFTA', ['edit-overtaken'], []]);
    await confirm(again);
    expect((await again.store.ask('loadUnsent', me)).edits).toEqual([]);
  }
});

test('a recovered text survives a draft save that is refused or never answers', async () => {
  for (const end of ['refused', 'interrupted']) {
    const app = await editedUnsent();
    // the recovery alert has run, and the list reached the disk before the chat's draft did.
    const next = await launch(app.store, { messages: [row(9, 'Newest')] });
    await looked(next, []);
    await next.save();
    if (end === 'refused') { if (next.sends.some(s => s.mutation === 'handedDraft')) next.fail('handedDraft'); next.fail('keptDraft'); next.pass(2000); await next.save(); }
    // the next launch has an empty draft.
    const again = await launch(app.store, { messages: [row(9, 'Newest')] });
    if (again.sends.some(s => s.mutation === 'editFound')) await looked(again, []);
    again.pass(2000);
    expect([end, composerText(again)]).toEqual([end, 'alpha DRAFTA']);
  }
});

test('once the draft has a lost edit\'s text, the same edit can be kept and come back again', async () => {
  const app = await launch();
  app.type('row1', 'Changed');
  app.pass(700);
  await app.save();
  const next = await launch(app.store, { messages: [row(9, 'Newest')] });
  next.answer('editFound', { room: '!a', messages: [] });
  next.pass(2000);
  expect([composerText(next), next.alerts()]).toEqual(['Changed', ['edit-overtaken']]);
  await confirm(next);
  expect([next.read('edits'), next.read('lost')]).toEqual([[], []]);
  // the message turns up after all, and gets the very same edit.
  next.act('editDraft', '');
  next.set({ thread: thread([row(1, 'Original')]) });
  next.type('row1', 'Changed');
  next.act('composerBlurred');
  next.act('follow', { name: 'room', params: ['!b'] });
  next.set({ openRoom: '!b', roomVisit: 'other', thread: thread([row(2, 'Second')]) });
  next.pass(10);
  expect(next.field()).toEqual(['', '', '']);
  next.act('follow', { name: 'room', params: ['!a'] });
  next.set({ openRoom: '!a', roomVisit: 'again', thread: thread([row(1, 'Original')]) });
  next.pass(10);
  expect(next.field()).toEqual(['$1', 'Original', 'Changed']);
});
