import { expect, mock, test } from 'bun:test';
import { sendViaChoices, type SendViaTab } from './send-via.ts';

mock.module('@exact/clipboard', () => ({ ClipboardItem: class {}, write: async () => {} }));
mock.module('@exact/notifications', () => ({
  clearAppBadge: async () => {}, closeNotification: async () => {}, notificationStatus: async () => ({}),
  setAppBadge: async () => {}, showNotification: async () => {},
}));
const { answer } = await import('./app.ts');

const appContract = await Bun.file(new URL('./app.contract', import.meta.url)).text();
const sendLaterMembers = await Bun.file(new URL('./send-later-members.contract', import.meta.url)).text();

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
    const stmt = trimmed
      .replace(/^send \w+ = /, '')
      .replace(/^let /, 'const ')
      .replace(/withComposer\(composers, Composer\(.*$/g, 'withComposer(composers, Composer(composer))')
      .replace(/\bnot\b/g, '!')
      .replace(/\band\b/g, '&&')
      .replace(/\bor\b/g, '||')
      .replace(/==/g, '===')
      .replace(/!=/g, '!==');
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
  expect(appContract).toContain('contextPopover=(canHoldSend ? "send-later-menu" : "")');
  expect(appContract).toMatch(/column id="send-later-menu"[\s\S]*?if canLater[\s\S]*?if canLater and canSendVia\s+hr\s+if canSendVia/);
  expect(appContract).toContain('text `Send via ${c.label}`');

  // Encrypted merged chat: canLater is false, menu still opens for Send via.
  expect(evalDerives({ laterInfo: { room: '!wa', can: false }, composer: { text: 'Hi', replyTo: '', attachments: [] } }))
    .toMatchObject({ canLater: false, canSendVia: true, canHoldSend: true });

  // Merged chat with attachment: canLater is false, menu still opens for Send via.
  expect(evalDerives({ laterInfo: { room: '!wa', can: true }, composer: { text: '', replyTo: '', attachments: [{ path: 'a.jpg' }] } }))
    .toMatchObject({ canLater: false, canSendVia: true, canHoldSend: true });

  // Merged chat with unencrypted text: both sections offered.
  expect(evalDerives({ laterInfo: { room: '!wa', can: true }, composer: { text: 'Hi', replyTo: '', attachments: [] } }))
    .toMatchObject({ canLater: true, canSendVia: true, canHoldSend: true });

  // Replying pins to openRoom: Send Later stays available, Send via is hidden.
  expect(evalDerives({ laterInfo: { room: '!wa', can: true }, composer: { text: 'Hi', replyTo: '$evt-wa', attachments: [] } }))
    .toMatchObject({ canLater: true, canSendVia: false, canHoldSend: true });

  // Editing pins to openRoom: neither Send Later nor Send via is offered.
  expect(evalDerives({ laterInfo: { room: '!wa', can: true }, editing: 'msg-1', composer: { text: 'Hi', replyTo: '', attachments: [] } }))
    .toMatchObject({ canLater: false, canSendVia: false, canHoldSend: false });

  // Non-merged chat keeps Send Later gating unchanged.
  expect(evalDerives({ openMerge: null, laterInfo: { room: '!wa', can: false }, composer: { text: 'Hi', replyTo: '', attachments: [] } }))
    .toMatchObject({ canLater: false, canSendVia: false, canHoldSend: false });
  expect(evalDerives({ openMerge: null, laterInfo: { room: '!wa', can: true }, composer: { text: 'Hi', replyTo: '', attachments: [] } }))
    .toMatchObject({ canLater: true, canSendVia: false, canHoldSend: true });
});

