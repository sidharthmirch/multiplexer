import { expect, test } from 'bun:test';
import { attr, contract, view } from './contract-harness.ts';
import { infoSources } from './info';

test('a profile requests its selected sender independently of the member preview', async () => {
  const requests: unknown[] = [];
  const watches: string[] = [];
  const native = {
    available: true,
    watch: (topic: string) => watches.push(topic),
    later: async (request: unknown) => {
      requests.push(request);
      return { total: 2000, members: [{ id: '@sender:example.org', name: 'Sender Name', picture: 'app:/sender.jpg', pictureUrl: 'mxc://example.org/sender', isOwn: false }] };
    },
  };
  const result = await infoSources.loadChatMember(['!group:example.org', '@sender:example.org'], {} as never, {} as never, native as never);
  expect(requests).toEqual([{ op: 'chatMembers', roomId: '!group:example.org', userId: '@sender:example.org', limit: 1 }]);
  expect(watches).toEqual(['info:!group:example.org', 'info:!group:example.org/members']);
  expect(result.members[0]).toEqual({ id: '@sender:example.org', name: 'Sender Name', picture: 'app:/sender.jpg', pictureUrl: 'mxc://example.org/sender', initials: 'SN', isOwn: false });
});

test('a closed profile makes no native member request', async () => {
  const native = { available: true, later: () => { throw new Error('unexpected request'); } };
  for (const args of [['', ''], ['!room:example.org', '']] as [string, string][]) {
    const result = await infoSources.loadChatMember(args, {} as never, {} as never, native as never);
    expect(result.members).toEqual([]);
  }
});

test("a bridged member's profile link asks the bridge's identifiers for that person only", async () => {
  const requests: unknown[] = [];
  const native = {
    available: true,
    later: async (request: unknown) => {
      requests.push(request);
      return { identifiers: ['instagram:some.user'] };
    },
  };
  const result = await infoSources.loadMemberLink(['@instagram_1:example.org', 'instagram'], {} as never, {} as never, native as never);
  expect(requests).toEqual([{ op: 'memberIdentifiers', userId: '@instagram_1:example.org' }]);
  expect(result).toEqual({ user: '@instagram_1:example.org', profile: 'https://www.instagram.com/some.user/',
    chat: 'https://ig.me/m/some.user', handle: '@some.user', phone: '' });
});

test("a Matrix member's page asks nothing, and a failed ask still links what the id says", async () => {
  const refuse = { available: true, later: () => { throw new Error('unexpected request'); } };
  expect(await infoSources.loadMemberLink(['@ana:example.org', 'matrix'], {} as never, {} as never, refuse as never))
    .toEqual({ user: '@ana:example.org', profile: '', chat: '', handle: '', phone: '' });
  const failing = { available: true, later: async () => { throw new Error('offline'); } };
  expect(await infoSources.loadMemberLink(['@whatsapp_15551234567:example.org', 'whatsapp'], {} as never, {} as never, failing as never))
    .toEqual({ user: '@whatsapp_15551234567:example.org', profile: '', chat: 'https://wa.me/15551234567',
      handle: '', phone: '+1 (555) 123-4567' });
});

test('the full-size profile picture is requested only while open and keyed by its media url', async () => {
  const requests: unknown[] = [];
  const native = { available: true, later: async (request: unknown) => {
    requests.push(request);
    return { path: 'app:/cache/portrait.jpg' };
  } };
  const load = (url: string) => infoSources.loadPortrait([url], {} as never, {} as never, native as never);
  expect(await load('')).toEqual({ url: '', path: '' });
  const url = 'mxc://example.org/photo';
  expect(await load(url)).toEqual({ url, path: 'app:/cache/portrait.jpg' });
  expect(requests).toEqual([{ op: 'portrait', url }]);
});

test('an unavailable larger picture leaves the local preview in place', async () => {
  const native = { available: true, later: async () => { throw new Error('offline'); } };
  const url = 'mxc://example.org/photo';
  expect(await infoSources.loadPortrait([url], {} as never, {} as never, native as never)).toEqual({ url, path: '' });
});

