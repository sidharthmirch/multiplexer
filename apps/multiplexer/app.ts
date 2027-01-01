import { connectionNotice } from './connections.ts';
import { quoteLine, withReplyThreads } from './reply-threads.ts';
import type { Answer, Overlay, Result, Sources, Storage } from './app.contract.d.ts';
import { ClipboardItem, write } from '@exact/clipboard';
import { clearAppBadge, closeNotification, notificationStatus, setAppBadge, showNotification } from '@exact/notifications';
import { emojiRows } from './emoji-rows.ts';
import { sampleInbox } from './sample.ts';
import { refreshSearchPreviews, searchFound, type SearchAnswer } from './search.ts';
import { infoSources } from './info.ts';
import { appLinkSources } from './app-links.ts';
import { deleteUntil, editUntil, type RoomLimits } from './limits.ts';
import { linkOf, noLink, runsFromSpans, type TextSpan } from './links.ts';
import { sendViaChoices } from './send-via.ts';
import { planReorder } from './space-rank.ts';

// a link's kept preview (details.contract's LinkPreview); state "" while there is none.
type Card = { url: string; title: string; summary: string; image: string; imageKey: string; width: number; height: number; state: string };
type AttachedCard = Pick<Card, 'url' | 'title' | 'summary' | 'imageKey' | 'width' | 'height'>;
const noCard: Card = { url: '', title: '', summary: '', image: '', imageKey: '', width: 0, height: 0, state: '' };
const cardText = (text: string) => text.replace(/[\u0000-\u001f\u007f\u202a-\u202e\u2066-\u2069]/gu, ' ').trim().slice(0, 1024);
import { appearance } from './appearance.ts';
import { updatePush } from './push-registration.ts';
import { desktopNotices, sendDesktopNotices, type DesktopSeen } from './desktop-notifications.ts';
import { stageDroppedFiles } from './desktop-files.ts';

// app.json’s app.id: change the two together.
export const appId = 'com.ramimaalouf.multiplexer';
// picked photos and files are read from the picker's copies; a photo is made smaller beside them
// before it goes; a file message's file is shared from where the module downloaded it. A voice
// message is recorded from the microphone into app:/tmp/voice.
export const grants = ['fs.read doc:/', 'fs.read app:/tmp/picked', 'fs.read app:/tmp/camera', 'device.camera purpose.camera', 'fs.read app:/tmp/upload', 'fs.write app:/tmp/upload',
  'fs.read app:/cache/matrix-files', 'device.microphone purpose.microphone', 'fs.write app:/tmp/voice',
  'fs.read app:/cache/matrix-media', 'fs.read app:/tmp/copy', 'fs.write app:/tmp/copy',
  'device.speech-recognition purpose.recognition', 'fs.read app:/data/transcripts.json', 'fs.write app:/data/transcripts.json', 'fs.read app:/data/unsent', 'fs.write app:/data/unsent',
  'net.fetch https://api.klipy.com', 'net.fetch https://static.klipy.com', 'fs.write app:/tmp/gifs', 'fs.read app:/tmp/gifs',
  'device.contacts purpose.contacts', 'device.notifications purpose.notifications', 'fs.read app:/data/reminders', 'fs.write app:/data/reminders'].join('\n');

// GIFs (gif.contract): the phone calls KLIPY itself, as KLIPY requires (D10). Its app key is set at
// build from the Keychain (scripts/setup-klipy-key.sh); it ships in the app, as an app key does.
const KLIPY_KEY: string = import.meta.env.KLIPY_KEY ?? '';
const KLIPY = 'https://api.klipy.com/api/v1';
const GIFS_PER_PAGE = 30;
// the GIF sent is KLIPY's largest under this: a GIF of several seconds can be 6 MB at its medium size.
const GIF_SEND_BYTES = 4_000_000;
type KlipyFile = { url: string; width: number; height: number; size: number };
type KlipyItem = { slug: string; title?: string; type: string; file: Record<string, Partial<Record<'gif' | 'webp' | 'mp4' | 'jpg', KlipyFile>>> };
// voice messages' transcripts, by account (transcribe-members.contract).
const TRANSCRIPTS = 'app:/data/transcripts.json';
type Transcript = { key: string; text: string; problem: string };
const readTranscripts = (storage: Storage): Promise<Record<string, Transcript[]>> => storage.fs.readFile(TRANSCRIPTS).then(
  (bytes) => JSON.parse(new TextDecoder().decode(bytes)) as Record<string, Transcript[]>,
  (e: { code?: string }) => { if (e?.code === 'ENOENT') return {}; throw e; });

// attachments and a caption that wait for their chat's composer (app.contract's `unsent`). The picker's
// copies go at the next launch, so theirs are kept beside the list.
const UNSENT = 'app:/data/unsent', UNSENT_LIST = `${UNSENT}/list.json`;
type UnsentDrafts = Result<'loadUnsent'>;
async function keepUnsentFile(path: string, storage: Storage, copies: Result<'saveUnsent'>['copies']) {
  if (path.startsWith(`${UNSENT}/`)) return path;
  const before = copies.find((c) => c.from === path);
  if (before) return before.to;
  const kept = `${UNSENT}/${crypto.randomUUID()}${/\.\w+$/.exec(path)?.[0] ?? ''}`;
  // a file that cannot be read is maybe why it did not go: the caption and the others are kept.
  return storage.fs.copyFile(path, kept).then(() => { copies.push({ from: path, to: kept }); return kept; }, () => path);
}
const unsentFiles = async (storage: Storage) => (await storage.fs.readdir(UNSENT)).map((name) => `${UNSENT}/${name}`);
// whether the SDK's draft is still this one on its way. A captionless photo's text is "", as an empty
// draft's is, so a draft that answers another message is not it.
const stillDrafted = (d: { text: string; replyTo: string }, draft: { text: string; replyTo: string }) =>
  d.text === draft.text && (!draft.replyTo || draft.replyTo === d.replyTo);
const filesOf = (drafts: UnsentDrafts['items']) => drafts.flatMap((d) => d.attachments.map((a) => a.file.path));
// what an account kept, without the files that are gone.
type SavedList = UnsentDrafts & { pending: UnsentDrafts['items'] };
async function readUnsent(owner: string, storage: Storage): Promise<SavedList | undefined> {
  const saved = await storage.fs.readFile(UNSENT_LIST).then(
    (bytes) => JSON.parse(new TextDecoder().decode(bytes)) as SavedList,
    (e: { code?: string }) => { if (e?.code === 'ENOENT') return undefined; throw e; });
  if (!saved) return undefined;
  if (saved.owner !== owner) return { owner, items: [], edits: [], returned: [], pending: [] };
  const files = await unsentFiles(storage);
  const present = (drafts: UnsentDrafts['items']) => drafts.map((d) => ({ ...d, attachments: d.attachments.filter((a) => files.includes(a.file.path)) }));
  // a list from an earlier version has only the items.
  return { owner, pending: present(saved.pending ?? []), items: present(saved.items).filter((d) => d.text.trim() !== '' || d.attachments.length > 0),
    // an edit kept before transactions were has it as `local`, or a `send-` id, which a later launch can give to another send.
    edits: (saved.edits ?? []).map((e) => ({ ...e, local: e.local ?? '', transaction: e.transaction ?? (e.message || !e.local || e.local.startsWith('send-') ? '' : e.local) })), returned: present(saved.returned ?? []).filter((d) => d.attachments.length > 0) };
}

async function clearUnsent(storage: Storage) {
  for (const name of await storage.fs.readdir(UNSENT)) await storage.fs.rm(`${UNSENT}/${name}`);
}

async function compressSpacePicture(file: { path: string } | undefined, storage: Storage) {
  if (!file) return;
  await storage.fs.mkdir('app:/tmp/upload/space').catch((e: { code?: string }) => { if (e?.code !== 'EEXIST') throw e; });
  return storage.fs.compressImage(file.path, `app:/tmp/upload/space/${crypto.randomUUID()}.jpg`, { maxDimension: 1024, maxBytes: 400_000 });
}

// what modules/apple/Matrix.swift answers. a refused sign-in names its problem;
// this module says it to the person.
type SignInAnswer = { ok: boolean; problem: string; detail: string };
// every chat (listed: the list shows it under the filter), the saved pinned
// chats' ids in pin order, and the filter sheet's networks and each list's unread chats.
// oneToOne: a chat with one other person.
type RoomsAnswer = {
  now: number;
  visibilityRevision?: number;
  rooms: (Omit<Result<'loadRoomsByRecency'>['rooms'][number], 'initials'> & { oneToOne: boolean; nameBeforeContacts?: string })[];
  pinned: string[];
  inboxOverrides: Result<'loadRoomsByRecency'>['inboxOverrides'];
  networks: { network: string; unread: number; disconnected: boolean }[];
  connections?: { network: string; label: string; status: string }[];
  loginEnded?: boolean;
  communities: Result<'loadRoomsByRecency'>['communities'];
  unread: number;
  archiveUnread: number;
  lowPriorityUnread: number;
  reminders: number;
};

// Remind Me: a reminder lives in the account's data (MatrixCore's Reminders.swift), and its
// notification on this iPhone, tagged by the chat. What this iPhone scheduled is kept in a file, so
// a reminder answered or cleared on another device has its notification taken away here.
const REMINDERS = 'app:/data/reminders', SCHEDULED = `${REMINDERS}/scheduled.json`;
export const reminderTag = (roomId: string) => `reminder-${roomId}`;
type ReminderChat = { id: string; open: string; name: string; reminder: number; lastMessage: string; lastSender: string; lastIsOwn: boolean; merge: string };
let syncing: Promise<void> = Promise.resolve();
let roomRequest = 0;
let latestRoomSnapshot = 0;
const syncReminders = (wanted: Map<string, ReminderChat>, storage: Storage, now = 0) => (syncing = syncing.then(() => syncNow(wanted, storage, now), () => syncNow(wanted, storage, now)));
async function syncNow(wanted: Map<string, ReminderChat>, storage: Storage, now: number) {
  let scheduled: Record<string, number | { at: number; open: string }> = {};
  try { scheduled = JSON.parse(new TextDecoder().decode(await storage.fs.readFile(SCHEDULED))); } catch { /* none yet */ }
  let changed = false;
  for (const id of Object.keys(scheduled)) {
    if (wanted.has(id)) continue;
    await closeNotification({ tag: reminderTag(id) });
    delete scheduled[id];
    changed = true;
  }
  const missing = [...wanted.values()].filter((r) => {
    const saved = scheduled[r.id];
    const open = typeof saved === 'number' ? undefined : saved?.open;
    if ((typeof saved === 'number' ? saved : saved?.at) !== r.reminder) return true;
    // Older schedules stored only the time. A merge needs its target recorded once.
    // One already due was shown: posting it again would show it at once.
    return r.merge !== '' && open !== r.open && r.reminder > now;
  });
  // a post asks for the permission while it is not given yet: here only when it is, as the
  // first reminder's press asks for it (app.contract's afterRemind).
  if (missing.length && (await notificationStatus({})).state === 'granted') {
    for (const r of missing) {
      await showNotification(reminderNotice(r));
      scheduled[r.id] = r.merge === '' ? r.reminder : { at: r.reminder, open: r.open };
      changed = true;
    }
  }
  if (!changed) return;
  await storage.fs.mkdir(REMINDERS).catch((e: { code?: string }) => { if (e?.code !== 'EEXIST') throw e; });
  await storage.fs.atomicWriteFile(SCHEDULED, new TextEncoder().encode(JSON.stringify(scheduled)));
}
const reminderNotice = (r: ReminderChat) => ({
  title: `Reply to ${r.name}`,
  body: r.lastMessage === '' ? 'You asked to be reminded.'
    : !r.lastIsOwn && !r.lastSender ? r.lastMessage : `${r.lastIsOwn ? 'You' : r.lastSender}: ${r.lastMessage}`,
  // the room a tap opens: a cold launch has no inbox yet to look a merged chat up in.
  tag: reminderTag(r.id), data: r.open, showTrigger: r.reminder,
});

// ends an answer's turn on the phone, so a long answer goes on in a new one with its own budget
// (exact's `scheduler.yield`); bun's tests have no scheduler, and there it does nothing.
const breathe = (): Promise<void> =>
  (globalThis as { scheduler?: { yield?: () => Promise<void> } }).scheduler?.yield?.() ?? Promise.resolve();
// a chat with no picture shows the first letters of its first two words.
const initials = (name: string): string =>
  name.split(/\s+/).filter((w) => /^[\p{L}\p{N}]/u.test(w)).slice(0, 2).map((w) => [...w][0].toUpperCase()).join('')
  || [...name.trim()][0] || '';
// a pinned person shows by their first name, as Messages does; a group by its whole name.
const shortName = (name: string, oneToOne: boolean): string =>
  (oneToOne ? name.trim().split(/\s+/)[0] : '') || name;
