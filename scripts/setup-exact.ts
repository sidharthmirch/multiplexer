import { existsSync, mkdirSync, readFileSync } from 'node:fs';
import { resolve } from 'node:path';

const revision = '94b8671f70fe2e25b307a40e7fce66dc27c9f802';
const expectedTree = 'fbc11b0a30dbc8a6157ce74fb348cc3e6b450e8e';

export function setupExact(args: string[]): void {
  if (args.length !== 1 || args[0].startsWith('-')) throw new Error('usage: bun scripts/setup-exact.ts <new-exact-directory>');
  const destination = resolve(args[0]);
  if (existsSync(destination)) throw new Error('destination already exists; choose a new directory to preserve existing work');
  const patches = ['mux-integration.patch', 'mux-observe.patch', 'mux-scroll-return.patch', 'mux-home-indicator.patch'].map(name => resolve(import.meta.dir, '../patches/exact', name));
  for (const patch of patches) if (!existsSync(patch)) throw new Error('missing bundled Exact integration patch');
  mkdirSync(destination, { recursive: true });
  const git = (argv: string[], stdin?: Buffer) => {
    const result = Bun.spawnSync(['git', '-C', destination, ...argv], { stdin, stdout: 'pipe', stderr: 'pipe' });
    if (result.exitCode !== 0) throw new Error(`git ${argv[0]} failed: ${result.stderr.toString().trim()}`);
    return result.stdout.toString().trim();
  };
  const apply = (patch: string) => git(['apply', '--cached', '-'], Buffer.from(readFileSync(patch, 'utf8').replaceAll('\r\n', '\n')));
  git(['init']);
  git(['config', 'core.autocrlf', 'false']);
  git(['remote', 'add', 'origin', 'https://github.com/expo/exact.git']);
  git(['fetch', '--depth=1', 'origin', revision]);
  git(['checkout', '--detach', 'FETCH_HEAD']);
  for (const patch of patches) apply(patch);
  if (git(['write-tree']) !== expectedTree) throw new Error('the prepared Exact source does not match the validated integration; checkout retained for inspection');
  apply(resolve(import.meta.dir, '../patches/exact/mux-activation-links.patch'));
  git(['checkout-index', '--all', '--force']);
  git(['reset', '--quiet']);
  console.log(`prepared Exact at ${destination}`);
  console.log(`source tree verified: ${expectedTree}`);
  console.log('the bundled integration is an uncommitted patch on the pinned upstream revision');
  console.log('next: in the prepared directory, run bun scripts/exact.mjs setup');
}

if (import.meta.main) {
  try { setupExact(process.argv.slice(2)); }
  catch (error) { console.error(error instanceof Error ? error.message : String(error)); process.exitCode = 1; }
}
