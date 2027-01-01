import { expect, mock, test } from 'bun:test';
import { searchFound, snippetOf, type SearchAnswer } from './search.ts';

mock.module('@exact/clipboard', () => ({ ClipboardItem: class {}, write: async () => {} }));
mock.module('@exact/notifications', () => ({
  clearAppBadge: async () => {}, closeNotification: async () => {}, notificationStatus: async () => ({}),
  setAppBadge: async () => {}, showNotification: async () => {},
}));
const { answer: load } = await import('./app');

const initials = (name: string): string => name.slice(0, 1).toUpperCase();
const hit = (over: Partial<SearchAnswer['messages'][number]>): SearchAnswer['messages'][number] => ({
  room: '!r', chatName: 'Ana', isDirect: true, network: 'whatsapp', avatar: 'app:/chat.jpg', event: '$e', senderName: 'Ana',
  isOwn: false, body: 'See you at the harbour', time: 1, kind: 'text', links: [], picture: '', seconds: 0, isVoice: false,
  fileName: '', fileSize: 0, senderPicture: 'app:/ana.jpg', ...over,
});
const answer = (messages: SearchAnswer['messages']): SearchAnswer => ({ chats: [], messages, links: [] });

test('across chats, a chat with one person names no sender', () => {
  const [m] = searchFound(answer([hit({})]), 'harbour', initials).messages;
  expect(m.sender).toBe('');
  expect(m.avatar).toBe('app:/chat.jpg');
});

test('in one chat, each row names its sender, with their picture', () => {
  const [other, own] = searchFound(answer([hit({}), hit({ event: '$f', isOwn: true, senderName: 'Rami' })]), 'harbour', initials, true).messages;
  expect(other.sender).toBe('Ana');
  expect(other.senderAvatar).toBe('app:/ana.jpg');
  expect(other.senderInitials).toBe('A');
  expect(own.sender).toBe('You');
});

test('a voice message keeps its length and says it is one', () => {
  const [m] = searchFound(answer([hit({ kind: 'audio', body: '', seconds: 3, isVoice: true })]), '', initials, true).messages;
  expect(m.isVoice).toBe(true);
  expect(m.seconds).toBe(3);
  expect(m.snippet.map((r) => r.text).join('')).toBe('Voice message');
});

test('the words searched for are marked where they start a word', () => {
  const runs = snippetOf('See you at the harbour', ['harb']);
  expect(runs.filter((r) => r.hit).map((r) => r.text)).toEqual(['harb']);
});

test('chat results can arrive while the index search is still pending', async () => {
  const chat = { id: 'chat', name: 'Harbour', lastMessage: '' };
  const people = [{ id: 'contact', name: 'Harbour contact' }];
  const index = Promise.withResolvers<SearchAnswer>();
  const native = { available: true, watch: () => {}, later: async ({ part }: { part: string }) => {
    if (part === 'chats') return { ...answer([]), chats: [chat] };
    if (part === 'people') return { ...answer([]), people };
    return index.promise;
  } };
  const search = (part: string) => load('loadSearch', ['owner', true, 'harb', '', [], '', part, 2],
    {} as never, {} as never, native as never);
  const messages = search('');
  try {
    expect(await Promise.race([search('chats').then(r => r.chats.map(c => c.name)), Bun.sleep(100).then(() => [])]))
      .toEqual(['Harbour']);
    expect((await search('people')).people).toEqual(people);
  } finally {
    index.resolve(answer([hit({ event: '$fixture' })]));
  }
  expect((await messages).messages[0].event).toBe('$fixture');
});

test('global people results refresh with contact permissions and carry the signed-in owner', async () => {
  const topics = new Set<string>(), requests: { part: string; owner?: string }[] = [];
  const native = { available: true, watch: (topic: string) => topics.add(topic), later: async ({ part, owner }: { part: string; owner?: string }) => {
    requests.push({ part, owner });
    return answer([]);
  } };
  const search = (query: string, part: string, kind = '') => load('loadSearch', ['owner', true, query, kind, [], '', part, 2],
    {} as never, {} as never, native as never);
  await Promise.all([search('harb', 'chats'), search('harb', 'people'), search('harb', ''), search('', '', 'images')]);
  expect([...topics]).toEqual(['searchChats', 'contacts', 'searchMedia']);
  expect(requests.find(r => r.part === 'people')?.owner).toBe('owner');
  requests.length = 0;
  await Promise.all([search('', 'chats'), search('', 'people'), search('', '')]);
  expect(requests.map(r => r.part)).toEqual(['chats']);
});

