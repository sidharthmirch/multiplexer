import { expect, test } from 'bun:test';
import { contract } from './contract-harness.ts';

// a message is named by its `presentationId` until the server has it, then by its event.
const row = (more: Record<string, unknown> = {}) => ({ id: 'send-1', presentationId: 'send-1', event: '', state: 'sending', isOwn: true, senderName: 'You', body: 'Look', image: '/thumb.jpg', time: 5, ...more });
const sent = { id: '$1', event: '$1', state: 'sent' };
const thread = (message: object) => ({ room: '!a', atEnd: true, atStart: true, cached: false, settling: false, firstUnread: '', refusedEdit: { message: '', text: '' }, messages: [message] });
const screen = (message: object = row(), more: Record<string, unknown> = {}) => contract({ openRoom: '!a', thread: thread(message), chatMedia: { room: '', items: [] }, frame: () => ({ y: 0, width: 100, height: 40 }), ...more });

test('a voice note played while it is on its way pauses once it is sent, and keeps its sound', () => {
  const app = screen(row(), { voiceFile: { message: 'send-1', path: '/voice.ogg' } });
  app.act('playVoice', 'send-1');
  app.set({ thread: thread(row(sent)) });
  expect(app.read('voiceSrc')).toBe('/voice.ogg');
  app.act('playVoice', '$1');
  expect(app.read('voicePaused')).toBe(true);
});

test('a finger on the waveform of a voice note still moves it after the note is sent', () => {
  const app = screen(row(), { voiceFile: { message: 'send-1', path: '/voice.ogg' } });
  app.act('playVoice', 'send-1');
  app.act('scrubDown', 'send-1', 'wave', { offsetX: 10 });
  app.set({ thread: thread(row(sent)) });
  app.act('scrubDrag', '$1', 'wave', 40, 0);
  app.act('scrubDrop', '$1', 10, 0, 0);
  expect(app.calls).toContainEqual(['fastSeek', 'voice-player', 5]);
});

test.each(['Photo', 'Video'])('a %s open in the viewer keeps its sender, date, caption and preview when it is sent', kind => {
  const app = screen(row(), { [`shown${kind}`]: 'send-1' });
  const before = app.read(`viewed${kind}`);
  expect(before).toMatchObject({ found: true, sender: 'You', caption: 'Look', image: '/thumb.jpg' });
  app.set({ thread: thread(row(sent)) });
  expect(app.read(`viewed${kind}`)).toEqual(before);
});

test('a menu held open while its message is sent stays on that message', () => {
  const app = screen();
  app.act('holdMedia', 'send-1', 'photo', 'You', true, 'Look');
  app.set({ thread: thread(row(sent)) });
  app.act('letGo');
  expect(app.calls).toContainEqual(['focus', 'photo-$1']);
});

// after a relaunch the saved copy still has the last launch's `presentationId`, which nothing else knows.
test('what is opened from the saved copy is asked for by its event, and stays open when the live rows come', () => {
  const app = screen(row(sent), { shownPhoto: '$1', voiceFile: { message: '$1', path: '/voice.ogg' } });
  app.act('playVoice', '$1');
  expect(app.read('voicePlaying')).toBe('$1');
  app.set({ thread: thread(row({ ...sent, presentationId: '$1' })) });
  expect(app.read('viewedPhoto')).toMatchObject({ found: true });
  app.act('playVoice', '$1');
  expect(app.read('voicePaused')).toBe(true);
});

test('no row is compared with a remembered id on its own', async () => {
  const view = await Bun.file(new URL('./app.contract', import.meta.url)).text();
  expect(view.match(/\b(held|voicePlaying|scrubOn|opening|transcribing|revealing|editing|shownPhoto|sheetMessage) == m\.id\b|m\.id == (held|shownPhoto|revealing|editing|sheetMessage)\b/g) ?? []).toEqual([]);
  expect(view.match(/(contextTarget|navigationSource)=`[^`]*\$\{(held|e\.params\.message)\}`/g) ?? []).toEqual([]);
});
