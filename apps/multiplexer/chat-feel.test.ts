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
