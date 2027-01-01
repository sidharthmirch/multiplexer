import { expect, mock, test } from 'bun:test';
import { attr, content, contract, draw, paths, view } from './contract-harness.ts';
import { sendViaChoices, type SendViaTab } from './send-via.ts';

mock.module('@exact/clipboard', () => ({ ClipboardItem: class {}, write: async () => {} }));
mock.module('@exact/notifications', () => ({
  clearAppBadge: async () => {}, closeNotification: async () => {}, notificationStatus: async () => ({}),
  setAppBadge: async () => {}, showNotification: async () => {},
}));
const { answer } = await import('./app.ts');

const appContract = await Bun.file(new URL('./app.contract', import.meta.url)).text();

const wa = { id: '!wa', network: 'whatsapp', numberLabel: '' };
const sig = { id: '!sig', network: 'signal', numberLabel: '' };
const holdMenu = (laterInfo: { room: string; can: boolean }, composer: object, more: object = {}) => contract({
  openRoom: '!wa', openMerge: { id: 'merge:pair', mergeRooms: [wa, sig] }, composerReady: true, editing: '', holdingSentDraft: false,
  sendViaList: { room: '!wa', choices: sendViaChoices([wa, sig], '!wa') }, laterInfo, composer, ...more,
});
// what the hold-Send menu draws: its buttons' labels, with a rule where it has one.
function menuItems(app: ReturnType<typeof contract>) {
  const sent: unknown[][] = [];
  const menu = view('app.contract', 'column id="send-later-menu"');
  const nodes = draw(menu, app.eval);
  const items = nodes.flatMap(({ node, locals }) => node.code === 'hr' ? ['—']
    : node.code.startsWith('text ') ? [app.eval(content(node), locals) as string] : []);
  for (const { node, locals } of nodes) if (node.code.startsWith('button press=sendVia('))
    app.eval(attr(node, 'press')!, { ...locals, sendVia: (...args: unknown[]) => sent.push(args) });
  return { items, sent };
}

test('sendViaChoices excludes active openRoom, prefers numberLabel over networkName, and preserves order', () => {
  const tabs: SendViaTab[] = [
    { id: '!wa1', network: 'whatsapp', numberLabel: 'Personal' },
    { id: '!wa2', network: 'whatsapp', numberLabel: 'Work' },
    { id: '!sig', network: 'signal', numberLabel: '   ' },
    { id: '!tg', network: 'telegram', numberLabel: '' },
    { id: '!ig', network: 'instagram', numberLabel: '' },
    { id: '!fb', network: 'messenger', numberLabel: '' },
    { id: '!dc', network: 'discord', numberLabel: '' },
    { id: '!li', network: 'linkedin', numberLabel: '' },
    { id: '!mx', network: 'matrix', numberLabel: '' },
    { id: '!sk', network: 'slack', numberLabel: '' },
    { id: '!constructor', network: 'constructor', numberLabel: '' },
  ];
  expect(sendViaChoices(tabs, '!wa1')).toEqual([
    { id: '!wa2', network: 'whatsapp', label: 'Work' },
    { id: '!sig', network: 'signal', label: 'Signal' },
    { id: '!tg', network: 'telegram', label: 'Telegram' },
    { id: '!ig', network: 'instagram', label: 'Instagram' },
    { id: '!fb', network: 'messenger', label: 'Messenger' },
    { id: '!dc', network: 'discord', label: 'Discord' },
    { id: '!li', network: 'linkedin', label: 'LinkedIn' },
    { id: '!mx', network: 'matrix', label: 'Matrix' },
    { id: '!sk', network: 'slack', label: 'slack' },
    { id: '!constructor', network: 'constructor', label: 'constructor' },
  ]);
  expect(sendViaChoices([], '!wa1')).toEqual([]);
  expect(sendViaChoices([tabs[0]!], '!wa1')).toEqual([]);
  expect(sendViaChoices(tabs, '')).toEqual([]);
  expect(sendViaChoices(tabs, '!missing')).toEqual([]);
});

