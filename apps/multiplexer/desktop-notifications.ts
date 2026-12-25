import type { Result } from './app.contract.d.ts';

export type DesktopNotificationRoom = Pick<Result<'loadRoomsByRecency'>['rooms'][number],
  'id' | 'name' | 'isDirect' | 'lastMessage' | 'lastSender' | 'lastIsOwn' | 'lastTime' |
  'unread' | 'listed' | 'muted' | 'mentions' | 'merge' | 'open' | 'mergeRooms'>;

export type DesktopNotificationSnapshot = {
  userId: string;
  rooms: readonly DesktopNotificationRoom[];
  openRoom: string;
  foreground: boolean;
  visible: boolean;
  notificationsEnabled: boolean;
  permissionGranted: boolean;
};

export type DesktopNotification = { title: string; body: string; tag: string; data: string };

/** What Swift had seen of each of the snapshot's rooms, in its order (DesktopNotices.swift): the message
 * time and mentions already dealt with. startup: the account's first snapshot. */
export type DesktopSeen = { startup: boolean; rooms: { time: number; mentions: number }[] };

/** The messages of an unfiltered account snapshot to notify of. Nothing is kept here: a JS realm may
 * last one call. Preview edits and receipt updates are not message identities. Without event ids, two
 * messages sharing a timestamp cannot both notify. */
export function desktopNotices(snapshot: DesktopNotificationSnapshot, seen: DesktopSeen): DesktopNotification[] {
  const { userId, rooms, openRoom, foreground, visible, notificationsEnabled, permissionGranted } = snapshot;
  if (!userId || seen.startup) return [];

  const mergedByChild = new Map(rooms.flatMap((room) => room.mergeRooms.map((child) => [child.id, room] as const)));
  const notices = new Map<string, { time: number; notice: DesktopNotification }>();
  for (const [i, room] of rooms.entries()) {
    const previous = seen.rooms[i];
    if (room.lastTime <= previous.time) continue;
    if (room.mergeRooms.length > 0) continue;
    if (room.lastIsOwn || !notificationsEnabled || !permissionGranted) continue;
    if (room.unread <= 0 && room.mentions <= 0) continue;
    if (room.muted && room.mentions <= previous.mentions) continue;
    const display = mergedByChild.get(room.id) ?? room;
    const selected = openRoom === display.id || openRoom === room.id || display.mergeRooms.some((r) => r.id === openRoom);
    if (foreground && visible && selected) continue;

    const message = room.lastMessage || 'New message';
    const tag = `chat:${userId}:${display.id}`;
    const notice = {
      title: display.name,
      body: !room.isDirect && room.lastSender ? `${room.lastSender}: ${message}` : message,
      tag,
      data: room.open || room.id,
    };
    if (room.lastTime >= (notices.get(tag)?.time ?? 0)) notices.set(tag, { time: room.lastTime, notice });
  }
  return [...notices.values()].map((entry) => entry.notice);
}

/** Shows each notice while the settings it was made for still hold. */
export async function sendDesktopNotices(notices: DesktopNotification[], stillWanted: () => boolean,
                                         show: (notice: DesktopNotification) => Promise<unknown>): Promise<number> {
  let delivered = 0;
  for (const notice of notices) {
    if (!stillWanted()) break;
    try { await show(notice); delivered++; }
    catch (error) { console.log(`desktop notification: ${error}`); }
  }
  return delivered;
}
