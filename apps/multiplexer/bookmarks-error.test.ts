import { expect, test } from 'bun:test';

const read = (name: string) => Bun.file(new URL(`./${name}.contract`, import.meta.url)).text();
const [app, members, screen] = await Promise.all([read('app'), read('bookmarks-members'), read('bookmarks')]);

test('both Bookmarks routes retry the same failed read', () => {
  expect(app.match(/BookmarksScreen\([^\n]+loaded=bookmarksReady, loadFailed=bookmarksLoadFailed,[^\n]+\n\s+retry=retryBookmarks,/g)).toHaveLength(2);
  expect(screen).toMatch(/button press=retry .*testId="bookmarks-retry"\r?\n\s+text "Retry"/);
  expect(members).toMatch(/^  action retryBookmarks\r?\n    refresh bookmarkList$/m);
});

test('offline failure replaces the spinner, retry restores it, and loaded rows stay visible', () => {
  const derive = (name: string) => members.match(new RegExp(`^  derive ${name} = (.+)$`, 'm'))![1]
    .replace(/\band\b/g, '&&').replace(/\bnot\b/g, '!');
  // Read the view gates from the contract so the cases check the actual branch order.
  const [, error, empty, loaded, list] = screen.match(
    /\n      if (.+)\r?\n        column .+\r?\n          text .+testId="bookmarks-error"[\s\S]*?\n      else if (.+)\r?\n        if (.+)\r?\n          EmptyBookmarks[\s\S]*?testId="bookmarks-loading"\r?\n      if (.+)\r?\n        list .+testId="bookmarks-list"/,
  )!;
  const visible = new Function('isPending', 'hasFailed', 'bookmarksLoaded', 'items', `
    const bookmarkList = {};
    const pending = () => isPending;
    const failed = () => hasFailed;
    const loaded = ${derive('bookmarksReady')};
    const loadFailed = ${derive('bookmarksLoadFailed')};
    const result = [];
    if (${error}) result.push('retry');
    else if (${empty}) result.push(${loaded} ? 'empty' : 'loading');
    if (${list}) result.push('list');
    return result;
  `);

  expect(visible(true, false, false, [])).toEqual(['loading']);
  expect(visible(false, true, false, [])).toEqual(['retry']);
  expect(visible(true, true, false, [])).toEqual(['loading']);
  expect(visible(false, false, true, [])).toEqual(['empty']);
  expect(visible(true, false, true, [])).toEqual(['loading']);
  expect(visible(false, true, true, [])).toEqual(['retry']);
  expect(visible(false, false, true, [{}])).toEqual(['list']);
  expect(visible(false, true, true, [{}])).toEqual(['retry', 'list']);
  expect(visible(true, true, true, [{}])).toEqual(['list']);
});
