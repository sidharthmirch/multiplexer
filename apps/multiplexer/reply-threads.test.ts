import { expect, test } from 'bun:test';
import { withReplyThreads } from './reply-threads.ts';

const message = (event: string, replyEvent = '') => ({
  id: 'item-' + event, presentationId: 'row-' + event, event, replyEvent,
  isDeleted: false, waitingForKey: false, isOwn: false, sender: 'a', time: 1,
  hasReply: !!replyEvent, replyName: replyEvent ? 'Ana' : '', replyBody: replyEvent ? 'Yes' : '',
});

test('each parent counts only its descendants, including pending replies', () => {
  const messages = [
    { ...message('root'), isOwn: true }, message('first', 'root'), message('unrelated'),
    { ...message('', 'first'), id: 'local', presentationId: 'queued' },
    message('second', 'root'), message('nested', 'local'),
  ];
  const rows = withReplyThreads(messages);
  expect(rows.map(m => m.id)).toEqual(messages.map(m => m.id));
  expect(rows.map(m => m.replyRoot)).toEqual(['root', 'root', '', 'root', 'root', 'root']);
  expect(rows.map(m => m.replyCount)).toEqual([4, 2, 0, 1, 0, 0]);
  expect(rows.map(m => m.replyAdjacent)).toEqual([false, true, false, false, false, false]);
  expect(rows.map(m => m.replyOwn)).toEqual([false, true, false, false, true, false]);
  expect(messages[0]).not.toHaveProperty('replyCount');
  expect(withReplyThreads(rows)).toEqual(rows);
});

test('an unloaded parent groups replies and keeps an already resolved quote', () => {
  const replies = [
    { ...message('a', 'older'), replyOwn: true },
    message('b', 'a'),
    { ...message('c'), replyEvent: 'older' },
  ];
  const rows = withReplyThreads(replies);
  expect(rows.map(m => m.replyRoot)).toEqual(['older', 'older', 'older']);
  expect(rows[0]).toMatchObject({ replyCount: 1, replyOwn: true, replyBody: 'Yes', replyAdjacent: false });
  expect(rows[1].replyAdjacent).toBe(true);
  expect(rows[2]).toMatchObject({ hasReply: false, replyName: '', replyBody: '', replyOwn: false });
  const paged = withReplyThreads([message('older', 'original'), ...replies, message('original')]);
  expect(paged.map(m => m.replyRoot)).toEqual(Array(5).fill('original'));
  expect(paged.map(m => m.replyCount)).toEqual([3, 1, 0, 0, 4]);
  expect(paged[1]).toMatchObject({ replyOwn: false, replyAdjacent: true });
});

test('only pending parents use local aliases, with server identities taking priority', () => {
  const pending = { ...message(''), id: 'local', presentationId: 'queued' };
  const children = [message('a', 'local'), message('b', 'queued')];
  const rows = withReplyThreads([pending, ...children]);
  expect(rows.map(m => m.replyRoot)).toEqual(['queued', 'queued', 'queued']);
  expect(rows[0].replyCount).toBe(2);
  expect(rows[1].replyAdjacent).toBe(true);
  const confirmed = withReplyThreads([{ ...pending, event: 'server' }, ...children]);
  expect(confirmed.map(m => m.replyRoot)).toEqual(['', 'local', 'queued']);
  expect(confirmed[0].replyCount).toBe(0);
  const collision = withReplyThreads([pending, message('local'), ...children]);
  expect(collision.map(m => m.replyCount)).toEqual([1, 1, 0, 0]);
  expect(collision[2].replyAdjacent).toBe(true);
});

test('an ambiguous pending id never arbitrarily chooses which parent to quote', () => {
  const pending = { ...message(''), id: 'duplicate' };
  const rows = withReplyThreads([
    { ...pending, presentationId: 'first' }, { ...pending, presentationId: 'second' },
    message('reply', 'duplicate'), message('other', 'second'),
    { ...pending, id: 'only-id', presentationId: '' }, message('last', 'only-id'),
  ]);
  expect(rows.map(m => m.replyCount)).toEqual([0, 1, 0, 0, 1, 0]);
  expect(rows[2]).toMatchObject({ replyRoot: 'duplicate', replyAdjacent: false });
  expect(rows[5]).toMatchObject({ replyRoot: 'only-id', replyAdjacent: true });
});

