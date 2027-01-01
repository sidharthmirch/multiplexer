import { expect, test } from 'bun:test';
import { existsSync, readdirSync, readFileSync } from 'node:fs';
import { join } from 'node:path';

// Exact decodes an SVG on a background thread that leaves its Core Animation transaction open, and
// with two such threads open, leaving a chat can freeze the app for good.
test('no page draws an svg, and every network has its logo', () => {
  const pages = readdirSync(import.meta.dir).filter((name) => /\.(contract|ts)$/.test(name) && !name.includes('.test.'));
  const source = pages.map((name) => readFileSync(join(import.meta.dir, name), 'utf8')).join('\n');
  expect(source.match(/[\w./{}-]+\.svg\b/g) ?? []).toEqual([]);
  const networks = join(import.meta.dir, 'assets/networks');
  expect(readdirSync(networks).filter((name) => name.endsWith('.svg'))).toEqual([]);
  expect(source.match(/assets\/networks\/\$\{[\w.]+\}(?!\.png`)/g) ?? []).toEqual([]);
  for (const network of ['discord', 'imessage', 'instagram', 'linkedin', 'matrix', 'messenger', 'signal', 'telegram', 'whatsapp'])
    expect(existsSync(join(networks, network + '.png')), network).toBe(true);
});
