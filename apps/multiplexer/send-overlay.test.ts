import { expect, mock, test } from 'bun:test';
import { onDevice } from './native-stand-in.ts';
import type { Result, Write } from './app.contract.d.ts';

mock.module('@exact/clipboard', () => ({ ClipboardItem: class {}, write: async () => {} }));
mock.module('@exact/notifications', () => ({
  clearAppBadge: async () => {}, closeNotification: async () => {}, notificationStatus: async () => ({}),
  setAppBadge: async () => {}, showNotification: async () => {},
}));
const app = await import('./app.ts');
const answer = onDevice(app.answer);
const { overlay } = app;
const args = ['room', true, 'Test room', 0, 'matrix', 'thread'] as const;
const empty: Result<'loadMessages'> = {
  room: 'room', atStart: true, atEnd: true, group: false, firstUnread: '', openAtUnread: false, settling: false, cached: false, expiredSendThrough: 0, refusedEdit: { message: '', text: '' }, messages: [],
};
const send = (token: string, body = 'Same text', room = 'room', replyTo = ''): Write => ({
  id: Number(token.slice(-1)), mutation: 'sent', source: 'sendMessage',
  args: [room, body, replyTo, token, '@test:example.org', 1000], answered: false, keep() {},
});
const [, ...chatArgs] = args;
const project = (base: Result<'loadMessages'>, writes: Write[]) => overlay('loadMessages', [base.room, ...chatArgs], base, writes) ?? base;
const nativeMessage = (id: string) => ({
  id, event: '$' + id, sender: '@test:example.org', senderName: 'You', isOwn: true, time: 1000,
  state: 'sent', body: 'Hello', audio: {}, video: {}, file: {}, reply: {}, readers: [],
});
const load = (messages: unknown[]) => {
  const native = { available: true, watch() {}, later: async () => ({ atStart: true, settling: false, firstUnread: '', messages }) };
  return answer('loadMessages', [...args], {} as never, {} as never, native as never);
};

test('an optimistic send appears only after history returns to live', () => {
  const writes = [send('send-1')];
  expect(project({ ...empty, atEnd: false }, writes).messages).toEqual([]);
  expect(project(empty, writes).messages.map(m => m.presentationId)).toEqual(['send-1']);
});

test('send makes room immediately and identical sends have separate row identities', () => {
  const thread = project(empty, [send('send-1'), send('send-2')]);
  expect(thread.messages.map(m => m.presentationId)).toEqual(['send-1', 'send-2']);
  expect(thread.messages.map(m => m.body)).toEqual(['Same text', 'Same text']);
  expect(thread.messages[0].endsRun).toBe(false);
  expect(thread.messages[0].status).toBe('');
  expect(thread.messages[1].startsGroup).toBe(false);
  expect(thread.messages[1].state).toBe('sending');
  expect(thread.messages[1].status).toBe('Sending…');
  expect(thread.messages[1].ticks).toBe(0);
  expect(empty.messages).toEqual([]);
});

test('a native echo arriving before the send reply replaces only its matching presentation', () => {
  const writes = [send('send-1'), send('send-2')];
  const pending = project(empty, writes);
  const echo = { ...pending.messages[0], id: 'native-91', event: '$event', state: 'sent' };
  const thread = project({ ...empty, messages: [echo] }, writes);
  expect(thread.messages.map(m => m.id)).toEqual(['native-91', 'send-2']);
  expect(thread.messages.map(m => m.presentationId)).toEqual(['send-1', 'send-2']);
  expect(thread.messages[0].event).toBe('$event');
});

test('a successful enqueue remains visible until its echo is in the read answer', () => {
  const keep = mock(() => {});
  const queued = { ...send('send-1'), answered: true, reply: { ok: true, id: 'send-1', room: 'room' }, keep } as Write;
  const pending = project(empty, [queued]);
  expect(pending.messages).toHaveLength(1);
  expect(keep).toHaveBeenCalledTimes(1);
  const echo = { ...pending.messages[0], id: 'native-91' };
  expect(project({ ...empty, messages: [echo] }, [queued]).messages).toEqual([echo]);
  expect(keep).toHaveBeenCalledTimes(1);
});

