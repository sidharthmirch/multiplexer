import { expect, test } from 'bun:test';
import { contract } from './contract-harness.ts';

const chat = (more: Record<string, unknown> = {}) => ({
  openRoom: '!a', composerReady: true, canLater: true, composer: { room: '!a', text: 'See you at 9', replyTo: '', attachments: [] },
  composers: [], ...more,
});

test('a message sent later from the menu leaves the composer after Change Time was used', () => {
  const app = contract({ ...chat(), clearComposer: () => { cleared++; } });
  let cleared = 0;
  app.act('changeLaterTime', 'waiting-1');
  app.act('closeLater');
  app.act('sendLaterAt', 'tomorrow');
  expect(app.sends.at(-1)).toMatchObject({ mutation: 'scheduledSend', args: ['!a', 'See you at 9', '', 'tomorrow', '', true] });
  app.answer('scheduledSend', { id: 's', at: 1, problem: '' });
  expect(cleared).toBe(1);
});

test('a group edit after a refused one is not refused before it is made, and closes when it is done', () => {
  const app = contract({ openRoom: '!a', infoShown: { roomName: 'Trip' } });
  app.act('editGroup');
  app.act('typeInfoName', 'Trip to Rome');
  app.act('saveGroup');
  app.fail('renamed');
  expect(app.read('groupRefused')).toBe(true);
  app.act('closeInfo');

  app.act('editGroup');
  app.act('picturePicked', [{ path: 'app:/tmp/picked/a.jpg' }]);
  app.act('saveGroup');
  expect(app.read('groupRefused')).toBe(false);
  app.answer('pictured', { ok: true });
  expect(app.read('groupRefused')).toBe(false);
  expect(app.route()).toBe('room');
});

test('a message that could not be scheduled says so over the chat, each time, and stays in the composer', () => {
  const app = contract({ ...chat(), clearComposer: () => { throw new Error('the text is lost'); } });
  for (const tries of [1, 2]) {
    app.act('sendLaterAt', 'tomorrow');
    app.fail('scheduledSend');
    app.pass(10);
    expect(app.read('laterRefused')).toBe('failed');
    expect(app.calls.filter(c => c[0] === 'showModal')).toEqual(Array(tries).fill(['showModal', 'later-refused']));
  }
});

test('a new time that could not be set shows on its sheet, also after a schedule failed', () => {
  const app = contract(chat());
  app.act('sendLaterAt', 'tomorrow');
  app.fail('scheduledSend');
  app.pass(10);
  app.act('changeLaterTime', 'waiting-1');
  app.act('pickLater', '2026-11-04T09:30');
  app.act('saveLater');
  expect(app.read('laterRefused')).toBe('');
  app.fail('rescheduled');
  app.pass(10);
  expect(app.read('laterRefused')).toBe('failed');
  expect(app.route()).toBe('laterChange');
  // a second try that lands clears it and closes the sheet.
  app.act('saveLater');
  app.answer('rescheduled', { id: 'waiting-1', at: 1, problem: '' });
  app.pass(10);
  expect(app.read('laterRefused')).toBe('');
  expect(app.route()).toBe('room');
});

test('Send Now or Cancel on a waiting message that failed shows on the list', () => {
  const app = contract();
  app.act('openScheduledList');
  app.act('cancelScheduled', 'waiting-1');
  app.fail('scheduledChanged');
  app.pass(10);
  expect(app.read('laterRefused')).toBe('failed');
  // a try that lands takes the line away.
  app.act('cancelScheduled', 'waiting-1');
  app.answer('scheduledChanged', { ok: true, problem: '' });
  app.pass(10);
  expect(app.read('laterRefused')).toBe('');
});

test('a reminder that could not be set shows on its sheet, which stays open', () => {
  const app = contract({ roomList: { rooms: [] } });
  app.act('askRemind', '!a');
  app.act('remindAt', 'tomorrow');
  app.fail('reminded');
  app.pass(10);
  const told = (app.read('laterProblem') as (p: unknown) => string)(app.read('remindRefused'));
  expect(told).toBe('Couldn’t set the reminder. Check the connection and try again.');
  expect(app.route()).toBe('remind');
  expect(app.calls).toContainEqual(['haptic', 'error']);
  expect(app.calls.some(c => c[0] === 'showNotification')).toBe(false);
});

