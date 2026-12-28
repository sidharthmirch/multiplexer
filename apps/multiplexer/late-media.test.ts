import { afterAll, beforeAll, expect, test } from 'bun:test';
import { copyFileSync, existsSync, mkdirSync, mkdtempSync, readdirSync, readFileSync, rmSync, symlinkSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join, resolve } from 'node:path';

// drives the real camera and gif members in a small app on exact's web runtime (headless chrome). a photo
// or gif is held until `land`, which also says how many were still on their way, so nothing rides on a delay.
const app = `
use Attachment from "./attach.contract"

shape Landed
  held: number

routes nav
  home "/"
    room "/room/:id"
      gifs "/room/:id/gifs"
      camera "/room/:id/camera"

component Multiplexer
  members "./gif-members.contract"
  members "./camera-members.contract"
  state openRoom = "a"
  state panel = false
  state joined = 0
  mutation landed as shape Landed
  action enter(room: string)
    openRoom = room
    nav = push(nav, path("room", room))
  action leave
    nav = back(nav)
  action land
    send landed = landOne()
  action attachPhotos(picked: Attachment[])
    joined = joined + picked.length
  view
    column
      button press=enter("a") testId="a"
        text "a"
      button press=enter("b") testId="b"
        text "b"
      button press=openGifs testId="gifs"
        text "gifs"
      button press=pickGif("x") testId="pick"
        text "pick"
      button press=openCamera testId="camera"
        text "camera"
      button press=shootPhoto testId="shoot"
        text "shoot"
      button press=leave testId="leave"
        text "leave"
      button press=land testId="land"
        text "land"
      text top(nav).name testId="screen"
      text top(nav).params.id testId="room"
      text \`\${joined}\` testId="joined"
      match landed
        case some(l)
          text \`\${l.held}\` testId="held"
        case none
          text "" testId="held"
`;
const data = `
export const grants = 'device.camera purpose.camera';
const sized = { size: 1, width: 1, height: 1 };
const held: (() => void)[] = [];
export const answer = (source: string): any => {
  if (source === 'stageGif' || source === 'takePhoto') {
    const media = source === 'stageGif' ? { path: 'app:/tmp/gifs/x.gif', name: 'x.gif', type: 'image/gif', ...sized }
      : { path: 'app:/tmp/camera/1.jpg', type: 'image/jpeg', ...sized };
    return new Promise(done => held.push(() => done(media)));
  }
  if (source === 'landOne') {
    const count = held.length;
    held.shift()?.();
    return Promise.resolve({ held: count });
  }
  return Promise.resolve({ query: '', failed: false, items: [] });
};
`;

const exact = resolve(import.meta.dir, process.env.EXACT2 ?? '../../../exact/expo-exact');
let dir: string;

beforeAll(() => {
  dir = mkdtempSync(join(tmpdir(), 'mux-late-media-'));
  for (const file of readdirSync(import.meta.dir)) {
    if (file.endsWith('.contract') && !file.endsWith('.test.contract') && file !== 'app.contract') {
      copyFileSync(join(import.meta.dir, file), join(dir, file));
    }
  }
  // the camera's own module answers a photo at once, so here the app's data answers it instead.
  const camera = join(dir, 'camera-members.contract');
  const source = readFileSync(camera, 'utf8');
  const own = source.replace(/^use takePhoto, Photo from "@exact\/camera"$/m,
    'shape Photo\n  path: string\n  type: string\n  size: number\n  width: number\n  height: number')
    .replace(/takePhoto\(track=cameraTrack, .*\)$/m, 'takePhoto(cameraTrack)');
  if (own.includes('@exact/camera') || !own.includes('takePhoto(cameraTrack)')) {
    throw new Error('camera-members.contract no longer takes a photo as this test replaces it');
  }
  writeFileSync(camera, own);
  mkdirSync(join(dir, 'node_modules/@exact'), { recursive: true });
  symlinkSync(join(exact, 'packages/media-capture'), join(dir, 'node_modules/@exact/media-capture'));
  writeFileSync(join(dir, 'package.json'), JSON.stringify({ private: true, dependencies: { '@exact/media-capture': '*' } }));
  writeFileSync(join(dir, 'app.json'), JSON.stringify({ name: 'late-media', app: { id: 'test.late-media', name: 'late-media' } }));
  writeFileSync(join(dir, 'app.contract'), app);
  writeFileSync(join(dir, 'app.ts'), data);
  writeFileSync(join(dir, 'run.mjs'), `import { run } from ${JSON.stringify(join(exact, 'scripts/app-cli.mjs'))};
process.exit(await run({ dir: import.meta.dir, name: 'late-media', exact2: ${JSON.stringify(exact)},
  args: ['agent', 'web', '--permission', 'camera=granted', '--storage', 'late-media', ...process.argv.slice(2)] }));`);
});
afterAll(() => rmSync(dir, { recursive: true, force: true }));

test.each([
  ['gif', 'gifs', ['tap gifs'], 'tap pick'],
  ['photo', 'camera', ['tap camera'], 'tap shoot'],
])('a %s joins only the screen that asked for it', (_, sheet, open, ask) => {
  const steps: string[] = [];
  const expected: string[] = [];
  // the one held request lands; then the screen, its room and how many photos have joined.
  const land = (screen: string, room: string, joined: number) => {
    steps.push('tap land', 'clock data', 'clock settle', 'tree held', 'tree screen', 'tree room', 'tree joined');
    expected.push('held 1', `screen ${screen}`, `room ${room}`, `joined ${joined}`);
  };
  steps.push('tap a', ...open, ask);
  land('room', 'a', 1);
  // closed, then closed and opened again: the old request is still on its way through both.
  steps.push(...open, ask, 'tap leave');
  land('room', 'a', 1);
  steps.push(...open, ask, 'tap leave', ...open);
  land(sheet, 'a', 1);
  // asked in room a, landing on room b's own sheet.
  steps.push(ask, 'tap leave', 'tap leave', 'tap b', ...open);
  land(sheet, 'b', 1);
  // room b's own request still joins.
  steps.push(ask);
  land('room', 'b', 2);

  // CHROME, else the installed chrome, else exact's own pinned chromium.
  const chrome = '/Applications/Google Chrome.app/Contents/MacOS/Google Chrome';
  const result = Bun.spawnSync([process.execPath, 'run.mjs', ...steps], { cwd: dir,
    env: { ...process.env, CHROME: process.env.CHROME ?? (existsSync(chrome) ? chrome : undefined) } });
  const output = result.stdout.toString() + result.stderr.toString();
  expect(result.exitCode, output).toBe(0);
  const seen = [...output.matchAll(/\[(held|screen|room|joined)\] "([^"]*)"/g)].map(m => `${m[1]} ${m[2]}`);
  expect(seen, output).toEqual(expected);
}, 120_000);
