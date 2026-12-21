// how long after sending a network takes an edit or a delete for everyone. mautrix-whatsapp
// v0.2610.0 declares both (pkg/connector/capabilities.go: EditMaxAge 15 minutes, DeleteMaxAge
// 2 days) and refuses an older edit; other networks keep no limit here until one is known.
// Room limits from `com.beeper.room_features` (in seconds) override these when present.
const EDIT_MS: Record<string, number> = { whatsapp: 15 * 60 * 1000 };
const DELETE_MS: Record<string, number> = { whatsapp: 48 * 60 * 60 * 1000 };

export type RoomLimits = { edit?: number; delete?: number };

// `fallbackMs`: the network's limit, read by key at the caller, which Exact 3's staging turns
// into a Map lookup (its runtime refuses dynamic keys on records). Only a number counts, so a
// network named like an Object property ("constructor") has none.
const untilOf = (fallbackMs: number | undefined, time: number, seconds?: number): number => {
  if (typeof seconds === 'number' && Number.isFinite(seconds) && seconds >= 0) {
    return seconds === 0 ? 0 : time + seconds * 1000;
  }
  return typeof fallbackMs === 'number' ? time + fallbackMs : 0;
};

/** The time (ms since 1970) after which a message sent at `time` on `network` can no longer be
 * edited, or deleted for everyone; 0 when the network sets no limit.
 * `seconds`: optional room override from `com.beeper.room_features` (0: no limit). */
export const editUntil = (network: string, time: number, seconds?: number): number =>
  untilOf(EDIT_MS[network], time, seconds);
export const deleteUntil = (network: string, time: number, seconds?: number): number =>
  untilOf(DELETE_MS[network], time, seconds);

/** Whether `now` is still before `until` (0: no limit). */
export const within = (until: number, now: number): boolean => until === 0 || now < until;