test.each([
  ['openMergeSheet', 'saveMerge', 'merged', 'mergeRefused'],
  ['editMergeOpen', 'saveMergeEdit', 'mergeEdited', 'mergeEditRefused'],
])('a merge refused or failed shows on its sheet (%s), until it is opened again', (open, save, mutation, refused) => {
  const app = contract({ openChatId: 'm', openMerge: { mergeDefault: '', open: '!a', mergeAlways: false } });
  app.act(open);
  expect(app.read(refused)).toBe(false);
  app.act(save);
  app.fail(mutation);
  app.pass(10);
  expect(app.read(refused)).toBe(true);
  expect(app.calls).toContainEqual(['haptic', 'error']);
  app.act(save);
  expect(app.read(refused)).toBe(false);
  app.answer(mutation, { ok: false, id: '' });
  expect(app.read(refused)).toBe(true);
  app.act('closeMergeSheet');
  app.act(open);
  expect(app.read(refused)).toBe(false);
});

const voice = (id: string) => ({ id, audioKey: `key-${id}` });
const transcriber = () => contract({ openRoom: '!a', thread: { messages: [] }, session: { userId: '@test1:example.org' }, heldMessage: voice('v1') },
  { transcribeFile: { value: { message: '', path: '' }, pending: true }, heard: { value: { id: '', state: '', results: [], error: undefined } } });

test('a voice message whose sound does not download stops transcribing and says so', () => {
  const app = transcriber();
  app.act('transcribeHeld');
  app.pass(10);
  expect(app.read('transcribing')).toBe('v1');
  app.resource('transcribeFile', { value: { message: '', path: '' }, failed: true });
  app.pass(10);
  expect(app.read('transcribing')).toBe('');
  expect(app.sends).toEqual([{ mutation: 'savedTranscript', source: 'saveTranscript', args: ['@test1:example.org', 'key-v1', '', 'unavailable'] }]);
});

test('Transcribe on the message whose sound just failed asks for the sound again', () => {
  const app = transcriber();
  app.act('transcribeHeld');
  expect(app.refreshed).toEqual([]);
  app.resource('transcribeFile', { value: { message: '', path: '' }, failed: true });
  app.act('transcribeHeld');
  expect(app.refreshed).toEqual(['transcribeFile']);
});

test('a recognizer that fails to start is asked once, and the next message starts afresh', () => {
  const app = transcriber();
  app.act('transcribeHeld');
  app.resource('transcribeFile', { value: { message: 'v1', path: 'app:/v1.ogg' } });
  app.pass(10);
  app.fail('recognized');
  app.pass(1000);
  const starts = () => app.sends.filter(s => s.mutation === 'recognized').length;
  expect(starts()).toBe(1);
  expect(app.read('transcribing')).toBe('');
  expect(app.sends.at(-1)).toMatchObject({ mutation: 'savedTranscript', args: ['@test1:example.org', 'key-v1', '', 'unavailable'] });

  app.set({ heldMessage: voice('v2') });
  app.act('transcribeHeld');
  app.resource('transcribeFile', { value: { message: 'v2', path: 'app:/v2.ogg' } });
  app.pass(10);
  expect(starts()).toBe(2);
  expect(app.read('transcribing')).toBe('v2');
});

test('a recognition started for one message never answers for the next', () => {
  const app = transcriber();
  app.act('transcribeHeld');
  app.resource('transcribeFile', { value: { message: 'v1', path: 'app:/v1.ogg' } });
  app.pass(10);
  app.set({ heldMessage: voice('v2') });
  app.act('transcribeHeld');
  app.answer('recognized', { id: 'for-v1', error: undefined });
  expect(app.read('recognitionId')).toBe('');
});

test('a message action that failed says which, and a later one that fails is told too', () => {
  const app = contract({ openRoom: '!a', thread: { messages: [] }, heldText: '', frame: () => ({ y: 0, width: 0, height: 0 }) });
  const alerts = () => app.calls.filter(c => c[0] === 'showModal' && c[1] === 'action-failed').length;
  const actions = [
    ['opened', 'Couldn’t Open the File', () => app.act('openFile', 'm1')],
    ['fetched', 'Couldn’t Share the Message', () => { app.act('holdMedia', 'm1', 'video', false); app.act('shareHeld'); }],
    ['copiedPhoto', 'Couldn’t Copy the Photo', () => { app.act('holdMedia', 'm1', 'photo', false); app.act('copyHeld'); }],
    ['deletedMessage', 'Couldn’t Delete the Message', () => { app.act('holdMedia', 'm1', 'photo', true); app.act('askDeleteMessage'); app.act('deleteNow'); }],
    ['retried', 'Couldn’t Send the Message', () => app.act('retry', 'm1')],
    ['discarded', 'Couldn’t Delete the Message', () => app.act('discard', 'm1')],
  ] as const;
  let told = 0;
  for (const [mutation, title, ask] of [...actions, ...actions]) {
    ask();
    app.pass(10);
    expect(alerts()).toBe(told);
    app.fail(mutation);
    app.pass(10);
    expect(app.read('actionProblem')).toBe(title);
    expect(alerts()).toBe(++told);
  }
  expect([app.read('opening'), app.read('sharing')]).toEqual(['', '']);
});

