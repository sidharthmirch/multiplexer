import { expect, test } from 'bun:test';
import { readFileSync } from 'node:fs';
import { join } from 'node:path';
import { attr, contract, draw, paths, view } from '../apps/multiplexer/contract-harness.ts';

const read = (path: string) => readFileSync(join(import.meta.dir, '..', path), 'utf8');

test('compact menus keep the owned-space edit group and put visibility last', () => {
  const app = contract();
  const component = view('sheet.contract', 'component InboxSheet');
  const menus = paths(component, code => code.startsWith('column id=') && code.includes('role="menu"'));
  const entries = (kind: string, isMine = false) => {
    const menu = menus.find(path => attr(path.at(-1)!, 'id')!.startsWith(`\`${kind}-menu-`))!.at(-1)!;
    return draw(menu, app.eval, { c: { isMine } }).flatMap(({ node }) => {
      if (node.code.startsWith('ScopeMuteChoice(')) return ['Mute / Unmute'];
      if (node.code.startsWith('ScopeVisibilityChoice(')) return ['Hide / Show'];
      if (node.code === 'hr') return ['hr'];
      if (node.code.startsWith('text ')) return [app.eval(node.code.slice(5))];
      return [];
    });
  };
  expect(entries('label')).toEqual(['Mute / Unmute', 'Space Settings', 'hr', 'Hide / Show']);
  expect(entries('space', true)).toEqual([
    'Mute / Unmute', 'Inbox & Mute…', 'hr', 'Rename…', 'Change Picture…', 'Remove Chats…', 'hr', 'Hide / Show',
  ]);
  expect(entries('space')).toEqual(['Mute / Unmute', 'Inbox & Mute…', 'hr', 'Hide / Show']);
  expect(entries('network')).toEqual(['Mute / Unmute', 'Inbox & Mute…', 'hr', 'Hide / Show']);
  expect(read('apps/multiplexer/modules/apple/Matrix.swift')).toContain('"isMine": c.isMine');
});

test('the filter menu and rules sheet contain no Snooze or Active Hours stubs', () => {
  const sheet = read('apps/multiplexer/sheet.contract');
  expect(sheet).not.toMatch(/Snooze|Active Hours|ScopeChoices/i);
});
