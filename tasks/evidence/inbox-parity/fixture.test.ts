import { expect, test } from 'bun:test';
import { contract } from '../../../apps/multiplexer/contract-harness.ts';
import { epoch, inboxFixture, owner } from './fixture.ts';

test('synthetic inbox provides stable visual anchors and real inbox pin placement', () => {
  for (const count of [0, 1, 2, 3, 4, 5, 6]) {
    const list = inboxFixture(count);
    expect(list).toEqual(inboxFixture(count));
    const app = contract({ roomList: list, session: { userId: owner }, filter: 'all', chatList: 'inbox',
      network: '', community: '', slotKind: '', slotId: '', slotOwner: '' });
    expect(app.read('shownPins')).toEqual(list.pinned);
    const rows = app.read('listedRooms') as typeof list.rooms;
    expect(rows.some(r => list.pinned.some(p => p.id === r.id))).toBe(false);
    expect(rows.find(r => r.id === 'avery')).toMatchObject({ lastIsOwn: true, lastStatus: 'sent', avatar: '' });
    expect(rows.find(r => r.id === 'table')?.lastMessage.length).toBeGreaterThan(90);
    expect(rows.find(r => r.id === 'design')).toMatchObject({ muted: true, unread: 12 });
    expect(rows.find(r => r.id === 'merge:ellis')?.mergeRooms).toHaveLength(2);
    expect(rows.some(r => r.markedUnread)).toBe(true);
    expect(list.rooms.every(r => r.lastTime < epoch)).toBe(true);
    expect(list.rooms.find(r => r.id === 'studio')).toMatchObject({ lastKind: 'photo', muted: true });
    if (count >= 4) expect(list.pinned.find(p => p.id === 'hikes')?.unread).toBe(true);
    if (count >= 5) expect(list.rooms.find(r => r.id === 'book')).toMatchObject({ lastKind: 'video', unread: 125, mentions: 1 });
  }
  expect(inboxFixture(2, 180).rooms.filter(r => !r.archived)).toHaveLength(180);
});
