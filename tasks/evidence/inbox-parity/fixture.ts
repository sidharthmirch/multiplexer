import { copyFileSync, readFileSync, writeFileSync } from 'node:fs';
import { resolve } from 'node:path';
import { sampleInbox } from '../../../apps/multiplexer/sample.ts';

export const owner = '@inbox-parity:example.invalid';
export const epoch = Date.parse('2026-12-20T14:30:00Z');
const memberPhotos = [1, 2, 3, 4].map(n => `assets/inbox-fixture-member-${n}.png`);

export function inboxFixture(pinCount: number, minimumRows = 12, filter = 'all', memberCollages = true) {
  const { rooms } = sampleInbox(true, epoch);
  const pinOrder = ['maya', 'studio', 'leo', 'hikes', 'book', 'priya'];
  const pins = pinOrder.slice(0, pinCount);
  const sample = rooms.map(room => {
    switch (room.id) {
      case 'studio':
        return { ...room, avatar: memberCollages ? '' : 'assets/inbox-fixture-collage.png',
          memberAvatars: memberCollages ? memberPhotos : [], chatKind: 'group', lastMessage: 'Photo', lastKind: 'photo', muted: true };
      case 'table':
        return { ...room, lastSenderAvatar: 'assets/inbox-fixture-portrait.png', chatKind: 'group',
          memberAvatars: memberCollages ? memberPhotos.slice(0, 3) : [],
          lastMessage: 'I can bring the salad and the folding table. Can someone meet me by the garden gate before noon?' };
      case 'avery':
        return { ...room, network: 'whatsapp', networks: ['whatsapp'], lastStatus: 'sent',
          lastMessage: 'Sent the invite for Thursday. We can start just after lunch if everyone has time.' };
      case 'design':
        return { ...room, name: 'Design exchange and the neighborhood workshop 🎨', muted: true, unread: 12 };
      case 'ellis':
        return { ...room, id: 'merge:ellis', merge: 'merge:ellis', networks: ['signal', 'matrix'],
          mergeRooms: [{ id: 'ellis', network: 'signal', numberLabel: '' }, { id: 'ellis-matrix', network: 'matrix', numberLabel: '' }] };
      case 'sam':
        return { ...room, unread: 0, markedUnread: true };
      case 'hikes':
        return { ...room, name: 'Weekend hikes and trail conditions 🥾', markedUnread: true, chatKind: 'group',
          memberAvatars: memberCollages ? memberPhotos.slice(0, 2) : [] };
      case 'book':
        return { ...room, unread: 125, mentions: 1, lastMessage: 'Video', lastKind: 'video' };
      default:
        return room;
    }
  });
  const archived = { ...sample[5]!, id: 'old-postcard', open: 'old-postcard', name: 'Postcard club', archived: true };
  const filler = Array.from({ length: Math.max(0, minimumRows - sample.length) }, (_, index) => {
    const r = sample[index % sample.length]!;
    const id = `fixture-${index + 1}`;
    return { ...r, id, name: `${r.name} ${index + 1}`, lastTime: epoch - (index + 120) * 600_000,
      open: id, merge: '', mergeRooms: [], networks: [r.network] };
  });
  const unread = (r: (typeof sample)[number]) => r.unread > 0 || r.markedUnread;
  const all = [...sample, ...filler, archived];
  const filtered = all.map(r => ({ ...r, listed: filter === 'all' || (filter === 'unread' && unread(r))
    || (filter === 'unanswered' && !r.lastIsOwn) || (filter === 'people' && r.isDirect) || (filter === 'groups' && !r.isDirect) }));
  return {
    owner, filter, cached: false, connectionNotice: '', inboxOverrides: [], communities: [],
    networks: [...new Set(all.map(r => r.network))].map(network => ({ network, unread: 0, disconnected: false })),
    unread: all.filter(r => !r.archived && !r.muted && unread(r)).length, archiveUnread: 0, lowPriorityUnread: 0, reminders: 0,
    rooms: filtered, pinned: pins.map(id => {
      const r = sample.find(room => room.id === id)!;
      return { id, name: r.name, shortName: r.isDirect ? r.name.split(' ')[0]! : r.name, numberLabel: '', avatar: r.avatar,
        initials: r.initials, unread: unread(r) };
    }),
  };
}

