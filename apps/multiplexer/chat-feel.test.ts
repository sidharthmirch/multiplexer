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