test.each([undefined, 'another-id'])('an accepted send without a usable identity or deadline (%j) stops projecting', async id => {
  const keep = mock(() => {});
  const write = send('send-1');
  expect(project(empty, [write]).messages).toMatchObject([{ state: 'sending' }]);
  const accepted = { ...write, answered: true, reply: { ok: true, id, room: 'room' }, keep } as Write;
  expect(project(empty, [accepted])).toBe(empty);
  const remote = await load([{ ...nativeMessage('remote'), body: 'Same text' }]);
  expect(project(remote, [accepted])).toBe(remote);
  expect(keep).not.toHaveBeenCalled();
});

const timedOut = (write: Write, echoUntil = Date.now() + 12_000, keep = mock(() => {})) =>
  ({ ...write, answered: true, reply: { ok: true, id: '', room: 'room', echoUntil }, keep }) as Write;

test('an accepted send with a late echo keeps the same row and position through acknowledgment', () => {
  const write = send('send-31', 'Late text');
  const pending = project(empty, [write]);
  const acknowledged = timedOut(write);
  expect(project(empty, [acknowledged])).toEqual(pending);
  expect(acknowledged.keep).toHaveBeenCalledTimes(1);
  const echo = { ...pending.messages[0], id: '$late', event: '$late', state: 'sent' };
  expect(project({ ...empty, messages: [echo] }, [acknowledged]).messages).toEqual([echo]);
});

test('a missing echo stops projecting when its grace period has elapsed', () => {
  const write = send('send-32', 'No echo');
  expect(project(empty, [write]).messages).toHaveLength(1);
  const expired = timedOut(write, 13_000);
  const refreshed = { ...empty, expiredSendThrough: 13_000 };
  expect(project(refreshed, [expired])).toBe(refreshed);
  expect(expired.keep).not.toHaveBeenCalled();
});

test('a new native row without a shared id replaces at most one identical timed-out send', async () => {
  const first = send('send-33');
  const second = send('send-34');
  const alreadySent = { ...nativeMessage('old'), presentationId: 'old-transaction', body: 'Same text' };
  const original = await load([alreadySent]);
  expect(project(original, [first, second]).messages).toHaveLength(3);
  const old = timedOut(first);
  const next = timedOut(second);
  expect(project(original, [old, next]).messages.map(m => m.presentationId)).toEqual([
    'old-transaction', 'send-33', 'send-34',
  ]);
  const native = { ...nativeMessage('first'), presentationId: 'first-transaction', body: 'Same text' };
  const base = await load([alreadySent, native]);
  expect(project(base, [old, next]).messages.map(m => [m.presentationId, m.state])).toEqual([
    ['old-transaction', 'sent'], ['first-transaction', 'sent'], ['send-34', 'sending'],
  ]);
  expect(project(base, [next]).messages.map(m => m.presentationId)).toEqual([
    'old-transaction', 'first-transaction', 'send-34',
  ]);
  const other = { ...empty, room: 'another-room' };
  expect(project(other, [old, next])).toBe(other);
});

test('a refused enqueue removes its placeholder and never alters another room', () => {
  const refused = { ...send('send-1'), answered: true } as Write;
  expect(project(empty, [refused]).messages).toEqual([]);
  expect(project(empty, [send('send-1', 'Same text', 'another-room')])).toBe(empty);
});

const recording = {
  recording: 'take', path: 'app:/tmp/note.ogg', duration: 7450, seconds: 7, size: 42000, waveform: [0.2, 1, 0.4], bars: [],
};
const voice = (token: string, replyTo = ''): Write => ({
  id: 3, mutation: 'sentVoice', source: 'sendVoice',
  args: ['room', recording, replyTo, token, '@test:example.org', 1010],
  answered: false, keep() {},
});