test('chat info readers watch only the pictures they display', async () => {
  const watches: string[] = [];
  const native = {
    available: true, watch: (topic: string) => watches.push(topic),
    later: async () => ({ name: 'Chat', members: [], media: [] }),
  } as never;
  const args = [{} as never, {} as never, native] as const;
  const room = '!group:example.org';
  const base = `info:${room}`;
  await infoSources.loadChatInfo([room], ...args);
  expect(watches.splice(0)).toEqual([base, `${base}/picture`, 'rooms']);
  await infoSources.loadChatMembers([room, 5], ...args);
  expect(watches.splice(0)).toEqual([base, `${base}/members`]);
  await infoSources.loadChatMedia([room, 5], ...args);
  expect(watches.splice(0)).toEqual([base, `${base}/media`]);
  await infoSources.loadExpiry([room], ...args);
  expect(watches).toEqual([base]);
});

const app = await Bun.file(new URL('./app.contract', import.meta.url)).text();
const members = await Bun.file(new URL('./info-members.contract', import.meta.url)).text();

// Run the Info binding and action against a read tab and a separately counted chat.
test('Info offers and sends the read change for the whole merge', () => {
  const counts = [...app.matchAll(/^  derive (open(?:Chat)?Unread) = match (\w+) \{ case some\(r\) => (.*), case none => (.*) \}$/gm)]
    .map(([, name, input, value, fallback]) =>
      `const ${name} = ${input} ? (r => ${value})(${input}) : ${fallback};`);
  const unread = app.match(/InfoPage\([\s\S]*? unread=([^,]+)/)![1];
  const action = members.match(/action readOpen\n    if (.*)\n      send changedChat = (.*)\n.*\n    else\n      send changedChat = (.*)/)!;
  const run = new Function('openRoomInfo', 'openChatInfo', 'openChatId', 'changeChat', [
    ...counts, `return [${unread}, ${action[1]} ? ${action[2]} : ${action[3]}, openUnread];`,
  ].join('\n'));
  const tab = { unread: 0, markedUnread: false };
  const change = (id: string, op: string) => [id, op];
  for (const chat of [{ ...tab, unread: 2 }, { ...tab, markedUnread: true }]) {
    expect(run(tab, chat, 'merge:m', change)).toEqual([true, ['merge:m', 'read'], 0]);
  }
  expect(run(tab, tab, 'merge:m', change)).toEqual([false, ['merge:m', 'unread'], 0]);
});

test('Info adds the merged chat or the standalone room to a space', () => {
  const press = app.match(/InfoPage\(addToSpace=([^,]+)/)![1];
  const run = new Function('openRoom', 'openChatId', 'openAddToSpace', 'return ' + press);
  const choose = (id: string) => id;
  expect(run('!tab', 'merge:m', choose)).toBe('merge:m');
  expect(run('!single', '!single', choose)).toBe('!single');
});

const info = await Bun.file(new URL('./info.contract', import.meta.url)).text();
const inbox = await Bun.file(new URL('./inbox.contract', import.meta.url)).text();

const between = (source: string, from: string, to: string) => {
  const start = source.indexOf(from);
  expect(start).toBeGreaterThanOrEqual(0);
  const end = source.indexOf(to, start + from.length);
  expect(end).toBeGreaterThan(start);
  return source.slice(start, end);
};
const actionRow = between(info, '// the same four for every chat', 'if info.topic != ""');
const moreMenu = between(info, 'column id="info-more"', '      if searching\n');

test('chat info offers Search, Mute, Archive and More to every chat, pinned or not', () => {
  expect([...actionRow.matchAll(/(?:identifier|testId)="(info-[\w-]+)"/g)].map(m => m[1]))
    .toEqual(['info-search', 'info-mute', 'info-archive', 'info-more']);
  expect(actionRow).not.toContain('pinned ?');
  expect(actionRow).not.toContain('if pinned');
  expect(actionRow).toContain('label=(muted ? "Unmute" : "Mute"), symbol=(muted ? "symbol:notifications" : "symbol:icon.bell-slash"), press=mute');
  expect(actionRow).toContain('label=(archived ? "Unarchive" : "Archive"), symbol=(archived ? "symbol:icon.unarchive" : "symbol:icon.archive"), press=archive');
  // plain dots: `symbol:more` draws them in a circle of its own.
  expect(actionRow).toContain('InfoCircle(label="More", symbol="symbol:ellipsis"');
  expect(actionRow).toContain('flex-wrap=(largeText ? "wrap" : "nowrap")');
  expect(actionRow).toContain('flex=(largeText ? "1 1 40%" : "0 1 74px")');
});

test('the circles are 78 points apart, two by two at the largest text sizes, in the label colour unless disabled', () => {
  const row = view('info.contract', 'row gap=(largeText ? 8 : 4) width="100%" justify-content="center"');
  const action = view('info.contract', 'button appearance="none" press=press disabled=disabled id=identifier testId=identifier flex=(largeText ? "1 1 40%" : "0');
  const { eval: read } = contract();
  const width = Number(/^0 1 (\d+)px$/.exec(read(attr(action, 'flex')!, { largeText: false }) as string)![1]);
  expect(width + (read(attr(row, 'gap')!, { largeText: false }) as number)).toBe(78);
  expect([read(attr(action, 'flex')!, { largeText: true }), read(attr(row, 'gap')!, { largeText: true }), read(attr(row, 'flex-wrap')!, { largeText: true })])
    .toEqual(['1 1 40%', 8, 'wrap']);
  const [circle, label] = view('info.contract', 'column align-items="center" gap=6 padding="4px 0"').children;
  for (const node of [circle!.children[0]!, label!])
    expect([false, true].map(disabled => read(attr(node, 'color')!, { disabled }))).toEqual(['-exact-label', '-exact-tertiary-label']);
});

// the menu's entries and separators as they show, for one state of the chat.
function moreEntries(state: { reminder: boolean; merged: boolean; direct: boolean }) {
  const shown: string[] = [];
  let skip = false;
  for (const line of moreMenu.split('\n').slice(1)) {
    const depth = line.length - line.trimStart().length;
    const text = line.trim();
    if (depth === 8) {
      if (text === 'if reminder > 0') skip = !state.reminder;
      else if (text === 'else') skip = state.reminder;
      else if (text === 'if merged') skip = !state.merged;
      else if (text === 'if info.isOneToOne or merged') skip = !state.direct && !state.merged;
      else skip = false;
      if (text === 'hr') shown.push('hr');
    }
    const id = text.match(/testId="([\w-]+)"/)?.[1];
    if (id && !skip) shown.push(id);
  }
  return shown;
}

test('More keeps every action, with no doubled, leading or trailing separator', () => {
  for (const reminder of [false, true]) {
    for (const merged of [false, true]) {
      for (const direct of [false, true]) {
        expect(moreEntries({ reminder, merged, direct })).toEqual([
          'info-more-pin', 'info-low-priority', 'info-more-read', 'hr',
          reminder ? 'info-more-clear-reminder' : 'info-more-remind',
          ...(direct || merged ? ['info-more-link-chats'] : []),
          ...(merged ? ['info-more-edit-merge', 'info-more-unmerge'] : []),
          'hr', 'info-more-delete',
        ]);
      }
    }
  }
  expect(moreMenu).toContain('text (pinned ? "Unpin" : "Pin")');
  expect(moreMenu).toContain('text (lowPriority ? "Inbox" : "Low Priority")');
});

test('only chat info has glass circles; a member page keeps its tiles', () => {
  const tile = between(info, 'component InfoButton\n', '\n// a chat info button');
  const member = between(info, 'component MemberPage\n', 'component InfoSheet\n');
  expect(tile).toContain('min-height=64');
  expect(tile).toContain('border-radius=14');
  expect(tile).not.toContain('glass');
  expect(member).toContain('InfoButton(');
  expect(member).not.toMatch(/Info(Action|Circle)\(|glass/);
  expect(between(info, 'component InfoCircle\n', 'component InfoAction\n'))
    .toContain('width=52 height=52 border-radius=26 flex-shrink=0 backgroundMaterial="glass"');
});

test('the title menu separates Select Chats, Merge Chats and Settings', () => {
  const menu = between(inbox, 'column id="title-menu"', '\n// ');
  expect([...menu.matchAll(/testId="(menu-[\w-]+)"|^ +(hr)$/gm)].map(m => m[1] ?? m[2]))
    .toEqual(['menu-select-chats', 'hr', 'menu-merge-chats', 'hr', 'menu-settings']);
});
