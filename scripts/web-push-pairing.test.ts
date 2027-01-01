import { expect, test } from 'bun:test';
import { mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join, resolve } from 'node:path';

test.skipIf(process.platform !== 'darwin')('the native pairing parser accepts only canonical setup keys and constructs the HTTP pusher', () => {
  const root = resolve(import.meta.dir, '..');
  const pairing = readFileSync(join(root, 'apps/multiplexer/modules/apple/WebPushPairing.swift'), 'utf8').split('#if os(iOS)')[0];
  const push = readFileSync(join(root, 'matrix-core/Sources/MatrixCore/Push.swift'), 'utf8');
  const pusher = push.slice(push.indexOf('public struct Pusher:'), push.indexOf('extension MatrixAccount {'));
  const directory = mkdtempSync(join(tmpdir(), 'mux-web-push-pairing-'));
  try {
    const script = join(directory, 'main.swift');
    writeFileSync(script, `
${pairing}
${pusher}
let key = String(repeating: "A", count: 43)
let setup = "MUXPUSH1:" + key
precondition(WebPushPairing.pushkey(from: setup) == key)
let shortSetup = "MUXPUSH1:" + String(key.dropLast())
let invalidInputs = ["", " " + setup, setup + "\\n", setup + "=", setup + ":route",
                     "MUXPUSH1:https://example.org", shortSetup, shortSetup + "+",
                     shortSetup + "B", shortSetup + "é"]
for invalid in invalidInputs {
    precondition(WebPushPairing.pushkey(from: invalid) == nil)
}
let p = WebPushPairing.pusher(key)
precondition(p.pushkey == key && p.appId == "uk.mirchandani.mux.web" && p.eventIdOnly)
precondition(p.url == "https://push.mirchandani.uk/_matrix/push/v1/notify")
precondition(p.defaultPayload.isEmpty && p.lang == "en" && p.appDisplayName == "Mux Web" && p.deviceDisplayName == "Home Screen")
`);
    const result = Bun.spawnSync(['swift', script], { stderr: 'pipe' });
    expect(result.stderr.toString()).toBe('');
    expect(result.exitCode).toBe(0);
  } finally {
    rmSync(directory, { recursive: true });
  }
});
