// the chat's feel: hit areas, fit on a small phone, gestures, haptics, bubble leftovers and
// group senders. The harness draws no pixels, so these read the views' own lines and evaluate
// their expressions.
import { expect, test } from 'bun:test';
import { attr, contract, draw, paths, view } from './contract-harness.ts';

test('Send and Save Edit are 48 point buttons around the same 32 point circle', () => {
  const hold = view('app.contract', 'view position="absolute" right=0 bottom=0 contextmenu=holdSend');
  const [button] = hold.children;
  expect([attr(button!, 'width'), attr(button!, 'height'), attr(button!, 'testId')]).toEqual(['48', '48', '"send"']);
  expect(attr(button!, 'retainFocus')).toBe('true');
  expect(attr(button!, 'backgroundMaterial')).toBeUndefined();
  const [circle] = button!.children;
  expect([attr(circle!, 'width'), attr(circle!, 'height'), attr(circle!, 'border-radius')]).toEqual(['32', '32', '16']);
  expect(attr(circle!, 'backgroundMaterial')).toBe('"glass"');
  expect(circle!.code).not.toContain('press=');
  const arrow = circle!.children[0]!;
  expect(attr(arrow, 'opacity')).toContain('sendOff');
});

test('the arrow dims exactly when Send refuses a press', () => {
  const app = contract({ composerReady: true, replyRoom: '', editing: '', editText: '', sendViaHolds: false,
    composer: { text: 'hi', attachments: [], replyTo: '' } });
  expect(app.read('sendOff')).toBe(false);
  app.set({ composer: { text: ' ', attachments: [], replyTo: '' } });
  expect(app.read('sendOff')).toBe(true);
  app.set({ editing: '$e', editText: 'fixed' });
  expect(app.read('sendOff')).toBe(false);
  app.set({ editText: '' });
  expect(app.read('sendOff')).toBe(true);
  const voice = view('app.contract', 'button appearance="none" press=postVoice');
  expect(attr(voice, 'disabled')).toBe('voiceSendOff');
  expect(voice.children[0]!.code).toContain('opacity=(voiceSendOff ? 0.4 : 1)');
});

test('the reaction bar and its full size targets fit a 375 point phone', () => {
  const bar = view('app.contract', 'row pointer-events="auto" gap=2 padding=6');
  const keys = contract().read('quickReactions') as string[];
  expect(keys).toEqual(['❤️', '👍', '💯', '😂', '😔', '👀']);
  const targets = [bar.children[0]!.children[0]!, bar.children[1]!];
  for (const target of targets) expect([attr(target, 'min-width'), attr(target, 'min-height')]).toEqual(['44', '44']);
  const width = (keys.length + 1) * 44 + keys.length * Number(attr(bar, 'gap')) + 2 * Number(attr(bar, 'padding'));
  expect(width).toBe(332);
  // the column is 16 points in from each side, and pads another's group bar past the sender's picture.
  const column = view('app.contract', 'column pointer-events="none" position="absolute" left=16 right=16');
  for (const [group, own] of [[true, false], [true, true], [false, false]] as const) {
    for (const screen of [375, 390, 430]) {
      const app = contract({ thread: { group }, heldOwn: own, viewport: { width: screen } });
      const pad = app.eval(attr(column, 'padding-left')!) as number;
      const margin = app.eval(attr(bar, 'margin-left')!) as number;
      const start = 16 + pad + margin;
      expect(start).toBeGreaterThanOrEqual(16);
      if (!own) expect(start + width).toBeLessThanOrEqual(screen - 16);
      else expect(width).toBeLessThanOrEqual(screen - 32);
      if (screen === 430) expect(margin).toBe(0);
    }
  }
});