type MessagesAnswer = {
  atStart: boolean;
  atEnd?: boolean; // absent in older snapshots, which always ended at the newest row
  expiredSendThrough?: number;
  // more is on its way (the rest of the chat's first screen, or its "New" line further back): the
  // native side says so on the chat's topic when it is in.
  settling: boolean;
  // the first message after this account's read receipt, or "".
  firstUnread: string;
  // optional edit/delete time limits from com.beeper.room_features, in seconds; absent in older kept copies.
  limits?: RoomLimits;
  // an edit of yours in this chat that the server refused, until the person is told.
  refusedEdit?: { message: string; text: string };
  messages: {
    // event: its event id once the server has it, else "".
    id: string; presentationId?: string; event: string; sender: string; senderName: string; body: string; time: number; isOwn: boolean; state: string;
    isImage: boolean; image: string; imageWidth: number; imageHeight: number; waitingForKey: boolean;
    isEdited: boolean; senderPicture: string;
    // deleted for everyone (body ""); your own text message, which an edit can change.
    isDeleted: boolean; isEditable: boolean;
    // the sdk's transaction of a message seen unsent; absent in an older kept copy.
    transaction?: string;
    // what an edit starts from (a formatted message's Markdown), and whether that leaves formatting out.
    editText?: string; editLosesFormatting?: boolean; textSpans?: TextSpan[];
    isText?: boolean; articlePreviews?: AttachedCard[];
    // empty when the message answers none.
    reply: { senderName?: string; body?: string; isOwn?: boolean; event?: string };
    // empty when the message is no file message.
    file: { name?: string; size?: number; mimetype?: string };
    // -1 when nothing uploads.
    progress: number;
    reactions: { key: string; count: number; isMine: boolean }[];
    isSticker: boolean;
    // empty when the message is no video; duration in milliseconds.
    video: { width?: number; height?: number; duration?: number };
    // a video's poster once it is downloaded, else "".
    poster: string;
    // empty when the message is no voice message or audio file; duration in milliseconds, waveform from 0 to 1.
    audio: { isVoice?: boolean; duration?: number; waveform?: number[]; key?: string };
    // who has read the chat up to it, besides its sender and you; name "" until it is known, time 0 when unknown.
    readers: { name: string; time: number }[];
    // your own message reached a recipient's device, as its bridge reported; absent in an older kept copy.
    isDelivered?: boolean;
  }[];
};

const problems: Record<string, (server: string) => string> = {
  'wrong-password': () => 'The user name or password is wrong.',
  'server-not-found': (server) => `No Matrix server answered at ${server}. Check the server name.`,
  'server-not-supported': (server) => `${server} does not support sliding sync, which Mux needs.`,
  'rate-limited': () => 'The server got too many sign-in attempts. Wait a minute, then try again.',
};

// a chat shows the day and time above a message that comes more than an hour after the one
// before it, or on another day.
const GROUP_GAP_MS = 60 * 60 * 1000;
const DAY_MS = 24 * 60 * 60 * 1000;
const sameMessageGroup = (earlier: number, later: number, utcOffset: number): boolean =>
  later - earlier <= GROUP_GAP_MS
  && Math.floor((earlier + utcOffset * 60000) / DAY_MS) === Math.floor((later + utcOffset * 60000) / DAY_MS);
// a sticker fits a box this many rem wide and tall, as Beeper shows one.
const STICKER_SIDE = 9.5;
// a voice message's waveform shows as this many bars.
const VOICE_BARS = 32;
/** A waveform (each part from 0 to 1) as the bars a voice message shows, each its loudest part; a
 * flat line when it has none. Each bar's id is its place. */
const barsOf = (levels: number[]): { id: string; level: number }[] => Array.from({ length: VOICE_BARS }, (_, i) => {
  const from = Math.floor((i * levels.length) / VOICE_BARS);
  const level = levels.length === 0 ? 0
    : Math.max(...levels.slice(from, Math.max(from + 1, Math.floor(((i + 1) * levels.length) / VOICE_BARS))));
  return { id: String(i), level };
});
// a length in whole seconds, at least one for a sound of any length.
const secondsOf = (ms: number): number => (ms > 0 ? Math.max(1, Math.round(ms / 1000)) : 0);