test('a voice reply quotes the selected message without adding a caption', () => {
  const first = { ...project(empty, [send('send-1')]).messages[0], id: '1', event: 'event-1', state: 'sent' };
  const { messages } = project({ ...empty, messages: [first] }, [voice('voice-2', '1')]);
  expect(messages[1]).toMatchObject({ isAudio: true, body: '', hasReply: true, replyEvent: 'event-1', replyBody: first.body });
});

test('a text reply can show its voice quote before the remote event arrives', () => {
  const note = { ...project(empty, [voice('voice-1')]).messages[0], id: '1', event: 'event-1', state: 'sent' };
  const reply = send('send-2', 'Good idea', 'room', '1');
  const { messages } = project({ ...empty, messages: [note] }, [reply]);
  expect(messages[1]).toMatchObject({ hasReply: true, replyEvent: 'event-1', replyBody: 'Voice message' });
});

test('voice enqueue passes the prepared file and presentation id to the native queue', async () => {
  const later = mock(async (_request: unknown) => ({ ok: true }));
  const request = voice('voice-1', 'quoted');
  if (request.source !== 'sendVoice') throw new Error('expected a voice write');
  await answer('sendVoice', request.args, {} as never, {} as never, { available: true, later } as never);
  expect(later.mock.calls).toEqual([[{
    op: 'sendVoice', roomId: 'room', path: recording.path, recording: recording.recording, duration: recording.duration, size: recording.size,
    waveform: recording.waveform, replyTo: 'quoted', presentationId: 'voice-1',
  }]]);
});

test('an outgoing voice note uses the prepared waveform and reconciles independently of text', () => {
  const writes = [send('send-1'), voice('voice-2')];
  const pending = project(empty, writes);
  expect(pending.messages.map(m => m.presentationId)).toEqual(['send-1', 'voice-2']);
  const note = pending.messages[1];
  expect(note.isAudio).toBe(true);
  expect(note.seconds).toBe(7);
  expect(note.bars).toHaveLength(32);
  expect(note.bars.map(b => b.level)).toContain(1);
  expect(note.body).toBe('');
  const echo = { ...note, id: 'native-2', event: 'event-2', state: 'sent' };
  expect(project({ ...pending, messages: [pending.messages[0], echo] }, writes).messages).toEqual([pending.messages[0], echo]);
  expect(project(empty, [{ ...voice('voice-3'), answered: true } as Write]).messages).toEqual([]);
});

test('the last confirmed receipt stays on its own message during a new send', () => {
  const old = { ...project(empty, [send('send-1')]).messages[0], id: 'old', state: 'sent', status: 'Delivered', ticks: 2 };
  const thread = project({ ...empty, messages: [old] }, [voice('voice-2'), send('send-3')]);
  expect(thread.messages.map(m => m.status)).toEqual(['Delivered', '', 'Sending…']);
  expect(thread.messages.map(m => m.ticks)).toEqual([2, 0, 0]);
});

test('a pending text or voice note breaks the read run until the reader catches up', async () => {
  const seen = { ...nativeMessage('first'), readers: [{ name: 'Ana', time: 1100 }] };
  const base = await load([seen]);
  for (const write of [send('send-2'), voice('voice-2')]) {
    const pending = project(base, [write]);
    expect(pending.messages).toMatchObject([
      { status: 'Read', statusTime: 1100, endsRun: true, readBreak: true },
      { status: 'Sending…', ticks: 0, readBreak: false, isAudio: write.source === 'sendVoice' },
    ]);
    const echo = {
      ...nativeMessage('second'), presentationId: pending.messages[1].presentationId,
      audio: write.source === 'sendVoice' ? recording : {}, readers: [{ name: 'Ana', time: 1800 }],
    };
    expect(project(await load([seen, echo]), [write]).messages).toMatchObject([
      { status: '', ticks: 0, endsRun: false, readBreak: false },
      { status: 'Read', statusTime: 1800, ticks: 3, readBreak: false },
    ]);
  }
  expect(base.messages[0].readBreak).toBe(false);
});