test('quick reactions mark only my emoji and toggle the original heart key', () => {
  const bar = view('app.contract', 'row pointer-events="auto" gap=2 padding=6');
  const button = bar.children[0]!.children[0]!;
  const app = contract({ held: '$e', thread: { messages: [{ id: '$e', reactions: [
    { key: '👍', isMine: true }, { key: '❤', isMine: true }, { key: '😂', isMine: false },
  ] }] } });
  const appearance = (k: string) => ['aria-pressed', 'background-color'].map(name => app.eval(attr(button, name)!, { k }));
  expect(appearance('👍')).toEqual([true, '-exact-tertiary-fill']);
  expect(appearance('❤️')).toEqual([true, '-exact-tertiary-fill']);
  expect(appearance('😂')).toEqual([false, 'transparent']);
  expect(attr(button, '-exact-press-haptic')).toBe('"selection"');
  const press = attr(button, 'press')!;
  expect(app.eval(press.slice('react('.length, -1), { k: '❤️' })).toBe('❤');
  app.set({ held: '' });
  expect(appearance('❤️')).toEqual([false, 'transparent']);
  expect(app.eval(press.slice('react('.length, -1), { k: '❤️' })).toBe('❤️');
});

test('message actions group visible rows and account for each divider in placement', () => {
  const menu = view('menu.contract', 'scroll pointer-events="auto"');
  const actions = view('app.contract', 'MessageActions(');
  const app = contract({ heldCanReply: false, heldCanShare: false, heldCanForward: false, heldCanCopy: false,
    heldCanTranscribe: false, heldEvent: '', heldLink: '', heldCanEdit: false, heldCanDelete: false, heldBookmarked: false });
  const shown = () => {
    const gates = ['canReply', 'canShare', 'canForward', 'canCopy', 'canCopyLink', 'canTranscribe', 'canEdit', 'canDelete', 'hasPrimaryActions', 'hasEvent'];
    const props = Object.fromEntries(gates.map(name => [name, app.eval(attr(actions, name)!)]));
    return draw(menu, (expr, locals) => app.eval(expr, locals), props)
      .map(({ node }) => attr(node, 'identifier')?.replaceAll('"', '') ?? 'divider');
  };
  for (const [state, rows] of [
    [{}, ['menu-unread']],
    [{ heldCanDelete: true }, ['menu-unread', 'divider', 'menu-delete']],
    [{ heldCanDelete: false, heldLink: 'https://example.test' }, ['menu-copy-link', 'divider', 'menu-unread']],
    [{ heldLink: '', heldEvent: '$e', heldCanReply: true, heldCanCopy: true },
      ['menu-reply', 'menu-copy', 'divider', 'menu-unread', 'menu-bookmark']],
    [{ heldCanEdit: true, heldCanDelete: true },
      ['menu-reply', 'menu-copy', 'divider', 'menu-unread', 'menu-bookmark', 'divider', 'menu-edit', 'menu-delete']],
  ] as const) {
    app.set(state);
    expect(shown()).toEqual([...rows]);
    for (const [accessibilityTextSize, rowHeight] of [[false, 44], [true, 64]] as const) {
      app.set({ viewport: { accessibilityTextSize } });
      expect(app.read('heldMenuHeight')).toBe(12 + rows.reduce((height, row) => height + (row === 'divider' ? 13 : rowHeight), 0));
    }
  }
});

test('each lifted message kind uses the same Reduce Motion-aware animation', () => {
  const panel = view('app.contract', 'column pointer-events="none" position="absolute" left=16 right=16');
  const lifted = paths(panel, code => code.includes(' contextTarget=')).map(path => path.at(-1)!);
  expect(lifted).toHaveLength(5);
  for (const node of lifted) expect(attr(node, 'animation')).toBe('menuLiftMotion');
  expect(contract({ viewport: { prefersReducedMotion: true } }).read('menuLiftMotion')).toBe('none');
});

