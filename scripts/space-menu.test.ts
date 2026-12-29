import { expect, test } from 'bun:test';
import { readFileSync } from 'node:fs';
import { join } from 'node:path';

const read = (path: string) => readFileSync(join(import.meta.dir, '..', path), 'utf8');

test('every space has inbox choices while only owners see edit actions', () => {
  const sheet = read('apps/multiplexer/sheet.contract');
  expect(sheet).toContain('for c in communities key=c.id\n      column id=`space-menu-');
  expect(sheet).toMatch(/if r.kind == "label" or r.kind == "space"\s+button popovertarget=`\$\{r.kind\}-menu-\$\{r.id\}`/);
  expect(sheet).toMatch(/ScopeChoices\(kind="space".*\n        if c.isMine\n          button press=editSpace/);
  expect(sheet).toContain('for mode in ["default", "all", "none", "dms"]');
  expect(sheet).toContain('aria-checked=(mode == current)');
  expect(read('apps/multiplexer/modules/apple/Matrix.swift')).toContain('"isMine": c.isMine');
});
