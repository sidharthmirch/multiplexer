import { expect, mock, test } from 'bun:test';
import type { Result, Write } from './app.contract.d.ts';

mock.module('@exact/clipboard', () => ({ ClipboardItem: class {}, write: async () => {} }));
mock.module('@exact/notifications', () => ({
  clearAppBadge: async () => {}, closeNotification: async () => {}, notificationStatus: async () => ({}),
  setAppBadge: async () => {}, showNotification: async () => {},
}));
const { answer, overlay } = await import('./app.ts');
const args = ['room', true, 'Test room', 0, 'matrix', 'thread'] as const;
const empty: Result<'loadMessages'> = {
  room: 'room', atStart: true, group: false, firstUnread: '', openAtUnread: false, settling: false, cached: false, messages: [],
};
const send = (token: string, body = 'Same text', room = 'room', replyTo = ''): Write => ({
  id: Number(token.slice(-1)), mutation: 'sent', source: 'sendMessage',
  args: [room, body, replyTo, token, '@test:example.org', 1000], answered: false, keep() {},
});
const project = (base: Result<'loadMessages'>, writes: Write[]) => overlay('loadMessages', [...args], base, writes) ?? base;
const nativeMessage = (id: string) => ({
  id, event: '$' + id, sender: '@test:example.org', senderName: 'You', isOwn: true, time: 1000,
  state: 'sent', body: 'Hello', audio: {}, video: {}, file: {}, reply: {}, readers: [],
});
const load = (messages: unknown[]) => {
  const native = { available: true, watch() {}, later: async () => ({ atStart: true, settling: false, firstUnread: '', messages }) };
  return answer('loadMessages', [...args], {} as never, {} as never, native as never);
};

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
  const queued = { ...send('send-1'), answered: true, reply: { ok: true, id: 'native-91', room: 'room' }, keep } as Write;
  const pending = project(empty, [queued]);
  expect(pending.messages).toHaveLength(1);
  expect(keep).toHaveBeenCalledTimes(1);
  const echo = { ...pending.messages[0], id: 'native-91' };
  expect(project({ ...empty, messages: [echo] }, [queued]).messages).toEqual([echo]);
  expect(keep).toHaveBeenCalledTimes(1);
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

test('a sent message is named by its event, also from a copy saved with its row number', async () => {
  const thread = await load([{ ...nativeMessage('a'), id: '12' }, { ...nativeMessage(''), id: 'send-1', presentationId: 'send-1', event: '', state: 'sending' }]) as Result<'loadMessages'>;
  expect(thread.messages.map(m => m.id)).toEqual(['$a', 'send-1']);
  expect(thread.messages.map(m => m.presentationId)).toEqual(['$a', 'send-1']);
});

// the view's own expression for a function or derive, as JavaScript.
const view = await Bun.file(new URL('./app.contract', import.meta.url)).text();
const expression = (name: string) => new RegExp(`^ *(?:fn|derive) ${name}\\b(?:\\(.*?\\): \\S+)? = (.+)`, 'm').exec(view)![1]!
  .replace(/\band\b/g, '&&').replace(/\bor\b/g, '||').replace(/\bnot /g, '!')
  .replace(/match (.+?) \{ case some\(m\) => (.+), case none => (.+) \}/g, '(m => m ? $2 : $3)($1)');

test('a menu held open on a message stays on it as it is sent', () => {
  const menu = (held: string, message: object) => new Function('thread', 'held', 'heldOwn', 'within', 'shown', `
    const first = list => list[0], isMessage = (m, id) => ${expression('isMessage')};
    const heldMessage = ${expression('heldMessage')};
    return { message: heldMessage?.id, forward: ${expression('heldCanForward')}, delete: ${expression('heldCanDelete')} };
  `)({ messages: [{ ...project(empty, [send('send-9')]).messages[0], id: '$other', event: '$other' }, message] }, held, true, () => true, 0);
  const pending = project(empty, [send('send-1')]).messages[0]!;
  expect(menu('send-1', pending)).toEqual({ message: 'send-1', forward: false, delete: true });
  expect(menu('send-1', { ...pending, id: '$event', event: '$event', state: 'sent' })).toEqual({ message: '$event', forward: true, delete: true });
  // Delete sends the held id, which MatrixCore takes for the same message (MessageIdentityTests).
  expect(view).toMatch(/action askDeleteMessage\n    deleting = held\n/);
  expect(view).toMatch(/send deletedMessage = deleteMessage\(openRoom, deleting\)/);
});