test('a deleted or encrypted parent never exposes a cached quotation', () => {
  for (const flag of ['isDeleted', 'waitingForKey'] as const) {
    const parent = { ...message('a', 'older'), isOwn: true, [flag]: true };
    const child = message('b', 'a');
    const rows = withReplyThreads([parent, child]);
    for (const row of rows) {
      expect(row).toMatchObject({ replyRoot: 'older', hasReply: false, replyName: '', replyBody: '' });
    }
    expect(rows[1]).toMatchObject({ replyOwn: true, replyEvent: 'a', replyAdjacent: true });
    expect(child.replyBody).toBe('Yes');
  }
});

test('duplicate events count once, distinct events sharing an item id stay separate', () => {
  const rows = withReplyThreads([
    message('a'), message('b', 'a'), { ...message('b', 'a'), id: 'replacement' },
    { ...message('c', 'b'), id: 'replacement' },
    { ...message('d'), hasReply: true, replyName: 'Ana', replyBody: 'Yes' },
  ]);
  expect(rows.map(m => m.replyCount)).toEqual([2, 1, 1, 0, 0]);
  expect(rows.map(m => m.replyRoot)).toEqual(['a', 'a', 'a', 'a', '']);
  expect(rows.map(m => m.replyAdjacent)).toEqual([false, true, false, true, false]);
});

test('malformed cycles cannot invent descendants or poison valid branches', () => {
  const rows = withReplyThreads([
    message('self', 'self'), message('a', 'b'), message('b', 'a'),
    message('valid', 'b'), message('end', 'valid'),
  ]);
  expect(rows.map(m => m.replyRoot)).toEqual(['', '', 'b', 'b', 'b']);
  expect(rows.map(m => m.replyCount)).toEqual([0, 0, 2, 1, 0]);
  expect(rows.map(m => m.replyAdjacent)).toEqual([false, false, false, true, true]);
});

test('a long chain needs no recursion', () => {
  const messages = Array.from({ length: 12000 }, (_, i) => message(String(i), i ? String(i - 1) : ''));
  const rows = withReplyThreads(messages);
  expect(rows[0].replyCount).toBe(messages.length - 1);
  expect(rows.at(-1)).toMatchObject({ replyRoot: '0', replyCount: 0 });
});

test('a loaded original with no text is named by what it is, when its quote is not fetched', () => {
  for (const [media, line] of [
    [{ isImage: true }, 'Photo'], [{ isVideo: true }, 'Video'], [{ isSticker: true }, 'Sticker'],
    [{ isAudio: true, fileName: 'note.ogg' }, 'Voice message'], [{ fileName: 'plan.pdf' }, 'plan.pdf'],
  ] as const) {
    const parent = { ...message('a'), body: '', ...media };
    const child = { ...message('b', 'a'), hasReply: false, replyName: '', replyBody: '' };
    const rows = withReplyThreads([parent, child]);
    expect(rows[1]).toMatchObject({ hasReply: true, replyBody: line });
    expect(withReplyThreads(rows)).toEqual(rows);
  }
  // a fetched quote and a caption keep their own words.
  const captioned = { ...message('a'), body: 'Look', isImage: true };
  expect(withReplyThreads([captioned, { ...message('b', 'a'), hasReply: false, replyBody: '' }])[1].replyBody).toBe('Look');
  expect(withReplyThreads([{ ...message('a'), body: '', isImage: true }, message('b', 'a')])[1].replyBody).toBe('Yes');
});

test('a loaded original that cannot be quoted says why, and never its old words', () => {
  for (const [flag, note] of [['isDeleted', 'Message deleted'], ['waitingForKey', 'Encrypted message']] as const) {
    const parent = { ...message('a'), body: 'Old words', [flag]: true };
    const rows = withReplyThreads([parent, message('b', 'a')]);
    expect(rows[1]).toMatchObject({ hasReply: false, replyBody: '', replyName: '', replyNote: note });
    expect(withReplyThreads(rows)).toEqual(rows);
  }
  // a deletion wins over a copy of the same event that was only unreadable.
  const copies = [{ ...message('a'), waitingForKey: true }, { ...message('a'), isDeleted: true }, message('b', 'a')];
  expect(withReplyThreads(copies)[2].replyNote).toBe('Message deleted');
});

test('an original that is unloaded or unfetched gives no note', () => {
  const unloaded = { ...message('b', 'gone'), hasReply: false, replyName: '', replyBody: '' };
  const rows = withReplyThreads([unloaded, { ...message('c', 'gone'), replyBody: 'Message deleted' }, message('d')]);
  expect(rows.map(m => m.replyNote)).toEqual(['', '', '']);
  expect(rows[0].hasReply).toBe(false);
  // what the server fetched for an unloaded original stays, with its sender's name.
  expect(rows[1]).toMatchObject({ hasReply: true, replyName: 'Ana', replyBody: 'Message deleted' });
});