test('delete keeps the SDK transaction for a local message and the event ID for a sent one', () => {
  for (const [id, event, expected] of [['display-id', '', 'txn-id'], ['$sent', '$sent', '$sent']]) {
    const app = contract({ openRoom: '!a', held: id, heldMessage: { id, event, transaction: 'txn-id' } });
    app.act('askDeleteMessage');
    app.act('deleteNow');
    expect(app.sends.at(-1)).toMatchObject({ mutation: 'deletedMessage', args: ['!a', expected] });
  }
});

test('a chat action or a bookmark that failed says which, each time, and one that worked says nothing', () => {
  const app = contract(chat({ openChatId: '!a', openMuted: false, openPinned: false, openArchived: false, openLowPriority: false, openChatUnread: 0,
    waitingRows: [], aimed: '!a', session: { userId: '@me' }, aimedPinned: true, prepareNavigation: () => {}, heldEvent: '$1', heldBookmarked: false, letGo: () => {} }));
  const alerts = () => app.calls.filter(c => c[0] === 'showModal' && c[1] === 'action-failed').length;
  let told = 0;
  const changes = [
    ['changedRow', 'archive', 'Couldn’t Archive the Chat', () => app.act('swipeChat', '!a', 'archive')],
    ['changedChat', 'read', 'Couldn’t Mark the Chat as Read', () => app.act('changeAimed', 'read')],
    ['changedChat', 'mute', 'Couldn’t Mute the Chat', () => app.act('toggleMuteOpen')],
    ['changedChat', 'lowPriority', 'Couldn’t Move the Chat', () => app.act('lowPriorityOpen')],
    ['changedRow', 'delete', 'Couldn’t Delete the Chat', () => app.act('deleteOpen')],
    ['changedChat', 'clearReminder', 'Couldn’t Clear the Reminder', () => app.act('clearOpenReminder')],
  ] as const;
  for (const [mutation, action, title, ask] of [...changes, ...changes]) for (const ok of [true, false]) {
    ask();
    expect(app.sends.at(-1)).toMatchObject({ mutation, args: mutation === 'changedRow' ? ['!a', action, '@me'] : ['!a', action] });
    app.answer(mutation, { ok, change: `${action}:!a` });
    app.pass(10);
    if (!ok) { told++; expect(app.read('actionProblem')).toBe(title); }
    expect(alerts()).toBe(told);
  }
  for (const [mutation, title, action] of [['pinned', 'Couldn’t Change the Pin', 'togglePin'], ['bookmarked', 'Couldn’t Change the Bookmark', 'toggleBookmarkHeld']] as const) for (const _ of [1, 2]) {
    app.act(action);
    app.fail(mutation);
    app.pass(10);
    expect(app.read('actionProblem')).toBe(title);
    expect(alerts()).toBe(++told);
    app.act(action);
    app.answer(mutation, { ok: true });
    app.pass(10);
    expect(alerts()).toBe(told);
  }
});

test('a reminder keeps its notification until it is cleared', () => {
  const app = contract({ openChatId: '!a:example.org' });
  const closed = () => app.calls.filter(c => c[0] === 'closeNotification');
  app.act('clearOpenReminder');
  app.answer('changedChat', { ok: false, change: 'clearReminder:!a:example.org' });
  expect(closed()).toEqual([]);
  app.act('clearOpenReminder');
  app.answer('changedChat', { ok: true, change: 'clearReminder:!a:example.org' });
  expect(closed()).toEqual([['closeNotification', { tag: 'reminder-!a:example.org' }]]);
});

test('Forward buzzes once the chats have it, and every try that fails is told', () => {
  const app = contract({ openRoom: '!a', sheetMessage: 'm1', forwardChats: [{ id: 'b', room: '!b', name: 'Ben' }] });
  const heard = () => app.calls.filter(c => c[0] === 'haptic' && c[1] !== 'selection').map(c => c[1]);
  const forward = () => { app.act('toggleForward', 'b'); app.act('sendForward'); app.act('toggleForward', 'b'); };
  forward();
  expect(heard()).toEqual([]);
  app.answer('forwarded', { ok: true, failed: [] });
  app.pass(10);
  expect(heard()).toEqual(['success']);
  for (const end of [() => app.answer('forwarded', { ok: false, failed: ['!b'] }), () => app.answer('forwarded', { ok: false, failed: ['!b'] }), () => app.fail('forwarded')]) {
    forward();
    end();
    app.pass(10);
  }
  expect(app.read('sendViaProblem')).toBe('Couldn’t forward the message.');
  expect(heard()).toEqual(['success', 'error', 'error', 'error']);
  expect(app.calls.filter(c => c[0] === 'showModal').length).toBe(3);
});