test('open search refreshes matching previews from the inbox without rerunning the query', async () => {
  const chat: SearchAnswer['chats'][number] = {
    id: 'match', open: 'match', name: 'Harbour', lastMessage: 'Before', lastSender: 'Ana', isDirect: false,
    lastIsOwn: false, lastTime: 5, network: 'whatsapp', unread: 1, muted: false, markedUnread: false, mentions: 0, avatar: '',
  };
  const watch = mock(() => {});
  const later = mock(async () => ({ ...answer([]), chats: [{ ...chat, id: 'missing' }, chat, { ...chat, id: 'older' }] }));
  const native = { available: true, watch, later } as never;
  const original = await load('loadSearch', ['owner', true, 'harb', '', [], '', 'chats', 2], {} as never, {} as never, native);
  watch.mockClear();
  const inbox = [{ ...chat, id: 'older', lastTime: 4 }, { ...chat, lastMessage: 'After', lastIsOwn: true, lastTime: 6 }];
  const refreshed = await load('loadSearchPreviews', [original.chats, inbox] as Parameters<typeof load<'loadSearchPreviews'>>[1],
    {} as never, {} as never, native);
  expect(refreshed).toEqual([original.chats[0], { ...original.chats[1], preview: 'You: After', lastTime: 6 }, original.chats[2]]);
  expect(original.chats[1].preview).toBe('Ana: Before');
  expect(later).toHaveBeenCalledTimes(1);
  expect(watch).not.toHaveBeenCalled();
});

test('open search follows the inbox unread, mention and marked-unread state', async () => {
  const chat: SearchAnswer['chats'][number] = {
    id: 'match', open: 'match', name: 'Harbour', lastMessage: 'Hello', lastSender: 'Ana', isDirect: false,
    lastIsOwn: false, lastTime: 5, network: 'whatsapp', unread: 0, muted: false, markedUnread: false, mentions: 0, avatar: '',
  };
  const later = mock(async () => ({ ...answer([]), chats: [chat, { ...chat, id: 'second', unread: 4, mentions: 1 }] }));
  const native = { available: true, watch: () => {}, later } as never;
  const original = await load('loadSearch', ['owner', true, 'harb', '', [], '', 'chats', 3], {} as never, {} as never, native);
  const refresh = (inbox: SearchAnswer['chats']) => load('loadSearchPreviews',
    [original.chats, inbox] as Parameters<typeof load<'loadSearchPreviews'>>[1], {} as never, {} as never, native);
  const state = async (change: Partial<SearchAnswer['chats'][number]>) => {
    const [first] = await refresh([{ ...chat, ...change }]);
    const { unread, mentions, markedUnread, muted, loud } = first!;
    return { unread, mentions, markedUnread, muted, loud };
  };
  const read = { unread: 0, mentions: 0, markedUnread: false, muted: false, loud: false };
  expect(await state({ unread: 3, mentions: 2 })).toEqual({ ...read, unread: 3, mentions: 2, loud: true });
  expect(await state({ markedUnread: true })).toEqual({ ...read, markedUnread: true, loud: true });
  expect(await state({ unread: 3, muted: true })).toEqual({ ...read, unread: 3, muted: true });
  // reading the chat clears what the search answered with; the order stays the query's.
  const cleared = await refresh([{ ...chat, id: 'second' }, chat]);
  expect(cleared.map(c => [c.id, c.unread, c.mentions, c.loud])).toEqual([['match', 0, 0, false], ['second', 0, 0, false]]);
  expect(later).toHaveBeenCalledTimes(1);
});

test('channel search uses the chat identity without a sender prefix', () => {
  const results = answer([hit({ isDirect: false, chatName: 'News', senderName: '', senderPicture: '' })]);
  results.chats.push({ id: '!news:example.org', open: '!news:example.org', name: 'News', lastMessage: 'Post', lastSender: '', isDirect: false,
    lastIsOwn: false, lastTime: 1, network: 'whatsapp', unread: 0, muted: false, markedUnread: false, mentions: 0, avatar: '' });
  const global = searchFound(results, 'harbour', initials);
  expect(global.chats[0].preview).toBe('Post');
  expect(global.messages[0].sender).toBe('');
  expect(searchFound(results, 'harbour', initials, true).messages[0]).toMatchObject({ sender: 'News', senderAvatar: 'app:/chat.jpg' });
});

test('a merged search row opens its selected room even before the inbox loads', async () => {
  const source = await Bun.file(new URL('./search.contract', import.meta.url)).text();
  const press = source.match(/press=(open\(chat\.\w+\)) aria-label=chatLabel/)![1];
  const row = { id: 'merge:m', open: '!b', name: 'Alex', isDirect: true, lastMessage: '', lastSender: '',
    lastIsOwn: false, lastTime: 0, unread: 0, network: '', markedUnread: false, muted: false, mentions: 0, avatar: '' };
  const [chat] = searchFound({ ...answer([]), chats: [row] }, 'alex', initials).chats;
  expect(chat.id).toBe('merge:m');
  expect(new Function('chat', 'open', 'return ' + press)(chat, (room: string) => room)).toBe('!b');
});

test('cached search and bookmark jumps wait for the latest thread', async () => {
  const tasks = (await Promise.all(['app', 'search-members'].map(name =>
    Bun.file(new URL(`./${name}.contract`, import.meta.url)).text()))).join('\n').replaceAll('\r\n', '\n');
  const active = (cached: boolean) => [...tasks.matchAll(/^  task (freshenThread|jumpWhenOpen) when (.*?) key=.*\n    after\(1, (\w+)\)/gm)]
    .filter(([, , when]) => new Function('thread', 'threadShown', 'openRoom', 'jumpRoom', 'jumpEvent',
      'return ' + when.replaceAll(' and ', ' && ').replaceAll('not ', '!'))({ cached }, true, '!a', '!a', '$target'))
    .map(([, , , action]) => action);
  expect(active(true)).toEqual(['reloadThread']);
  expect(active(false)).toEqual(['startJump']);
});
