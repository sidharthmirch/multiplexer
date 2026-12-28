import { afterAll, beforeAll, expect, test } from 'bun:test';
import { copyFileSync, existsSync, mkdirSync, mkdtempSync, readdirSync, rmSync, symlinkSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join, resolve } from 'node:path';

// drives the real camera and gif members in a small app on exact's web runtime (headless chrome with the
// agent's camera). a gif takes a second to download, and `snap` leaves the camera with the shutter's press.
const app = `
use Attachment from "./attach.contract"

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
  action enter
    nav = push(nav, path("room", openRoom))
  action leave
    nav = back(nav)
  action snap
    shootPhoto()
    leave()
  action attachPhotos(picked: Attachment[])
    joined = joined + picked.length
  view
    column
      button press=enter testId="enter"
        text "enter"
      button press=openGifs testId="gifs"
        text "gifs"
      button press=pickGif("x") testId="pick"
        text "pick"
      button press=openCamera testId="camera"
        text "camera"
      button press=shootPhoto testId="shoot"
        text "shoot"
      button press=snap testId="snap"
        text "snap"
      button press=leave testId="leave"
        text "leave"
      exact-camera srcObject=cameraTrack width=100 height=100
      text top(nav).name testId="screen"
      text \`\${joined}\` testId="joined"
`;
const data = `
export const grants = ['device.camera purpose.camera', 'fs.write app:/tmp/camera'].join('\\n');
const gif = { path: 'app:/tmp/gifs/x.gif', name: 'x.gif', type: 'image/gif', size: 1, width: 1, height: 1 };
export const answer = (source: string): any => source === 'stageGif'
  ? new Promise(done => setTimeout(done, 1000, gif))
  : Promise.resolve({ query: '', failed: false, items: [] });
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
  mkdirSync(join(dir, 'node_modules/@exact'), { recursive: true });
  for (const name of ['camera', 'media-capture']) symlinkSync(join(exact, 'packages', name), join(dir, 'node_modules/@exact', name));
  writeFileSync(join(dir, 'package.json'), JSON.stringify({ private: true,
    dependencies: { '@exact/camera': '*', '@exact/media-capture': '*' } }));
  writeFileSync(join(dir, 'app.json'), JSON.stringify({ name: 'late-media', app: { id: 'test.late-media', name: 'late-media' } }));
  writeFileSync(join(dir, 'app.contract'), app);
  writeFileSync(join(dir, 'app.ts'), data);
  writeFileSync(join(dir, 'run.mjs'), `import { run } from ${JSON.stringify(join(exact, 'scripts/app-cli.mjs'))};
process.exit(await run({ dir: import.meta.dir, name: 'late-media', exact2: ${JSON.stringify(exact)},
  args: ['agent', 'web', '--permission', 'camera=granted', '--storage', 'late-media', ...process.argv.slice(2)] }));`);
});
afterAll(() => rmSync(dir, { recursive: true, force: true }));

const land = ['clock data', 'clock settle'];
const gif = ['tap gifs', 'tap pick'];
const camera = ['tap camera', ...land];
test.each([
  ['a gif joins and closes its sheet', [...gif, ...land], 'room', 1],
  ['a gif for a closed sheet is dropped', [...gif, 'tap leave', ...land], 'room', 0],
  ['a gif for an earlier sheet is dropped', [...gif, 'tap leave', 'tap gifs', ...land], 'gifs', 0],
  ['a photo joins and closes the camera', [...camera, 'tap shoot', ...land], 'room', 1],
  ['a photo after the camera closed is dropped', [...camera, 'tap snap', ...land], 'room', 0],
  ['a photo from an earlier camera is dropped', [...camera, 'tap snap', 'tap camera', ...land], 'camera', 0],
])('%s', (_, steps, screen, joined) => {
  // CHROME, else the installed chrome, else exact's own pinned chromium.
  const chrome = '/Applications/Google Chrome.app/Contents/MacOS/Google Chrome';
  const result = Bun.spawnSync([process.execPath, 'run.mjs', 'tap enter', ...steps, 'tree screen', 'tree joined'], { cwd: dir,
    env: { ...process.env, CHROME: process.env.CHROME ?? (existsSync(chrome) ? chrome : undefined) } });
  const output = result.stdout.toString() + result.stderr.toString();
  expect(output).toContain(`[screen] "${screen}"`);
  expect(output).toContain(`[joined] "${joined}"`);
}, 120_000);
