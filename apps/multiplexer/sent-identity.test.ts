import { expect, test } from 'bun:test';
import { attr, contract, paths, view } from './contract-harness.ts';

// a message is named by its `presentationId` until the server has it, then by its event.
const row = (more: Record<string, unknown> = {}) => ({ id: 'send-1', presentationId: 'send-1', event: '', state: 'sending', isOwn: true, senderName: 'You', body: 'Look', image: '/thumb.jpg', time: 5, ...more });
const sent = { id: '$1', event: '$1', state: 'sent' };
const thread = (message: object) => ({ room: '!a', atEnd: true, atStart: true, cached: false, settling: false, firstUnread: '', refusedEdit: { message: '', text: '' }, messages: [message] });
const screen = (message: object = row(), more: Record<string, unknown> = {}) => contract({ openRoom: '!a', thread: thread(message), chatMedia: { room: '', items: [] }, frame: () => ({ y: 0, width: 100, height: 40 }), ...more }, {}, ['held']);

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
  app.act('holdMedia', 'send-1', 'photo', true);
  app.set({ thread: thread(row(sent)) });
  app.act('letGo');
  expect(app.calls).toContainEqual(['focus', 'photo-$1']);
});

test('the message menu uses the chosen timings and fades without lifting under Reduce Motion', () => {
  const app = screen(row(sent), { viewport: { prefersReducedMotion: false } });
  const menu = view('app.contract', 'column keycapture=menuKey');
  const [close] = paths(menu, code => code.includes('testId="close-menu"')).map(path => path.at(-1)!);

  expect(app.eval(attr(menu, '-exact-exit-animation')!)).toBe('menuOut 120ms ease-in both');
  expect(app.eval(attr(close!, 'animation')!)).toBe('menuDim 160ms ease-out both');
  expect(app.read('menuPopMotion')).toBe('menuPop 220ms cubic-bezier(0.3, 1.35, 0.5, 1) both');
  expect(app.read('menuLiftMotion')).toBe('menuLift 220ms cubic-bezier(0.3, 1.35, 0.5, 1) both');

  app.set({ viewport: { prefersReducedMotion: true } });
  expect(app.read('menuPopMotion')).toBe('menuDim 160ms ease-out both');
  expect(app.read('menuLiftMotion')).toBe('none');
});

test('the held message menu state can close and immediately reopen five times', () => {
  const app = screen(row(sent));
  app.act('hold', '$1', true);
  expect(app.read('held')).toBe('$1');

  for (let cycle = 0; cycle < 5; cycle++) {
    app.act('letGo');
    expect(app.read('held')).toBe('');
    app.act('hold', '$1', true);
    expect(app.read('held')).toBe('$1');
  }
  expect(app.calls.filter(([name]) => name === 'focus')).toEqual(Array(5).fill(['focus', 'bubble-$1']));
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

// the live page can start after an older message held on the saved copy.
const held = (more: Record<string, unknown> = {}) => {
  const shown = row({ ...sent, isEditable: true, editText: 'Look', editUntil: 0, deleteUntil: 0, isSticker: false, isDeleted: false, waitingForKey: false, card: {}, ...more });
  const composer = { room: '!a', text: '', replyTo: '', attachments: [] };
  const app = screen(shown, { shown: 9, composerReady: true, composer, composers: [composer], withComposer: (_: unknown, next: object) => [next], roomList: { rooms: [] }, bookmarkList: { bookmarks: [] } });
  app.act('hold', '$1', true, true);
  return { app, shown };
};
const offers = (app: ReturnType<typeof contract>) => [app.read('heldEvent') !== '', ...['Forward', 'Copy', 'Edit', 'Delete'].map(name => app.read(`heldCan${name}`))];

test('a menu open on the saved copy keeps its actions when the live page comes without its message', () => {
  const { app } = held();
  expect(offers(app)).toEqual([true, true, true, true, true]);
  app.set({ thread: thread(row({ id: '$9', presentationId: '$9', event: '$9' })) });
  expect(offers(app)).toEqual([true, true, true, true, true]);
  app.act('startReply', app.read('held'));
  expect(app.read('composers')).toMatchObject([{ replyTo: '$1', replyName: 'You', replyBody: 'Look' }]);
  expect(app.read('held')).toBe('');
});

test('a menu open while its message is deleted offers no edit, forward or reply of the old text', () => {
  const { app, shown } = held();
  app.set({ thread: thread({ ...shown, isDeleted: true, isEditable: false, body: '', editText: '' }) });
  expect(offers(app)).toEqual([false, false, false, false, true]);
  app.act('startReply', app.read('held'));
  expect(app.read('composers')).toMatchObject([{ replyTo: '' }]);
});

const elsewhere = thread(row({ id: '$9', presentationId: '$9', event: '$9' }));
test('a menu closes when its message is deleted, and the old text stays gone once the message leaves the page', () => {
  const { app, shown } = held();
  app.set({ thread: thread({ ...shown, isDeleted: true, isEditable: false, body: '', editText: '' }) });
  app.pass(10);
  expect(app.read('held')).toBe('');
  app.set({ thread: elsewhere });
  expect(app.read('heldText')).toBe('');
  expect(offers(app).slice(0, 4)).toEqual([false, false, false, false]);
  app.act('startReply', '$1');
  expect(app.read('composers')).toMatchObject([{ replyTo: '' }]);
});

test('a menu keeps the edited text of its message once the message leaves the page', () => {
  const { app, shown } = held();
  for (const body of ['Look here', 'Look there']) {
    app.set({ thread: thread({ ...shown, body, editText: body }) });
    app.pass(10);
  }
  app.set({ thread: elsewhere });
  app.pass(10);
  expect([app.read('held'), app.read('heldText'), app.read('heldEditText')]).toEqual(['$1', 'Look there', 'Look there']);
  expect(offers(app)).toEqual([true, true, true, true, true]);
});

test('an empty id names no message', () => {
  const app = screen(row({ id: '', presentationId: '' }));
  expect(app.read('heldMessage')).toBeUndefined();
});

test('no row is compared with a remembered id on its own', async () => {
  const view = await Bun.file(new URL('./app.contract', import.meta.url)).text();
  expect(view.match(/\b(held|voicePlaying|scrubOn|opening|transcribing|revealing|editing|shownPhoto|sheetMessage) == m\.id\b|m\.id == (held|shownPhoto|revealing|editing|sheetMessage)\b/g) ?? []).toEqual([]);
  expect(view.match(/(contextTarget|navigationSource)=`[^`]*\$\{(held|e\.params\.message)\}`/g) ?? []).toEqual([]);
});
