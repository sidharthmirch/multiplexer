import { expect, mock, test } from 'bun:test';
import { isDeepStrictEqual } from 'node:util';
import { attr, content, contract, draw, paths, view } from './contract-harness.ts';
import { sendViaChoices, type SendViaTab } from './send-via.ts';

mock.module('@exact/clipboard', () => ({ ClipboardItem: class {}, write: async () => {} }));
mock.module('@exact/notifications', () => ({
  clearAppBadge: async () => {}, closeNotification: async () => {}, notificationStatus: async () => ({}),
  setAppBadge: async () => {}, showNotification: async () => {},
}));
const { answer } = await import('./app.ts');

const appContract = await Bun.file(new URL('./app.contract', import.meta.url)).text();
const sendLaterMembers = await Bun.file(new URL('./send-later-members.contract', import.meta.url)).text();

const wa = { id: '!wa', network: 'whatsapp', numberLabel: '' };
const sig = { id: '!sig', network: 'signal', numberLabel: '' };
const holdMenu = (laterInfo: { room: string; can: boolean }, composer: object, more: object = {}) => contract({
  openRoom: '!wa', openMerge: { mergeRooms: [wa, sig] }, composerReady: true, editing: '', holdingSentDraft: false,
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

function actionBody(source: string, name: string): string {
  const body = source.match(new RegExp(`^  action ${name}\\b[^\\n]*\\n((?:    .*\\n)+)`, 'm'))?.[1];
  if (!body) throw new Error(`Missing action ${name}`);
  return body.replace(/^ +\/\/.*\n/gm, '').trim();
}

function deriveExpr(source: string, name: string): string {
  const lines = source.split('\n');
  const start = lines.findIndex((line) => line.startsWith(`  derive ${name} =`));
  if (start === -1) throw new Error(`Missing derive ${name}`);
  let expr = lines[start]!.slice(`  derive ${name} =`.length).trim();
  for (let i = start + 1; i < lines.length && /^ {4,}\S/.test(lines[i]!); i++) {
    expr += ` ${lines[i]!.trim()}`;
  }
  return expr;
}

function toJsExpr(expr: string): string {
  return expr
    .replace(/match (\w+) \{ case some\(r\) => r\.ok, case none => false \}/g, '($1?.ok ?? false)')
    .replace(/match (\w+) \{ case some\(r\) => r\.failed, case none => \[\] \}/g, '($1?.failed ?? [])')
    .replace(/match (first\(.*?\)) \{ case some\(m\) => m\.network, case none => r\.network \}/g, '($1?.network ?? r.network)')
    .replace(/match (\w+) \{ case some\(r\) => r\.queued, case none => 0 \}/g, '($1?.queued ?? 0)')
    .replace('composer.attachments == sendViaAttachments', 'isDeepStrictEqual(composer.attachments, sendViaAttachments)')
    .replace(/\bnot\b/g, '!')
    .replace(/\band\b/g, '&&')
    .replace(/\bor\b/g, '||')
    .replace(/==/g, '===')
    .replace(/!=/g, '!==');
}

function evalDerives(overrides: Partial<{
  openRoom: string;
  openMerge: { mergeRooms: SendViaTab[] } | null;
  laterInfo: { room: string; can: boolean };
  composerReady: boolean;
  editing: string;
  holdingSentDraft: boolean;
  composer: { text: string; replyTo: string; attachments: unknown[] };
}>) {
  const openRoom = overrides.openRoom ?? '!wa';
  const openMerge = overrides.openMerge === undefined
    ? { mergeRooms: [{ id: '!wa', network: 'whatsapp', numberLabel: '' }, { id: '!sig', network: 'signal', numberLabel: '' }] }
    : overrides.openMerge;
  const mergeTabs = openMerge ? openMerge.mergeRooms : [];
  const sendViaList = { room: openRoom, choices: sendViaChoices(mergeTabs, openRoom) };
  const scope: Record<string, unknown> = {
    openRoom,
    openMerge: openMerge ?? undefined,
    none: undefined,
    mergeTabs,
    sendViaList,
    laterInfo: overrides.laterInfo ?? { room: openRoom, can: false },
    composerReady: overrides.composerReady ?? true,
    editing: overrides.editing ?? '',
    holdingSentDraft: overrides.holdingSentDraft ?? false,
    composer: overrides.composer ?? { text: 'Hello', replyTo: '', attachments: [] },
  };
  for (const name of ['sendViaChoices', 'sendViaTargetIds', 'canLater', 'canSendVia', 'canHoldSend']) {
    const code = toJsExpr(deriveExpr(sendLaterMembers, name));
    scope[name] = new Function('s', `with (s) { return (${code}); }`)(scope);
  }
  return scope as {
    sendViaChoices: { id: string; network: string; label: string }[];
    sendViaTargetIds: string[];
    canLater: boolean;
    canSendVia: boolean;
    canHoldSend: boolean;
  };
}

function compileAction(source: string, name: string, scope: Record<string, unknown>): (...args: unknown[]) => unknown {
  const raw = actionBody(source, name);
  const sig = source.match(new RegExp(`^  action ${name}\\(([^)]*)\\)`, 'm'))?.[1] ?? '';
  const params = sig.split(',').map((p) => p.split(':')[0]!.trim()).filter(Boolean);
  const lines = raw.split('\n');
  const out: string[] = [];
  const indents: number[] = [];
  for (const line of lines) {
    const trimmed = line.trim();
    if (!trimmed) continue;
    const indent = line.search(/\S/);
    while (indents.length > 0 && indent <= indents.at(-1)!) {
      indents.pop();
      out.push('}');
    }
    const stmt = toJsExpr(trimmed
      .replace(/^send \w+ = /, '')
      .replace(/^let /, 'const ')
      .replace(/Composer\((composer|source|left), (.*)\)(, true\)|\)|\]\))$/, (_, draft: string, fields: string, end: string) =>
        `Composer(${draft}, { ${fields.replace(/(text|replyTo|replyName|replyBody|attachments)=/g, '$1: ')} })${end}`));
    if (stmt.startsWith('if ')) {
      out.push(`if (${stmt.slice(3)}) {`);
      indents.push(indent);
    } else if (stmt.startsWith('else if ')) {
      out.push(`else if (${stmt.slice(8)}) {`);
      indents.push(indent);
    } else if (stmt === 'else') {
      out.push('else {');
      indents.push(indent);
    } else {
      out.push(`${stmt};`);
    }
  }
  while (indents.length > 0) {
    indents.pop();
    out.push('}');
  }
  return new Function('s', ...params, `with (s) { ${out.join('\n')} }`).bind(null, scope);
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
  const opener = view('app.contract', 'view position="absolute" right=8 bottom=8 contextmenu=holdSend');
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
});