test('pending voice and nested text replies count once through both native echoes', async () => {
  const root = nativeMessage('root');
  const note = voice('voice-2', root.event);
  const pending = project(await load([root]), [note]);
  expect(pending.messages).toMatchObject([
    { replyRoot: '$root', replyCount: 1, endsRun: true },
    { replyRoot: '$root', replyCount: 0, replyAdjacent: true, replyOwn: true, isAudio: true },
  ]);
  const nativeNote = {
    ...nativeMessage('note'), presentationId: 'voice-2', audio: recording, body: '',
    reply: { event: '$root', body: root.body, isOwn: true },
  };
  const writes = [note, send('send-3', 'Thanks', 'room', '$note')];
  const nativeText = {
    ...nativeMessage('text'), presentationId: 'send-3', body: 'Thanks',
    reply: { event: '$note', body: 'Voice message', isOwn: true },
  };
  for (const rows of [[root, nativeNote], [root, nativeNote, nativeText]]) {
    const { messages } = project(await load(rows), writes);
    expect(messages).toHaveLength(3);
    expect(messages).toMatchObject([
      { replyRoot: '$root', replyCount: 2, replyAdjacent: false },
      { replyRoot: '$root', replyCount: 1, replyAdjacent: true, endsRun: true },
      { replyRoot: '$root', replyCount: 0, replyAdjacent: true, replyEvent: '$note' },
    ]);
  }
});

test('an outstanding reply keeps its pending target when the parent gains a native id', async () => {
  const writes = [send('send-1'), voice('voice-2', 'send-1')];
  const parent = { ...nativeMessage('root'), presentationId: 'send-1' };
  for (const base of [empty, await load([{ ...parent, event: '', state: 'sending' }]), await load([parent])]) {
    const { messages } = project(base, writes);
    expect(messages[0].replyCount).toBe(1);
    expect(messages[1]).toMatchObject({ replyAdjacent: true, replyEvent: messages[0].event || 'send-1' });
  }
});

test('a restored reply to older history keeps the event without inventing quote text', () => {
  const { messages } = project(empty, [send('send-1', 'Reply', 'room', '$older')]);
  expect(messages[0]).toMatchObject({
    replyEvent: '$older', replyRoot: '$older', replyAdjacent: false, hasReply: false, replyBody: '',
  });
});

test('the loaded original supplies an unresolved preview while the server loads its quote', async () => {
  const parent = { ...nativeMessage('parent'), body: 'Fresh text', senderName: 'Ana', isOwn: false };
  const reply = { ...nativeMessage('child'), reply: { event: '$parent' } };
  expect((await load([parent, reply])).messages[1]).toMatchObject({
    hasReply: true, replyBody: parent.body, replyName: 'Ana', replyOwn: false, replyRoot: '$parent',
  });
  expect((await load([{ ...parent, isDeleted: true }, reply])).messages[1]).toMatchObject({
    hasReply: false, replyBody: '', replyName: '',
  });
});

test('a pending reply breaks the run before it only in a one-to-one chat', async () => {
  const other = { ...nativeMessage('other'), sender: '@ana:example.org', senderName: 'Ana', isOwn: false };
  const messages = [other, nativeMessage('mine')];
  const native = { available: true, watch() {}, later: async () => ({ atStart: true, settling: false, firstUnread: '', messages }) };
  const group = await answer('loadMessages', ['room', false, 'Test room', 0, 'matrix', 'thread'], {} as never, {} as never, native as never);
  const write = send('send-1', 'Reply', 'room', '$other');
  expect(group.group).toBe(true);
  expect((overlay('loadMessages', ['room', false, 'Test room', 0, 'matrix', 'thread'], group, [write]) ?? group).messages[1].endsRun).toBe(false);
  expect(project(await load(messages), [write]).messages[1].endsRun).toBe(true);
});
