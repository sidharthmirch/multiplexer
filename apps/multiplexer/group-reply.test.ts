// a group's reply: its quote in the reply's own column (group-reply.contract). A one-to-one chat keeps its curve.
import { expect, mock, test } from 'bun:test';
import { attr, contract, paths, view } from './contract-harness.ts';

mock.module('@exact/clipboard', () => ({ ClipboardItem: class {}, write: async () => {} }));
mock.module('@exact/notifications', () => ({
  clearAppBadge: async () => {}, closeNotification: async () => {}, notificationStatus: async () => ({}),
  setAppBadge: async () => {}, showNotification: async () => {},
}));
const { threadOf } = await import('./app.ts');

const reply = { replyRoot: '$root', replyEvent: '$parent', replyOwn: false, isOwn: false, isDeleted: false, waitingForKey: false };

// a message as the native side answers it.
const native = (id: string, more: object = {}) => ({
  id, event: '$' + id, sender: '@ana:s', senderName: 'Ana', senderPicture: '', isOwn: false, time: 1000, state: 'sent', body: 'Hello',
  isImage: false, image: '', imageWidth: 0, imageHeight: 0, waitingForKey: false, isEdited: false, isDeleted: false, isEditable: false,
  isSticker: false, video: {}, poster: '', audio: {}, file: {}, reply: {}, readers: [], reactions: [], progress: -1, ...more,
});
const thread = (messages: object[], name = 'Trip', direct = false, kind = '') => threadOf({ atStart: true, settling: false, firstUnread: '', messages } as never,
  '!room', direct, name, 0, 'matrix', false, false, kind);

test('a group reply keeps no inset, whoever wrote either message; a one-to-one same-side reply keeps its 54', () => {
  const inset = contract().read('replyInset') as (m: object, group: boolean) => number;
  for (const isOwn of [true, false])
    for (const replyOwn of [true, false]) {
      expect(inset({ ...reply, isOwn, replyOwn }, true)).toBe(0);
      expect(inset({ ...reply, isOwn, replyOwn }, false)).toBe(isOwn === replyOwn ? 54 : 0);
    }
});