test('sendViaChoices disambiguates collisions across networks, within a network, and against active/numbered tabs', () => {
  const crossNetwork: SendViaTab[] = [
    { id: '!wa', network: 'whatsapp', numberLabel: 'Work' },
    { id: '!sig', network: 'signal', numberLabel: 'Work' },
  ];
  expect(sendViaChoices(crossNetwork, '!wa')).toEqual([
    { id: '!sig', network: 'signal', label: 'Work (Signal)' },
  ]);

  const unnamedSameNetwork: SendViaTab[] = [
    { id: '!wa1', network: 'whatsapp', numberLabel: '' },
    { id: '!wa2', network: 'whatsapp', numberLabel: '' },
    { id: '!sig', network: 'signal', numberLabel: '' },
  ];
  expect(sendViaChoices(unnamedSameNetwork, '!wa1')).toEqual([
    { id: '!wa2', network: 'whatsapp', label: 'WhatsApp 2' },
    { id: '!sig', network: 'signal', label: 'Signal' },
  ]);
  expect(sendViaChoices(unnamedSameNetwork, '!sig')).toEqual([
    { id: '!wa1', network: 'whatsapp', label: 'WhatsApp 1' },
    { id: '!wa2', network: 'whatsapp', label: 'WhatsApp 2' },
  ]);

  const mixedCollision: SendViaTab[] = [
    { id: '!wa1', network: 'whatsapp', numberLabel: 'Work' },
    { id: '!wa2', network: 'whatsapp', numberLabel: 'Work' },
    { id: '!sig', network: 'signal', numberLabel: 'Work' },
  ];
  expect(sendViaChoices(mixedCollision, '!sig')).toEqual([
    { id: '!wa1', network: 'whatsapp', label: 'Work (WhatsApp) 1' },
    { id: '!wa2', network: 'whatsapp', label: 'Work (WhatsApp) 2' },
  ]);

  const ordinalConflict: SendViaTab[] = [
    { id: '!a', network: 'whatsapp', numberLabel: 'Work' },
    { id: '!b', network: 'whatsapp', numberLabel: 'Work' },
    { id: '!c', network: 'whatsapp', numberLabel: 'Work 1' },
  ];
  expect(sendViaChoices(ordinalConflict, '!a').map((c) => c.label)).toEqual(['Work 3', 'Work 1']);

  const duplicatedIds: SendViaTab[] = [
    { id: '!wa', network: 'whatsapp', numberLabel: '' },
    { id: '!sig', network: 'signal', numberLabel: '' },
    { id: '!sig', network: 'signal', numberLabel: '' },
  ];
  expect(sendViaChoices(duplicatedIds, '!wa')).toEqual([
    { id: '!sig', network: 'signal', label: 'Signal' },
  ]);
});

test('loadSendViaChoices source returns choices keyed to openRoom', async () => {
  const tabs: SendViaTab[] = [
    { id: '!wa', network: 'whatsapp', numberLabel: '' },
    { id: '!sig', network: 'signal', numberLabel: 'Private' },
  ];
  const result = await answer('loadSendViaChoices', ['!wa', tabs], {} as never, {} as never, undefined);
  expect(result).toEqual({
    room: '!wa',
    choices: [{ id: '!sig', network: 'signal', label: 'Private' }],
  });
});

test('hold-Send menu opens in merged chats independently of canLater and hides Send via for replies/edits', () => {
  const opener = view('app.contract', 'view position="absolute" right=0 bottom=0 contextmenu=holdSend');
  const menuFor = (app: ReturnType<typeof contract>) => app.eval(attr(opener, 'contextPopover')!);
  const draft = (text: string, replyTo = '', attachments: unknown[] = []) => ({ text, replyTo, attachments });
  const later = ['Tomorrow, 9:00 AM', 'Custom Time…'];

  for (const [canSchedule, text, attachments] of [
    [false, 'Hi', []],
    [true, '', [{ path: 'a.jpg' }]],
    [false, 'Caption', [{ path: 'a.jpg' }]],
  ] as const) {
    const app = holdMenu({ room: '!wa', can: canSchedule }, draft(text, '', [...attachments]));
    expect([app.read('canLater'), app.read('canSendVia'), menuFor(app)]).toEqual([false, true, 'send-later-menu']);
    expect(menuItems(app)).toEqual({ items: ['Send via Signal'], sent: [['!sig', 'Signal']] });
  }

  // Merged chat with unencrypted text: both sections offered, with a rule between them.
  const both = holdMenu({ room: '!wa', can: true }, draft('Hi'));
  expect(menuItems(both).items.filter(i => i !== 'Monday, 9:00 AM')).toEqual([...later, '—', 'Send via Signal']);

  // Replying pins to openRoom: Send Later stays available, Send via is hidden.
  const replying = holdMenu({ room: '!wa', can: true }, draft('Hi', '$evt-wa'));
  expect(menuItems(replying).items.filter(i => i !== 'Monday, 9:00 AM')).toEqual(later);
  expect(menuFor(replying)).toBe('send-later-menu');

  // Editing pins to openRoom: neither Send Later nor Send via is offered.
  const editing = holdMenu({ room: '!wa', can: true }, draft('Hi'), { editing: 'msg-1' });
  expect([menuItems(editing).items, menuFor(editing)]).toEqual([[], '']);

  // Non-merged chat keeps Send Later gating unchanged.
  const plain = (can: boolean) => holdMenu({ room: '!wa', can }, draft('Hi'), { openMerge: undefined, sendViaList: { room: '!wa', choices: [] } });
  expect([menuItems(plain(false)).items, menuFor(plain(false))]).toEqual([[], '']);
  expect(menuItems(plain(true)).items.filter(i => i !== 'Monday, 9:00 AM')).toEqual(later);
  expect(menuFor(plain(true))).toBe('send-later-menu');
  for (const app of [both, replying, editing, plain(false), plain(true)]) {
    const before = app.calls.length;
    app.act('holdSend');
    expect(app.calls.slice(before).filter(c => c[0] === 'haptic')).toEqual(menuFor(app) ? [['haptic', 'impact-light']] : []);
  }
});