type Draft = { room: string; text: string; replyTo: string; attachments: unknown[] };
const blank = (room: string): Draft => ({ room, text: '', replyTo: '', attachments: [] });

function sendFixture(attachments: unknown[] = []) {
  const sentMessages: unknown[][] = [];
  const sentMediaCalls: unknown[][] = [];
  const edits: unknown[][] = [];
  const modals: string[] = [];
  const draft: Draft = { room: '!wa', text: '  Draft text  ', replyTo: '', attachments };
  const otherDraft: Draft = { ...draft, room: '!sig', text: 'Other tab', attachments: [] };
  const scope = {
    openRoom: '!wa',
    nav: 'room:!wa',
    roomVisit: 'visit-1',
    mediaVisit: '',
    composers: [draft, otherDraft],
    composer: draft,
    composerReady: true,
    composerFocus: false,
    replying: false,
    editing: '',
    editText: '',
    editOld: '',
    edited: 'edited', withdrawnEdit: 'withdrawnEdit', savingEdit: undefined, none: undefined, some: (x: unknown) => x, SavingEdit: (parts: object) => parts,
    edits: [] as unknown[], otherEdits: [] as unknown[], editedEvent: '', KeptEdit: (parts: object) => parts, cancelEdit: () => {}, dropEdit: () => {},
    unsaved: '', keepDraftNow: () => {},
    saveDraft: (_room: string, _text: string, _reply: string) => {},
    tooLarge: '',
    showingSentText: false,
    flightSerial: 4,
    shown: 1000,
    session: { userId: '@me:example.org' },
    get editTarget() { return this.editing; },
    isMessage: (m: { id: string }, id: string) => m.id === id,
    get canSendVia() { return evalDerives(this).canSendVia; },
    get sendViaTargetIds() { return evalDerives(this).sendViaTargetIds; },
    sendingText: blank(''), sendingMedia: blank(''), emptyComposer: blank,
    giveBack: (_d: Draft, _tell: boolean) => {}, putBack: (_d: Draft) => {},
    unsent: [] as unknown[], returned: [] as Draft[], unsentChanged: false,
    sendViaVisit: '',
    sendViaRoom: '',
    sendViaText: '',
    sendViaAttachments: [] as unknown[],
    sendViaLabel: '',
    sendViaToast: '',
    sendViaToastSerial: 0,
    sendViaProblem: '',
    sendViaBusy: false,
    replyRoom: '',
    replyVia: undefined as { label: string } | undefined,
    none: undefined,
    get replyLabel() { return this.replyVia?.label ?? ''; },
    sendVia: (_room: string, _label: string) => {},
    viewport: { prefersReducedMotion: true },
    frame: () => ({ unavailable: true }),
    pending: () => false,
    failed: () => false,
    within: (until: number, now: number) => until === 0 || now < until,
    editRows: [] as unknown[],
    observe: () => {},
    focus: () => {},
    beginSendFlight: () => { throw new Error('sendVia must not start openRoom flight'); },
    Composer: (c: Draft, changes: Partial<Draft>) => ({ ...c, ...changes }),
    composerOf: (cs: Draft[], room: string, saved: Draft) => cs.find(c => c.room === room) ?? saved,
    savedDraft: { room: '', text: '', replyTo: '', attachments: [] } as Draft,
    withComposer: (cs: Draft[], next: Draft) => cs.filter(c => c.room !== next.room).concat(next),
    isDeepStrictEqual,
    sendMessage: (...args: unknown[]) => sentMessages.push(args),
    sendMedia: (...args: unknown[]) => sentMediaCalls.push(args),
    editMessage: (...args: unknown[]) => edits.push(args),
    sent: 'sent',
    sentMedia: 'sentMedia',
    sentVia: undefined as { ok: boolean } | undefined,
    sentViaMedia: undefined as { ok: boolean; queued?: number } | undefined,
    haptic: () => {},
    showModal: (id: string) => modals.push(id),
    finishSendVia: (_ok: boolean, _queued: number) => {},
  };
  const action = (name: string) => compileAction(appContract, name, scope);
  scope.sendVia = action('sendVia') as typeof scope.sendVia;
  scope.finishSendVia = action('finishSendVia') as typeof scope.finishSendVia;
  scope.giveBack = action('giveBack') as typeof scope.giveBack;
  scope.putBack = action('putBack') as typeof scope.putBack;
  scope.cancelEdit = action('cancelEdit') as typeof scope.cancelEdit;
  scope.dropEdit = action('dropEdit') as typeof scope.dropEdit;
  return { scope, action, draft, otherDraft, sentMessages, sentMediaCalls, edits, modals };
}

