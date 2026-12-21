import { expect, test } from 'bun:test';

test('iPhone merged tabs have their own centered row and keep accessible controls', async () => {
  const contract = await Bun.file(new URL('./chat.contract', import.meta.url)).text();
  const phoneBar = contract.split('testId="chat-bar"')[2] ?? '';
  const [titleRow, tabsRow = ''] = phoneBar.split('\n        if name != "" and not focused and tabs.length > 1\n');

  expect(titleRow).toContain('line-clamp=(largeText ? 2 : 1)');
  expect(titleRow).toContain('testId="chat-more"');
  expect(tabsRow).toMatch(/^ {10}row .*justify-content="center"/);
  expect(tabsRow).toContain('testId="merge-tabs"');
  expect(tabsRow).toContain('testId=`merge-tab-${t.numberLabel != "" or tabs.filter(tab => tab.network == t.network).length > 1 ? t.id : t.network}`');
  expect(tabsRow).toContain('aria-label=(t.numberLabel != "" ? t.numberLabel : networkName(t.network))');
  expect(tabsRow).toContain('min-height=44');
  expect(tabsRow).toContain('min-width=44');
  expect(tabsRow).toContain('width=(largeText ? 22 : 16) height=(largeText ? 22 : 16) aria-hidden=true');
  expect(tabsRow).toMatch(/if not largeText or t\.numberLabel != ""\n +text \(t\.numberLabel != "" \? t\.numberLabel : networkName\(t\.network\)\)/);
});
