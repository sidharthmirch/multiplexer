import { expect, mock, test } from 'bun:test';
import { deleteUntil, editUntil, within, type RoomLimits } from './limits.ts';

mock.module('@exact/clipboard', () => ({ ClipboardItem: class {}, write: async () => {} }));
mock.module('@exact/notifications', () => ({
  clearAppBadge: async () => {}, closeNotification: async () => {}, notificationStatus: async () => ({}),
  setAppBadge: async () => {}, showNotification: async () => {},
}));
const { answer } = await import('./app.ts');

const sent = Date.UTC(2026, 10, 3, 12, 0, 0);
const second = 1000;
const minute = 60 * second;

test('a WhatsApp message can be edited for 15 minutes', () => {
  const until = editUntil('whatsapp', sent);
  expect(within(until, sent)).toBe(true);
  expect(within(until, sent + 14 * minute + 59_000)).toBe(true);
  expect(within(until, sent + 15 * minute)).toBe(false);
  expect(within(until, sent + 60 * minute)).toBe(false);
});

test('a WhatsApp message can be deleted for everyone for 48 hours', () => {
  const until = deleteUntil('whatsapp', sent);
  expect(within(until, sent + 16 * minute)).toBe(true);
  expect(within(until, sent + 47 * 60 * minute)).toBe(true);
  expect(within(until, sent + 48 * 60 * minute)).toBe(false);
});

test('other networks keep no limit', () => {
  for (const network of ['matrix', 'instagram', 'telegram', 'signal', '']) {
    expect(editUntil(network, sent)).toBe(0);
    expect(deleteUntil(network, sent)).toBe(0);
    expect(within(editUntil(network, sent), sent + 365 * 24 * 60 * minute)).toBe(true);
  }
});

test('room feature limits override defaults and convert seconds to milliseconds', () => {
  expect(editUntil('whatsapp', sent, 600)).toBe(sent + 600 * second);
  expect(deleteUntil('whatsapp', sent, 3600)).toBe(sent + 3600 * second);
  expect(editUntil('telegram', sent, 300)).toBe(sent + 300 * second);
  expect(within(editUntil('whatsapp', sent, 0), sent + 365 * 24 * 60 * minute)).toBe(true);
  expect(editUntil('whatsapp', sent, -5)).toBe(sent + 15 * minute);
  expect(deleteUntil('whatsapp', sent, Number.NaN)).toBe(sent + 48 * 60 * minute);
});

let nextStore = 0;

function makeNative(options: { snapshot?: { limits?: RoomLimits }; live?: { limits?: RoomLimits } }) {
  const store = `limits-store-${++nextStore}`;
  const messages = [
    { id: 'm1', event: '$e1', sender: '@me:s', senderName: 'You', body: 'hi', time: sent, isOwn: true,
      state: 'sent', isImage: false, image: '', imageWidth: 0, imageHeight: 0, waitingForKey: false,
      isEdited: false, senderPicture: '', isDeleted: false, isEditable: true, reply: {}, file: {},
      progress: -1, reactions: [], isSticker: false, video: {}, poster: '', audio: {}, readers: [] },
  ];
  return {
    available: true,
    call: (req: { op: string }) => {
      if (req.op === 'keptLinkPreviews') return { items: [] };
      return { userId: '@me:s', store };
    },
    watch: () => {},
    later: async (req: { op: string }) => {
      if (req.op === 'readSnapshot') {
        if (!options.snapshot) return { text: '' };
        return { text: JSON.stringify({ atStart: true, settling: false, firstUnread: '', ...options.snapshot, messages }) };
      }
      if (req.op === 'saveSnapshot') return { ok: true };
      if (req.op === 'linkPreviews') return { items: [] };
      if (req.op === 'messages') {
        return { atStart: true, settling: false, firstUnread: '', ...options.live, messages };
      }
      return { ok: true };
    },
  };
}

async function openThread(network: string, options: { snapshot?: { limits?: RoomLimits }; live?: { limits?: RoomLimits } }) {
  const native = makeNative(options);
  await answer('currentSession', [], {} as never, {} as never, native as never);
  return answer('loadMessages', ['!r:s', true, 'Ana', 0, network, 'thread'], {} as never, {} as never, native as never);
}

test('loadMessages applies room features limits, partial fallback, missing fallback, and old cached copies', async () => {
  const overridden = await openThread('whatsapp', { live: { limits: { edit: 600, delete: 3600 } } });
  expect(overridden.messages[0].editUntil).toBe(sent + 10 * minute);
  expect(overridden.messages[0].deleteUntil).toBe(sent + 60 * minute);

  const partial = await openThread('whatsapp', { live: { limits: { delete: 3600 } } });
  expect(partial.messages[0].editUntil).toBe(sent + 15 * minute);
  expect(partial.messages[0].deleteUntil).toBe(sent + 60 * minute);

  const missing = await openThread('whatsapp', { live: {} });
  expect(missing.messages[0].editUntil).toBe(sent + 15 * minute);
  expect(missing.messages[0].deleteUntil).toBe(sent + 48 * 60 * minute);

  const missingOther = await openThread('telegram', { live: {} });
  expect(missingOther.messages[0].editUntil).toBe(0);
  expect(missingOther.messages[0].deleteUntil).toBe(0);

  const oldCopy = await openThread('whatsapp', { snapshot: {}, live: { limits: { edit: 600, delete: 3600 } } });
  expect(oldCopy.cached).toBe(true);
  expect(oldCopy.messages[0].editUntil).toBe(sent + 15 * minute);
  expect(oldCopy.messages[0].deleteUntil).toBe(sent + 48 * 60 * minute);
});

test('a network named like an Object property has no default limit', () => {
  for (const network of ['constructor', 'toString', '__proto__']) {
    expect(editUntil(network, sent)).toBe(0);
    expect(deleteUntil(network, sent)).toBe(0);
  }
  expect(editUntil('whatsapp', sent)).toBe(sent + 15 * 60 * second);
});