test('scheduled messages use the reply bar styling and draft Play has a 44 point target', () => {
  const scheduled = view('send-later.contract', 'button appearance="none" press=open testId="scheduled-bar"');
  const reply = view('bubble.contract', 'row align-items="center" gap=10 margin="6px 12px 0"');
  for (const style of ['gap', 'margin', 'padding', 'border-radius', 'backgroundMaterial']) {
    expect(attr(scheduled, style)).toBe(attr(reply, style));
  }
  expect(attr(scheduled, 'min-height')).toBe('44');
  expect(scheduled.children[0]!.code).toBe(reply.children[0]!.code);
  const play = view('voice.contract', 'button appearance="none" press=play aria-label=(playing ? "Pause" : "Play") testId="voice-draft-play"');
  expect([attr(play, 'min-width'), attr(play, 'min-height')]).toEqual(['44', '44']);
  const gifRow = view('attach.contract', 'AddPanelRow(label="Search KLIPY"');
  expect(attr(gifRow, 'symbol')).toBe('"symbol:search"');
});

test('only a sent message the server has can be swiped or offered Reply, and none while editing', () => {
  const canReply = contract().read('canReply') as (m: object, open: boolean) => boolean;
  const sent = { event: '$e', state: 'sent', isDeleted: false };
  expect(canReply(sent, true)).toBe(true);
  expect(canReply(sent, false)).toBe(false);
  for (const not of [{ event: '' }, { state: 'sending' }, { state: 'failed' }, { isDeleted: true }])
    expect(canReply({ ...sent, ...not }, true)).toBe(false);
  expect(contract({ editing: '', composerReady: true }).read('replyOpen')).toBe(true);
  expect(contract({ editing: '$e', composerReady: true }).read('replyOpen')).toBe(false);
  expect(contract({ editing: '', composerReady: false }).read('replyOpen')).toBe(false);
});