type Draft = { room: string; text: string; replyTo: string; attachments: unknown[] };
const blank = (room: string): Draft => ({ room, text: '', replyTo: '', attachments: [] });

function sendFixture(attachments: unknown[] = []) {
  const draft: Draft = { room: '!wa', text: '  Draft text  ', replyTo: '', attachments };
  const otherDraft: Draft = { ...draft, room: '!sig', text: 'Other tab', attachments: [] };
  // what the test decides; the contract's actions read and write it, and derive the rest.
  const scope = {
    openRoom: '!wa', openMerge: { id: 'merge:pair', mergeRooms: [wa, sig] },
    get sendViaList() { return { room: this.openRoom, choices: sendViaChoices([wa, sig], this.openRoom) }; },
    laterInfo: { room: '!wa', can: false },
    nav: 'room:!wa', roomVisit: 'visit-1', mediaVisit: '',
    composers: [draft, otherDraft], composer: draft, composerReady: true, composerFocus: false,
    replying: false, replyRoom: '', replyVia: undefined as { id?: string; label: string } | undefined,
    editing: '', editText: '', editOld: '', editedEvent: '', edits: [] as unknown[], otherEdits: [] as unknown[],
    editRows: [] as unknown[], savingEdit: undefined,
    unsaved: '', tooLarge: '', showingSentText: false, flightSerial: 4, shown: 1000,
    session: { userId: '@me:example.org' },
    sendingText: blank(''), sendingMedia: blank(''),
    unsent: [] as unknown[], returned: [] as Draft[], unsentChanged: false,
    sendViaEdited: false, sendViaRoom: '', sendViaText: '', sendViaAttachments: [] as unknown[], sendViaLabel: '',
    sendViaToast: '', sendViaToastSerial: 0, sendViaProblem: '', sendViaBusy: false,
    savedDraft: { room: '', text: '', replyTo: '', attachments: [] } as Draft,
    sentVia: undefined as { ok: boolean } | undefined,
    sentViaMedia: undefined as { ok: boolean; queued?: number } | undefined,
    sentMedia: undefined as { ok: boolean; queued?: number } | undefined,
    viewport: { prefersReducedMotion: true },
    keepDraftNow: () => {},
    beginSendFlight: (): void => { throw new Error('sendVia must not start openRoom flight'); },
  };
  const app = contract(scope);
  const action = (name: string) => (...args: unknown[]) => app.act(name, ...args);
  const sends = (source: string) => app.sends.filter(s => s.source === source).map(s => s.args);
  const modals = () => app.calls.filter(c => c[0] === 'showModal').map(c => c[1]);
  return { app, scope, action, draft, otherDraft, modals,
    get sentMessages() { return sends('sendMessage'); }, get sentMediaCalls() { return sends('sendMedia'); },
    get edits() { return sends('editMessage'); } };
}

const file = { file: { path: 'app:/tmp/picked/photo.jpg', name: 'photo.jpg', type: 'image/jpeg', size: 10, width: 0, height: 0 }, photo: false };

test.each(['refuses', 'throws'] as const)('Send Via retries only unsent attachments when native %s', async (failure) => {
  const unsent = { ...file, file: { ...file.file, path: 'app:/tmp/picked/second.jpg' } };
  const last = { ...file, file: { ...file.file, path: 'app:/tmp/picked/last.jpg' } };
  const fixture = sendFixture([file, unsent, last]);
  const { scope, action, draft, otherDraft } = fixture;
  const nativeCalls: { path: string; caption: string }[] = [];
  const native = { later: async (request: { path: string; caption: string }) => {
    nativeCalls.push(request);
    if (nativeCalls.length === 2) {
      if (failure === 'throws') throw new Error('native queue unavailable');
      return { ok: false };
    }
    return { ok: true };
  } } as never;
  const send = (index: number) => answer('sendMedia', fixture.sentMediaCalls[index] as never, {} as never, {} as never, native);

  action('sendVia')('!sig', 'Private');
  scope.sentViaMedia = await send(0) as { ok: boolean; queued: number };
  action('afterSendViaMedia')();
  const remainder = { ...draft, attachments: [unsent, last] };
  expect(scope.composers).toEqual([otherDraft, remainder]);
  expect(scope.sendViaToast).toBe('');
  expect(scope.sendViaProblem).toContain('Couldn’t send via Private.');

  scope.composer = remainder;
  action('sendVia')('!sig', 'Private');
  scope.sentViaMedia = await send(1) as { ok: boolean; queued: number };
  expect(scope.sentViaMedia).toEqual({ ok: true, queued: 2 });
  action('afterSendViaMedia')();
  expect(nativeCalls.map(({ path, caption }) => [path, caption])).toEqual([
    [file.file.path, ''], [unsent.file.path, ''], [unsent.file.path, ''], [last.file.path, 'Draft text'],
  ]);
  expect(scope.composers).toEqual([otherDraft, { ...draft, text: '', attachments: [] }]);
});

