import { expect, test } from 'bun:test';

const read = (file: string) => Bun.file(new URL(file, import.meta.url)).text();

test('BottomBar shows the active label in the Inbox slot on iPhone and desktop without a 4th segment', async () => {
  const [app, inbox, labels] = await Promise.all([
    read('app.contract'),
    read('inbox.contract'),
    read('labels-members.contract'),
  ]);

  // app.contract wires labelFilter and activeLabelName into BottomBar and keeps tapping on toInbox.
  const bottomBarCall = app.match(/BottomBar\([\s\S]*?\n {18}dark=viewport\.prefersColorScheme == "dark"\)/)?.[0] ?? '';
  expect(bottomBarCall).toContain('top=toInbox');
  expect(bottomBarCall).toContain('list=(labelFilter == "" ? chatList : "label")');
  expect(bottomBarCall).toContain('labelName=(labelFilter == "" ? "" : activeLabelName)');

  // Deleting a label clears labelFilter (locally and on refresh), falling back cleanly to Inbox.
  expect(labels).toMatch(/derive labelFilter = (?:network == "" and community == "" and )?labelOwner == session\.userId and \(not labelsLoaded or labelsShown\.filter\(l => l\.id == activeLabel\)\.length > 0\) \? activeLabel : ""/);
  expect(labels).toMatch(/derive activeLabelName = match first\(labelsShown\.filter\(l => l\.id == activeLabel\)\) \{ case some\(l\) => l\.name, case none => "Label" \}/);
  expect(labels).toMatch(/action afterLabelDelete[\s\S]*?if activeLabel == labelContext\n {8}activeLabel = ""/);
  expect(app).toMatch(/action toInbox\n {4}activeLabel = ""\n {4}if chatList != "inbox"\n {6}chatList = "inbox"\n {4}toTop\(\)/);

  const bottomBar = inbox.split('component BottomBar\n')[1]?.split('\ncomponent ')[0] ?? '';
  expect(bottomBar).toMatch(/\n {4}labelName: string\n/);
  expect(bottomBar).toContain('derive inInbox = list == "inbox"');
  expect(bottomBar).toContain('derive inLabel = list == "label"');
  expect(bottomBar).toContain('derive inboxSelected = inInbox or list == "label"');
  expect(bottomBar).toContain('derive inboxLabel = inLabel ? (labelName.trim() != "" ? labelName.trim() : "Label") : (communityName != "" ? communityName : (network == "" ? "Inbox" : networkName(network)))');

  const viewBody = bottomBar.split('\n  view\n')[1] ?? '';
  const [desktopBranch = '', phoneAndMenu = ''] = viewBody.split('\n    else\n');
  const phoneBranch = phoneAndMenu.split('\n    column id="filter-menu"')[0] ?? '';

  // Desktop branch: selected fill, accessible label, title, and tag symbol for list == "label".
  expect(desktopBranch).toContain('press=top');
  expect(desktopBranch).toContain('background-color=(inboxSelected ? "-exact-secondary-fill" : "transparent")');
  expect(desktopBranch).toContain('aria-label=inboxLabel');
  expect(desktopBranch).toContain('aria-selected=inboxSelected');
  expect(desktopBranch).toContain('title=(inLabel ? inboxLabel : "Inbox")');
  expect(desktopBranch).toMatch(/else if list == "label"\n {12}image "symbol:icon\.tag" font-size="min\(-exact-title3, 24px\)" color="-exact-label"/);

  // iPhone branch: selected fill, accessible label, and tag symbol for list == "label".
  expect(phoneBranch).toContain('press=top');
  expect(phoneBranch).toContain('background-color=(inboxSelected ? "-exact-tertiary-fill" : "transparent")');
  expect(phoneBranch).toContain('aria-label=inboxLabel');
  expect(phoneBranch).toContain('aria-selected=inboxSelected');
  expect(phoneBranch).toMatch(/else if list == "label"\n {16}image "symbol:icon\.tag" font-size=symbolSize color="-exact-label"/);

  // iPhone middle capsule keeps exactly 3 segments (inbox, archive, inboxes-button).
  const capsule = phoneBranch.split('testId="bar-capsule"')[1]?.split('\n          view backgroundMaterial="glass"')[0] ?? '';
  const capsuleButtons = [...capsule.matchAll(/^\s{12}button\b/gm)];
  expect(capsuleButtons).toHaveLength(3);
  expect(capsule).toContain('testId="inbox"');
  expect(capsule).toContain('testId="archive"');
  expect(capsule).toContain('testId="inboxes-button"');
});
