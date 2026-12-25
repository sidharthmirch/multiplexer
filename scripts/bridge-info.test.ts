import { expect, test } from 'bun:test';
import { mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';

const core = join(import.meta.dir, '../matrix-core/Sources/MatrixCore');
const read = (name: string) => readFileSync(join(core, `${name}.swift`), 'utf8');
function slice(name: string, from: string, to: string) {
  const source = read(name);
  const start = source.indexOf(from);
  const end = source.indexOf(to, start);
  if (start < 0 || end < 0) throw new Error(`Missing Swift slice of ${name} from ${from} to ${to}`);
  return source.slice(start, end);
}

// the inbox's own ask and its one-room read, against the server in argument 1. It prints what is
// kept of each room of its first input line once every room is known, or, with "stop", once a second
// line came and stop() returned.
const main = `
public struct RoomSummary {}
final class MatrixAccount: @unchecked Sendable {
    let roomKinds = RoomKinds(file: nil), session: SavedSession
    init(_ session: SavedSession) { self.session = session }
    func savedSession() throws -> SavedSession { session }
    func ask(_ ids: [String], done: @escaping @Sendable () -> Void) {
        roomKinds.ask(ids, receivers: Set(ids), limits: Set(ids),
                      ${slice('MatrixAccount', 'fetchAll: { [weak self] ids in', '// An opening can share')}
                      done: done)
    }
${slice('RoomKinds', '    /// The room\'s bridge and features', '\n}\n')}
}
struct Known: Codable { var kind: BridgedKind?, receiver: String?, limits: RoomLimits? }

@main struct Check {
    static func main() async throws {
        let arguments = CommandLine.arguments
        let account = MatrixAccount(SavedSession(userId: "@me:x", deviceId: "D", homeserverUrl: arguments[1], accessToken: arguments[3], nativeSlidingSync: true))
        let ids = try JSONDecoder().decode([String].self, from: Data(readLine()!.utf8))
        account.ask(ids) {}
        if arguments[2] == "stop" {
            _ = readLine()
        } else {
            while ids.contains(where: { account.roomKinds.kind($0) == nil }) { try await Task.sleep(nanoseconds: 5_000_000) }
        }
        await account.roomKinds.stop()
        let kinds = account.roomKinds
        let known = Dictionary(uniqueKeysWithValues: ids.map { ($0, Known(kind: kinds.kind($0), receiver: kinds.receiver($0), limits: kinds.limits($0))) })
        FileHandle.standardOutput.write(try JSONEncoder().encode(known))
    }
}
`;

const rooms = Array.from({ length: 230 }, (_, i) => `!room${i}:x`);
// what the bridge wrote in each room: nothing, one event with its own key, or several.
function state(room: string) {
  const i = rooms.indexOf(room);
  const member = { type: 'm.room.member', state_key: '@a:x', content: { membership: 'join' } };
  if (i % 4 === 0) return [member];
  const bridge = (key: string, content: object) => ({ type: i % 4 === 1 ? 'uk.half-shot.bridge' : 'm.bridge', state_key: key, content });
  return [
    member,
    bridge(`whatsapp/${i}`, i % 4 === 3 ? {} : { 'com.beeper.room_type': 'dm' }),
    bridge(`whatsapp/${i}/second`, { channel: { 'fi.mau.receiver': `1555${i}` } }),
    { type: 'com.beeper.room_features', state_key: 'whatsapp', content: { edit_max_age: i } },
  ];
}
// a group's receiver is not kept.
function expected() {
  return Object.fromEntries(rooms.map((room, i) => [room, i % 4 === 0
    ? { kind: 'unknown', receiver: '', limits: {} }
    : { kind: i % 4 === 3 ? 'group' : 'direct', limits: { edit: i }, ...(i % 4 === 3 ? {} : { receiver: `1555${i}` }) }]));
}

type Sync = (body: any, request: Request) => Response | Promise<Response>;
const answer: Sync = body => Response.json({ pos: '1', rooms: Object.fromEntries(Object.entries<any>(body.room_subscriptions).map(([room, wanted]) => {
  const required = state(room).filter(event => wanted.required_state.some(([type, key]: string[]) => type === event.type && (key === '*' || key === event.state_key)));
  return [room, { initial: true, ...(required.length ? { required_state: required } : {}) }];
})) });

async function run(binary: string, sync: Sync, mode = 'all') {
  const syncs: any[] = [], singles: string[] = [];
  let now = 0, most = 0, stopping = 0;
  const server = Bun.serve({ port: 0, hostname: '127.0.0.1', idleTimeout: 60, async fetch(request) {
    expect(request.headers.get('authorization')).toBe('Bearer token');
    const url = new URL(request.url);
    if (request.method === 'GET') {
      const room = decodeURIComponent(url.pathname.split('/')[5]!);
      expect(url.pathname.endsWith('/state')).toBe(true);
      singles.push(room);
      return Response.json(state(room));
    }
    expect(url.pathname + url.search).toBe('/_matrix/client/unstable/org.matrix.simplified_msc3575/sync');
    const body = await request.json();
    syncs.push(body);
    most = Math.max(most, ++now);
    if (mode === 'stop') {
      stopping = performance.now();
      child.stdin.write('stop\n');
      child.stdin.flush();
    }
    try { return await sync(body, request); } finally { now--; }
  } });
  const child = Bun.spawn([binary, `http://127.0.0.1:${server.port}`, mode, 'token'], { stdin: 'pipe', stderr: 'pipe', timeout: 30_000 });
  try {
    child.stdin.write(JSON.stringify(rooms) + '\n');
    child.stdin.flush();
    const [out, error] = await Promise.all([new Response(child.stdout).text(), new Response(child.stderr).text()]);
    expect(await child.exited, error).toBe(0);
    return { syncs, singles, most, stopSeconds: (performance.now() - stopping) / 1000, known: JSON.parse(out) };
  } finally {
    await server.stop(true);
  }
}

test('the inbox reads its chats\' bridge state by the page, and one chat at a time where it cannot', async () => {
  const dir = mkdtempSync(join(tmpdir(), 'mux-bridge-info-'));
  try {
    const fixture = join(dir, 'Fixture.swift'), slow = join(dir, 'BridgeInfo.swift'), binary = join(dir, 'check');
    writeFileSync(fixture, read('RoomKinds').split('extension MatrixAccount')[0] + main);
    // the same request with a limit a test can wait for; a stop keeps the real one.
    writeFileSync(slow, read('BridgeInfo').replace('timeout: TimeInterval = 15', 'timeout: TimeInterval = CommandLine.arguments[2] == "stop" ? 15 : 2'));
    const build = Bun.spawn(['swiftc', '-swift-version', '5', '-parse-as-library', fixture, slow, join(core, 'SavedSession.swift'), '-o', binary], { stderr: 'pipe' });
    expect(await build.exited, await new Response(build.stderr).text()).toBe(0);

    const [paged, partly, missing, broken, lost, hanging, stopped] = await Promise.all([
      run(binary, answer),
      // a room the answer leaves out is read alone.
      run(binary, async body => {
        const { rooms: found } = await (await answer(body, null!)).json();
        delete found[rooms[7]!];
        return Response.json({ rooms: found });
      }),
      run(binary, () => Response.json({ errcode: 'M_UNRECOGNIZED' }, { status: 404 })),
      run(binary, () => new Response('<html>', { status: 200 })),
      // the second page fails: what the first one brought is kept.
      run(binary, (body, request) => rooms[0]! in body.room_subscriptions ? answer(body, request) : new Response('', { status: 500 })),
      run(binary, () => new Promise(() => {})),
      run(binary, () => new Promise(() => {}), 'stop'),
    ]);

    for (const read of [paged, partly, missing, broken, lost, hanging]) expect(read.known).toEqual(expected());
    // each page is one request at a time, on a connection that is not the sdk's, for this state only.
    expect(paged.syncs.map(body => Object.keys(body.room_subscriptions).toSorted()))
      .toEqual([rooms.slice(0, 100), rooms.slice(100, 200), rooms.slice(200)].map(page => page.toSorted()));
    expect(paged.most).toBe(1);
    expect(paged.singles).toEqual([]);
    for (const body of paged.syncs) {
      expect(Object.keys(body).sort()).toEqual(['conn_id', 'room_subscriptions']);
      expect(body.conn_id).toBe('mux-bridge-info');
      expect(body.room_subscriptions[Object.keys(body.room_subscriptions)[0]!]).toEqual({
        timeline_limit: 0, required_state: [['m.bridge', '*'], ['uk.half-shot.bridge', '*'], ['com.beeper.room_features', '*']],
      });
    }
    expect(partly.singles).toEqual([rooms[7]!]);
    // one failure is enough: the rooms left are read alone, each once.
    for (const read of [missing, broken, hanging]) {
      expect(read.syncs.length).toBe(1);
      expect(read.singles.toSorted()).toEqual(rooms.toSorted());
    }
    expect([lost.syncs.length, lost.singles.toSorted()]).toEqual([2, rooms.slice(100).toSorted()]);
    // a sign-out does not wait for the request's own limit, and nothing is asked after it.
    expect(stopped.stopSeconds).toBeLessThan(10);
    expect([stopped.syncs.length, stopped.singles]).toEqual([1, []]);
    expect(Object.values(stopped.known)).toEqual(rooms.map(() => ({})));
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
}, 60_000);
