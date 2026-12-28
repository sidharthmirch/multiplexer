import { expect, test } from 'bun:test';
import { attr, contract, draw, paths, view } from './contract-harness.ts';

const screen = paths(view('bookmarks.contract', 'component BookmarksScreen'), code => code === 'view')[0]!.at(-1)!;
const testId = (code: string) => /testId="(bookmarks-[\w-]+)"/.exec(code)?.[1];

test('both Bookmarks routes retry the same failed read', () => {
  const routes = paths(view('app.contract', 'main '), code => code.startsWith('BookmarksScreen(')).map(p => p.at(-1)!);
  expect(routes).toHaveLength(2);
  for (const route of routes) {
    const app = contract();
    expect(attr(route, 'loaded')).toBe('bookmarksReady');
    expect(attr(route, 'loadFailed')).toBe('bookmarksLoadFailed');
    const button = paths(screen, code => code.includes('testId="bookmarks-retry"'))[0]!.at(-1)!;
    app.press(attr(button, 'press')!, { retry: () => app.act(attr(route, 'retry')!) });
    expect(app.refreshed).toEqual(['bookmarkList']);
  }
});

test('offline failure replaces the spinner, retry restores it, and loaded rows stay visible', () => {
  const visible = (pending: boolean, failed: boolean, loaded: boolean, count: number) => {
    const bookmarks = Array.from({ length: count }, (_, i) => ({ event: String(i), room: '!a' }));
    const app = contract({ session: { userId: 'me' }, openRoom: '!a' },
      { bookmarkList: { value: { owner: loaded ? 'me' : '', bookmarks }, pending, failed } });
    const props = { items: app.read('bookmarksShown'), loaded: app.read('bookmarksReady'), loadFailed: app.read('bookmarksLoadFailed'), inChat: false };
    // EmptyBookmarks is its own component, with no testId of the screen's.
    return draw(screen, app.eval, props).map(d => d.node.code.startsWith('EmptyBookmarks(') ? 'bookmarks-empty' : testId(d.node.code))
      .filter(id => id && !['bookmarks-screen', 'bookmarks-back'].includes(id));
  };
  expect(visible(true, false, false, 0)).toEqual(['bookmarks-loading']);
  expect(visible(false, true, false, 0)).toEqual(['bookmarks-error', 'bookmarks-retry']);
  expect(visible(true, true, false, 0)).toEqual(['bookmarks-loading']);
  expect(visible(false, false, true, 0)).toEqual(['bookmarks-empty']);
  expect(visible(true, false, true, 0)).toEqual(['bookmarks-loading']);
  expect(visible(false, true, true, 0)).toEqual(['bookmarks-error', 'bookmarks-retry']);
  expect(visible(false, false, true, 1)).toEqual(['bookmarks-list']);
  expect(visible(false, true, true, 1)).toEqual(['bookmarks-error', 'bookmarks-retry', 'bookmarks-list']);
  expect(visible(true, true, true, 1)).toEqual(['bookmarks-list']);
});