const gif = ['wave', { url: 'u', size: 1, width: 1, height: 1 }] as const, staged = { path: 'app:/tmp/gifs/wave.gif' };
const attached = (app: ReturnType<typeof contract>) => app.calls.filter(c => c[0] === 'attached').length;
const composing = () => { const app = contract({ openRoom: '!a', attachPhotos: (a: unknown) => { app.calls.push(['attached', a]); } }); return app; };

test('a GIF joins the composer and closes its sheet', () => {
  const app = composing();
  app.act('openGifs');
  app.act('pickGif', ...gif);
  app.answer('stagedGif', staged);
  expect(attached(app)).toBe(1);
  expect(app.route()).toBe('room');
});

test('a GIF that comes after its sheet closed joins no chat and closes nothing', () => {
  const app = composing();
  app.act('openGifs');
  app.act('pickGif', ...gif);
  app.act('closeInfo'); // any way back: the sheet is pulled down.
  app.answer('stagedGif', staged);
  expect(attached(app)).toBe(0);
  expect(app.route()).toBe('room');
});

test('a GIF picked on an earlier sheet does not answer a new one', () => {
  const app = composing();
  app.act('openGifs');
  app.act('pickGif', ...gif);
  app.act('closeInfo');
  app.act('openGifs');
  app.answer('stagedGif', staged);
  expect(attached(app)).toBe(0);
  expect(app.route()).toBe('gifs');
});

test('a GIF that failed shows on the sheet until another is picked or the sheet opens again', () => {
  const app = composing();
  app.act('openGifs');
  app.act('pickGif', ...gif);
  app.fail('stagedGif');
  expect(app.read('gifRefused')).toBe(true);
  app.act('pickGif', ...gif);
  expect(app.read('gifRefused')).toBe(false);
  app.fail('stagedGif');
  app.act('closeInfo');
  app.act('openGifs');
  expect(app.read('gifRefused')).toBe(false);
});

const photo = { path: 'app:/tmp/camera/1.jpg', type: 'image/jpeg', size: 1, width: 1, height: 1 };
const filming = () => {
  const app = contract({ openRoom: '!a', camera: { state: 'granted', available: true }, attachPhotos: (a: unknown) => { app.calls.push(['attached', a]); } });
  app.act('openCamera');
  app.answer('cameraOpened', { tracks: [{ id: 'track-1' }] });
  app.act('shootPhoto');
  return app;
};

test('a photo joins the composer and closes the camera', () => {
  const app = filming();
  app.answer('cameraShot', photo);
  expect(attached(app)).toBe(1);
  expect(app.route()).toBe('room');
});

test('a photo that comes after the camera closed leaves the chat open and joins nothing', () => {
  const app = filming();
  app.act('closeCamera');
  app.answer('cameraShot', photo);
  expect(app.route()).toBe('room');
  expect(attached(app)).toBe(0);
});

test('a photo from an earlier camera screen does not answer a new one', () => {
  const app = filming();
  app.act('closeCamera');
  app.act('openCamera');
  app.answer('cameraShot', photo);
  expect(app.route()).toBe('camera');
  expect(attached(app)).toBe(0);
});

const signedIn = { session: { userId: '@test1:example.org' } };
test.each([
  ['Add to Space', {}, ['openAddToSpace', '!a'], 'spaceChoices', 'spaceChoicesFailed', 'retrySpaceChoices'],
  ['Requests', signedIn, undefined, 'requestList', 'requestsLoadFailed', 'retryRequests'],
  ['Send Later', signedIn, undefined, 'scheduledList', 'scheduledLoadFailed', 'retryScheduled'],
] as const)('%s that could not load offers Retry instead of spinning', (_, world, opened, resource, failed, retry) => {
  const app = contract({ ...world });
  if (opened) app.act(...opened);
  app.resource(resource, { pending: true });
  expect(app.read(failed)).toBe(false);
  app.resource(resource, { failed: true });
  expect(app.read(failed)).toBe(true);
  app.act(retry);
  expect(app.refreshed).toEqual([resource]);
  app.resource(resource, { failed: true, pending: true });
  expect(app.read(failed)).toBe(false);
});