// Apply the same data to disposable baseline and candidate worktrees. The temporary app
// uses the regular inbox routes with a synthetic session and no Matrix module.
if (import.meta.main) {
  const [worktree, pinsArg = '2', rowsArg = '12'] = Bun.argv.slice(2);
  const pinCount = Number(pinsArg);
  const rows = Number(rowsArg);
  if (!worktree || !Number.isInteger(pinCount) || pinCount < 0 || pinCount > 6 || ![12, 180].includes(rows)) {
    throw new Error('Usage: bun fixture.ts <disposable Mux worktree> [pin count 0–6] [12 or 180 rows]');
  }
  const appDir = resolve(worktree, 'apps/multiplexer');
  if (appDir === resolve(import.meta.dir, '../../../apps/multiplexer')) {
    throw new Error('Use a disposable worktree outside this checkout.');
  }
  const appPath = resolve(appDir, 'app.ts');
  const contractPath = resolve(appDir, 'app.contract');
  const app = readFileSync(appPath, 'utf8');
  const contract = readFileSync(contractPath, 'utf8');
  const memberCollages = readFileSync(resolve(appDir, 'inbox.contract'), 'utf8').includes('memberAvatars: string[]');
  const answerBody = '  sources[source](args, store, storage, native);';
  const slot = 'state slotId = "" persist';
  const slotKind = 'state slotKind = "" persist';
  if (!app.includes(answerBody) || !contract.includes(slot) || !contract.includes(slotKind)) {
    throw new Error('Could not locate the inbox seams. Use a clean baseline or candidate checkout.');
  }
  const lists = Object.fromEntries(['all', 'unread', 'unanswered', 'people', 'groups'].map(filter => {
    const list = inboxFixture(pinCount, rows, filter, memberCollages);
    return [filter, memberCollages ? list : { ...list, rooms: list.rooms.map(({ memberAvatars, ...room }) => room) }];
  }));
  const fixtureSources = `const inboxParityLists: Record<string, Result<'loadRoomsByRecency'>> = ${JSON.stringify(lists)};
const inboxParitySources: Partial<Sources> = {
  currentSession: () => ({ resolved: true, userId: ${JSON.stringify(owner)} }),
  loadRoomsByRecency: ([, filter]) => inboxParityLists[filter] ?? inboxParityLists.all!,
  composerSurface: () => ({ groupedGlass: true, desktop: false }),
  loadSearch: ([owner, searching, query, kind, recent, room, part, visit]) => {
    const chats = searching && part === 'chats' ? inboxParityLists.all!.rooms.filter(r =>
      query ? r.name.toLowerCase().includes(query.toLowerCase()) : recent.includes(r.id)).slice(0, 8) : [];
    return { owner, visit, room, query, kind, ...searchFound({ chats, messages: [], links: [] }, query, initials) };
  },
};
export const answer:`;
  for (const name of ['portrait', 'collage', ...(memberCollages ? ['member-1', 'member-2', 'member-3', 'member-4'] : [])]) {
    const file = `inbox-fixture-${name}.png`;
    copyFileSync(resolve(import.meta.dir, file), resolve(appDir, 'assets', file));
  }
  writeFileSync(appPath, app.replace(answerBody, '  (inboxParitySources[source] ?? sources[source])(args, store, storage, undefined);')
    .replace('export const answer:', fixtureSources));
  writeFileSync(contractPath, contract.replace(slot, 'state slotId = "whatsapp" persist').replace(slotKind, 'state slotKind = "network" persist'));
}
