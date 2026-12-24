import { test } from 'bun:test';
import { mkdtempSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join, resolve } from 'node:path';

// kept between runs: a new cache per run compiles the system modules again.
const moduleCache = join(tmpdir(), 'mux-swift-module-cache');

test('blank chat names fall back to a bridge phone number or the room ID', () => {
  const core = resolve(import.meta.dir, '../matrix-core/Sources/MatrixCore');
  const directory = mkdtempSync(join(tmpdir(), 'mux-blank-chat-name-'));
  try {
    const fixture = join(directory, 'main.swift');
    writeFileSync(fixture, String.raw`
let room = "!chat:example.org"
let whatsapp = "@whatsapp_14155550101:example.org"
let signal = "@signal_442079460123:example.org"
let alias = "#whatsapp_14155550102:example.org"

func title(_ name: String?, counterpart: String = "", alias: String? = nil, oneToOne: Bool = true) -> String {
    RoomName.display(name, roomId: room, oneToOne: oneToOne, counterpart: counterpart, canonicalAlias: alias)
}

let blanks: [String?] = [nil, "", " \t\n", "\u{00A0}\u{FEFF}", "\u{2800}", "\u{034F}\u{FE0F}",
    "\u{061C}\u{200B}\u{200C}\u{200D}\u{200E}\u{200F}\u{202E}\u{2060}\u{2065}\u{2066}\u{2069}\u{206F}"]
for name in blanks {
    precondition(title(name, counterpart: whatsapp, alias: alias) == "+14155550101", "use the counterpart first")
    precondition(title(name, alias: alias) == "+14155550102", "use the bridge alias when available")
    precondition(title(name) == room, "use the room ID when no number is known")
}

for name in ["  Alice  ", "\u{200F}${'العَرَبِيَّة'}\u{200C}", "${'友だち'}", "${'👩🏽‍💻'}", "${'✈️'}", "Cafe\u{0301}"] {
    precondition(title(name, counterpart: whatsapp).utf8.elementsEqual(name.utf8), "preserve the original name bytes")
}
precondition(title(nil, counterpart: signal) == "+442079460123")
precondition(title(nil, counterpart: whatsapp, alias: alias, oneToOne: false) == room)
precondition(title(nil, counterpart: "@whatsapp_lid-14155550101:example.org", alias: alias) == "+14155550102")
for identifier in ["@whatsapp_lid-14155550101:example.org", "@whatsapp_14155550101", "@signal_123:example.org",
                   "@whatsapp_1234567890123456:example.org", "@whatsapp_${'١٤١٥٥٥٥٠١٠١'}:example.org",
                   "@signal_123e4567-e89b-12d3-a456-426614174000:example.org", "@14155550101:example.org"] {
    precondition(title(nil, counterpart: identifier) == room, "ignore non-phone member IDs")
}
precondition(title(nil, alias: "#14155550102:example.org") == room, "ignore unqualified numeric aliases")
`);
    const binary = join(directory, 'regression');
    const compile = Bun.spawnSync(['swiftc', '-module-cache-path', moduleCache,
      join(core, 'RoomName.swift'), join(core, 'PhoneNumber.swift'), fixture, '-o', binary]);
    if (compile.exitCode !== 0) throw new Error(compile.stderr.toString());
    const run = Bun.spawnSync([binary], { cwd: directory });
    if (run.exitCode !== 0) throw new Error(run.stderr.toString().split('\n')[0]);
  } finally {
    rmSync(directory, { recursive: true, force: true });
  }
}, 60_000);