test('GIFs that could not be read or reached offer Retry instead of spinning', () => {
  const app = contract({ openRoom: '!a' });
  app.act('openGifs');
  const answer = (failed: boolean, items: object[] = []) => ({ query: '', failed, items });
  // a reply the module cannot read fails the request and leaves the empty value.
  app.resource('gifs', { value: answer(false), failed: true });
  expect(app.read('gifsLoadFailed')).toBe(true);
  app.act('retryGifs');
  expect(app.refreshed).toEqual(['gifs']);
  app.resource('gifs', { value: answer(false), failed: true, pending: true });
  expect(app.read('gifsLoadFailed')).toBe(false);
  app.resource('gifs', { value: answer(true) });
  expect(app.read('gifsLoadFailed')).toBe(true);
  app.resource('gifs', { value: answer(false) });
  expect(app.read('gifsLoadFailed')).toBe(false);
});

test('an Unmerge that is refused or fails says so, each time', () => {
  const app = contract({ openChatId: 'm' });
  const alerts = () => app.calls.filter(c => c[0] === 'showModal' && c[1] === 'action-failed').length;
  app.act('unmergeOpen');
  expect(app.sends.at(-1)).toMatchObject({ mutation: 'unmerged', source: 'unmergeChat', args: ['m'] });
  app.fail('unmerged');
  app.pass(10);
  expect(app.read('actionProblem')).toBe('Couldn’t Unmerge the Chats');
  expect(alerts()).toBe(1);
  app.act('unmergeOpen');
  app.answer('unmerged', { ok: false, id: '' });
  app.pass(10);
  expect(alerts()).toBe(2);
  app.act('unmergeOpen');
  app.answer('unmerged', { ok: true, id: '' });
  app.pass(10);
  expect(alerts()).toBe(2);
  expect(app.calls.filter(c => c[0] === 'haptic').map(c => c[1])).toEqual(['error', 'error', 'success']);
});

test.each(['openInboxes', 'editNumber'])('%s does not show an earlier scope problem, nor drop a choice on its way', (open) => {
  const app = contract({ openRoom: '!a', openHasCustomNumberName: false, openNumberLabel: '' });
  app.act('changeScope', 'number', '!a', 'mute', 'muted');
  app.fail('scopeChanged');
  expect(app.read('scopeProblem')).not.toBe('');
  app.act(open);
  expect(app.read('scopeProblem')).toBe('');
  app.act('changeScope', 'number', '!a', 'mute', 'muted');
  app.act(open);
  app.answer('scopeChanged', { problem: 'Not all chats changed.' });
  expect(app.read('scopeProblem')).toBe('Not all chats changed.');
  app.act(open);
  expect(app.read('scopeProblem')).toBe('');
});

test('the filter sheet opens without an earlier failed label delete', () => {
  const app = contract(signedIn);
  app.act('askDeleteLabel', 'trip');
  app.act('deleteLabel');
  expect(app.sends.at(-1)).toEqual({ mutation: 'labelDeleted', source: 'removeLabel', args: ['trip'] });
  app.fail('labelDeleted');
  expect(app.read('labelDeleteError')).not.toBe('');
  app.act('openInboxes');
  expect(app.read('labelDeleteError')).toBe('');
});

test('Requests opens without an earlier refused answer', () => {
  const app = contract();
  app.act('declineRequest', '!r');
  app.fail('requestAnswered');
  expect(app.read('requestRefused')).not.toBe('');
  app.act('openRequests', 'requests');
  expect(app.read('requestRefused')).toBe('');
});

test('Accept buzzes only once the request is accepted', () => {
  const app = contract();
  const buzzes = () => app.calls.filter(c => c[0] === 'haptic').length;
  app.act('acceptRequest', '!r');
  expect(buzzes()).toBe(0);
  app.fail('requestAnswered');
  app.pass(10);
  expect(buzzes()).toBe(0);
  expect(app.read('answeringRequest')).toBe('');
  app.act('acceptRequest', '!r');
  app.answer('requestAnswered', { ok: true });
  expect(app.calls.filter(c => c[0] === 'haptic')).toEqual([['haptic', 'success']]);
  app.act('declineRequest', '!s');
  app.answer('requestAnswered', { ok: true });
  expect(buzzes()).toBe(1);
});

test('unpicking a chat with the merge name cleared takes the first chat still picked', () => {
  const app = contract({ roomList: { rooms: [{ id: 'a', name: 'Ana' }, { id: 'b', name: 'Ben' }] } });
  app.act('toggleMergePick', 'a');
  app.act('toggleMergePick', 'b');
  app.act('typeMergeName', '');
  app.act('toggleMergePick', 'a');
  expect(app.read('mergeName')).toBe('Ben');
  app.act('typeMergeName', '');
  app.act('toggleMergePick', 'b');
  expect(app.read('mergeName')).toBe('');
});