test('partial Send Via preserves edited drafts and unsent occurrences of the same file after switching tabs', () => {
  const removed = { ...file, file: { ...file.file, path: 'app:/tmp/picked/removed.jpg' } };
  const added = { ...file, file: { ...file.file, path: 'app:/tmp/picked/added.jpg' } };
  const { scope, action, draft, otherDraft } = sendFixture([removed, file, file]);
  action('sendVia')('!sig', 'Private');
  const edited = { ...draft, text: 'Updated caption', attachments: [file, file, added] };
  scope.composers = [edited, otherDraft];
  scope.openRoom = '!sig';
  scope.composer = otherDraft;
  scope.sentViaMedia = { ok: false, queued: 2 };
  action('afterSendViaMedia')();
  expect(scope.composers).toEqual([otherDraft, { ...edited, attachments: [file, added] }]);
});

test.each(['text', 'media'] as const)('successful Send Via clears its source and confirms the chosen label for %s', (kind) => {
  const media = kind === 'media';
  const attachments = media ? [file] : [];
  const fixture = sendFixture(attachments);
  const { scope, action, draft, otherDraft } = fixture;
  action('sendVia')('!sig', 'Private');
  expect(fixture.sentMessages).toEqual(media ? [] : [['!sig', 'Draft text', '', 'send-1000-5', '@me:example.org', 1000, true, 'merge:pair', false]]);
  expect(fixture.sentMediaCalls).toEqual(media ? [['!sig', attachments, 'Draft text', '', true, 'merge:pair', false]] : []);
  expect(scope.composers).toEqual([draft, otherDraft]);
  expect(scope.sendViaToast).toBe('');

  // Exact compares record and list values structurally.
  scope.composer = structuredClone(draft);
  scope.sentVia = scope.sentViaMedia = { ok: true };
  action(media ? 'afterSendViaMedia' : 'afterSendViaText')();
  expect(scope.composers).toEqual([otherDraft, { ...draft, text: '', attachments: [] }]);
  expect(scope).toMatchObject({ nav: 'room:!wa', openRoom: '!wa', mediaVisit: '', unsaved: '!wa', sendViaToast: 'Sent via Private' });
});

test('the Send Via confirmation shows in the chat bar and clears itself after 2 seconds', () => {
  const app = contract({ sendViaToast: 'Sent via Private', sendViaToastSerial: 1 }, {}, ['sendViaToast']);
  app.set({});
  app.pass(1999);
  expect(app.read('sendViaToast')).toBe('Sent via Private');
  app.pass(1);
  expect(app.read('sendViaToast')).toBe('');

  const toast = view('chat.contract', 'component SendViaToast');
  const shown = (sendViaToast: string) => draw(paths(toast, code => code === 'view')[0]!.at(-1)!, app.eval, { sendViaToast })
    .filter(d => d.node.code.startsWith('text ')).map(d => [app.eval(content(d.node), { sendViaToast }), attr(d.node, 'role')]);
  expect(shown('Sent via Private')).toEqual([['Sent via Private', '"status"']]);
  expect(shown('')).toEqual([]);
  // layout wiring the harness cannot run: the chat hands its toast to the bar, which hangs it below itself in both layouts.
  const chat = view('app.contract', 'ChatBar(sendViaToast=sendViaToast,');
  expect(attr(chat, 'sendViaToast')).toBe('sendViaToast');
  const bar = view('chat.contract', 'component ChatBar');
  expect(paths(bar, code => code === 'SendViaToast(sendViaToast=sendViaToast)')).toHaveLength(2);
  expect(attr(paths(toast, code => code.startsWith('row '))[0]!.at(-1)!, 'top')).toBe('"100%"');
});

test.each(['text', 'attachments', 'reply'] as const)('successful Send Via preserves the composer after a change to %s', (changed) => {
  const { scope, action, draft, otherDraft } = sendFixture([file]);
  action('sendVia')('!sig', 'Signal');
  const next = { ...draft };
  if (changed === 'text') next.text = 'New caption';
  if (changed === 'attachments') next.attachments = [{ ...file, file: { ...file.file, path: 'replacement.jpg' } }];
  if (changed === 'reply') next.replyTo = '$reply';
  scope.composers = [next, otherDraft];
  scope.composer = next;
  scope.sentViaMedia = { ok: true };
  action('afterSendViaMedia')();
  expect(scope.composers).toEqual([next, otherDraft]);
  expect(scope.unsaved).toBe('');
  expect(scope.sendViaToast).toBe('Sent via Signal');
});

test.each(['text', 'media'] as const)('successful Send Via clears the sent %s after a tab switch', (kind) => {
  const fixture = sendFixture(kind === 'media' ? [file] : []);
  const { scope, action, draft, otherDraft } = fixture;
  action('sendVia')('!sig', 'Signal');
  Object.assign(scope, { openRoom: '!sig', roomVisit: 'visit-2', composer: otherDraft });
  action('editDraft')('Typed on the other tab');
  scope.sentVia = scope.sentViaMedia = { ok: true };
  action(kind === 'media' ? 'afterSendViaMedia' : 'afterSendViaText')();
  expect(scope.composers).toContainEqual({ ...draft, text: '', attachments: [] });
  expect(scope.composers).toContainEqual({ ...otherDraft, text: 'Typed on the other tab' });
  expect(fixture.app.sends.filter(s => s.source === 'saveDraft').map(s => s.args)).toEqual([['!wa', '', '']]);
});

