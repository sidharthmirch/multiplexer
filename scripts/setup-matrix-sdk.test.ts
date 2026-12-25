import { expect, test } from 'bun:test';
import { copyFileSync, mkdirSync, mkdtempSync, readdirSync, readFileSync, rmSync, utimesSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';

const script = join(import.meta.dir, 'setup-matrix-sdk.sh');

// cp -c, which the script clones with, is macOS only.
test.skipIf(process.platform !== 'darwin')('setup drops only the fill folders a killed run left over a day ago', () => {
  const root = mkdtempSync(join(tmpdir(), 'mux-sdk-cache-'));
  try {
    const write = (path: string) => {
      mkdirSync(join(root, path, '..'), { recursive: true });
      writeFileSync(join(root, path), 'kept');
    };
    // a worktree that has the sdk already: nothing is downloaded.
    mkdirSync(join(root, 'scripts'));
    copyFileSync(script, join(root, 'scripts/setup-matrix-sdk.sh'));
    const version = readFileSync(script, 'utf8').match(/^version="(.+)"$/m)![1];
    write(`vendor/matrix-sdk/${version}/unpacked/MatrixSDKFFI.xcframework/ios-arm64/lib.a`);
    write(`vendor/matrix-sdk/${version}/src/Sources/MatrixRustSDK/sdk.swift`);
    write('matrix-core/Sources/MatrixCore/Core.swift');

    const entry = `${version}-checksum`;
    for (const path of ['.fill.oldold/entry/sdk.zip', '.fill.newnew/sdk.zip', `${entry}/.fill.inside/sdk.zip`, '.filler/sdk.zip', '.other/sdk.zip']) write(`cache/${path}`);
    write('cache/.fill.afile1');
    const hours = (count: number) => new Date(Date.now() - count * 3_600_000);
    for (const name of ['.fill.oldold', '.fill.afile1', '.filler', '.other', `${entry}/.fill.inside`, entry]) {
      utimesSync(join(root, 'cache', name), hours(25), hours(25));
    }
    utimesSync(join(root, 'cache/.fill.newnew'), hours(23), hours(23));

    const run = Bun.spawnSync(['bash', join(root, 'scripts/setup-matrix-sdk.sh')], {
      env: { ...process.env, MUX_SDK_CACHE: join(root, 'cache') },
    });
    expect(run.exitCode, run.stderr.toString()).toBe(0);
    expect(readdirSync(join(root, 'cache')).sort()).toEqual(['.fill.afile1', '.fill.newnew', '.filler', entry, '.other'].sort());
    expect(readdirSync(join(root, 'cache', entry))).toEqual(['.fill.inside']);
  } finally {
    rmSync(root, { recursive: true, force: true });
  }
});