function editingChat() {
  const messages = ['m1', 'm2'].map(id => ({ id, event: '', editUntil: 0 }));
  const app = contract(chat({ held: 'm1', heldEditText: 'Original', thread: { messages }, replyRoom: '', composerFocus: false }));
  app.act('startEdit');
  app.act('editDraft', ' Revised ');
  app.act('post');
  expect(app.sends.at(-1)).toMatchObject({ mutation: 'edited', args: ['!a', 'm1', 'Revised'] });
  expect(app.read('editing')).toBe('');
  return app;
}

test('a rejected edit restores the original and revised text and can be retried', () => {
  const app = editingChat();
  app.fail('edited');
  app.pass(10);
  expect([app.read('editing'), app.read('editOld'), app.read('editText')]).toEqual(['m1', 'Original', ' Revised ']);
  expect(app.calls).toContainEqual(['showModal', 'edit-refused']);
  app.act('post');
  app.answer('edited', { ok: true });
  app.pass(10);
  expect(app.read('editing')).toBe('');
  expect(app.calls.filter(c => c[0] === 'showModal')).toHaveLength(1);
});

test('a late failure offers the failed edit for copying without disturbing a newer composer', () => {
  for (const change of ['draft', 'switch', 'edit']) {
    const app = editingChat();
    if (change === 'switch') app.set({ openRoom: '!b' });
    if (change === 'edit') {
      app.set({ held: 'm2', heldEditText: 'Second' });
      app.act('startEdit');
    }
    if (change === 'draft') app.set({ composer: { ...chat().composer, text: 'A new draft' } });
    const before = app.read('composer');
    app.fail('edited');
    app.pass(10);
    expect([app.read('editing'), app.read('editText')]).toEqual(change === 'edit' ? ['m2', 'Second'] : ['', '']);
    expect(app.read('composer')).toEqual(before);
    app.act('copyRefusedEdit');
    expect(app.calls).toContainEqual(['copyText', ' Revised ']);
  }
});

test('holding another message cannot replace a changed edit', () => {
  const messages = ['m1', 'm2'].map(id => ({ id, event: '', editText: id, isEditable: true, editUntil: 0 }));
  const app = contract(chat({ held: 'm1', thread: { messages }, shown: 100 }));
  expect(app.read('heldCanEdit')).toBe(true);
  app.act('startEdit');
  app.act('editDraft', 'Still writing');
  app.set({ held: 'm2' });
  if (app.read('heldCanEdit')) app.act('startEdit');
  expect([app.read('editing'), app.read('editText')]).toEqual(['m1', 'Still writing']);
});

test('editing a formatted message starts from its Markdown, and says when saving drops the formatting', () => {
  const message = (more: object) => ({ id: 'm1', event: '', body: 'bold3', editText: 'bold3', editLosesFormatting: false, editUntil: 0, ...more });
  for (const [row, text, loses] of [[message({ editText: '**bold3**' }), '**bold3**', false], [message({ editLosesFormatting: true }), 'bold3', true], [message({}), 'bold3', false]] as const) {
    const app = contract(chat({ held: 'm1', thread: { messages: [row] }, replyRoom: '', composerFocus: false }));
    app.act('startEdit');
    expect([app.read('editText'), app.read('editLoses')]).toEqual([text, loses]);
    // nothing changed, so nothing goes, and the formatting stays.
    app.act('post');
    expect(app.sends).toEqual([]);
    app.act('startEdit');
    app.set({ held: 'm1' });
    app.act('startEdit');
    app.act('editDraft', `${text} now`);
    app.act('post');
    expect(app.sends.at(-1)).toMatchObject({ mutation: 'edited', args: ['!a', 'm1', `${text} now`] });
  }
});

test('closing anything over an edit keeps it and Back asks before discarding it', async () => {
  const read = (name: string) => Bun.file(new URL(`./${name}`, import.meta.url)).text();
  const source = await read('app.contract');
  // The root names a control's id, not an action. A swipe presses that control, or skips the actions when a screen has none.
  const id = source.match(/navigationBack="(\w+)"/)![1]!;
  expect(await read('chat.contract')).toContain(`button id="${id}" press=back`);
  const back = source.match(/unread=otherUnread, back=(\w+),/)![1]!;
  const room = [{ id: 1, name: 'home', params: [] }, { id: 2, name: 'room', params: ['!a'] }];
  const over = [['photo'], ['video'], ['portrait'], ['member'], ['reactions'], ['forward'], ['gifs'], ['camera'], ['later'], ['info'],
    ['info', 'photo'], ['info', 'video'], ['info', 'member'], ['info', 'editInfo'], ['info', 'customName'], ['info', 'numberName'], ['info', 'addMember'], ['info', 'chatBookmarks']];
  for (const names of [...over, []]) {
    const app = contract(chat({ held: 'm1', heldEditText: 'Original', thread: { messages: [{ id: 'm1', event: '' }] }, reading: false, replying: false, replyRoom: '',
      nav: [...room, ...names.map((name, i) => ({ id: 3 + i, name, params: ['!a', 'm2'] }))] }));
    app.act('startEdit');
    app.act('editDraft', 'Original, and more');
    for (const _ of names) app.act(back);
    expect([names, app.read('editing'), app.read('editText'), app.read('editOld')]).toEqual([names, 'm1', 'Original, and more', 'Original']);
    app.act(back);
    expect(app.calls).toContainEqual(['showModal', 'discard-edit']);
    expect(app.read('editText')).toBe('Original, and more');
    app.act('back');
    expect([app.read('editing'), app.read('editText')]).toEqual(['', '']);
    expect(app.sends).toEqual([]);
  }
});