test('Send Via clears a kept draft that was never edited, after a tab switch', () => {
  const { scope, action, draft, otherDraft } = sendFixture();
  // only the store holds it: the composer shows what loadDraft answered.
  scope.composers = [otherDraft];
  scope.savedDraft = draft;
  action('sendVia')('!sig', 'Signal');
  Object.assign(scope, { openRoom: '!sig', composer: otherDraft, savedDraft: otherDraft });
  scope.sentVia = { ok: true };
  action('afterSendViaText')();
  expect(scope.composers).toContainEqual({ ...draft, text: '' });
});

test('Send Via leaves a draft edited back to its original text intact', () => {
  const { scope, action, draft } = sendFixture();
  action('sendVia')('!sig', 'Signal');
  action('editDraft')('New draft');
  scope.composer = scope.composers.find(c => c.room === scope.openRoom)!;
  action('editDraft')(draft.text);
  scope.composer = scope.composers.find(c => c.room === scope.openRoom)!;
  scope.sentVia = { ok: true };
  action('afterSendViaText')();
  expect(scope.composers).toContainEqual(draft);
  expect(scope.sendViaToast).toBe('Sent via Signal');
});

test.each(['afterSendViaText', 'afterSendViaMedia', 'failSendVia'])('a refusal through %s keeps draft and shows the error', (result) => {
  const fixture = sendFixture(result === 'afterSendViaText' ? [] : [file]);
  const { scope, action, draft, otherDraft } = fixture;
  action('sendVia')('!sig', 'Private');
  scope.sentVia = scope.sentViaMedia = { ok: false };
  action(result)();
  expect(scope.composers).toEqual([draft, otherDraft]);
  expect(scope.unsaved).toBe('');
  expect(scope.sendViaToast).toBe('');
  expect(scope.sendViaProblem).toContain('Couldn’t send via Private.');
  expect(fixture.modals()).toEqual(['send-via-refused']);
});

test('an outcome with no Send Via in flight changes nothing', () => {
  const { scope, action, draft, otherDraft, modals } = sendFixture([file]);
  action('failSendVia')();
  expect([scope.composers, scope.sendViaProblem, modals()]).toEqual([[draft, otherDraft], '', []]);
});

test.each([['sentVia', []], ['sentViaMedia', [{ path: 'a.jpg' }]]] as const)('a rejected %s request reports the refusal by itself', (mutation, attachments) => {
  const app = contract({
    sendViaLabel: 'Private', sendViaRoom: '!wa', sendViaBusy: false, sendViaAttachments: [...attachments], sendViaProblem: '',
    composers: [], savedDraft: { room: '!wa', text: 'Hi', replyTo: '', attachments: [] },
  });
  app.resource(mutation, { failed: true });
  app.pass(1);
  expect(app.read('sendViaProblem')).toContain('Couldn’t send via Private.');
  expect(app.calls).toContainEqual(['showModal', 'send-via-refused']);
});

test('Send Via rejects stale targets, replies, edits and another in-flight Send Via; default Send uses the visible tab', () => {
  const fixture = sendFixture();
  const { scope, action, draft } = fixture;
  const sendVia = action('sendVia');
  sendVia('!wa', 'WhatsApp');
  sendVia('!other', 'Other');
  scope.composer = { ...draft, replyTo: '$evt-wa' };
  sendVia('!sig', 'Private');
  scope.composer = draft;
  scope.editing = 'msg-1';
  sendVia('!sig', 'Private');
  scope.editing = '';
  scope.sendViaBusy = true;
  sendVia('!sig', 'Private');
  expect(fixture.sentMessages).toEqual([]);
  expect(fixture.sentMediaCalls).toEqual([]);

  scope.editing = 'msg-1';
  scope.editText = 'Updated';
  scope.editOld = 'Original';
  const post = action('post');
  post();
  expect(fixture.edits).toEqual([['!wa', 'msg-1', 'Updated']]);

  scope.composer = { ...draft, replyTo: '$evt-wa' };
  scope.replying = true;
  scope.beginSendFlight = () => {};
  post();
  expect(fixture.sentMessages).toEqual([['!wa', 'Draft text', '$evt-wa', 'send-1000-5', '@me:example.org', 1000, true, 'merge:pair', false]]);

  scope.composer = { ...draft, attachments: [file] };
  post();
  expect(fixture.sentMediaCalls).toEqual([['!wa', [file], 'Draft text', '', true, 'merge:pair', true]]);
});