test('a group draws GroupQuote in place of Quote, also under its parent; a one-to-one chat the reverse', () => {
  const app = contract();
  const row = view('app.contract', 'column id=`row-${m.id}`');
  const drawn = (group: boolean, m: object) => paths(row, code => /^(Group)?Quote\(/.test(code))
    .filter(path => path.every(n => !n.code.startsWith('if ') || app.eval(n.code.slice(3), { thread: { group }, m })))
    .map(path => path.at(-1)!.code.split('(')[0]);
  for (const replyAdjacent of [false, true]) {
    expect(drawn(true, { ...reply, replyAdjacent })).toEqual(['GroupQuote']);
    expect(drawn(false, { ...reply, replyAdjacent })).toEqual(['Quote']);
  }
  // the reply itself deleted or unreadable, or no reply at all.
  for (const none of [{ isDeleted: true }, { waitingForKey: true }, { replyEvent: '' }, { replyRoot: '' }])
    for (const group of [true, false]) expect(drawn(group, { ...reply, ...none })).toEqual([]);
  // an outside sender name, then the quote, then the bubble.
  const codes = row.children.flatMap(function all(n): string[] { return [n.code, ...n.children.flatMap(all)]; });
  const at = (head: string) => codes.findIndex(c => c.startsWith(head));
  expect(at('text m.senderName')).toBeLessThan(at('GroupQuote('));
  expect(at('GroupQuote(')).toBeLessThan(at('row position="relative" max-width="78.4%"'));
});

test('three consecutive group replies use compact chips until their originals resolve', () => {
  const replies = ['Ana', 'Bo', 'Cy'].map((senderName, i) => native(`reply-${i}`, {
    sender: `@member${i}:s`, senderName, time: 3000 + i, reply: { event: `$original-${i}` },
  }));
  const app = contract();
  const row = view('app.contract', 'column id=`row-${m.id}`');
  const quotePaths = paths(row, code => /^(Group)?Quote\(/.test(code));
  const quotes = (fixture: ReturnType<typeof thread>) => fixture.messages.map(m => {
    const locals = { thread: fixture, m };
    return quotePaths
      .filter(path => path.every(node => !node.code.startsWith('if ') || app.eval(node.code.slice(3), locals)))
      .map(path => {
        const node = path.at(-1)!;
        return [node.code.split('(')[0], app.eval(attr(node, 'body')!, locals), app.eval(attr(node, 'note')!, locals)];
      });
  });
  expect(quotes(thread(replies))).toEqual(Array.from({ length: 3 }, () => [['GroupQuote', '', 'Reply']]));
  const original = native('original-1', { time: 2000, body: 'Meet at noon' });
  expect(quotes(thread([original, ...replies]))).toEqual([
    [], [['GroupQuote', '', 'Reply']], [['GroupQuote', 'Meet at noon', 'Reply']], [['GroupQuote', '', 'Reply']],
  ]);
});

test('a group reply breaks no run before it; a one-to-one reply does', () => {
  const messages = [native('first'), native('second', { reply: { event: '$first', body: 'Hello' } })];
  expect(thread(messages).messages.map(m => m.endsRun)).toEqual([false, true]);
  expect(thread(messages, 'Ana').messages.map(m => m.endsRun)).toEqual([true, true]);
});

test('a merged chat is grouped by the open room, not by the name the merged chat shows', async () => {
  expect(thread([native('a')], 'Ana').group).toBe(false);
  const app = await Bun.file(new URL('./app.contract', import.meta.url)).text();
  expect(app).toContain('loadMessages(openRoom, openIsDirect, openRoomName,');
});

test('the strip wraps inside the bubble row\'s own width, and a long quote cuts at two lines', async () => {
  const button = view('group-reply.contract', 'button appearance="none"');
  const row = view('app.contract', 'row position="relative" max-width="78.4%"');
  // the bubble row's limit is its content's: another's quote adds the gutter the button holds.
  const width = attr(button, 'max-width')!;
  expect(contract().eval(width, { outgoing: true })).toBe(JSON.parse(attr(row, 'max-width')!));
  expect(contract().eval(width, { outgoing: false })).toBe('calc(78.4% + 42px)');
  expect(attr(button, 'box-sizing')).toBe('"border-box"');
  // another's strip starts past the gutter, with its own width inside the same limit.
  expect(button.code).toContain('padding-bottom=5');
  expect(view('group-reply.contract', 'column width=senderGutter()').code).toContain('flex-shrink=0');
  const file = await Bun.file(new URL('./group-reply.contract', import.meta.url)).text();
  expect(file).toContain('text name font-size="0.75rem" line-height=1.25');
  expect(file).not.toContain('line-clamp=1');
  expect(file).toContain('text body font-size="0.75rem" line-height=1.25');
  expect(file).toContain('line-clamp=2');
  // Exact draws a text that only inherits its size at another one: every line-height comes with its size.
  for (const line of file.split('\n').filter(l => l.includes('line-height='))) expect(line).toContain('font-size=');
  expect(file).not.toContain('svg');
  // no name, no empty line.
  expect(file).toMatch(/if name != ""\n +text name /);
});

test('the quote\'s target is 44 points or more, its extra height above the chip and never over the bubble', () => {
  const button = view('group-reply.contract', 'button appearance="none"');
  expect([attr(button, 'min-width'), attr(button, 'min-height'), attr(button, 'justify-content')]).toEqual(['44', '44', '"flex-end"']);
  const app = contract();
  const margin = /margin-top=(\(.*\))$/.exec(button.code)![1]!;
  // a chip: 16 of padding, a 0.9375rem line (0.75rem at 1.25) and the 5 point gap.
  expect(app.eval(margin, { body: '' })).toBe(`min(0px, calc(0.9375rem - ${44 - 16 - 5}px))`);
  expect(app.eval(margin, { body: 'Hello' })).toBe('0px');
});

test('the quote and its chip are spoken, and a tap opens the replies', () => {
  const button = view('group-reply.contract', 'button appearance="none"');
  expect(attr(button, 'press')).toBe('press');
  const label = /aria-label=(\(.*?\)) display=/.exec(button.code)![1]!;
  const app = contract();
  expect(app.eval(label, { body: 'Hello', name: 'Ana', note: 'Reply' })).toBe('Show replies to Ana: Hello');
  expect(app.eval(label, { body: 'Hello', name: '', note: 'Reply' })).toBe('Show replies: Hello');
  expect(app.eval(label, { body: '', name: '', note: 'Reply' })).toBe('Show replies');
  const call = view('app.contract', 'GroupQuote(');
  expect(call.code).toContain('press=showReplies(m.replyEvent, m.replyName, m.replyBody)');
  // with nothing to quote, a chip: never "Original message".
  expect(call.code).toContain('body=(m.hasReply ? m.replyBody : "")');
  expect(call.code).not.toContain('Original message');
  const note = /note=(\(.*?\)), outgoing/.exec(call.code)![1]!;
  for (const replyNote of ['', 'Message deleted', 'Encrypted message'])
    expect(app.eval(note, { m: { replyNote } })).toBe(replyNote || 'Reply');
  expect(app.eval(label, { body: '', name: '', note: 'Message deleted' })).toBe('Show replies: Message deleted');
});

test('a group message shows its replies in a pill, and a one-to-one chat keeps its count line', () => {
  const app = contract();
  const row = view('app.contract', 'column id=`row-${m.id}`');
  const branch = paths(row, code => code.startsWith('GroupReplies(') || code.startsWith('ReplyCount('));
  expect(branch.map(path => path.at(-2)!.code)).toEqual(['if thread.group', 'else']);
  const call = view('app.contract', 'GroupReplies(');
  expect(call.code).toContain('press=showReplies(m.event, m.isOwn ? "You" : m.senderName, messageLine(m))');
});

test('the pill is a 44 point target in the normal layout, with no negative margin to reach over what is above', () => {
  const button = view('group-reply.contract', 'button appearance="none" press=press testId=`replies-');
  expect([attr(button, 'min-width'), attr(button, 'min-height'), attr(button, 'box-sizing')]).toEqual(['44', '44', '"border-box"']);
  expect([attr(button, 'align-items'), attr(button, 'padding-top')]).toEqual(['"flex-start"', '4']);
  const app = contract();
  const margin = /margin=(`[^`]*`)/.exec(button.code)![1]!;
  expect(app.eval(margin, { outgoing: false })).toBe('0px 0px 0px 46px');
  expect(app.eval(margin, { outgoing: true })).toBe('0px 4px 0px 0px');
  expect(app.eval(attr(button, 'aria-label')!, { count: 1 })).toBe('1 Reply');
  expect(app.eval(attr(button, 'aria-label')!, { count: 3 })).toBe('3 Replies');
});

test('the quoted sender\'s small face stands in the gutter of another\'s reply, when the app has it', () => {
  const parent = native('first', { sender: '@bo:s', senderName: 'Bo Li', senderPicture: '/bo.jpg' });
  const answered = native('second', { reply: { event: '$first', body: 'Hello', senderName: 'Bo Li' } });
  expect(thread([parent, answered]).messages[1]).toMatchObject({ replyPicture: '/bo.jpg', replyInitials: 'BL' });
  // unloaded: the quote's name gives initials, and no name gives neither.
  expect(thread([answered]).messages[0]).toMatchObject({ replyPicture: '', replyInitials: 'BL' });
  expect(thread([native('a', { reply: { event: '$gone' } })]).messages[0]).toMatchObject({ replyPicture: '', replyInitials: '' });
  expect(thread([native('first', { isDeleted: true, body: '', senderPicture: '/bo.jpg' }), answered]).messages[1])
    .toMatchObject({ replyPicture: '', replyInitials: '' });
  const gutter = view('group-reply.contract', 'column width=senderGutter()');
  expect([attr(gutter, 'width'), attr(gutter, 'aria-hidden')]).toEqual(['senderGutter()', 'true']);
  const shown = gutter.children[0]!.code.slice(3);
  const app = contract();
  expect(app.eval(shown, { body: 'Hello', picture: '', initials: 'BL' })).toBe(true);
  expect(app.eval(shown, { body: 'Hello', picture: '', initials: '' })).toBe(false);
  expect(app.eval(shown, { body: '', picture: '', initials: 'BL' })).toBe(false);
  expect(gutter.children[0]!.children[0]!.code).toBe('Face(picture=picture, initials=initials, size=25)');
});

// a bridged one-to-one chat is often not marked direct, and its sender can be named unlike the chat.
test('a bridged one-to-one chat keeps its layout when the sender is named unlike the chat', () => {
  expect(thread([native('a')], 'Ana Silva', false, 'person').group).toBe(false);
  expect(thread([native('a')], 'Ana Silva', false, 'person').messages[0]!.showName).toBe(false);
});

test('a two-person group is a group, even when its one sender has the chat\'s name', () => {
  expect(thread([native('a')], 'Trip', false, 'group').group).toBe(true);
  expect(thread([native('a')], 'Ana', false, 'group').group).toBe(true);
  // three people marked direct: the known kind wins over the mark.
  expect(thread([native('a')], 'Trip', true, 'group').group).toBe(true);
  expect(thread([native('a')], 'Trip', true).group).toBe(false);
});

test('a kind that arrives late replaces the name comparison', () => {
  const messages = [native('a')];
  expect(thread(messages, 'Ana Silva').group).toBe(true);
  expect(thread(messages, 'Ana Silva', false, 'person').group).toBe(false);
  expect(thread(messages, 'Ana').group).toBe(false);
  expect(thread(messages, 'Ana', false, 'group').group).toBe(true);
});

test('the open room, not its merged chat, gives the kind the thread loads with', async () => {
  const app = await Bun.file(new URL('./app.contract', import.meta.url)).text();
  expect(app).toContain('derive openKind = match openRoomInfo { case some(r) => r.chatKind, case none => "" }');
  expect(app).toContain('derive aimedKind = match aimedShown { case some(r) => r.chatKind, case none => "" }');
  expect(app).toContain('time.utcOffset, openNetwork, "thread", openKind)');
  expect(app).toContain('"peek", (peeking ? aimedKind : ""))');
});

test('a merged chat\'s preview is laid out as the room it opens', () => {
  const row = (id: string, chatKind: string, open = id) => ({ id, open, chatKind, isDirect: chatKind === 'person', roomName: id, network: id });
  const wrapper = row('merge:1', 'person', '!member');
  const preview = (rooms: object[]) => {
    const app = contract({ roomList: { rooms }, aimed: 'merge:1' });
    return ['aimedKind', 'aimedIsDirect', 'aimedRoomName', 'peekNetwork'].map(name => app.read(name));
  };
  const shown = preview([wrapper, row('!member', 'group')]);
  expect(shown).toEqual(['group', false, '!member', '!member']);
  expect(thread([native('a')], shown[2] as string, shown[1] as boolean, shown[0] as string).messages[0]!.showName).toBe(true);
  // a member not in the list yet leaves the wrapper's own row.
  expect(preview([wrapper])).toEqual(['person', true, 'merge:1', 'merge:1']);
});