test('sendVia sends one message or attachment to the target room without switching tabs or clearing drafts', () => {
  const sentMessages: unknown[][] = [];
  const sentMediaCalls: unknown[][] = [];
  const edits: unknown[][] = [];
  const draft = { room: '!wa', text: '  Draft text  ', replyTo: '', attachments: [] as unknown[] };
  const composers = [draft];
  const before: Record<string, unknown> = {
    openRoom: '!wa',
    nav: 'room:!wa',
    roomVisit: 'visit-1',
    mediaVisit: '',
    composers,
    composer: draft,
    composerReady: true,
    composerFocus: false,
    replying: false,
    editing: '',
    editText: '',
    editOld: '',
    unsaved: '',
    tooLarge: '',
    holdingSentDraft: false,
    flightSerial: 4,
    shown: 1000,
    session: { userId: '@me:example.org' },
    sendViaTargetIds: ['!sig'],
    viewport: { prefersReducedMotion: true },
    frame: () => ({ unavailable: true }),
    pending: () => false,
    observe: () => {},
    focus: () => {},
    beginSendFlight: () => { throw new Error('sendVia must not start openRoom flight'); },
    Composer: (c: typeof draft, ..._rest: unknown[]) => ({ ...c }),
    withComposer: () => { throw new Error('sendVia must not mutate visible draft'); },
    sendMessage: (...args: unknown[]) => sentMessages.push(args),
    sendMedia: (...args: unknown[]) => sentMediaCalls.push(args),
    editMessage: (...args: unknown[]) => edits.push(args),
    sent: 'sent',
    sentMedia: 'sentMedia',
    sentVia: 'sentVia',
    sentViaMedia: 'sentViaMedia',
  };
  const writes: Record<string, unknown> = {};
  const scope = new Proxy(before, {
    has: (_, key) => Reflect.has(before, key) || Reflect.has(writes, key),
    get: (_, key) => Reflect.has(writes, key) ? writes[key] : before[key],
    set: (_, key, value) => Reflect.set(writes, key, value),
  });
  const sendVia = compileAction(appContract, 'sendVia', scope);

  // Text one-shot send goes to !sig with empty replyTo and leaves !wa untouched.
  sendVia('!sig');
  expect(sentMessages).toEqual([['!sig', 'Draft text', '', 'send-1000-5', '@me:example.org', 1000]]);
  expect(sentMediaCalls).toEqual([]);
  expect(writes).toEqual({ flightSerial: 5 });
  expect(before.openRoom).toBe('!wa');
  expect(before.nav).toBe('room:!wa');
  expect(before.composer).toBe(draft);
  expect(draft.text).toBe('  Draft text  ');

  // Attachment one-shot send uses sendMedia with empty replyTo and keeps draft/attachments untouched.
  const mediaDraft = { room: '!wa', text: '  Caption  ', replyTo: '', attachments: [{ path: 'a.jpg' }] };
  before.composer = mediaDraft;
  sendVia('!sig');
  expect(sentMediaCalls).toEqual([['!sig', [{ path: 'a.jpg' }], 'Caption', '']]);
  expect(before.openRoom).toBe('!wa');
  expect(before.mediaVisit).toBe('');
  expect(mediaDraft).toEqual({ room: '!wa', text: '  Caption  ', replyTo: '', attachments: [{ path: 'a.jpg' }] });

  // Guardrails: cannot target openRoom, non-member room, reply draft, or edit session.
  sentMessages.length = 0;
  sentMediaCalls.length = 0;
  before.composer = draft;
  sendVia('!wa');
  sendVia('!other');
  before.composer = { ...draft, replyTo: '$evt-wa' };
  sendVia('!sig');
  before.composer = draft;
  before.editing = 'msg-1';
  sendVia('!sig');
  expect(sentMessages).toEqual([]);
  expect(sentMediaCalls).toEqual([]);

  // Regular post() still targets openRoom for edits and replies.
  before.editing = 'msg-1';
  before.editText = 'Updated';
  before.editOld = 'Original';
  before.composers = [draft];
  before.withComposer = (cs: typeof composers, next: typeof draft) => cs.map((c) => c.room === next.room ? next : c);
  before.Composer = (c: typeof draft, ..._rest: unknown[]) => ({ ...c, text: '', replyTo: '' });
  const post = compileAction(appContract, 'post', scope);
  post();
  expect(edits).toEqual([['!wa', 'msg-1', 'Updated']]);

  before.editing = '';
  before.composer = { ...draft, replyTo: '$evt-wa' };
  before.replying = true;
  before.beginSendFlight = () => {};
  post();
  expect(sentMessages).toEqual([['!wa', 'Draft text', '$evt-wa', 'send-1000-6', '@me:example.org', 1000]]);
});