test('send sources carry the destination draft flag into native calls and report media refusal', async () => {
  const calls: unknown[] = [];
  const native = { later: async (request: { op: string }) => {
    calls.push(request);
    return { ok: request.op === 'send', id: 'event' };
  } } as never;
  await expect(answer('sendMessage', ['!sig', 'hi', '', 'presentation', '@me', 0, true], {} as never, {} as never, native))
    .resolves.toEqual({ ok: true, id: 'event', room: '!sig', echoUntil: 0 });
  await expect(answer('sendMedia', ['!sig', [file, file], 'caption', '', true], {} as never, {} as never, native))
    .resolves.toEqual({ ok: false, queued: 0 });
  expect(calls).toMatchObject([
    { op: 'send', roomId: '!sig', keepDraft: true },
    { op: 'sendMedia', roomId: '!sig', keepDraft: true },
  ]);
});

test('Always Reply blocks fallback while loading and warns only for a missing loaded choice', () => {
  // only a merged chat that always replies elsewhere has a reply room; every case below sets it by hand.
  const replyRoom = (openMerge: object | undefined) => contract({ openRoom: '!wa', openMerge }).read('replyRoom');
  expect(replyRoom({ mergeAlways: true, mergeDefault: '!sig' })).toBe('!sig');
  for (const none of [{ mergeAlways: false, mergeDefault: '!sig' }, { mergeAlways: true, mergeDefault: '!wa' },
    { mergeAlways: true, mergeDefault: '' }, undefined]) expect(replyRoom(none)).toBe('');
  const warning = view('app.contract', 'if replyRoom != "" and replyVia == none');
  expect(content(warning.children[0]!)).toBe('"Default network unavailable. Switch tabs or change Always Reply in Edit Merge."');
  expect(attr(warning.children[0]!, 'role')).toBe('"status"');
  expect(attr(warning.children[0]!, 'testId')).toBe('"always-reply-unavailable"');
  const fixture = sendFixture();
  const { scope, action, draft, otherDraft } = fixture;
  const visible = (changes: Record<string, unknown>, sendViaList: object) =>
    fixture.app.eval(warning.code.slice(3), { ...changes, sendViaList });
  const loaded = { room: scope.openRoom };
  expect(visible({}, loaded)).toBe(false);
  scope.replyRoom = '!sig';
  const post = action('post');
  for (const room of ['!previous', scope.openRoom]) {
    expect(visible({}, { room })).toBe(room === scope.openRoom);
    post();
    expect(fixture.sentMessages).toEqual([]);
    expect(fixture.sentMediaCalls).toEqual([]);
    expect(scope.composers).toEqual([draft, otherDraft]);
  }
  expect(visible({ editing: 'msg' }, loaded)).toBe(false);
  expect(visible({ composer: { ...draft, replyTo: 'msg' } }, loaded)).toBe(false);
  scope.replyVia = { label: 'Signal' };
  expect(visible({}, loaded)).toBe(false);
  scope.sendViaBusy = true;
  post();
  expect(fixture.sentMessages).toEqual([]);
  scope.sendViaBusy = false;
  post();
  expect(fixture.sentMessages).toEqual([['!sig', 'Draft text', '', 'send-1000-5', '@me:example.org', 1000, true, 'merge:pair', true]]);
  scope.sentVia = { ok: true };
  action('afterSendViaText')();
  expect(scope.composers).toEqual([otherDraft, { ...draft, text: '' }]);
});

test('a toggle-only merge edit leaves the stored default alone until a tab is chosen', async () => {
  const derived = view('merge.contract', 'derive cannotSave').code.replace('derive cannotSave = ', '');
  const cannotSave = (defaultChanged: boolean, defaultRoom: string, chats: object[], saving: boolean, always: boolean, alwaysInitial: boolean) =>
    contract().eval(derived, { defaultChanged, defaultRoom, chats, saving, always, alwaysInitial });
  const chats = [{ id: '!open' }];
  expect(cannotSave(false, '!open', chats, false, false, false)).toBe(true);
  expect(cannotSave(false, '!open', chats, false, true, true)).toBe(true);
  expect(cannotSave(false, '', chats, false, true, false)).toBe(false);
  expect(cannotSave(false, '!gone', chats, false, false, true)).toBe(false);
  expect(cannotSave(true, '!gone', chats, false, true, false)).toBe(true);
  expect(cannotSave(true, '!open', chats, false, false, false)).toBe(false);
  expect(cannotSave(false, '', chats, true, true, false)).toBe(true);
  const calls: unknown[] = [];
  const native = { later: async (request: unknown) => { calls.push(request); return { ok: true, id: 'm' }; } } as never;
  const scope = { mergeEditing: 'm', mergeDefault: '!open', mergeDefaultInitial: '!open', mergeDefaultChanged: false, mergeAlways: false };
  const app = contract(scope);
  const save = async () => {
    app.act('saveMergeEdit');
    const { source, args } = app.sends.at(-1)!;
    expect(source).toBe('editMerge');
    await answer(source as 'editMerge', args as never, {} as never, {} as never, native);
  };
  app.act('toggleMergeAlways', true);
  await save();
  app.act('chooseMergeDefault', '!sig');
  await save();
  app.act('chooseMergeDefault', '!open');
  expect(scope.mergeDefaultChanged).toBe(false);
  // A departed default leaves the open tab displayed as a fallback.
  scope.mergeDefaultInitial = '';
  app.act('chooseMergeDefault', '!open');
  expect(scope.mergeDefaultChanged).toBe(true);
  await save();
  expect(calls).toEqual([
    { op: 'editMerge', id: 'm', defaultRoom: null, always: true },
    { op: 'editMerge', id: 'm', defaultRoom: '!sig', always: true },
    { op: 'editMerge', id: 'm', defaultRoom: '!open', always: true },
  ]);
});