// one to three emoji and nothing else (spaces aside): a flag, a keycap, or a pictograph drawn as
// an emoji (on its own, or asked for with U+FE0F, so "©" stays text) with its skin tone and joined parts.
const EMOJI = /\p{Regional_Indicator}\p{Regional_Indicator}|[#*0-9]\uFE0F?\u20E3|(?:\p{Emoji_Presentation}|\p{Extended_Pictographic}\uFE0F)\p{Emoji_Modifier}?(?:\u200D\p{Extended_Pictographic}\uFE0F?\p{Emoji_Modifier}?)*/gu;
const isBigEmoji = (body: string): boolean => {
  const text = body.replace(/\s+/g, '');
  if (text === '' || text.length > 48) return false;
  const found = text.match(EMOJI) ?? [];
  return found.length >= 1 && found.length <= 3 && found.join('') === text;
};

// "Ana", "Ana and Ben", "Ana, Ben and Cleo", "Ana, Ben and 3 others".
const namesText = (names: string[]): string =>
  names.length <= 1 ? (names[0] ?? '')
    : names.length <= 3 ? `${names.slice(0, -1).join(', ')} and ${names[names.length - 1]}`
      : `${names.slice(0, 2).join(', ')} and ${names.length - 2} others`;
/** What shows under the chat's newest message: yours says "Sending…" until our server has it,
 * then "Sent" until its bridge reports that it reached the other person's device ("Delivered"; only some networks
 * report it) or someone reads it; then a direct chat says "Read" (with the time the view writes)
 * and a group "Seen by" who. Under another person's, a group says who else has seen it.
 * ticks: the receipt level before your own message's status: 0 none (sending, failed, or not yours),
 * 1 sent, 2 delivered, 3 read. */
export const statusOf = (m: Pick<MessagesAnswer['messages'][number], 'isOwn' | 'state' | 'readers' | 'isDelivered'>, group: boolean): { status: string; statusTime: number; ticks: number } => {
  const none = { status: '', statusTime: 0, ticks: 0 };
  if (m.isOwn) {
    if (m.state === 'sending') return { status: 'Sending…', statusTime: 0, ticks: 0 };
    if (m.state !== 'sent') return none;
    if (m.readers.length === 0) return m.isDelivered ? { status: 'Delivered', statusTime: 0, ticks: 2 } : { status: 'Sent', statusTime: 0, ticks: 1 };
    if (!group) return { status: 'Read', statusTime: m.readers.reduce((time, r) => Math.max(time, r.time), 0), ticks: 3 };
  }
  if (!group || m.readers.length === 0) return none;
  const named = m.readers.map((r) => r.name).filter((n) => n !== '');
  return { status: named.length > 0 ? `Seen by ${namesText(named)}` : 'Seen', statusTime: 0, ticks: m.isOwn ? 3 : 0 };
};
const MESSAGE_COUNT = 20;
// a photo in the chat fits a box this many rem wide and tall, as Messages keeps a tall one short.
const PHOTO_MAX_WIDTH = 15;
const PHOTO_MAX_HEIGHT = 18;
// a photo goes as a JPEG of at most this many pixels a side and bytes, with no metadata (no
// location), as Messages and WhatsApp send one; its thumbnail, for other clients' chats, smaller.
const PHOTO_SIDE = 4096;
const PHOTO_BYTES = 4_000_000;
const THUMBNAIL_SIDE = 800;
const THUMBNAIL_BYTES = 120_000;

// a photo or file chosen to send (attach.contract's Chosen): its size in pixels is 0 where it is not known.
type Chosen = { path: string; name: string; type: string; size: number; width: number; height: number };
// each picked photo's preparation, started when it is picked, so Send finds it done.
const preparing = new Map<string, ReturnType<typeof prepare>>();
const prepared = (f: Chosen, photo: boolean, storage: Storage) => {
  const key = `${photo}:${f.size}:${f.path}`;
  if (!preparing.has(key)) preparing.set(key, prepare(f, photo, storage));
  const ready = preparing.get(key)!;
  // a failed one is tried again at the next ask.
  ready.catch(() => { if (preparing.get(key) === ready) preparing.delete(key); });
  return ready;
};

/** What the module sends for a picked photo or file. A photo becomes an upright JPEG with its
 * thumbnail; an animated GIF goes as it is, and so does a file. */
async function prepare(f: Chosen, photo: boolean, storage: Storage) {
  // the picker's copy has a name of its own ("1-3.pdf"): the others see the one picked.
  if (!photo) return { path: f.path, name: f.name, mimetype: f.type || 'application/octet-stream', size: f.size, photo: false, width: 0, height: 0 };
  const asIs = { path: f.path, name: f.name, mimetype: f.type, size: f.size, photo: true, width: f.width, height: f.height };
  if (f.type === 'image/gif') return asIs;
  // each photo gets its own folder, so it keeps its name ("IMG_0001.jpg") for the others.
  const folder = `app:/tmp/upload/${crypto.randomUUID()}`;
  await storage.fs.mkdir(folder).catch((e: { code?: string }) => { if (e?.code !== 'EEXIST') throw e; });
  const base = f.name.replace(/\.[^.]*$/, '') || 'Photo';
  let full, small;
  try {
    full = await storage.fs.compressImage(f.path, `${folder}/${base}.jpg`, { maxDimension: PHOTO_SIDE, maxBytes: PHOTO_BYTES });
    small = await storage.fs.compressImage(f.path, `${folder}/${base}-thumbnail.jpg`, { maxDimension: THUMBNAIL_SIDE, maxBytes: THUMBNAIL_BYTES });
  } catch {
    if (full) await storage.fs.rm(full.path).catch(() => {});
    // a picture this device cannot make smaller goes as it is.
    return asIs;
  }
  return {
    path: full.path, name: `${base}.jpg`, mimetype: full.type, size: full.size, photo: true, width: full.width, height: full.height,
    thumbnail: { path: small.path, mimetype: small.type, size: small.size, width: small.width, height: small.height },
  };
}

// the store changes even when the same user signs in again. never reuse an old
// request or copy across that boundary. only the native module resolves paths.
type Native = NonNullable<Parameters<Answer>[4]>;

async function updateRowOrder(owner: string, kind: string, id: string, order: string, native: Native) {
  return await native.later({ op: 'label', action: 'order', owner, kind, id, order }) as Result<'saveRowOrder'>;
}
const threadCopies = new Map<string, MessagesAnswer>();
const cards = new Map<string, Card>();
// While an accepted send has no native ID, only new rows in its room can answer it.
// Keep a claimed row's identity briefly so a second identical send cannot claim it on the next read.
const textProjections = new Map<string, {
  room: string;
  presentationId: string;
  before: Set<string>;
  tail?: { presentationId: string; time: number };
  observedAt: number;
  replacement?: string;
}>();
// whose copies and cards this realm holds. a fresh realm holds none, so it never says who is signed in.
let copiesOf = '';
function useStore(store: string) {
  if (store === copiesOf) return;
  copiesOf = store;
  threadCopies.clear();
  cards.clear();
  textProjections.clear();
}
// one of a chat's actions. a failed request runs no `then`: a refusal is an answer that names the change,
// so its row (rowChanges) stops waiting.
async function chatChange(native: Native, asked: { roomId: string; action: string; owner?: string }) {
  const change = `${asked.action}:${asked.roomId}`;
  try {
    await native.later({ op: 'chat', ...asked });
    return { ok: true, change };
  } catch (e) {
    console.log(`chat change: ${e}`);
    return { ok: false, change };
  }
}
// the signed-in account's store as Swift knows it now, "" for none.
const storeNow = (native: Native) => (native.call({ op: 'store' }) as { store: string }).store;
function openStore(native: Native) {
  const store = storeNow(native);
  useStore(store);
  return store;
}
function sameStore(native: Native, store: string) {
  if (store !== storeNow(native)) throw new Error('session changed');
}

async function readSnapshot<T>(native: Native, store: string, roomId: string): Promise<T | undefined> {
  try {
    const { text } = await native.later({ op: 'readSnapshot', store, roomId }) as { text: string };
    if (text && store === storeNow(native)) return JSON.parse(text) as T;
  } catch { /* missing or corrupt snapshots fall through to the live request */ }
}

function saveSnapshot(native: Native, store: string, roomId: string, answer: unknown, visibilityRevision?: number) {
  if (!store) return;
  void native.later({ op: 'saveSnapshot', store, roomId, text: JSON.stringify(answer),
    ...(visibilityRevision === undefined ? {} : { visibilityRevision }) }).catch(() => {});
}

function rememberThread(roomId: string, answer: MessagesAnswer) {
  threadCopies.delete(roomId);
  threadCopies.set(roomId, answer);
  if (threadCopies.size > 40) threadCopies.delete(threadCopies.keys().next().value!);
}

type ThreadSnapshot = MessagesAnswer & { distinguishesSendFailures?: true };

// the chat's kept copy: this session's, else the one on disk.
async function keptThread(native: Native, store: string, roomId: string): Promise<MessagesAnswer | undefined> {
  if (!store) return undefined;
  const saved = await readSnapshot<ThreadSnapshot>(native, store, roomId);
  if (saved && Array.isArray(saved.messages) && saved.messages.length && !threadCopies.has(roomId)) {
    // Old snapshots used failed for both recoverable and permanent failures. The SDK's
    // live answer decides which of those rows can be retried.
    if (!saved.distinguishesSendFailures) {
      saved.messages = saved.messages.map(m => m.state === 'failed' ? { ...m, state: 'waiting' } : m);
    }
    rememberThread(roomId, saved);
  }
  return threadCopies.get(roomId);
}

function keepThread(native: Native, store: string, roomId: string, answer: MessagesAnswer) {
  if (answer.atEnd === false) return;
  // paging through history should not expand every future launch.
  const recent = answer.messages.length > 2 * MESSAGE_COUNT
    ? { ...answer, atStart: false, messages: answer.messages.slice(-2 * MESSAGE_COUNT) } : answer;
  rememberThread(roomId, recent);
  saveSnapshot(native, store, roomId, { ...recent, distinguishesSendFailures: true });
}

/** While the first answer still fills (it holds the newest messages only), the copy's older
 * messages stay in front of them, so text already shown does not go away (R04). Matched by event id.
 * A copy that reached the chat's start says so while the answer shows from its first message: the
 * fill pages back only to learn what the copy knows, so the older-messages spinner does not flash. */
function withKeptOlder(answer: MessagesAnswer, copy: MessagesAnswer | undefined): MessagesAnswer {
  if (answer.atEnd === false || !answer.settling || copy === undefined || answer.messages.length === 0) return answer;
  const live = new Set(answer.messages.map((m) => m.event).filter((e) => e !== ''));
  const firstTime = answer.messages[0].time;
  const older = copy.messages.filter((m) => m.event !== '' && !live.has(m.event) && m.time < firstTime);
  const shown = older.length === 0 ? answer : { ...answer, messages: older.concat(answer.messages) };
  const start = copy.messages[0]?.event ?? '';
  return copy.atStart && start !== '' && shown.messages[0].event === start ? { ...shown, atStart: true } : shown;
}

// Save a filling timeline once it shows a newer confirmed event, even if the app closes before it fills.
// An overlapping tail gives the order even when timestamps tie. A disjoint page must be newer by time.
function advancesKeptTail(answer: MessagesAnswer, copy: MessagesAnswer): boolean {
  const newest = answer.messages.findLast(m => m.event);
  if (!newest || copy.messages.some(m => m.event === newest.event)) return false;
  const kept = copy.messages.findLast(m => m.event);
  return !kept || newest.time > kept.time || answer.messages.some(m => m.event === kept.event);
}

// the reply graph gives us fresh rows and resolves the root even for optimistic replies.
// keep the newest confirmed and explicitly read receipts in each direct exchange. a
// standalone message is its own exchange until it gets a reply.
function focusReceipts(rows: Result<'loadMessages'>['messages'], group: boolean) {
  const confirmed = new Set<string>(), read = new Set<string>(), pending = new Set<string>();
  for (let i = rows.length - 1; i >= 0; i--) {
    const m = rows[i];
    if (group) {
      m.focusStatus = m.status;
      m.focusTime = m.statusTime;
      m.focusTicks = m.ticks;
      continue;
    }
    const root = m.replyRoot;
    if (!root || !m.isOwn) continue;
    if (m.state === 'sent') {
      const newest = !confirmed.has(root);
      const lastRead = m.focusTicks === 3 && !read.has(root);
      confirmed.add(root);
      if (lastRead) read.add(root);
      if (newest || lastRead) continue;
    } else if (m.state === 'sending' && !confirmed.has(root) && !pending.has(root)) {
      pending.add(root);
      continue;
    }
    m.focusStatus = '';
    m.focusTime = 0;
    m.focusTicks = 0;
  }
  return rows;
}

const MESSAGE_BATCH = 40;
const noEdit = { message: '', text: '' };

function threadMeta(answer: MessagesAnswer, isDirect: boolean, roomName: string, chatKind: string) {
  // a bridged one-to-one chat is often not marked direct: its kind says what it is. until the bridge has
  // said (""), it is named after the other person.
  const group = chatKind === 'group' || (chatKind === '' && !isDirect &&
    answer.messages.some((m) => !m.isOwn && m.senderName !== '' && m.senderName !== roomName));
  // a reply from someone else or an upload in progress doesn't supersede an outgoing receipt.
  const confirmed = answer.messages.findLast(m => m.isOwn && m.state === 'sent');
  // the read marker stays at the last message the other person has seen.
  const lastRead = group ? undefined : answer.messages.findLast(m => m.isOwn && m.state === 'sent' && m.readers.length > 0);
  return { group, confirmed, lastRead };
}

function messageRowOf(messages: MessagesAnswer['messages'], i: number, group: boolean,
  confirmed: MessagesAnswer['messages'][number] | undefined, lastRead: MessagesAnswer['messages'][number] | undefined,
  utcOffset: number, network: string, limits?: RoomLimits) {
  const m = messages[i];
  const before = messages[i - 1];
  const after = messages[i + 1];
  const startsGroup = before === undefined || !sameMessageGroup(before.time, m.time, utcOffset);
  // a run is one sender's messages in a row; its last bubble has the tail and the sender's picture.
  const continues = after && after.sender === m.sender && sameMessageGroup(m.time, after.time, utcOffset);
  const readBreak = m === lastRead && !!continues;
  // a one-to-one reply's quote breaks the run before it; a group's sits above its own bubble.
  const endsRun = !continues || readBreak || (!group && !!after?.reply.event);
  // a group chat names the sender above the first message of each run.
  const showName = group && !m.isOwn && m.senderName !== '' && (startsGroup || before.sender !== m.sender);
  const isVideo = m.video.duration !== undefined;
  const isAudio = m.audio.duration !== undefined;
  // a video and a sticker show their picture where a photo shows its own.
  const [width, height] = isVideo ? [m.video.width ?? 0, m.video.height ?? 0] : [m.imageWidth, m.imageHeight];
  const side = m.isSticker ? STICKER_SIDE : PHOTO_MAX_WIDTH;
  const tall = m.isSticker ? STICKER_SIDE : PHOTO_MAX_HEIGHT;
  const media = m.isImage || m.file.name !== undefined || isVideo || m.isSticker || isAudio;
  const runs = runsFromSpans(m.textSpans?.length ? m.textSpans : [{ kind: 'text', text: m.body }]);
  const displayBody = runs.map((run) => run.text).join('');
  const hasMention = runs.some(({ kind }) => kind === 'mention' || kind === 'mentionOwn' || kind === 'roomMention');
  const bigEmoji = !media && !m.waitingForKey && runs.every((run) => run.kind === 'text') && isBigEmoji(displayBody);
  const status = m === confirmed || m === lastRead || !after ? statusOf(m, group) : { status: '', statusTime: 0, ticks: 0 };
  const focus = !group && m.isOwn && status.status === '' ? statusOf(m, false) : status;
  // a text message's first web link, for its preview card (links.ts), and its kept card.
  const link = media || m.waitingForKey || m.isDeleted ? noLink : linkOf(runs);
  const attached = m.event && link.previewUrl && !runs.some(run => run.href === link.previewUrl && run.confirm)
    ? m.articlePreviews?.find(preview => preview.url === link.previewUrl) : undefined;
  const title = attached ? cardText(attached.title) : '', summary = attached ? cardText(attached.summary) : '';
  const attachedCard = attached && (title || summary || attached.imageKey)
    ? { ...attached, title, summary, image: '', state: 'ready' } : undefined;
  return {
    id: m.event || m.id, presentationId: m.presentationId || m.event || m.id, event: m.event, sender: m.sender, senderName: m.senderName, senderInitials: initials(m.senderName), senderPicture: m.senderPicture,
    body: hasMention ? displayBody : m.body, displayBody, time: m.time, isOwn: m.isOwn, state: m.state, startsGroup, endsRun, readBreak, showName,
    isImage: m.isImage && !m.isSticker, image: isVideo ? m.poster : m.image, imageWidth: width, imageHeight: height,
    isVideo, seconds: isAudio ? secondsOf(m.audio.duration ?? 0) : Math.round((m.video.duration ?? 0) / 1000),
    isSticker: m.isSticker, bigEmoji, isAudio, bars: isAudio ? barsOf(m.audio.waveform ?? []) : [], audioKey: m.audio.key ?? '',
    balloon: !m.waitingForKey && !m.isDeleted && !bigEmoji && (!media || displayBody !== ''), runs, ...status,
    focusStatus: focus.status, focusTime: focus.statusTime, focusTicks: focus.ticks,
    ...link, card: attachedCard ?? cards.get(link.previewUrl) ?? noCard,
    articleFirst: m.isText === true,
    hasAttachedCard: attachedCard !== undefined,
    waitingForKey: m.waitingForKey, isEdited: m.isEdited, reactions: m.reactions,
    isDeleted: m.isDeleted, isEditable: m.isEditable, transaction: m.transaction ?? '', editText: m.editText ?? m.body, editLosesFormatting: m.editLosesFormatting ?? false,
    editUntil: editUntil(network, m.time, limits?.edit), deleteUntil: deleteUntil(network, m.time, limits?.delete),
    replyOwn: m.reply.isOwn ?? false,
    hasReply: (m.reply.body ?? '') !== '',
    replyName: m.reply.isOwn ? 'You' : (m.reply.senderName ?? ''),
    replyBody: m.reply.body ?? '',
    replyInitials: initials(m.reply.senderName ?? ''),
    replyEvent: m.reply.event ?? '',
    isFile: m.file.name !== undefined, fileName: m.file.name ?? '', fileSize: m.file.size ?? 0, progress: m.progress,
    photoWidth: width > 0 && height > 0 ? Math.min(side, (tall * width) / height) : side,
  };
}

/** The chat's screen from the native side's answer (or its copy). */
export function threadOf(answer: MessagesAnswer, roomId: string, isDirect: boolean, roomName: string, utcOffset: number, network: string,
  cached: boolean, opening = false, chatKind = ''): Result<'loadMessages'> {
  const { group, confirmed, lastRead } = threadMeta(answer, isDirect, roomName, chatKind);
  const rows = answer.messages.map((_, i) => messageRowOf(answer.messages, i, group, confirmed, lastRead, utcOffset, network, answer.limits));
  return { room: roomId, atStart: answer.atStart, atEnd: answer.atEnd !== false, group, firstUnread: answer.firstUnread,
    openAtUnread: opening && answer.firstUnread !== '', settling: answer.settling, cached, expiredSendThrough: answer.expiredSendThrough ?? 0,
    refusedEdit: (!cached && answer.refusedEdit) || noEdit, messages: focusReceipts(withReplyThreads(rows), group) };
}

/** Builds a large chat's rows across turns so long histories stay within the turn budget. */
async function threadOfAsync(answer: MessagesAnswer, roomId: string, isDirect: boolean, roomName: string, utcOffset: number, network: string,
  cached: boolean, opening: boolean, native: Native, store: string, chatKind: string): Promise<Result<'loadMessages'>> {
  const turn = async () => { await breathe(); sameStore(native, store); };
  sameStore(native, store);
  await turn();
  const { group, confirmed, lastRead } = threadMeta(answer, isDirect, roomName, chatKind);
  const rows: ReturnType<typeof messageRowOf>[] = [];
  for (let i = 0; i < answer.messages.length; i++) {
    if (i > 0 && i % MESSAGE_BATCH === 0) await turn();
    rows.push(messageRowOf(answer.messages, i, group, confirmed, lastRead, utcOffset, network, answer.limits));
  }
  if (answer.messages.length >= MESSAGE_BATCH) await turn();
  const threaded = withReplyThreads(rows);
  if (answer.messages.length >= MESSAGE_BATCH) await turn();
  const messages = focusReceipts(threaded, group);
  return { room: roomId, atStart: answer.atStart, atEnd: answer.atEnd !== false, group, firstUnread: answer.firstUnread,
    openAtUnread: opening && answer.firstUnread !== '', settling: answer.settling, cached, expiredSendThrough: answer.expiredSendThrough ?? 0,
    refusedEdit: (!cached && answer.refusedEdit) || noEdit, messages };
}

// A cached opening reads only kept cards. Live loads also check for newly completed previews.
async function withLinkPreviews(thread: Result<'loadMessages'>, native: Native, store: string) {
  const links = new Set(thread.messages.filter(m => !m.hasAttachedCard).map(m => m.previewUrl).filter(Boolean));
  if (!links.size) return thread;
  const known = [...links].filter(url => thread.cached ? !cards.has(url) : cards.get(url)?.state !== 'ready');
  if (known.length) {
    const previews = (thread.cached ? native.call({ op: 'keptLinkPreviews', known })
      : await native.later({ op: 'linkPreviews', known, fetch: [] })) as { items: Card[] };
    sameStore(native, store);
    for (const c of previews.items) cards.set(c.url, c);
    if (!thread.cached) {
      await breathe();
      sameStore(native, store);
    }
  }
  // A preview may have arrived while the rows were yielding.
  return { ...thread, messages: thread.messages.map(m => m.hasAttachedCard ? m : { ...m, card: cards.get(m.previewUrl) ?? noCard }) };
}

// the web has no Matrix SDK: it shows the sign-in screen and refuses to sign in.
const sources: Sources = {
  loadTyping: async ([roomId], _store, _storage, native): Promise<Result<'loadTyping'>> => {
    if (!native?.available) return { room: roomId, active: false };
    if (roomId) native.watch('typing');
    return await native.later({ op: 'typing', roomId }) as Result<'loadTyping'>;
  },
  loadSendPermission: async ([owner, roomId], _store, _storage, native): Promise<Result<'loadSendPermission'>> => {
    const unknown = { owner, room: roomId, denied: false };
    if (!native?.available) return unknown;
    if (owner && roomId) native.watch('sendPermission');
    try {
      const shown = await native.later({ op: 'sendPermission', owner, roomId }) as Result<'loadSendPermission'>;
      return shown?.owner === owner && shown.room === roomId ? shown : unknown;
    } catch { return unknown; }
  },
  sampleInbox: ([active, now]) => sampleInbox(active, now),
  sendOrigin: ([id], _store, _storage, native): Result<'sendOrigin'> =>
    id !== '' && native?.available ? native.call({ op: 'sendOrigin' }) as Result<'sendOrigin'>
      : { available: false, x: 0, width: 0, height: 0, bottom: 0 },
  resolveNotification: ([tag, room], _store, _storage, native): Result<'resolveNotification'> => {
    const owner = native?.available ? (native.call({ op: 'session' }) as { userId: string }).userId : '';
    // a merged chat's notifications identify the merge in their tag and open its underlying room.
    const matches = tag === reminderTag(room) || tag.startsWith(reminderTag('merge:')) || tag === `chat:${owner}:${room}` || tag.startsWith(`chat:${owner}:merge:`);
    return { owner, room: owner && matches ? room : '' };
  },
  importDroppedFiles: async ([owner, room, paths, limit], _store, storage, native): Promise<Result<'importDroppedFiles'>> => {
    try {
      const { id } = native!.call({ op: 'dropBatch' }) as { id: string };
      return { owner, room, ...await stageDroppedFiles(paths, storage.fs, limit, id) };
    } catch {
      return { owner, room, items: [], problem: 'Could not attach these files.' };
    }
  },
  composerSurface: (_args, _store, _storage, native): Result<'composerSurface'> => {
    if (!native?.available) return { groupedGlass: false, desktop: false };
    return native.call({ op: 'composerSurface' }) as Result<'composerSurface'>;
  },
  updateDesktop: async ([userId, desktop, permission, enabled, openRoom, visibility], _store, _storage, native): Promise<Result<'updateDesktop'>> => {
    if (!desktop || !native?.available) return { unread: 0, notified: 0 };
    // Swift knows which ask is the newest and what each room's notifications have seen
    // (DesktopNotices.swift): this realm may last one call.
    type Turn = { revision: number; delivery: number };
    const turn = native.call({ op: 'desktopBegin', userId, enabled, granted: permission === 'granted' }) as Turn;
    const now = () => native.call({ op: 'desktopTurn' }) as Turn;
    if (!userId) {
      await clearAppBadge({});
      return { unread: 0, notified: 0 };
    }
    native.watch('rooms');
    native.watch('desktop');
    const snapshot = await native.later({ op: 'desktopRooms' }) as {
      rooms: Result<'loadRoomsByRecency'>['rooms']; unread: number; active: boolean; visible: boolean; now: number;
    };
    if (now().revision !== turn.revision) return { unread: 0, notified: 0 };
    await setAppBadge({ contents: snapshot.unread });
    if (now().revision !== turn.revision) return { unread: 0, notified: 0 };
    // seen only now: an ask let go above leaves its messages to the newer one.
    const seen = native.call({ op: 'desktopSeen', userId, now: snapshot.now,
      rooms: snapshot.rooms.map(r => ({ id: r.id, time: r.lastTime, mentions: r.mentions })) }) as DesktopSeen;
    const notices = desktopNotices({ userId, rooms: snapshot.rooms, openRoom,
      foreground: snapshot.active, visible: snapshot.visible && visibility === 'visible',
      notificationsEnabled: enabled, permissionGranted: permission === 'granted' }, seen);
    const notified = await sendDesktopNotices(notices, () => now().delivery === turn.delivery, showNotification);
    return { unread: snapshot.unread, notified };
  },
  loadAppearance: ([color]) => appearance(color),
  ...infoSources,
  ...appLinkSources,
  currentSession: (_args, _store, _storage, native): Result<'currentSession'> => {
    // asked without testing `available`, which is false at build: that compiled "signed out" into
    // every launch's first frame. A refused call compiles nothing, so the first frame stays unresolved.
    const session = native ? native.call({ op: 'session' }) as { userId: string; store: string }
      : { userId: '', store: '' };
    useStore(session.store);
    return { userId: session.userId, resolved: true };
  },
  // One answer per account and menu filter. The view picks the list and scope.
  loadRoomsByRecency: async ([userId, filter], _store, storage, native): Promise<Result<'loadRoomsByRecency'>> => {
    if (userId === '' || !native?.available) {
      return { cached: false, connectionNotice: '', owner: userId, filter, rooms: [], pinned: [], networks: [], communities: [], inboxOverrides: [], unread: 0,
        archiveUnread: 0, lowPriorityUnread: 0, reminders: 0 };
    }
    native.watch('rooms'); // Matrix.swift says when a room's last message or the list changes
    native.watch('rooms/pictures');
    const snapshot = ++roomRequest;
    const store = openStore(native);
    if (store && (native.call({ op: 'inboxShow' }) as { opening: boolean }).opening) {
      const saved = await readSnapshot<Result<'loadRoomsByRecency'>>(native, store, '');
      if (saved && saved.owner === userId && saved.filter === filter &&
          Array.isArray(saved.rooms) && Array.isArray(saved.rooms[0]?.spaces) &&
          saved.rooms.every(room => typeof room?.inboxHidden === 'boolean' && typeof room.numberHidden === 'boolean' &&
            typeof room.mergeDefaultHidden === 'boolean' && typeof room.numberLabel === 'string' && Array.isArray(room.mergeRooms) &&
            room.mergeRooms.every(tab => typeof tab?.numberLabel === 'string')) &&
          Array.isArray(saved.pinned) && saved.pinned.every(pin => typeof pin?.numberLabel === 'string') &&
          Array.isArray(saved.communities) && saved.communities.every(c => typeof c?.isMine === 'boolean')) {
        // Older snapshots lack the flag. Keep their labels and wait for the live answer before offering reset.
        for (const room of saved.rooms) {
          room.lastSender = typeof room.lastSender === 'string' ? room.lastSender : '';
          room.hasCustomNumberName = room.hasCustomNumberName === true;
          room.mergeDefault = typeof room.mergeDefault === 'string' ? room.mergeDefault : '';
          room.mergeAlways = room.mergeAlways === true;
          room.chatKind = typeof room.chatKind === 'string' ? room.chatKind : '';
          room.lastKind = typeof room.lastKind === 'string' ? room.lastKind : '';
          room.lastSenderAvatar = typeof room.lastSenderAvatar === 'string' ? room.lastSenderAvatar : '';
          room.memberAvatars = [];
        }
        return { ...saved, connectionNotice: '',
          networks: (saved.networks ?? []).map(n => ({ ...n, disconnected: n.disconnected === true })),
          inboxOverrides: (saved.inboxOverrides ?? []).map(o => ({ ...o, mute: o.mute ?? "inherit" })), cached: true };
      }
    }
    const answer = (await native.later({ op: 'rooms', filter })) as RoomsAnswer;
    sameStore(native, store);
    // a 411-chat answer exceeded the phone's 100 ms turn budget. split row construction
    // across turns, including pin lookups and reminder selection.
    latestRoomSnapshot = Math.max(snapshot, latestRoomSnapshot);
    await breathe();
    // collect pin lookups in the same bounded pass that builds the rows.
    const pinIds = new Set(answer.pinned);
    const pins = new Map<string, Result<'loadRoomsByRecency'>['pinned'][number]>();
    const rooms: Result<'loadRoomsByRecency'>['rooms'] = [];
    const wanted = new Map<string, ReminderChat>();
    const originalNames = new Map<string, string>();
    for (let i = 0; i < answer.rooms.length; i++) {
      if (i > 0 && i % 40 === 0) await breathe();
      const { oneToOne, nameBeforeContacts, ...room } = answer.rooms[i];
      room.numberHidden = room.numberHidden === true;
      room.mergeDefaultHidden = room.mergeDefaultHidden === true;
      if (!Array.isArray(room.memberAvatars) || room.avatar || room.numberHidden || room.inboxHidden ||
          room.isDirect || room.chatKind !== 'group' || room.merge) room.memberAvatars = [];
      if (nameBeforeContacts) originalNames.set(room.id, nameBeforeContacts);
      // only the merged chat schedules a reminder for its component rooms.
      if (!room.numberHidden && room.reminder > 0 && (room.merge === '' || room.id.startsWith('merge:'))) wanted.set(room.id, room);
      const avatarInitials = initials(room.name);
      rooms.push(Object.assign(room, { initials: avatarInitials }));
      if (!room.numberHidden && pinIds.has(room.id)) {
        pins.set(room.id, {
          id: room.id, name: room.name, numberLabel: room.numberLabel, shortName: shortName(room.name, oneToOne),
          avatar: room.avatar, initials: avatarInitials, unread: room.unread > 0 || room.markedUnread,
        });
      }
    }
    // a newer native answer may finish its batches first.
    const newest = snapshot === latestRoomSnapshot && store === storeNow(native);
    if (newest) syncReminders(wanted, storage, answer.now).catch((e) => console.log(`reminders: ${e}`));
    const result = {
      cached: false, owner: userId, filter, inboxOverrides: answer.inboxOverrides ?? [],
      connectionNotice: answer.loginEnded ? 'Your server signed you out. Sign out in Settings, then sign in again.'
        : connectionNotice(answer.connections ?? []),
      networks: answer.networks, communities: answer.communities, unread: answer.unread,
      archiveUnread: answer.archiveUnread, lowPriorityUnread: answer.lowPriorityUnread, reminders: answer.reminders,
      rooms,
      pinned: answer.pinned.flatMap((id) => pins.get(id) ?? []),
    };
    if (newest && store) {
      // Device contacts and group collage references require a live account answer.
      const safe = {
        ...result,
        rooms: rooms.map(row => {
          const name = originalNames.get(row.id);
          const safeRow = row.memberAvatars.length === 0 ? row : { ...row, memberAvatars: [] };
          return name ? { ...safeRow, name, roomName: name, initials: initials(name) } : safeRow;
        }),
        pinned: result.pinned.map(pin => {
          const name = originalNames.get(pin.id);
          return name ? { ...pin, name, shortName: shortName(name, true), initials: initials(name) } : pin;
        }),
      };
      saveSnapshot(native, store, '', { ...safe, connectionNotice: '',
        networks: safe.networks.map(n => ({ ...n, disconnected: false })) }, answer.visibilityRevision);
    }
    return result;
  },
  loadCommunityMembership: async ([owner, id], _store, _storage, native): Promise<Result<'loadCommunityMembership'>> => {
    if (owner === '' || id === '' || !native?.available) return { owner: '', id: '', joined: false };
    const store = storeNow(native);
    const answer = await native.later({ op: 'communityMembership', owner, id }) as { joined: boolean };
    sameStore(native, store);
    if (typeof answer.joined !== 'boolean') throw new Error('missing community membership');
    return { owner, id, joined: answer.joined };
  },
  loadLabels: async ([userId], _store, _storage, native): Promise<Result<'loadLabels'>> => {
    if (userId === '' || !native?.available) return { owner: userId, labels: [], rows: [] };
    native.watch('rooms');
    const result = await native.later({ op: 'labels' }) as Omit<Result<'loadLabels'>, 'owner'>;
    return { owner: userId, labels: result.labels, rows: result.rows ?? [] };
  },
  loadPersonLinkReview: async ([owner, active, anchor, query], _store, _storage, native): Promise<Result<'loadPersonLinkReview'>> => {
    const empty = { owner, anchor, query, suggestions: [], dismissed: [], linked: [], eligible: [], emailRooms: [], problem: '' };
    if (!owner || !active || !native?.available) return empty;
    native.watch('rooms');
    native.watch('contacts');
    try {
      const store = storeNow(native);
      const review = await native.later({ op: 'personLinkReview', owner, store, anchor, query }) as
        Pick<Result<'loadPersonLinkReview'>, 'suggestions' | 'dismissed' | 'linked' | 'eligible' | 'emailRooms'>;
      sameStore(native, store);
      return { ...empty, ...review };
    } catch {
      return { ...empty, problem: 'Couldn’t load contact links. Try again.' };
    }
  },
  savePersonLink: async ([owner, visit, action, rooms, defaultRoom, linkId, suggested], _store, _storage, native): Promise<Result<'savePersonLink'>> => {
    if (!owner || !visit || !native?.available) return { owner: '', visit, id: '', problem: 'Sign in to change contact links.' };
    try {
      const store = storeNow(native);
      const answer = await native.later({ op: 'changePersonLink', owner, store, action, rooms, defaultRoom, linkId, suggested }) as
        Pick<Result<'savePersonLink'>, 'id' | 'problem'>;
      sameStore(native, store);
      return { owner, visit, id: answer.id, problem: answer.problem };
    } catch {
      return { owner, visit, id: '', problem: 'Couldn’t confirm the change. Review the current chats and try again.' };
    }
  },
  editLabel: async ([id, name], _store, _storage, native): Promise<Result<'editLabel'>> =>
    await native!.later({ op: 'label', action: id === '' ? 'create' : 'rename', id, name }) as Result<'editLabel'>,
  updateLabelLook: async ([owner, id, icon, color], _store, _storage, native): Promise<Result<'updateLabelLook'>> =>
    await native!.later({ op: 'label', action: 'look', owner, id,
      ...(typeof icon === 'string' ? { icon } : {}), ...(typeof color === 'string' ? { color } : {}) }) as Result<'updateLabelLook'>,
  updateRowVisibility: async ([owner, kind, id, hidden], _store, _storage, native): Promise<Result<'updateRowVisibility'>> =>
    await native!.later({ op: 'label', action: 'hide', owner, kind, id, hidden }) as Result<'updateRowVisibility'>,
  saveRowOrder: async ([owner, rows, from, to], _store, _storage, native): Promise<Result<'saveRowOrder'>> => {
    try {
      for (const { kind, id, order } of planReorder(rows, from, to)) {
        const result = await updateRowOrder(owner, kind, id, order, native!);
        if (!result.ok) return result;
      }
      return { ok: true, id: '', error: '' };
    } catch {
      // Refresh even after a partial write so the sheet returns to the saved order.
      return { ok: false, id: '', error: 'Couldn’t finish changing the order. Try again.' };
    }
  },
  assignLabel: async ([id, rooms, included], _store, _storage, native): Promise<Result<'assignLabel'>> =>
    await native!.later({ op: 'label', action: 'assign', id, rooms, included }) as Result<'assignLabel'>,
  removeLabel: async ([id], _store, _storage, native): Promise<Result<'removeLabel'>> =>
    await native!.later({ op: 'label', action: 'delete', id }) as Result<'removeLabel'>,
  // the chat list on screen or not: its receipt watch (MatrixCore) reads only while it is.
  markListShown: async ([userId, shown], _store, _storage, native): Promise<Result<'markListShown'>> => {
    if (userId !== '' && native?.available) await native.later({ op: 'listShown', shown });
    return { ok: true };
  },
  // a pin is kept on the server, so the account's other devices show it too.
  setPinned: async ([roomId, pinned], _store, _storage, native): Promise<Result<'setPinned'>> => {
    await native!.later({ op: pinned ? 'pin' : 'unpin', roomId });
    return { ok: true };
  },
  // a chat's long-press actions: read, unread, mute, unmute, lowPriority, inbox (out of Low
  // Priority), archive, unarchive and delete (from this app only; the chat stays on its network).
  // Merge Chats: kept in the account's data (MatrixCore's Merges.swift); id is the merged chat's.
  mergeChats: async ([name, rooms, defaultRoom], _store, _storage, native): Promise<Result<'mergeChats'>> =>
    (await native!.later({ op: 'merge', name, rooms, defaultRoom })) as { ok: boolean; id: string },
  unmergeChat: async ([id, owner], _store, _storage, native): Promise<Result<'unmergeChat'>> =>
    (await native!.later({ op: 'unmerge', id, owner })) as { ok: boolean; id: string },
  editMerge: async ([id, defaultRoom, always], _store, _storage, native): Promise<Result<'editMerge'>> =>
    (await native!.later({ op: 'editMerge', id, defaultRoom: defaultRoom || null, always })) as { ok: boolean; id: string },
  // Remind Me (B7, B20): when is "tomorrow", "monday" or a picked time without a zone, as Send
  // Later's; a time not ahead is refused with problem "past".
  remindChat: async ([roomId, when], _store, _storage, native): Promise<Result<'remindChat'>> =>
    (await native!.later({ op: 'chat', roomId, action: 'remind', when })) as { ok: boolean; at: number; problem: string },
  retryGroupMutes: async ([userId, visibility], _store, _storage, native): Promise<Result<'retryGroupMutes'>> => {
    if (userId && visibility === 'visible') await native!.later({ op: 'retryGroupMutes' });
    return { ok: true };
  },
  resetGroupMutes: async (_args, _store, _storage, native): Promise<Result<'resetGroupMutes'>> => {
    await native!.later({ op: 'resetGroupMutes' });
    return { ok: true };
  },
  setScope: async ([kind, id, field, value, store, line], _store, _storage, native): Promise<Result<'setScope'>> => {
    if (kind === 'number' && field === 'inbox') latestRoomSnapshot = ++roomRequest;
    // Quick Unmute uses "off"; the native settings already store that choice as "unmuted".
    const result = await native!.later({ op: 'scope', kind, id, field, value: field === 'mute' && value === 'off' ? 'unmuted' : value,
      ...(store ? { store, line } : {}) }) as Result<'setScope'>;
    if (kind === 'number' && field === 'inbox' && !result.problem) latestRoomSnapshot = ++roomRequest;
    return { problem: result.problem ?? '' };
  },
  loadManagedNumbers: async ([owner, shown], _store, _storage, native): Promise<Result<'loadManagedNumbers'>> => {
    if (!owner || !shown || !native?.available) return { owner, store: '', lines: [], unresolvedGroups: 0 };
    native.watch('rooms');
    const store = storeNow(native);
    const answer = await native.later({ op: 'whatsAppLines', owner, store }) as Pick<Result<'loadManagedNumbers'>, 'lines' | 'unresolvedGroups'>;
    sameStore(native, store);
    return { owner, store, ...answer };
  },
  setNumberVisibility: async ([owner, store, ids, hidden, includePinned], _store, _storage, native): Promise<Result<'setNumberVisibility'>> => {
    sameStore(native!, store);
    latestRoomSnapshot = ++roomRequest;
    const answer = await native!.later({ op: 'setWhatsAppVisibility', owner, store, ids, hidden, includePinned }) as { ok: boolean };
    sameStore(native!, store);
    if (!answer.ok) throw new Error('visibility could not be saved');
    latestRoomSnapshot = ++roomRequest;
    return { ok: true };
  },
  changeChat: ([roomId, action], _store, _storage, native): Promise<Result<'changeChat'>> => chatChange(native!, { roomId, action }),
  // archive, unarchive and delete. one that waited behind another through a sign-out is refused: owner asked for it.
  archiveChat: ([roomId, action, owner], _store, _storage, native): Promise<Result<'archiveChat'>> => chatChange(native!, { roomId, action, owner }),
  // select chats: one of changechat's or archivechat's actions, or pin or unpin, on several chats.
  changeChats: async ([roomIds, action], _store, _storage, native): Promise<Result<'changeChats'>> => {
    await native!.later({ op: 'chats', roomIds, action });
    return { ok: true };
  },
  // the search screen's results (search.ts): a kind's messages, the chats opened last (recent,
  // newest first) before any word, or chats by name, messages and links. Nothing while it is closed.
  // With room, the search in that chat (its info page's): its messages and links, or a kind's.
  loadConversationAccounts: async ([owner, active], _store, _storage, native): Promise<Result<'loadConversationAccounts'>> => {
    if (!owner || !active) return { owner, accounts: [], problem: '' };
    if (!native?.available) return { owner, accounts: [], problem: 'This build has no Matrix SDK.' };
    native.watch('rooms');
    return await native.later({ op: 'conversationAccounts', owner }) as Result<'loadConversationAccounts'>;
  },
  loadLocalConversationContacts: async ([owner, active, account, query, lookup, phoneTarget], _store, _storage, native): Promise<Result<'loadLocalConversationContacts'>> => {
    const empty = { owner, account, query, lookup, contacts: [], rooms: [], endpoints: [], access: '', problem: '' };
    if (!owner || !active || !query || !native?.available) return empty;
    native.watch('contacts');
    native.watch('conversationRooms');
    try {
      const found = await native.later({ op: 'localConversationContacts', owner, account, query, lookup, phoneTarget }) as Result<'loadLocalConversationContacts'>;
      return { ...empty, ...found };
    } catch {
      return { ...empty, problem: 'Could not search saved chats and contacts. Try again.' };
    }
  },
  loadConversationContacts: async ([owner, active, account, query, lookup], _store, _storage, native): Promise<Result<'loadConversationContacts'>> => {
    const empty = { owner, account, query, lookup, contacts: [], problem: '' };
    if (!owner || !active) return empty;
    if (!native?.available) return { ...empty, problem: 'This build has no Matrix SDK.' };
    native.watch('conversationContacts');
    try {
      const found = await native.later({ op: 'conversationContacts', owner, account, query, lookup }) as Result<'loadConversationContacts'>;
      return { ...empty, ...found };
    } catch {
      return { ...empty, problem: 'Could not search the directory. Try again.' };
    }
  },
  startConversation: async ([owner, visit, account, identifier], _store, _storage, native): Promise<Result<'startConversation'>> => {
    if (!owner || !native?.available) return { owner, visit, account, identifier, room: '', problem: 'Sign in to start a conversation.' };
    return await native.later({ op: 'startConversation', owner, visit, account, identifier }) as Result<'startConversation'>;
  },
  loadPhoneContacts: async ([owner], _store, _storage, native) => {
    if (!owner || !native?.available) return { on: false, denied: false, limited: false, count: 0 };
    native.watch("contacts");
    return await native.later({ op: "phoneContacts" }) as Result<"loadPhoneContacts">;
  },
  setPhoneContacts: async ([enabled], _store, _storage, native) => {
    return await native!.later({ op: "phoneContacts", enabled }) as Result<"setPhoneContacts">;
  },
  loadSearchPreviews: ([chats, rooms]) => refreshSearchPreviews(chats, rooms),
  loadSearch: async ([userId, searching, query, kind, recent, room, part, visit], _store, _storage, native): Promise<Result<'loadSearch'>> => {
    const none = { owner: userId, visit, room, query, kind, people: [], chats: [], messages: [], links: [] };
    // a chat's Bookmarks kind shows its saved messages (loadBookmarks), which no search finds.
    if (userId === '' || !searching || !native?.available || kind === 'bookmarks' ||
        (part !== 'chats' && query === '' && kind === '')) return none;
    if (room !== '') {
      native.watch('search');
      native.watch('rooms');
      if (kind === 'images' || kind === 'videos') native.watch(`info:${room}`);
    } else {
      // Global queries stay stable through sync. Media completions reuse the native index answer.
      if (part === 'people') native.watch('contacts');
      else native.watch(part === 'chats' ? 'searchChats' : 'searchMedia');
      if (query === '' && kind === '') native.watch('rooms');
    }
    const peopleSearch = part === 'people';
    if (peopleSearch) native.watch('contacts');
    const answer = (await native.later({ op: 'search', query, kind, recent, room, part, visit,
      ...(peopleSearch ? { owner: userId } : {}) })) as SearchAnswer;
    return { owner: userId, visit, room, query, kind, ...searchFound(answer, query, initials, room !== '') };
  },
  // Send Later (send-later-members.contract): the open chat can have it once it is known not to be
  // end-to-end encrypted (a message that waits on the server cannot be).
  loadSendLater: async ([roomId], _store, _storage, native): Promise<Result<'loadSendLater'>> => {
    if (roomId === '' || !native?.available) return { room: roomId, can: false };
    return (await native.later({ op: 'canSendLater', roomId })) as { room: string; can: boolean };
  },
  createSpace: async ([name, pictures], _store, storage, native): Promise<Result<'createSpace'>> => {
    const picture = await compressSpacePicture(pictures[0], storage);
    try {
      return await native!.later({ op: 'createSpace', name, path: picture?.path ?? '', mimetype: picture?.type ?? '' }) as { id: string };
    } finally {
      if (picture) await storage.fs.rm(picture.path).catch(() => {});
    }
  },
  editSpace: async ([roomId, original, name, pictures], _store, storage, native): Promise<Result<'editSpace'>> => {
    const picture = await compressSpacePicture(pictures[0], storage);
    try {
      if (name.trim() !== original) await native!.later({ op: 'rename', roomId, name: name.trim() });
      if (picture) await native!.later({ op: 'setPicture', roomId, path: picture.path, mimetype: picture.type,
        width: picture.width, height: picture.height });
      return { ok: true };
    } finally {
      if (picture) await storage.fs.rm(picture.path).catch(() => {});
    }
  },
  spaceChats: async ([spaceId], _store, _storage, native): Promise<Result<'spaceChats'>> => {
    if (!spaceId || !native?.available) return { spaceId, chats: [] };
    native.watch('rooms');
    const { chats } = await native.later({ op: 'spaceChats', spaceId }) as { chats: { id: string; name: string }[] };
    return { spaceId, chats };
  },
  removeFromSpace: async ([chatId, spaceId], _store, _storage, native): Promise<Result<'removeFromSpace'>> => {
    await native!.later({ op: 'removeFromSpace', chatId, spaceId });
    return { ok: true };
  },
  loadSpaceChoices: async ([roomId], _store, _storage, native): Promise<Result<'loadSpaceChoices'>> => {
    if (roomId === '' || !native?.available) return { room: roomId, spaces: [] };
    native.watch('rooms');
    const answer = await native.later({ op: 'spaceChoices', roomId }) as { spaces: { id: string; name: string; added: boolean }[] };
    return { room: roomId, ...answer };
  },
  addToSpace: async ([roomId, spaceId], _store, _storage, native): Promise<Result<'addToSpace'>> => {
    await native!.later({ op: 'addToSpace', roomId, spaceId });
    return { ok: true };
  },
  // the list changes when an invite comes or goes.
  loadRequests: async ([userId], _store, _storage, native): Promise<Result<'loadRequests'>> => {
    if (userId === '' || !native?.available) return { owner: userId, requests: [] };
    native.watch('rooms');
    native.watch('rooms/pictures');
    const answer = (await native.later({ op: 'requests' })) as {
      requests: { id: string; name: string; isDirect: boolean; inviterId: string; inviterName: string; avatar: string }[];
    };
    return { owner: userId, requests: answer.requests.map((r) => ({ ...r, initials: initials(r.name) })) };
  },
  // accept: join the chat; else decline the invite.
  answerRequest: async ([roomId, accept], _store, _storage, native): Promise<Result<'answerRequest'>> => {
    await native!.later({ op: 'answerRequest', roomId, accept });
    return { ok: true };
  },
  loadScheduled: async ([userId, _minute], _store, _storage, native): Promise<Result<'loadScheduled'>> => {
    if (userId === '' || !native?.available) return { owner: userId, messages: [] };
    native.watch('scheduled');
    const answer = (await native.later({ op: 'scheduled' })) as {
      messages: { id: string; room: string; chatName: string; network: string; avatar: string; body: string; at: number; isReply: boolean }[];
    };
    return { owner: userId, messages: answer.messages.map((m) => ({ ...m, initials: initials(m.chatName) })) };
  },
  // when: "tomorrow", "monday" or a picked time ("2026-11-04T09:30"), which the module reads in
  // the iPhone's zone. problem: "" when it waits, else why not (the module's words).
  sendLater: async ([roomId, text, replyTo, when, merge, useDefault], _store, _storage, native): Promise<Result<'sendLater'>> =>
    (await native!.later({ op: 'sendLater', roomId, text, replyTo, when, ...(merge ? { merge, useDefault } : {}) })) as { id: string; at: number; problem: string },
  reschedule: async ([id, when], _store, _storage, native): Promise<Result<'reschedule'>> =>
    (await native!.later({ op: 'reschedule', id, when })) as { id: string; at: number; problem: string },
  // action: "send" (now) or "cancel".
  changeScheduled: async ([id, action], _store, _storage, native): Promise<Result<'changeScheduled'>> => {
    const answer = (await native!.later({ op: 'scheduledAction', id, action })) as { ok: boolean; problem?: string };
    return { ok: answer.ok, problem: answer.problem ?? '' };
  },
  // the saved messages, the last saved first, each with its chat; read again when the module says
  // they changed (saved or removed here, or on another device).
  loadBookmarks: async ([userId], _store, _storage, native): Promise<Result<'loadBookmarks'>> => {
    if (userId === '' || !native?.available) return { owner: userId, bookmarks: [] };
    native.watch('bookmarks');
    const answer = (await native.later({ op: 'bookmarks' })) as {
      bookmarks: Omit<Result<'loadBookmarks'>['bookmarks'][number], 'initials'>[];
    };
    return { owner: userId, bookmarks: answer.bookmarks.map((b) => ({ ...b, initials: initials(b.chatName) })) };
  },
  // a message of the open chat (its id there) saved, or a saved one (its event) removed.
  addBookmark: async ([roomId, messageId], _store, _storage, native): Promise<Result<'addBookmark'>> => {
    await native!.later({ op: 'bookmark', roomId, messageId });
    return { ok: true };
  },
  removeBookmark: async ([roomId, eventId], _store, _storage, native): Promise<Result<'removeBookmark'>> => {
    await native!.later({ op: 'removeBookmark', roomId, eventId });
    return { ok: true };
  },
  // a found message's chat pages back to it: its id there, or "" when it is further back or offline.
  showMessage: async ([roomId, eventId], _store, _storage, native): Promise<Result<'showMessage'>> => {
    try {
      const { id } = (await native!.later({ op: 'showMessage', roomId, eventId })) as { id: string };
      return { id, failed: false };
    } catch {
      return { id: '', failed: true };
    }
  },
  // Keep the edit's row separate from the screen and its cached page.
  findMessage: async ([roomId, eventId, network, transaction], _store, _storage, native): Promise<Result<'findMessage'>> => {
    const target = await native!.later({ op: 'editTarget', roomId, eventId, transaction }) as MessagesAnswer;
    return threadOf(target, roomId, true, '', 0, network, false);
  },
  // the messages of a day go together in the reader's zone (utcOffset, in minutes); the chat's
  // network sets how long your own can be edited and deleted (limits.ts). A chat opened before in
  // this session answers at once from its last answer (R04: no spinner while the native side
  // answers); that answer says `cached`, and the screen asks again at once for the live one.
  // screen: which screen asks ("thread" or "peek"); a change on the chat it shows asks live.
  loadMessages: async ([roomId, isDirect, roomName, utcOffset, network, screen, chatKind = ''], _store, _storage, native) => {
    if (roomId === '' || !native?.available) {
      if (native?.available) native.call({ op: 'threadShow', screen, roomId: '' });
      return { room: roomId, atStart: true, atEnd: true, group: false, firstUnread: '', openAtUnread: false, settling: false, cached: false,
        expiredSendThrough: 0, refusedEdit: noEdit, messages: [] };
    }
    native.watch(`thread:${roomId}`);
    const store = openStore(native);
    // Swift knows what each screen shows and which load is the newest (ScreenVisits.swift): this realm
    // may last one call.
    const { visit, opening } = native.call({ op: 'threadShow', screen, roomId }) as { visit: number; opening: boolean };
    const copy = threadCopies.get(roomId) ?? await keptThread(native, store, roomId);
    sameStore(native, store);
    if (opening && copy) {
      // its "New" line is the live answer's to say; its start is the copy's (it shows the same first
      // message), so a chat that shows all of itself opens on "Start of the chat", not a spinner.
      const thread = await threadOfAsync({ ...copy, firstUnread: '', settling: true }, roomId, isDirect, roomName, utcOffset, network, true, false, native, store, chatKind);
      return screen === 'peek' ? thread : withLinkPreviews(thread, native, store);
    }
    const { load, latest } = native.call({ op: 'threadLoad', screen, roomId, visit }) as { load: number; latest: boolean };
    const now = () => native.call({ op: 'threadTurn', screen, roomId, visit, load }) as { shown: boolean; newest: boolean };
    // Native timelines outlive a visit. Reset when the visit first loads live,
    // after any kept copy has been shown. A preview preserves an active reader's position.
    if (latest) {
      await native.later({ op: 'latest', roomId, visit });
      sameStore(native, store);
    }
    const answer = await native.later({ op: 'messages', roomId, limit: MESSAGE_COUNT, early: !!copy }) as MessagesAnswer;
    sameStore(native, store);
    if (answer.settling && !answer.messages.length && copy) {
      return threadOfAsync({ ...copy, firstUnread: '', settling: true }, roomId, isDirect, roomName, utcOffset, network, true, false, native, store, chatKind);
    }
    const shown = withKeptOlder(answer, copy);
    const fillingFromCopy = answer.settling && copy !== undefined;
    if (now().newest && (!fillingFromCopy || (answer.atEnd !== false && advancesKeptTail(answer, copy)))) {
      await breathe();
      sameStore(native, store);
      if (now().newest) keepThread(native, store, roomId, fillingFromCopy ? shown : answer);
    }
    // a cached screen has already given the reader a position. a later reply
    // can supply the unread divider, but only the first screen can choose where to open.
    const thread = await threadOfAsync(shown, roomId, isDirect, roomName, utcOffset, network, false, opening, native, store, chatKind);
    return screen === 'peek' || !now().shown ? thread : withLinkPreviews(thread, native, store);
  },
  // readies the top chats' first screens one at a time, marking nothing read (ThreadWarming.swift).
  // Its own answer, as Exact refuses native work that no answer waits for.
  warmThreads: async ([roomIds], _store, _storage, native): Promise<Result<'warmThreads'>> => {
    // offline or signed out: the next list tries again.
    if (native?.available) await native.later({ op: 'warmThreads', roomIds, limit: MESSAGE_COUNT }).catch(() => {});
    return { ok: true };
  },
  // link previews (R11): fetches on-screen `fetch` links and returns the ready ones among them and `known`.
  // Exact 3 gives each call a fresh realm: `cards` only spares native lookups.
  loadLinkPreviews: async ([roomId, fetch, known], _store, _storage, native): Promise<Result<'loadLinkPreviews'>> => {
    if (!native?.available || roomId === '') return { items: [] };
    const visible = [...new Set(fetch.filter((u) => u !== ''))];
    const links = [...new Set([...known, ...visible].filter((u) => u !== ''))];
    const readyItems = () => links.map((u) => cards.get(u)).filter((c): c is Card => c?.state === 'ready');
    const missingVisible = visible.filter((u) => cards.get(u)?.state !== 'ready');
    const offscreen = links.filter((u) => !cards.has(u) && !visible.includes(u));
    const asked = [...missingVisible, ...offscreen];
    if (asked.length === 0) return { items: readyItems() };
    native.watch('links');
    const store = openStore(native);
    const answer = (await native.later({ op: 'linkPreviews', known: asked, fetch: missingVisible })) as Result<'loadLinkPreviews'>;
    sameStore(native, store);
    for (const c of answer.items) cards.set(c.url, c);
    return { items: readyItems() };
  },
  loadArticleImages: async ([roomId, visible, known], _store, _storage, native): Promise<Result<'loadArticleImages'>> => {
    if (!native?.available || !roomId || !known.length) return { room: roomId, items: [] };
    native.watch('articleImages');
    const store = openStore(native);
    const answer = await native.later({ op: 'articleImages', roomId, visible, known }) as Pick<Result<'loadArticleImages'>, 'items'>;
    sameStore(native, store);
    return { room: roomId, items: answer.items };
  },
  clearChatNotifications: async ([owner, roomId, visible, , reading], _store, _storage, native): Promise<Result<'clearChatNotifications'>> => {
    if (!native?.available) return { count: 0 };
    if (owner && roomId && visible) {
      native.watch('chat-notifications');
      return await native.later({ op: 'clearChatNotifications', owner, roomId, reading }) as Result<'clearChatNotifications'>;
    }
    // stop filtering foreground pushes when the conversation leaves the screen.
    return await native.later({ op: 'clearChatNotifications' }) as Result<'clearChatNotifications'>;
  },
  // the view asks when the reader has seen the chat's newest message; loading a chat reads nothing.
  markRead: async ([roomId, merge], _store, _storage, native): Promise<Result<'markRead'>> => {
    await native!.later({ op: 'markRead', roomId, ...(merge ? { merge } : {}) });
    return { ok: true };
  },
  // a chat's draft from the account's store, so it outlives the app; of the composer's photos and
  // files, those a failed send gave back.
  loadDraft: async ([roomId, owner], _store, storage, native): Promise<Result<'loadDraft'>> => {
    const none = { room: roomId, text: '', replyTo: '', replyName: '', replyBody: '', attachments: [] };
    if (roomId === '' || !native?.available) return none;
    const answer = (await native.later({ op: 'draft', roomId })) as Omit<typeof none, 'attachments'>;
    const kept = await readUnsent(owner, storage).catch(() => undefined);
    const held = kept?.pending.find(d => d.room === roomId && d.attachments.length > 0 && stillDrafted(d, answer))
      ?? kept?.returned.find((d) => d.room === roomId);
    // the store keeps no empty reply: a captionless photo's target is only in the list.
    const reply = !answer.replyTo && held?.replyTo ? { replyTo: held.replyTo, replyName: held.replyName, replyBody: held.replyBody } : {};
    return { ...answer, ...reply, attachments: held?.attachments ?? [] };
  },
  loadUnsent: async ([owner], _store, storage, native): Promise<Result<'loadUnsent'>> => {
    const saved = owner === '' ? undefined : await readUnsent(owner, storage);
    if (!saved) return { owner, items: [], edits: [], returned: [] };
    const { pending, ...kept } = saved;
    // The app ended during Send. If the SDK still has that draft, give it only its files.
    // Otherwise the text waits behind the newer draft, like a refused send.
    for (const d of pending) {
      const draft = await native?.later({ op: 'draft', roomId: d.room }).catch(() => undefined) as { text: string; replyTo: string } | undefined;
      if (draft && stillDrafted(d, draft)) {
        if (d.attachments.length) kept.returned.push(d);
      } else if (d.text.trim() || d.attachments.length) kept.items.unshift(d);
    }
    // settled once: what the person does with it next must not bring it back. A full disk settles it at the next save.
    if (pending.length) await storage.fs.atomicWriteFile(UNSENT_LIST, new TextEncoder().encode(JSON.stringify(kept))).catch(() => {});
    // copies that a save which did not finish left, and another account's.
    const used = [UNSENT_LIST, ...filesOf(kept.items), ...filesOf(kept.returned)];
    for (const path of await unsentFiles(storage)) if (!used.includes(path)) await storage.fs.rm(path).catch(() => {});
    return kept;
  },
  // sending: files on their way to the send queue, which reads them from here.
  saveUnsent: async ([owner, drafts, edits, back, copied, sending, pending = []], _store, storage): Promise<Result<'saveUnsent'>> => {
    await storage.fs.mkdir(UNSENT).catch((e: { code?: string }) => { if (e?.code !== 'EEXIST') throw e; });
    const files = await unsentFiles(storage);
    const copies = copied.filter((c) => files.includes(c.to));
    const keep = async (list: typeof drafts) => {
      const kept = [];
      for (const d of list) {
        const attachments = [];
        for (const a of d.attachments) attachments.push({ ...a, file: { ...a.file, path: await keepUnsentFile(a.file.path, storage, copies) } });
        kept.push({ ...d, attachments });
      }
      return kept;
    };
    const items = await keep(drafts), returned = await keep(back), going = await keep(pending);
    await storage.fs.atomicWriteFile(UNSENT_LIST, new TextEncoder().encode(JSON.stringify({ owner, items, edits, returned, pending: going })));
    const used = [UNSENT_LIST, ...filesOf(items), ...filesOf(returned), ...filesOf(going), ...sending.map((a) => a.file.path)];
    for (const path of files) if (!used.includes(path)) await storage.fs.rm(path).catch(() => {});
    return { ok: true, copies: copies.filter((c) => used.includes(c.to)) };
  },
  saveDraft: async ([roomId, text, replyTo], _store, _storage, native): Promise<Result<'saveDraft'>> => {
    await native!.later({ op: 'saveDraft', roomId, text, replyTo });
    return { ok: true };
  },
  loadLatestMessages: async ([roomId], _store, _storage, native): Promise<Result<'loadLatestMessages'>> => {
    await native!.later({ op: 'latest', roomId });
    return { ok: true };
  },
  loadOlderMessages: async ([roomId], _store, _storage, native): Promise<Result<'loadOlderMessages'>> => {
    await native!.later({ op: 'older', roomId });
    return { ok: true };
  },
  loadNewerMessages: async ([roomId], _store, _storage, native): Promise<Result<'loadNewerMessages'>> => {
    await native!.later({ op: 'newer', roomId });
    return { ok: true };
  },
  // a video message's video, downloaded once into the cache to play.
  loadVideo: async ([roomId, messageId], _store, _storage, native): Promise<Result<'loadVideo'>> => {
    if (messageId === '' || !native?.available) return { message: messageId, path: '' };
    const answer = (await native.later({ op: 'video', roomId, messageId })) as { path: string };
    return { message: messageId, path: answer.path };
  },
  // a voice message's sound, downloaded once into the cache to play.
  loadAudio: async ([roomId, messageId], _store, _storage, native): Promise<Result<'loadAudio'>> => {
    if (roomId === '' || messageId === '' || !native?.available) return { message: messageId, path: '' };
    const answer = (await native.later({ op: 'audio', roomId, messageId })) as { path: string };
    return { message: messageId, path: answer.path };
  },
  // a recording made ready to go as a voice message: Ogg Opus, its length, and its waveform (for
  // the others) and bars (for the draft).
  prepareVoice: async ([recording], _store, _storage, native): Promise<Result<'prepareVoice'>> => {
    const answer = (await native!.later({ op: 'prepareVoice', path: recording })) as
      { path: string; duration: number; size: number; waveform: number[] };
    return { recording, ...answer, seconds: secondsOf(answer.duration), bars: barsOf(answer.waveform) };
  },
  // the voice message shows in the chat at once, as a photo does; a failure shows on it.
  sendVoice: async ([roomId, draft, replyTo, presentationId, , , merge, useDefault], _store, _storage, native): Promise<Result<'sendVoice'>> => {
    const { path, duration, size, waveform } = draft;
    await native!.later({ op: 'sendVoice', roomId, path, recording: draft.recording, duration, size, waveform, replyTo, presentationId,
      ...(merge ? { merge, useDefault } : {}) });
    return { ok: true };
  },
  loadPhoto: async ([roomId, messageId], _store, _storage, native): Promise<Result<'loadPhoto'>> => {
    if (messageId === '' || !native?.available) return { message: messageId, path: '' };
    const answer = (await native.later({ op: 'photo', roomId, messageId })) as { path: string };
    return { message: messageId, path: answer.path };
  },
  signIn: async ([server, user, password], _store, _storage, native): Promise<Result<'signIn'>> => {
    if (!native?.available) return { ok: false, error: 'This build has no Matrix SDK.' };
    const answer = (await native.later({ op: 'signIn', server, user, password })) as SignInAnswer;
    if (answer.ok) return { ok: true, error: '' };
    return { ok: false, error: problems[answer.problem]?.(server) ?? `Mux could not sign in: ${answer.detail}` };
  },
  loadSendViaChoices: async ([roomId, tabs]): Promise<Result<'loadSendViaChoices'>> =>
    ({ room: roomId, choices: sendViaChoices(tabs, roomId) }),
  // a failure to send shows on the message itself (state "failed"), not as a refusal here.
  sendMessage: async ([roomId, text, replyTo, presentationId, , , keepDraft, merge, useDefault], _store, _storage, native): Promise<Result<'sendMessage'>> => {
    const answer = await native!.later({ op: 'send', roomId, text, replyTo, presentationId, keepDraft,
      ...(merge ? { merge, useDefault } : {}) }) as { ok: boolean; id: string; echoUntil?: number };
    return { ok: answer.ok, id: answer.id, room: roomId, echoUntil: answer.echoUntil ?? 0 };
  },
  // each photo or file goes in the chat's send queue in order and shows at once; the caption goes
  // with the last one, the reply with the first. A failure shows on the message, as for text.
  // A KLIPY GIF (staged under app:/tmp/gifs) tells KLIPY it was shared once it actually goes.
  sendMedia: async ([roomId, items, caption, replyTo, keepDraft, merge, useDefault], _store, storage, native): Promise<Result<'sendMedia'>> => {
    for (const [i, item] of items.entries()) {
      try {
        // Take ownership of the staged files before awaiting so another send cannot share them.
        const pending = prepared(item.file, item.photo, storage);
        preparing.delete(`${item.photo}:${item.file.size}:${item.file.path}`);
        const ready = await pending;
        let queued = false;
        try {
          const answer = await native!.later({ op: 'sendMedia', roomId, ...ready, keepDraft, ...(merge ? { merge, useDefault } : {}),
            caption: i === items.length - 1 ? caption : '', replyTo: i === 0 ? replyTo : '' }) as { ok: boolean };
          queued = answer.ok;
          if (!queued) return { ok: false, queued: i };
        } finally {
          if (ready.thumbnail) {
            await storage.fs.rm(ready.path).catch(() => {});
            if (!queued) await storage.fs.rm(ready.thumbnail.path).catch(() => {});
          }
        }
      } catch (error) {
        // the composer needs the progress even when preparing or queuing the next attachment throws.
        if (i === 0) throw error;
        return { ok: false, queued: i };
      }
      if (item.file.path.startsWith('app:/tmp/gifs/') && item.file.name.endsWith('.gif')) {
        const slug = item.file.name.slice(0, -4);
        await fetch(`${KLIPY}/${KLIPY_KEY}/gifs/share/${encodeURIComponent(slug)}`, { method: 'POST' }).catch(() => null);
      }
    }
    return { ok: true, queued: items.length };
  },
  // picked photos are made ready at once: Send then puts them in the chat without a wait.
  stageMedia: async ([items], _store, storage): Promise<Result<'stageMedia'>> => {
    await Promise.all(items.map((item) => prepared(item.file, item.photo, storage)));
    return { ok: true };
  },
  // the largest file the server takes, in bytes; 0 while it is not known.
  // the module asks for the phone's push token and gives it to the server as a pusher; a drive
  // does that only for a test user. Without the permission, or with Settings' switch off, drop
  // any pusher left from when it was on.
  registerPush: async ([userId, permission, enabled, desktop, visibility], _store, _storage, native): Promise<Result<'registerPush'>> =>
    updatePush(userId, permission, enabled, desktop, visibility, native),
  webPushStatus: async ([userID, inSettings], _store, _storage, native): Promise<Result<'webPushStatus'>> => {
    if (!userID || !inSettings || !native?.available) return { available: false, state: '' };
    return (await native.later({ op: 'webPushStatus', userID })) as Result<'webPushStatus'>;
  },
  prepareWebPush: async ([userID], _store, _storage, native): Promise<Result<'prepareWebPush'>> => {
    const { ticket, account, gateway } =
      (await native!.later({ op: 'prepareWebPush', userID })) as Result<'prepareWebPush'>;
    return { ticket, account, gateway };
  },
  changeWebPush: async ([userID, action, ticket], _store, _storage, native): Promise<Result<'changeWebPush'>> => {
    try {
      return (await native!.later({ op: 'changeWebPush', userID, action, ticket })) as Result<'changeWebPush'>;
    } catch {
      return { ok: false };
    }
  },
  loadUploadLimit: async ([userId], _store, _storage, native): Promise<Result<'loadUploadLimit'>> => {
    if (userId === '' || !native?.available) return { bytes: 0 };
    return (await native.later({ op: 'maxUploadSize' })) as { bytes: number };
  },
  // a file message's file, downloaded once into the cache under its own name.
  openFile: async ([roomId, messageId], _store, _storage, native): Promise<Result<'openFile'>> => {
    const answer = (await native!.later({ op: 'file', roomId, messageId })) as { path: string; name: string };
    return { message: messageId, name: answer.name, path: answer.path };
  },
  // adds this account's reaction, or takes it back; the chat shows it when the timeline does.
  react: async ([roomId, messageId, key], _store, _storage, native): Promise<Result<'react'>> => {
    await native!.later({ op: 'react', roomId, messageId, key });
    return { ok: true };
  },
  // a held message's actions. an edit changes your own text message for everyone; a delete
  // deletes a message for everyone; a forward sends a copy to each chosen chat. Each shows in the
  // chats when their timelines do.
  editMessage: async ([roomId, messageId, text], _store, _storage, native): Promise<Result<'editMessage'>> => {
    await native!.later({ op: 'edit', roomId, messageId, text });
    return { ok: true };
  },
  withdrawEdit: async ([roomId, messageId], _store, _storage, native): Promise<Result<'withdrawEdit'>> => {
    await native!.later({ op: 'withdrawEdit', roomId, messageId });
    return { ok: true };
  },
  deleteMessage: async ([roomId, messageId], _store, _storage, native): Promise<Result<'deleteMessage'>> => {
    await native!.later({ op: 'deleteMessage', roomId, messageId });
    return { ok: true };
  },
  forwardMessage: async ([roomId, messageId, to, routes], _store, _storage, native): Promise<Result<'forwardMessage'>> => {
    const answer = (await native!.later({ op: 'forward', roomId, messageId, to, ...(routes ? { routes } : {}) })) as { ok: boolean; failed: string[] };
    return { ok: answer.ok, failed: answer.failed };
  },
  // Settings' Encryption: the account's recovery (on, off, key: this iPhone needs the recovery
  // key), and the key entered to read older encrypted messages.
  loadRecovery: async ([userId], _store, _storage, native): Promise<Result<'loadRecovery'>> => {
    if (userId === '' || !native?.available) return { owner: userId, status: '' };
    const answer = (await native.later({ op: 'recovery' })) as { status: string };
    return { owner: userId, status: answer.status };
  },
  recover: async ([key], _store, _storage, native): Promise<Result<'recover'>> =>
    (await native!.later({ op: 'recover', key })) as { ok: boolean; problem: string },
  // voice messages' transcripts, kept in a file on this iPhone, by account and by the sound file's
  // name, newest first, at most 500 (transcribe-members.contract).
  loadTranscripts: async ([userId], _store, storage): Promise<Result<'loadTranscripts'>> =>
    userId === '' ? [] : ((await readTranscripts(storage))[userId] ?? []),
  saveTranscript: async ([userId, key, text, problem], _store, storage): Promise<Result<'saveTranscript'>> => {
    const all = await readTranscripts(storage);
    const mine = [{ key, text, problem }, ...(all[userId] ?? []).filter((t) => t.key !== key)].slice(0, 500);
    all[userId] = mine;
    await storage.fs.writeFile(TRANSCRIPTS, new TextEncoder().encode(JSON.stringify(all)));
    return mine;
  },
  // a held photo's Copy: its original (downloaded once), as a PNG on the clipboard, which takes
  // PNG only; a large photo is made smaller to fit the clipboard's 2 MB.
  copyPhoto: async ([roomId, messageId], _store, storage, native): Promise<Result<'copyPhoto'>> => {
    const photo = (await native!.later({ op: 'photo', roomId, messageId })) as { path: string };
    await storage.fs.mkdir('app:/tmp/copy').catch((e: { code?: string }) => { if (e?.code !== 'EEXIST') throw e; });
    const png = await storage.fs.compressImage(photo.path, 'app:/tmp/copy/photo.png', { maxDimension: 2048, maxBytes: 2_000_000, type: 'image/png' });
    await write([new ClipboardItem({ 'image/png': png.path })]);
    return { ok: true };
  },
  // trending GIFs before any word, else KLIPY's search, in KLIPY's order; nothing while the sheet is
  // closed. KLIPY's answer may hold other kinds (ads, when they are on): only GIFs show.
  loadGifs: async ([open, query]): Promise<Result<'loadGifs'>> => {
    if (!open) return { query, failed: false, items: [] };
    if (KLIPY_KEY === '') return { query, failed: true, items: [] };
    const words = query.trim();
    const url = words === ''
      ? `${KLIPY}/${KLIPY_KEY}/gifs/trending?page=1&per_page=${GIFS_PER_PAGE}`
      : `${KLIPY}/${KLIPY_KEY}/gifs/search?page=1&per_page=${GIFS_PER_PAGE}&q=${encodeURIComponent(words)}`;
    const response = await fetch(url).catch(() => null);
    if (response === null || !response.ok) return { query, failed: true, items: [] };
    const answer = (await response.json()) as { data?: { data?: KlipyItem[] } };
    const items = (answer.data?.data ?? []).filter((g) => g.type === 'gif');
    return {
      query, failed: false,
      items: items.flatMap((g) => {
        const preview = g.file.sm?.webp ?? g.file.sm?.gif ?? g.file.md?.webp;
        const sizes = (['hd', 'md', 'sm', 'xs'] as const).flatMap((s) => (g.file[s]?.gif ? [g.file[s]!.gif!] : []));
        const file = sizes.find((f) => f.size > 0 && f.size <= GIF_SEND_BYTES) ?? sizes.at(-1);
        return preview && file ? [{ id: g.slug, file, title: g.title ?? '', preview: preview.url, width: preview.width, height: preview.height }] : [];
      }),
    };
  },
  // a tapped GIF: KLIPY's largest under GIF_SEND_BYTES, downloaded to a file for the composer's
  // tray (caption, remove, add more). Send posts it through sendMedia; KLIPY is told then.
  stageGif: async ([slug, file], _store, storage): Promise<Result<'stageGif'>> => {
    const name = `${slug}.gif`;
    await storage.fs.mkdir('app:/tmp/gifs').catch((e: { code?: string }) => { if (e?.code !== 'EEXIST') throw e; });
    const path = `app:/tmp/gifs/${name}`;
    const response = await fetch(file.url, { exactBodyTo: path });
    if (!response.ok) throw new Error(`KLIPY answered ${response.status} for ${slug}`);
    return { path, name, type: 'image/gif', size: file.size, width: file.width, height: file.height };
  },
  // a photo's or file's original, downloaded once into the cache under its own name, to share.
  fetchMedia: async ([roomId, messageId], _store, _storage, native): Promise<Result<'fetchMedia'>> => {
    const answer = (await native!.later({ op: 'media', roomId, messageId })) as { path: string; name: string };
    return { message: messageId, name: answer.name, path: answer.path };
  },
  // the emojis the account reacts with most, for the reaction sheet's "Frequently used".
  loadFrequentEmojis: async ([userId], _store, _storage, native): Promise<Result<'loadFrequentEmojis'>> => {
    if (userId === '' || !native?.available) return { emojis: [] };
    return (await native.later({ op: 'emojis' })) as { emojis: string[] };
  },
  resetFrequentEmojis: async (_args, _store, _storage, native): Promise<Result<'resetFrequentEmojis'>> => {
    await native!.later({ op: 'resetEmojis' });
    return { ok: true };
  },
  // the reaction sheet's grid (emoji-rows.ts), while the sheet can open: empty otherwise.
  loadEmojiRows: async ([query, columns, frequent, wanted]): Promise<Result<'loadEmojiRows'>> =>
    (wanted ? emojiRows(query, columns, frequent) : []),
  retryMessage: async ([roomId, messageId], _store, _storage, native): Promise<Result<'retryMessage'>> => {
    await native!.later({ op: 'retry', roomId, messageId });
    return { ok: true };
  },
  discardMessage: async ([roomId, messageId], _store, _storage, native): Promise<Result<'discardMessage'>> => {
    await native!.later({ op: 'discard', roomId, messageId });
    return { ok: true };
  },
  // Settings' account: its name and picture (the picture once it is downloaded, "" until then).
  loadProfile: async ([userId], _store, _storage, native): Promise<Result<'loadProfile'>> => {
    if (userId === '' || !native?.available) return { userId, name: '', avatar: '', initials: '', version: '' };
    native.watch('profile');
    const p = (await native.later({ op: 'profile' })) as { userId: string; name: string; avatar: string; version: string };
    return { userId: p.userId, name: p.name, avatar: p.avatar, initials: initials(p.name), version: p.version };
  },
  signOut: async (_args, _store, storage, native): Promise<Result<'signOut'>> => {
    const result = (await native!.later({ op: 'signOut' })) as { webPushCleanupPending?: boolean } | undefined;
    useStore('');
    await clearUnsent(storage).catch(() => {});
    // a reminder's notification says a chat's name and last message: none may come after the account left.
    await syncReminders(new Map(), storage).catch((e) => console.log(`reminders: ${e}`));
    return { ok: true, webPushCleanupPending: result?.webPushCleanupPending === true };
  },
};
export const answer: Answer = (source, args, store, storage, native) =>
  sources[source](args, store, storage, native);

export const overlay: Overlay = (source, args, answer, writes): ReturnType<Overlay> => {
  if (source !== 'loadMessages' || !writes.length) return undefined;
  const [roomId, isDirect, roomName, utcOffset, network, , chatKind = ''] = args as Parameters<Sources['loadMessages']>[0];
  const thread = answer as Result<'loadMessages'>;
  if (thread.atEnd === false) return undefined;
  const latestSend = writes.reduce((latest, write) =>
    write.source === 'sendMessage' ? Math.max(latest, write.args[5]) : latest, thread.expiredSendThrough);
  const observedIds = new Set(writes.flatMap(w => w.source === 'sendMessage' && w.args[0] === roomId ? [w.args[3]] : []));
  for (const [key, projection] of textProjections) {
    if (latestSend - projection.observedAt > 60_000) textProjections.delete(key);
    else if (projection.room === roomId) {
      observedIds.add(projection.presentationId);
      if (projection.replacement) observedIds.add(projection.replacement);
    }
  }
  let messages = thread.messages;
  for (const write of writes) {
    if (write.source !== 'sendMessage' && write.source !== 'sendVoice') continue;
    const [room, content, replyTo, presentationId, sender, time] = write.args;
    if (room !== roomId) continue;
    const key = `${room}/${presentationId}`;
    if (messages.some(m => m.presentationId === presentationId)) {
      textProjections.get(key)?.before.clear();
      continue;
    }
    const quote = replyTo ? messages.find(m => m.event === replyTo) ?? messages.find(m => m.id === replyTo || m.presentationId === replyTo) : undefined;
    if (write.source === 'sendMessage' && !write.answered && !thread.cached && presentationId) {
      if (!textProjections.has(key)) {
        const tail = thread.messages.at(-1);
        textProjections.set(key, {
          room, presentationId, observedAt: time, before: new Set(thread.messages.filter(m => m.isOwn).map(m => m.presentationId)),
          tail: tail && { presentationId: tail.presentationId, time: tail.time },
        });
      }
      observedIds.add(presentationId);
    }
    if (write.answered) {
      if (!write.reply?.ok) {
        if (write.source === 'sendMessage') textProjections.delete(key);
        continue;
      }
      if (write.source === 'sendMessage' && write.reply.id !== presentationId) {
        const projection = textProjections.get(key);
        if (!presentationId || write.reply.id || !projection || projection.replacement || !(write.reply.echoUntil > thread.expiredSendThrough)) continue;
        const parent = quote?.event || (replyTo.startsWith('$') ? replyTo : '');
        const anchor = thread.messages.findIndex(m => m.presentationId === projection.tail?.presentationId);
        const replacement = thread.messages.find((m, index) =>
          index > anchor && (anchor >= 0 || !projection.tail || m.time >= projection.tail.time) &&
          m.isOwn && m.sender === sender && !m.isDeleted && !m.isAudio && !m.isVideo && !m.isImage && !m.isFile && !m.isSticker &&
          m.body === content && m.replyEvent === parent && !projection.before.has(m.presentationId) && !observedIds.has(m.presentationId));
        if (replacement) {
          projection.replacement = replacement.presentationId;
          projection.observedAt = latestSend;
          observedIds.add(replacement.presentationId);
          continue;
        }
      }
      write.keep();
    }
    const quoteBody = quote && quoteLine(quote);
    const raw: MessagesAnswer['messages'][number] = {
      id: presentationId, presentationId, event: '', sender, senderName: 'You', senderPicture: '',
      body: typeof content === 'string' ? content : '', time, isOwn: true, state: 'sending', isImage: false, image: '', imageWidth: 0, imageHeight: 0,
      waitingForKey: false, isEdited: false, isDeleted: false, isEditable: false,
      reply: quote ? { senderName: quote.senderName, body: quoteBody, isOwn: quote.isOwn, event: quote.event || quote.presentationId || quote.id }
        : replyTo.startsWith('$') ? { event: replyTo } : {},
      file: {}, progress: -1, reactions: [], isSticker: false, video: {}, poster: '', readers: [],
      audio: typeof content === 'string' ? {} : { isVoice: true, duration: content.duration, waveform: content.waveform },
    };
    const outgoing = threadOf({ ...thread, messages: [raw] }, roomId, isDirect, roomName, utcOffset, network, false, false, chatKind).messages[0];
    const previous = messages.at(-1);
    const sameGroup = previous && sameMessageGroup(previous.time, time, utcOffset);
    outgoing.startsGroup = !sameGroup;
    messages = messages.map((m, i) => i === messages.length - 1
      ? { ...m, ...(m.ticks ? {} : { status: '', statusTime: 0 }), readBreak: !thread.group && m.ticks === 3 && !!sameGroup,
          endsRun: (!thread.group && !!raw.reply.event) || (!thread.group && m.ticks === 3) || !(sameGroup && m.sender === sender) } : m);
    messages = [...messages, outgoing];
  }
  return messages === thread.messages ? undefined : { ...thread, messages: focusReceipts(withReplyThreads(messages), thread.group) };
};
