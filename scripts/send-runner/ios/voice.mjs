// Run with the existing Exact synthetic recorder in a disposable test session.
import { mkdtemp, writeFile, unlink, rmdir } from "node:fs/promises";
import { pathToFileURL } from "node:url";
import { resolve } from "node:path";
import { randomUUID } from "node:crypto";

const { runTests } = await import(pathToFileURL(resolve(process.env.EXACT2, "scripts/agent-test.mjs")));
const app = resolve(process.argv[2]);
const dir = await mkdtemp("/tmp/mx-voice-");
const file = dir + "/voice.test.contract";
const script = `test "One voice message with a live waveform"
  prefer prefers-reduced-motion reduce
  tap "open-login"
  clock settle
  type "server" "http://127.0.0.1:18768"
  type "user" "test1"
  type "password" "${randomUUID()}"
  tap "sign-in"
  clock data
  clock settle
  expect tree has "room-list"
  tap "room-!inda1004:mux-upgrade.test"
  clock data
  clock settle
  tap "voice-record"
  clock data
  expect tree has "voice-stop"
  clock until state recording == "recording" within 10000
  clock +2400
  expect tree has "voice-level"
  clock data
  tap "voice-stop"
  clock data
  clock settle
  expect tree has "voice-draft"
  tap "voice-send"
  clock data
  clock settle
  clock until state recording == "idle" within 10000
  expect tree missing "voice-draft"
  tap "back"
  clock settle
  tap "title-button"
  clock settle
  tap "menu-settings"
  clock data
  clock settle
  tap "sign-out"
  clock settle
  tap "sign-out-confirm"
  clock data
  clock settle
  expect tree has "open-login"
`;
await writeFile(file, script, {mode: 0o600});
try {
  let granted = false;
  const result = await runTests({
    host: "ios", app, file, storage: "fast-voice-" + randomUUID(),
    atStep: async (session, step) => {
      if (!granted && step.op === "tap") {
        const answer = await session.prefer({ "permission.microphone": "granted" });
        if (answer?.error) throw new Error("Synthetic recorder permission unavailable");
        granted = true;
      }
    },
  });
  if (result.passed !== 1 || result.failed) throw new Error("Voice UI test failed");
} finally {
  await unlink(file);
  await rmdir(dir);
}