// an edit refused after it was queued: the chat holds it, and tells it once it is open.
function refusedChat(more: Record<string, unknown> = {}) {
  const composer = { ...chat().composer, text: '' };
  return contract(chat({ liveChat: true, composer, recording: 'idle', replyRoom: '', composerFocus: false, thread: { messages: [], refusedEdit: { message: 'm1', text: '**Revised**' } }, ...more }),
    { withdrawnEdit: {} });
}

// the app's end drops the alert and the composer. The queue is on disk, so the edit it still holds is told again.
test('the queue keeps a refused edit until its alert is answered, with a free composer and with a new draft', () => {
  for (const text of ['', 'A new draft']) {
    const app = refusedChat({ composer: { ...chat().composer, text } });
    app.set({});
    app.pass(400);
    expect(app.calls).toContainEqual(['showModal', 'edit-refused']);
    expect(app.sends).toEqual([]);
    app.act('copyRefusedEdit');
    app.act('closeRefusedEdit');
    expect(app.calls).toContainEqual(['copyText', '**Revised**']);
    expect(app.sends).toMatchObject([{ mutation: 'withdrawnEdit', args: ['!a', 'm1'] }]);
  }
});

test('an edit refused after it was queued returns to a free composer once and is withdrawn', () => {
  const app = refusedChat();
  app.set({});
  app.pass(400);
  expect([app.read('editing'), app.read('editText')]).toEqual(['m1', '**Revised**']);
  app.act('closeRefusedEdit');
  // the saved text must not go behind the refused one: Save waits until that is out of the queue.
  app.act('post');
  expect(app.read('editing')).toBe('m1');
  expect(app.sends).toMatchObject([{ mutation: 'withdrawnEdit', args: ['!a', 'm1'] }]);
  app.set({ thread: { messages: [], refusedEdit: { message: '', text: '' } } });
  app.answer('withdrawnEdit', { ok: true });
  app.pass(400);
  expect(app.calls.filter(c => c[0] === 'showModal')).toEqual([['showModal', 'edit-refused']]);
  app.act('post');
  expect(app.sends.at(-1)).toMatchObject({ mutation: 'edited', args: ['!a', 'm1', '**Revised**'] });
});

test('a second refused edit waits until the alert with the first one\'s text closes', () => {
  const app = refusedChat({ composer: { ...chat().composer, text: 'A new draft' } });
  app.set({});
  app.pass(400);
  expect(app.read('editing')).toBe('');
  app.set({ thread: { messages: [], refusedEdit: { message: 'm2', text: 'Second' } } });
  app.pass(400);
  app.act('copyRefusedEdit');
  expect(app.calls).toContainEqual(['copyText', '**Revised**']);
  app.act('closeRefusedEdit');
  expect(app.sends).toMatchObject([{ mutation: 'withdrawnEdit', args: ['!a', 'm1'] }]);
  app.pass(400);
  expect(app.calls.filter(c => c[0] === 'showModal')).toHaveLength(1);
  app.answer('withdrawnEdit', { ok: true });
  app.pass(400);
  expect(app.calls.filter(c => c[0] === 'showModal')).toHaveLength(2);
  app.act('closeRefusedEdit');
  expect(app.sends.at(-1)).toMatchObject({ mutation: 'withdrawnEdit', args: ['!a', 'm2'] });
  app.act('copyRefusedEdit');
  expect(app.calls).toContainEqual(['copyText', 'Second']);
});