test('a forward to a merged chat goes to the room its own Send uses, shown by that room\'s network', () => {
  const room = (id: string, network: string, more = {}) =>
    ({ id, name: id, avatar: '', initials: '', network, open: id, mergeAlways: false, mergeDefault: '', mergeRooms: [] as SendViaTab[], ...more });
  const tabs = [{ id: '!wa', network: 'whatsapp', numberLabel: '' }, { id: '!sig', network: 'signal', numberLabel: '' }];
  const rooms = [
    room('merge:ana', 'whatsapp', { open: '!sig', mergeDefault: '!sig', mergeRooms: tabs }),
    room('merge:ben', 'signal', { open: '!sig', mergeDefault: '!wa', mergeAlways: true, mergeRooms: tabs }),
    room('!plain', 'telegram'),
  ];
  const forwardChats = contract({ roomList: { rooms } }).read('forwardChats') as { room: string; network: string }[];
  expect(forwardChats.map(c => [c.room, c.network])).toEqual([['!sig', 'signal'], ['!wa', 'whatsapp'], ['!plain', 'telegram']]);

  const app = contract({ forwardChats, forwardTo: ['merge:ana', '!plain'], openRoom: '!open', sheetMessage: 'm1', nav: [] });
  app.act('sendForward');
  expect(app.sends.map(s => [s.source, s.args])).toEqual([['forwardMessage', ['!open', 'm1', ['!sig', '!plain'], ['merge:ana', '']]]]);
});

test('a forward that some chats refused names them', async () => {
  const native = { later: async () => ({ ok: false, failed: ['!sig'] }) } as never;
  const forwarded = await answer('forwardMessage', ['!open', 'm1', ['!sig', '!plain']] as never, {} as never, {} as never, native);
  const app = contract({
    forwarded, sendViaProblem: '',
    forwardChats: [{ id: 'merge:ana', room: '!sig', name: 'Ana' }, { id: '!plain', room: '!plain', name: 'Ben' }],
  });
  app.act('forwardRefused');
  expect(app.read('sendViaProblem')).toBe('Couldn’t forward to Ana.');
  expect(app.calls.filter(c => c[0] === 'showModal')).toEqual([['showModal', 'send-via-refused']]);
});

test('an edit finished after its network\'s limit is not sent, and its text stays', () => {
  const late = sendFixture();
  Object.assign(late.scope, { editing: 'm1', editText: 'Fixed', editOld: 'Fxied', editRows: [{ id: 'm1', editUntil: 999 }] });
  late.action('post')();
  expect(late.edits).toEqual([]);
  expect(late.scope).toMatchObject({ editing: 'm1', editText: 'Fixed' });
  expect(late.modals()).toEqual(['send-via-refused']);

  const inTime = sendFixture();
  Object.assign(inTime.scope, { editing: 'm1', editText: 'Fixed', editOld: 'Fxied', editRows: [{ id: 'm1', editUntil: 1001 }] });
  inTime.action('post')();
  expect(inTime.edits).toEqual([['!wa', 'm1', 'Fixed']]);
  expect(inTime.scope).toMatchObject({ editing: '', editText: '' });
});

test.each([['throws', 0], ['throws', 1], ['refuses', 1]] as const)('attachments that did not go come back with their caption when native %s at %i', async (failure, at) => {
  const photo = (name: string) => ({ ...file, file: { ...file.file, path: `app:/tmp/picked/${name}.jpg` } });
  const picked = [photo('a'), photo('b'), photo('c')];
  const fixture = sendFixture(picked);
  const { scope, action } = fixture;
  scope.composer.replyTo = '$event';
  action('post')();
  expect(scope.composers.find(c => c.room === '!wa')).toMatchObject({ text: '', attachments: [] });

  let calls = 0;
  const native = { later: async () => {
    if (calls++ === at) { if (failure === 'throws') throw new Error('no file'); return { ok: false }; }
    return { ok: true };
  } } as never;
  const sentMedia = await answer('sendMedia', fixture.sentMediaCalls[0] as never, {} as never, {} as never, native).catch(() => undefined);
  // On a rejected request the previous answer is still held.
  Object.assign(scope, { sentMedia: sentMedia ?? { ok: true, queued: 3 }, failed: () => !sentMedia, openRoom: '!sig' });
  action('mediaRefused')();
  action('mediaRefused')();
  expect(scope.composers.find(c => c.room === '!wa')).toEqual(
    { room: '!wa', text: '  Draft text  ', replyTo: at === 0 ? '$event' : '', attachments: picked.slice(at), ...(at > 0 && { replyName: '', replyBody: '' }) });
  expect(scope.unsaved).toBe('');
  expect(fixture.modals()).toEqual(['send-via-refused']);
});

