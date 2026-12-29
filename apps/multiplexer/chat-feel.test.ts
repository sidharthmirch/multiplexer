// the chat's feel: hit areas, fit on a small phone, gestures, haptics, bubble leftovers and
// group senders. The harness draws no pixels, so these read the views' own lines and evaluate
// their expressions.
import { expect, test } from 'bun:test';
import { attr, contract, view } from './contract-harness.ts';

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
  // the column is 12 points in from each side, and pads another's group bar past the sender's picture.
  const column = view('app.contract', 'column pointer-events="none" position="absolute" left=12 right=12');
  for (const [group, own] of [[true, false], [true, true], [false, false]] as const) {
    for (const screen of [375, 390, 430]) {
      const app = contract({ thread: { group }, heldOwn: own, viewport: { width: screen } });
      const pad = app.eval(attr(column, 'padding-left')!) as number;
      const margin = app.eval(attr(bar, 'margin-left')!) as number;
      const start = 12 + pad + margin;
      expect(start).toBeGreaterThanOrEqual(12);
      if (!own) expect(start + width).toBeLessThanOrEqual(screen - 12);
      else expect(width).toBeLessThanOrEqual(screen - 24);
      if (screen === 430) expect(margin).toBe(0);
    }
  }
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
