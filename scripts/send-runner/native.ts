// The Rust runner holds the send ticket. This process runs Mux's data module
// with an in-memory Matrix native boundary and no server, account or app storage.
import { mkdtemp, unlink, rmdir } from 'node:fs/promises';
import { resolve } from 'node:path';
const app = await Bun.build({
  entrypoints: [import.meta.dir + '/../../apps/multiplexer/app.ts'],
  target: 'bun',
  env: 'disable',
  plugins: [{
    name: 'unused-device-apis',
    setup(build) {
      build.onResolve({ filter: /^@exact\/(clipboard|notifications)$/ }, ({ path }) => ({ path, namespace: 'fixture' }));
      build.onLoad({ filter: /.*/, namespace: 'fixture' }, () => ({
        loader: 'js',
        contents: `export class ClipboardItem {}
          export const write = null, clearAppBadge = null, closeNotification = null,
            notificationStatus = null, setAppBadge = null, showNotification = null;`,
      }));
    },
  }],
});
if (!app.success) throw new AggregateError(app.logs, 'build Mux data fixture');
const directory = await mkdtemp(resolve('mux-send-fixture-'));
const bundle = resolve(directory, 'app.mjs');
const { answer, overlay } = await (async () => {
  try {
    await Bun.write(bundle, app.outputs[0]);
    return await import(bundle);
  } finally {
    await unlink(bundle);
    await rmdir(directory);
  }
})();
console.log = console.error;

const userId = '@sender:example.test';
const files = new Map<string, Uint8Array>();
const drafts = new Map<string, { text: string; replyTo: string }>();
const rows = new Map<string, unknown[]>();
const sends: { room: string; text: string; presentationId: string; replyTo: string }[] = [];
let echoTimedOut = false;
let refused = false;
let topics: string[] = [];
let now = Date.now();
let expiredSendThrough = 0;

const storage = { fs: {
  mkdir: async () => {},
  readdir: async () => files.has('app:/data/unsent/list.json') ? ['list.json'] : [],
  readFile: async (path: string) => {
    if (!files.has(path)) throw Object.assign(new Error('missing'), { code: 'ENOENT' });
    return files.get(path);
  },
  atomicWriteFile: async (path: string, bytes: Uint8Array) => { files.set(path, bytes); },
} };

const native = {
  available: true,
  watch: (topic: string) => { topics.push(topic); },
  call: ({ op }: Record<string, unknown>) => {
    switch (op) {
      case 'session': return { userId, store: 'fixture' };
      case 'store': return { store: 'fixture' };
      case 'threadShow': return { visit: 1, opening: false };
      case 'threadLoad': return { load: 1, latest: false };
      case 'threadTurn': return { shown: true, newest: true };
      case 'sendOrigin': return { available: false, x: 0, width: 0, height: 0, bottom: 0 };
      default: throw Error(`unexpected native call: ${op}`);
    }
  },
  later: async (request: Record<string, unknown>) => {
    const room = String(request.roomId);
    switch (request.op) {
      case 'readSnapshot': return { text: '' };
      case 'saveSnapshot': return {};
      case 'messages': return { atStart: true, atEnd: true, settling: false, firstUnread: '', expiredSendThrough, messages: rows.get(room) ?? [] };
      case 'draft': return { room, text: '', replyTo: '', replyName: '', replyBody: '', ...drafts.get(room) };
      case 'saveDraft': drafts.set(room, { text: String(request.text), replyTo: String(request.replyTo) }); return {};
      case 'send': {
        if (refused) throw Error('synthetic local send queue refusal');
        const { text, presentationId, replyTo } = request as { text: string; presentationId: string; replyTo: string };
        sends.push({ room, text, presentationId, replyTo });
        return { ok: true, id: echoTimedOut ? '' : presentationId, echoUntil: echoTimedOut ? now + 12_000 : 0 };
      }
      default: throw Error(`unexpected native request: ${request.op}`);
    }
  },
};

for await (const line of console) {
  const { op, source, args, value, writes, room, refuse, timedOut, index, unmatched, elapsed } = JSON.parse(line);
  try {
    topics = [];
    let result;
    if (op === 'answer') {
      refused = refuse;
      echoTimedOut = timedOut;
      result = await answer(source, args, {} as never, storage as never, native);
    } else if (op === 'overlay') {
      const keep: number[] = [];
      result = {
        value: overlay(source, args, value, writes.map((write: { id: number }) => ({
          ...write, keep: () => keep.push(write.id),
        }))) ?? null,
        keep,
      };
    } else if (op === 'echo') {
      const send = sends[index];
      if (!send) throw Error('no accepted send to echo');
      const id = `sdk-local-${index}`;
      const event = `$sdk-event-${index}`;
      const presentationId = unmatched ? `transaction-${index}` : send.presentationId;
      rows.set(send.room, [...(rows.get(send.room) ?? []), {
        id, presentationId, event,
        sender: userId, senderName: 'You', body: send.text, isOwn: true, state: 'sent',
        time: 1767225600000, senderPicture: '', isImage: false, image: '', imageWidth: 0, imageHeight: 0,
        waitingForKey: false, isEdited: false, isDeleted: false, isEditable: false, isSticker: false,
        audio: {}, video: {}, file: {}, reply: { event: send.replyTo }, readers: [], reactions: [], progress: -1, poster: '',
      }]);
      result = { event, presentationId };
    } else if (op === 'clock') {
      now += elapsed;
      result = now;
    } else if (op === 'expiredSendThrough') {
      result = expiredSendThrough = now;
    } else if (op === 'draft') {
      result = drafts.get(room)?.text ?? '';
    } else {
      throw Error(`unexpected fixture operation: ${op}`);
    }
    process.stdout.write(JSON.stringify({ value: result, topics }) + '\n');
  } catch (error) {
    process.stdout.write(JSON.stringify({ error: String(error) }) + '\n');
  }
}