test('the field names the network that Send uses, with Always Reply on Default Network too', () => {
  const field = appContract.slice(appContract.indexOf('ComposerRow(ready=composerReady'));
  const shown = field.match(/ComposerNetwork\(network=(\w+)\)/)![1]!;
  const named = [...field.matchAll(/omposerPlaceholder\((\w+),|replyPlaceholder\((\w+)\)/g)].map(m => m[1] ?? m[2]);
  const network = (state: Record<string, unknown>, name: string) => {
    return contract({ openNetwork: 'whatsapp', replyVia: undefined, editing: '', composer: { replyTo: '' }, ...state }).read(name);
  };
  const signal = { replyVia: { id: '!sig', network: 'signal', label: 'Signal' } };
  expect(named.length).toBe(4);
  for (const name of [shown, ...named] as string[]) {
    expect(network({}, name)).toBe('whatsapp');
    expect(network(signal, name)).toBe('signal');
    expect(network({ ...signal, editing: 'm1' }, name)).toBe('whatsapp');
    expect(network({ ...signal, composer: { replyTo: '$e' } }, name)).toBe('whatsapp');
  }
});

test('signing out drops an attachment send\'s saved draft, so a late refusal brings nothing back', async () => {
  const fixture = sendFixture([file]);
  const { scope, action } = fixture;
  scope.composer.replyTo = '$event';
  action('post')();
  Object.assign(scope, { nav: [] });
  action('signOut')();
  expect(scope).toMatchObject({ sendingText: blank(''), sendingMedia: blank('') });

  // the upload under way fails once the account is gone.
  const native = { later: async () => ({ ok: false }) } as never;
  Object.assign(scope, { sentMedia: await answer('sendMedia', fixture.sentMediaCalls[0] as never, {} as never, {} as never, native) });
  action('mediaRefused')();
  expect(scope.composers).toEqual([]);
  expect(fixture.modals()).toEqual([]);
});

test('a second refused forward raises its own alert, though the first refusal is still held', () => {
  const app = contract({ forwardChats: [], sendViaProblem: '' });
  const alerts = () => app.calls.filter(c => c[0] === 'showModal').length;
  app.resource('forwarded', { pending: true });
  app.resource('forwarded', { value: { ok: false, failed: [] } });
  app.pass(1);
  expect(alerts()).toBe(1);
  // the next forward keeps the last reply until its own arrives.
  app.resource('forwarded', { value: { ok: false, failed: [] }, pending: true });
  app.pass(1);
  app.resource('forwarded', { value: { ok: false, failed: [] } });
  app.pass(1);
  expect(alerts()).toBe(2);
});

test('a failed upload leaves a new caption, attachment or reply untouched, and keeps what did not go', () => {
  for (const change of [{ text: 'More' }, { attachments: [file] }, { replyTo: '$new' }]) {
    const fixture = sendFixture([file]);
    const { scope, action } = fixture;
    action('post')();
    const newer = { room: '!wa', text: '', attachments: [], replyTo: '', ...change };
    Object.assign(scope, { composers: [newer], sentMedia: { ok: false, queued: 0 } });
    action('mediaRefused')();
    expect(scope.composers).toEqual([newer]);
    expect(scope.unsent).toMatchObject([{ room: '!wa', text: '  Draft text  ', attachments: [file] }]);
    expect(scope.sendViaProblem).toContain('comes back to the message field once');
    expect(fixture.modals()).toEqual(['send-via-refused']);
  }
});

// the source keeps its draft until the other network accepts it: Send must not post the same words here too.
test.each(['text', 'media'] as const)('Send cannot post a %s draft that Send Via still holds, but an edit or a reply goes', (kind) => {
  const media = kind === 'media';
  const fixture = sendFixture(media ? [file] : []);
  const { app, scope, action, draft } = fixture;
  Reflect.deleteProperty(scope, 'sendViaBusy'); // the app's own derive, from the request in flight.
  scope.beginSendFlight = () => {};
  const button = view('app.contract', 'button appearance="none" press=post width');
  const here = () => [...fixture.sentMessages, ...fixture.sentMediaCalls].filter(args => args[0] === '!wa');
  const disabled = () => app.eval(attr(button, 'disabled')!);

  action('sendVia')('!sig', 'Private');
  expect(disabled()).toBe(true);
  action('post')();
  expect(here()).toEqual([]);
  // a time for later would post it here as well.
  Object.assign(scope.laterInfo, { can: true });
  expect(app.read('canLater')).toBe(false);

  scope.composer = { ...draft, replyTo: '$evt-wa' };
  scope.replying = true;
  expect(disabled()).toBe(false);
  scope.composer = { ...draft, text: 'Something else' };
  scope.replying = false;
  expect(disabled()).toBe(false);
  action('post')();
  expect(here()).toHaveLength(1);
});