const file = { file: { path: 'app:/tmp/picked/photo.jpg', name: 'photo.jpg', type: 'image/jpeg', size: 10, width: 0, height: 0 }, photo: false };

test.each(['refuses', 'throws'] as const)('Send Via retries only unsent attachments when native %s', async (failure) => {
  const unsent = { ...file, file: { ...file.file, path: 'app:/tmp/picked/second.jpg' } };
  const last = { ...file, file: { ...file.file, path: 'app:/tmp/picked/last.jpg' } };
  const { scope, action, draft, otherDraft, sentMediaCalls } = sendFixture([file, unsent, last]);
  const nativeCalls: { path: string; caption: string }[] = [];
  const native = { later: async (request: { path: string; caption: string }) => {
    nativeCalls.push(request);
    if (nativeCalls.length === 2) {
      if (failure === 'throws') throw new Error('native queue unavailable');
      return { ok: false };
    }
    return { ok: true };
  } } as never;
  const send = (index: number) => answer('sendMedia', sentMediaCalls[index] as never, {} as never, {} as never, native);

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
  scope.sendViaVisit = '';
  scope.sentViaMedia = { ok: false, queued: 2 };
  action('afterSendViaMedia')();
  expect(scope.composers).toEqual([otherDraft, { ...edited, attachments: [file, added] }]);
});