test('a refused edit retries withdrawal without taking over the chat again', () => {
  const app = refusedChat({ composer: { ...chat().composer, text: 'A new draft' } });
  app.set({});
  app.pass(400);
  app.act('closeRefusedEdit');
  for (const attempts of [2, 3]) {
    app.fail('withdrawnEdit');
    app.pass(5000);
    expect(app.calls.filter(c => c[0] === 'showModal')).toHaveLength(1);
    expect(app.sends).toHaveLength(attempts);
    expect(app.sends.at(-1)?.args).toEqual(['!a', 'm1']);
  }
  app.act('copyRefusedEdit');
  expect(app.calls).toContainEqual(['copyText', '**Revised**']);
  expect(app.sends).toHaveLength(3);
  app.set({ thread: { messages: [], refusedEdit: { message: '', text: '' } } });
  app.answer('withdrawnEdit', { ok: true });
  app.pass(5000);
  expect(app.calls.filter(c => c[0] === 'showModal')).toHaveLength(1);
});

test('an edit refused before queueing cannot overwrite a queued edit alert or withdraw it', () => {
  const app = refusedChat({ held: 'm2', heldEditText: 'Before', heldMessage: { id: 'm2', event: '' } });
  app.act('startEdit');
  app.act('editDraft', 'Second');
  app.act('post');
  app.pass(500);
  app.fail('edited');
  app.pass(500);
  expect(app.calls.filter(c => c[0] === 'showModal')).toHaveLength(1);
  app.act('copyRefusedEdit');
  expect(app.calls).toContainEqual(['copyText', 'Second']);
  app.act('closeRefusedEdit');
  expect(app.sends.map(s => s.mutation)).toEqual(['edited']);
  app.pass(500);
  app.act('copyRefusedEdit');
  expect(app.calls).toContainEqual(['copyText', '**Revised**']);
});

test('a withdrawal that ends under a newer alert leaves the newer text to copy', () => {
  const app = refusedChat({ composer: { ...chat().composer, text: 'A new draft' }, held: 'm2', heldEditText: 'Before', heldMessage: { id: 'm2', event: '' } });
  app.set({});
  app.pass(400);
  app.act('closeRefusedEdit');
  app.fail('withdrawnEdit');
  // Save is free until the withdrawal is tried again.
  app.act('startEdit');
  app.act('editDraft', 'Second');
  app.act('post');
  app.pass(1500);
  expect(app.sends.map(s => s.mutation)).toEqual(['withdrawnEdit', 'edited', 'withdrawnEdit']);
  app.fail('edited');
  app.pass(10);
  app.answer('withdrawnEdit', { ok: true });
  app.act('copyRefusedEdit');
  expect(app.calls.filter(c => c[0] === 'copyText')).toEqual([['copyText', 'Second']]);
});

test('a failed withdrawal never retries in another chat', () => {
  const app = refusedChat();
  app.set({});
  app.pass(400);
  app.act('closeRefusedEdit');
  app.fail('withdrawnEdit');
  app.set({ openRoom: '!b', roomVisit: 'other' });
  app.pass(5000);
  expect(app.sends).toHaveLength(1);
  expect(app.calls.filter(c => c[0] === 'showModal')).toHaveLength(2);
});

test('a refused edit whose chat was left under the alert stays in the queue and is told there again', () => {
  const app = refusedChat();
  app.set({});
  app.pass(400);
  app.set({ openRoom: '!b', roomVisit: 'other', thread: { messages: [], refusedEdit: { message: '', text: '' } } });
  app.act('closeRefusedEdit');
  app.pass(400);
  expect(app.sends).toEqual([]);
  app.set({ openRoom: '!a', roomVisit: 'back', thread: { messages: [], refusedEdit: { message: 'm1', text: '**Revised**' } } });
  app.pass(400);
  expect(app.calls.filter(c => c[0] === 'showModal')).toHaveLength(2);
  app.act('closeRefusedEdit');
  expect(app.sends).toMatchObject([{ mutation: 'withdrawnEdit', args: ['!a', 'm1'] }]);
});

test('a refused edit is not told while another chat, a kept copy or the inbox shows', () => {
  const app = refusedChat({ liveChat: false });
  app.set({});
  app.pass(400);
  expect(app.sends).toEqual([]);
  expect(app.calls).toEqual([]);
  app.set({ liveChat: true });
  app.pass(400);
  expect(app.calls).toContainEqual(['showModal', 'edit-refused']);
});

test('the first message that failed says it holds later ones, only while some wait', () => {
  const holder = (...states: string[]) =>
    contract(chat({ thread: { messages: states.map((state, i) => ({ id: `m${i}`, state })) } })).read('holdsQueue');
  expect(holder('sent', 'failed', 'sending', 'sending')).toBe('m1');
  expect(holder('failed', 'failed', 'sending')).toBe('m0');
  expect(holder('sent', 'failed')).toBe('');
  expect(holder('sent', 'sending')).toBe('');
  expect(holder('sent', 'waiting', 'sending')).toBe('');
  expect(holder('failed', 'waiting')).toBe('m0');
});