test('every swipe and its arrow are gated, and Reply is apart from Bookmark', async () => {
  const app = await Bun.file(new URL('./app.contract', import.meta.url)).text();
  expect(app.match(/SwipeReply\(/g)).toHaveLength(app.match(/SwipeReply\(armed=canReply\(m, replyOpen\)/g)!.length);
  expect(app.match(/swiperight=/g)).toHaveLength(2);
  expect(app.match(/touch-action=\(canReply\(m, replyOpen\) \? "pan-y" : "auto"\)/g)).toHaveLength(2);
  expect(app.match(/if canReply\(m, replyOpen\)\n +view swipeIndicator=true/g)).toHaveLength(2);
  const swipe = view('details.contract', 'button appearance="none" press=open contextmenu=hold swiperight=reply');
  expect(attr(swipe, 'touch-action')).toBe('(armed ? "pan-y" : "auto")');
  expect(swipe.children[0]!.code).toBe('if armed');
  const menu = view('menu.contract', 'scroll pointer-events="auto"');
  const gate = (row: string) => menu.children.find(c => c.children.some(r => r.code.includes(`identifier="${row}"`)))?.code;
  expect([gate('menu-reply'), gate('menu-bookmark')]).toEqual(['if canReply', 'if hasEvent']);
});

// these fire before the server answers, so they are the tap's own tick, not a success.
test('a row or chat action taps lightly at once, and buzzes an error only if it fails', () => {
  for (const [action, ...args] of [['swipeChat', '!a', 'archive'], ['swipeChat', '!a', 'mute'], ['togglePin'], ['togglePinOpen'],
    ['toggleMuteOpen'], ['markUnreadOpen'], ['lowPriorityOpen'], ['readOpen']] as const) {
    const app = contract({ aimed: '!a', aimedPinned: false, openPinned: false, openMuted: false, openLowPriority: false,
      openChatUnread: 1, openRoom: '!a', openChatId: '!a', waitingRows: [], waitingChanges: [], session: { userId: '@me:s' }, prepareNavigation: () => {} });
    app.act(action, ...args);
    expect([action, app.calls.filter(c => c[0] === 'haptic')]).toEqual([action, [['haptic', 'impact-light']]]);
  }
  const app = contract({ waitingRows: [], waitingChanges: [] });
  app.act('swipeChat', '!a', 'mute');
  app.answer('changedChat', { ok: false, change: 'mute' });
  expect(app.calls.filter(c => c[0] === 'haptic').map(c => c[1])).toEqual(['impact-light', 'error']);
});

test('a quote is its outline and connector, with no tail', async () => {
  const bubble = await Bun.file(new URL('./bubble.contract', import.meta.url)).text();
  const quote = bubble.split('component Quote\n')[1]!.split('\ncomponent ')[0]!;
  expect(quote.match(/\bsvg /g)).toHaveLength(1);
  expect(quote).toContain('border="1px solid -exact-separator" margin-bottom=4');
  expect(quote).toContain('stroke="-exact-fill" stroke-width=4');
});

test('Edited and 1 Reply line up with the receipt on yours and the bubble text on theirs', () => {
  const edited = view('app.contract', 'text "Edited"');
  const app = contract();
  expect(app.eval(attr(edited, 'padding')!, { m: { isOwn: true } })).toBe('0 1px 0 0');
  expect(app.eval(attr(edited, 'padding')!, { m: { isOwn: false } })).toBe('0 0 0 12px');
  const count = view('bubble.contract', 'button appearance="none" press=press testId=`replies-');
  expect([attr(count, 'min-width'), attr(count, 'min-height')]).toEqual(['44', '44']);
  const margin = /margin=(`[^`]*`)/.exec(count.code)![1]!;
  expect(app.eval(margin, { outgoing: true, indent: 54 })).toBe('-12px 55px -12px 0px');
  expect(app.eval(margin, { outgoing: false, indent: 0 })).toBe('-12px 0px -12px 12px');
  expect(app.eval(attr(count, 'justify-content')!, { outgoing: true })).toBe('flex-end');
});

// what the contracts have and the harness leaves to the test.
const hashing = { sum: (xs: number[]) => xs.reduce((a, b) => a + b, 0), range: (n: number) => [...Array(n).keys()], encodeURIComponent };

test('a group sender keeps one colour, and senders spread over the palette', () => {
  const app = contract(hashing);
  const color = app.read('senderColor') as (id: string) => string;
  const palette = app.eval('senderColors()') as string[];
  const ids = [...Array(64).keys()].map(i => `@whatsapp_4479${100000 + i * 7919}:example.org`);
  for (const id of ids) {
    expect(palette).toContain(color(id));
    expect(color(id)).toBe(color(id));
  }
  expect(new Set(ids.map(color)).size).toBe(palette.length);
  expect(palette).toContain(color(''));
});

test('ids that differ in one character, wherever it is, get their own colours', async () => {
  const bubble = await Bun.file(new URL('./bubble.contract', import.meta.url)).text();
  const app = contract(hashing);
  const [slot, color] = [app.read('senderSlot'), app.read('senderColor')] as [(id: string) => number, (id: string) => string];
  const palette = app.eval('senderColors()') as string[];
  const spread = (id: (n: number) => string) => new Set([1, 2, 3, 4, 5].map(n => color(id(n)))).size;
  expect(spread(n => `@whatsapp_123456789${n - 1}:example.org`)).toBe(5);
  // the 8th place, which the old hash did not count.
  expect(spread(n => `@testid${n}:example.org`)).toBe(5);
  for (let length = 0; length < 40; length++) expect([length, spread(n => `@${'x'.repeat(length)}${n}:example.org`)]).toEqual([length, 5]);
  // unrelated ids spread evenly.
  const counts = palette.map(() => 0);
  for (let i = 0; i < 1600; i++) counts[slot(`@whatsapp_4479${100000 + i * 7919}:example.org`)]!++;
  expect(Math.min(...counts)).toBeGreaterThan(150);
  // no character counts as nothing: whatever an id holds is encoded to ones the hash knows.
  const known = /map\(i => \("([^"]+)"\.indexOf\(encode/.exec(bubble)![1]!;
  const ascii = String.fromCharCode(...[...Array(95).keys()].map(i => i + 32));
  expect([...encodeURIComponent(`${ascii}é你😀`)].filter(c => !known.includes(c))).toEqual([]);
  // fixed: the same person has the same colour in every chat, after every launch.
  expect(['', '@whatsapp_1234567890:example.org', '@testid1:example.org', '@test1:mux.test'].map(slot)).toEqual([0, 1, 5, 6]);
});

test('every sender colour is readable on the page and on others\' bubble, light and dark', async () => {
  const theme = await Bun.file(new URL('./app.tamber', import.meta.url)).text();
  const [, lightBubble, darkBubble] = /bubble\.incoming = light-dark\((#\w{6}), (#\w{6})\)/.exec(theme)!;
  const luminance = (hex: string) => [1, 3, 5].reduce((sum, i, at) => {
    const n = parseInt(hex.slice(i, i + 2), 16) / 255;
    return sum + [0.2126, 0.7152, 0.0722][at]! * (n <= 0.04045 ? n / 12.92 : ((n + 0.055) / 1.055) ** 2.4);
  }, 0);
  const contrast = (a: string, b: string) => (Math.max(luminance(a), luminance(b)) + 0.05) / (Math.min(luminance(a), luminance(b)) + 0.05);
  const palette = contract(hashing).eval('senderColors()') as string[];
  for (const pair of palette) {
    const [, light, dark] = /^light-dark\((#\w{6}), (#\w{6})\)$/.exec(pair)!;
    for (const [ink, grounds] of [[light!, ['#ffffff', lightBubble!]], [dark!, ['#000000', darkBubble!]]] as const)
      for (const ground of grounds) expect([pair, ground, contrast(ink, ground) >= 4.5]).toEqual([pair, ground, true]);
  }
});

test('the name is inside a text bubble that starts a run, and above anything else', async () => {
  const named = contract().read('namedInside') as (m: object) => boolean;
  const text = { showName: true, balloon: true, isImage: false, isVideo: false, isSticker: false, isFile: false, isAudio: false };
  expect(named(text)).toBe(true);
  for (const not of [{ showName: false }, { balloon: false }, { isImage: true }, { isVideo: true }, { isSticker: true }, { isFile: true }, { isAudio: true }])
    expect(named({ ...text, ...not })).toBe(false);
  const app = await Bun.file(new URL('./app.contract', import.meta.url)).text();
  expect(app).toContain('if m.showName and not namedInside(m)');
  const details = await Bun.file(new URL('./details.contract', import.meta.url)).text();
  expect(details.match(/SenderName\(name=sender, color=senderColor/g)).toHaveLength(2);
});

test('a group picture is 35 points, and everything beside it starts past the same gutter', async () => {
  expect(contract().eval('senderGutter()')).toBe(42);
  const app = await Bun.file(new URL('./app.contract', import.meta.url)).text();
  const bubble = await Bun.file(new URL('./bubble.contract', import.meta.url)).text();
  expect(app).toContain('Face(picture=m.senderPicture, initials=m.senderInitials, size=35)');
  expect(app).not.toMatch(/group and not (m\.isOwn|heldOwn) \? 36/);
  expect(app).toContain('padding-left=(thread.group ? 12 + senderGutter() + replyInset(m, thread.group) : 12)');
  expect(bubble).toContain('margin-left=(group and not outgoing ? senderGutter() : 0)');
});

test('a bubble keeps 17 point words under the default text size, grows above it, and leaves the mac alone', () => {
  const size = (smallText: boolean, desktop: boolean) =>
    (contract({ smallText, composerSurface: { desktop }, accent: {} }).read('appearance') as { bubbleText: string }).bubbleText;
  expect(size(true, false)).toBe('17px');
  expect(size(false, false)).toBe('1rem');
  expect(size(true, true)).toBe('1rem');
});