test.each(['text', 'media'] as const)('successful Send Via clears its source and confirms the chosen label for %s', (kind) => {
  const media = kind === 'media';
  const attachments = media ? [file] : [];
  const { scope, action, draft, otherDraft, sentMessages, sentMediaCalls } = sendFixture(attachments);
  action('sendVia')('!sig', 'Private');
  expect(sentMessages).toEqual(media ? [] : [['!sig', 'Draft text', '', 'send-1000-5', '@me:example.org', 1000, true]]);
  expect(sentMediaCalls).toEqual(media ? [['!sig', attachments, 'Draft text', '', true]] : []);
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

test.each(['text', 'attachments', 'reply', 'tab'] as const)('successful Send Via preserves the composer after a change to %s', (changed) => {
  const { scope, action, draft, otherDraft } = sendFixture([file]);
  action('sendVia')('!sig', 'Signal');
  const next = { ...draft };
  if (changed === 'text') next.text = 'New caption';
  if (changed === 'attachments') next.attachments = [{ ...file, file: { ...file.file, path: 'replacement.jpg' } }];
  if (changed === 'reply') next.replyTo = '$reply';
  if (changed === 'tab') {
    scope.openRoom = '!sig';
    scope.roomVisit = 'visit-2';
  }
  scope.composers = [next, otherDraft];
  scope.composer = changed === 'tab' ? otherDraft : next;
  scope.sentViaMedia = { ok: true };
  action('afterSendViaMedia')();
  expect(scope.composers).toEqual([next, otherDraft]);
  expect(scope.unsaved).toBe('');
  expect(scope.sendViaToast).toBe('Sent via Signal');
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
  const { scope, action, draft, otherDraft, modals } = sendFixture(result === 'afterSendViaText' ? [] : [file]);
  action('sendVia')('!sig', 'Private');
  scope.sentVia = scope.sentViaMedia = { ok: false };
  action(result)();
  expect(scope.composers).toEqual([draft, otherDraft]);
  expect(scope.unsaved).toBe('');
  expect(scope.sendViaToast).toBe('');
  expect(scope.sendViaProblem).toContain('Couldn’t send via Private.');
  expect(modals).toEqual(['send-via-refused']);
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
  const { scope, action, draft, sentMessages, sentMediaCalls, edits } = sendFixture();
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
  expect(sentMessages).toEqual([]);
  expect(sentMediaCalls).toEqual([]);

  scope.editing = 'msg-1';
  scope.editText = 'Updated';
  scope.editOld = 'Original';
  const post = action('post');
  post();
  expect(edits).toEqual([['!wa', 'msg-1', 'Updated']]);

  scope.composer = { ...draft, replyTo: '$evt-wa' };
  scope.replying = true;
  scope.beginSendFlight = () => {};
  post();
  expect(sentMessages).toEqual([['!wa', 'Draft text', '$evt-wa', 'send-1000-5', '@me:example.org', 1000, true]]);

  scope.composer = { ...draft, attachments: [file] };
  post();
  expect(sentMediaCalls).toEqual([['!wa', [file], 'Draft text', '', true]]);
});

test('send sources carry the destination draft flag into native calls and report media refusal', async () => {
  const calls: unknown[] = [];
  const native = { later: async (request: { op: string }) => {
    calls.push(request);
    return { ok: request.op === 'send', id: 'event' };
  } } as never;
  await expect(answer('sendMessage', ['!sig', 'hi', '', 'presentation', '@me', 0, true], {} as never, {} as never, native))
    .resolves.toEqual({ ok: true, id: 'event', room: '!sig' });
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
  const guard = appContract.match(/if ([^\n]+)\n +text "Default network unavailable[^\n]*\n +[^\n]*role="status" testId="always-reply-unavailable"/)![1]!;
  const visible = new Function('s', 'sendViaList', `with (s) { return (${toJsExpr(guard)}); }`);
  const { scope, action, draft, otherDraft, sentMessages, sentMediaCalls } = sendFixture();
  const loaded = { room: scope.openRoom };
  expect(visible(scope, loaded)).toBe(false);
  scope.replyRoom = '!sig';
  const post = action('post');
  for (const room of ['!previous', scope.openRoom]) {
    expect(visible(scope, { room })).toBe(room === scope.openRoom);
    post();
    expect(sentMessages).toEqual([]);
    expect(sentMediaCalls).toEqual([]);
    expect(scope.composers).toEqual([draft, otherDraft]);
  }
  expect(visible({ ...scope, editing: 'msg' }, loaded)).toBe(false);
  expect(visible({ ...scope, composer: { ...draft, replyTo: 'msg' } }, loaded)).toBe(false);
  scope.replyVia = { label: 'Signal' };
  expect(visible(scope, loaded)).toBe(false);
  scope.sendViaBusy = true;
  post();
  expect(sentMessages).toEqual([]);
  scope.sendViaBusy = false;
  post();
  expect(sentMessages).toEqual([['!sig', 'Draft text', '', 'send-1000-5', '@me:example.org', 1000, true]]);
  scope.sentVia = { ok: true };
  action('afterSendViaText')();
  expect(scope.composers).toEqual([otherDraft, { ...draft, text: '' }]);
});

test('a toggle-only merge edit leaves the stored default alone until a tab is chosen', async () => {
  const members = await Bun.file(new URL('./merge-members.contract', import.meta.url)).text();
  const sheet = await Bun.file(new URL('./merge.contract', import.meta.url)).text();
  const cannotSave = new Function('defaultChanged', 'defaultRoom', 'chats', 'saving', 'always', 'alwaysInitial',
    `return (${toJsExpr(deriveExpr(sheet, 'cannotSave'))});`);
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
  const scope = {
    mergeEditing: 'm', mergeDefault: '!open', mergeDefaultInitial: '!open', mergeDefaultChanged: false, mergeAlways: false,
    observe: () => {},
    editMerge: (...args: [string, string, boolean]) => answer('editMerge', args, {} as never, {} as never, native),
  };
  const save = compileAction(members, 'saveMergeEdit', scope);
  compileAction(members, 'toggleMergeAlways', scope)(true);
  save();
  const chooseDefault = compileAction(members, 'chooseMergeDefault', scope);
  chooseDefault('!sig');
  save();
  chooseDefault('!open');
  expect(scope.mergeDefaultChanged).toBe(false);
  // A departed default leaves the open tab displayed as a fallback.
  scope.mergeDefaultInitial = '';
  chooseDefault('!open');
  expect(scope.mergeDefaultChanged).toBe(true);
  save();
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

  const calls: unknown[][] = [];
  compileAction(appContract, 'sendForward', {
    forwardChats, forwardTo: ['merge:ana', '!plain'], openRoom: '!open', sheetMessage: 'm1', nav: [], back: () => [],
    observe: () => {}, haptic: () => {}, forwardMessage: (...args: unknown[]) => calls.push(args),
  })();
  expect(calls).toEqual([['!open', 'm1', ['!sig', '!plain']]]);
});

test('a forward that some chats refused names them', async () => {
  const native = { later: async () => ({ ok: false, failed: ['!sig'] }) } as never;
  const forwarded = await answer('forwardMessage', ['!open', 'm1', ['!sig', '!plain']] as never, {} as never, {} as never, native);
  const modals: string[] = [];
  const scope = {
    forwarded, failed: () => false, sendViaProblem: '', haptic: () => {}, showModal: (id: string) => modals.push(id),
    forwardChats: [{ id: 'merge:ana', room: '!sig', name: 'Ana' }, { id: '!plain', room: '!plain', name: 'Ben' }],
  };
  compileAction(appContract, 'forwardRefused', scope)();
  expect(scope.sendViaProblem).toBe('Couldn’t forward to Ana.');
  expect(modals).toEqual(['send-via-refused']);
});

test('an edit finished after its network\'s limit is not sent, and its text stays', () => {
  const late = sendFixture();
  Object.assign(late.scope, { editing: 'm1', editText: 'Fixed', editOld: 'Fxied', editRows: [{ id: 'm1', editUntil: 999 }] });
  late.action('post')();
  expect(late.edits).toEqual([]);
  expect(late.scope).toMatchObject({ editing: 'm1', editText: 'Fixed' });
  expect(late.modals).toEqual(['send-via-refused']);

  const inTime = sendFixture();
  Object.assign(inTime.scope, { editing: 'm1', editText: 'Fixed', editOld: 'Fxied', editRows: [{ id: 'm1', editUntil: 1001 }] });
  inTime.action('post')();
  expect(inTime.edits).toEqual([['!wa', 'm1', 'Fixed']]);
  expect(inTime.scope).toMatchObject({ editing: '', editText: '' });
});

test.each([['throws', 0], ['throws', 1], ['refuses', 1]] as const)('attachments that did not go come back with their caption when native %s at %i', async (failure, at) => {
  const photo = (name: string) => ({ ...file, file: { ...file.file, path: `app:/tmp/picked/${name}.jpg` } });
  const picked = [photo('a'), photo('b'), photo('c')];
  const { scope, action, sentMediaCalls, modals } = sendFixture(picked);
  scope.composer.replyTo = '$event';
  action('post')();
  expect(scope.composers.find(c => c.room === '!wa')).toMatchObject({ text: '', attachments: [] });

  let calls = 0;
  const native = { later: async () => {
    if (calls++ === at) { if (failure === 'throws') throw new Error('no file'); return { ok: false }; }
    return { ok: true };
  } } as never;
  const sentMedia = await answer('sendMedia', sentMediaCalls[0] as never, {} as never, {} as never, native).catch(() => undefined);
  // On a rejected request the previous answer is still held.
  Object.assign(scope, { sentMedia: sentMedia ?? { ok: true, queued: 3 }, failed: () => !sentMedia, openRoom: '!sig' });
  action('mediaRefused')();
  action('mediaRefused')();
  expect(scope.composers.find(c => c.room === '!wa')).toEqual(
    { room: '!wa', text: '  Draft text  ', replyTo: at === 0 ? '$event' : '', attachments: picked.slice(at), ...(at > 0 && { replyName: '', replyBody: '' }) });
  expect(scope.unsaved).toBe('');
  expect(modals).toEqual(['send-via-refused']);
});

test('the field names the network that Send uses, with Always Reply on Default Network too', () => {
  const field = appContract.slice(appContract.indexOf('ComposerRow(ready=composerReady'));
  const shown = field.match(/ComposerNetwork\(network=(\w+)\)/)![1]!;
  const named = [...field.matchAll(/omposerPlaceholder\((\w+),|replyPlaceholder\((\w+)\)/g)].map(m => m[1] ?? m[2]);
  const network = (state: Record<string, unknown>, name: string) => {
    const scope = { openNetwork: 'whatsapp', none: undefined, replyVia: undefined, editing: '', composer: { replyTo: '' }, ...state };
    const expr = name === 'openNetwork' ? name : toJsExpr(deriveExpr(sendLaterMembers, name))
      .replace(/match (\w+) \{ case some\(c\) => \(?c\.network\)?, case none => openNetwork \}/g, '($1?.network ?? openNetwork)');
    return new Function('s', `with (s) { return (${expr}); }`)(scope);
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
  const { scope, action, sentMediaCalls, modals } = sendFixture([file]);
  scope.composer.replyTo = '$event';
  action('post')();
  Object.assign(scope, { signOut: () => {}, go: () => [], path: () => '', nav: [] });
  compileAction(appContract, 'signOut', scope)();
  expect(scope).toMatchObject({ sendingText: blank(''), sendingMedia: blank('') });

  // the upload under way fails once the account is gone.
  const native = { later: async () => ({ ok: false }) } as never;
  Object.assign(scope, { sentMedia: await answer('sendMedia', sentMediaCalls[0] as never, {} as never, {} as never, native) });
  action('mediaRefused')();
  expect(scope.composers).toEqual([]);
  expect(modals).toEqual([]);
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
    const { scope, action, modals } = sendFixture([file]);
    action('post')();
    const newer = { room: '!wa', text: '', attachments: [], replyTo: '', ...change };
    Object.assign(scope, { composers: [newer], sentMedia: { ok: false, queued: 0 } });
    action('mediaRefused')();
    expect(scope.composers).toEqual([newer]);
    expect(scope.unsent).toMatchObject([{ room: '!wa', text: '  Draft text  ', attachments: [file] }]);
    expect(scope.sendViaProblem).toContain('comes back to the message field once');
    expect(modals).toEqual(['send-via-refused']);
  }
});
