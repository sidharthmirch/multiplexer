import { expect, test } from 'bun:test';

const read = (file: string) => Bun.file(new URL(file, import.meta.url)).text();

test('the iPhone inbox title offers New Chat via the existing Mac action', async () => {
  const [app, inbox, actions] = await Promise.all([
    read('app.contract'), read('inbox.contract'), read('new-conversation-members.contract'),
  ]);

  // Both the in-flow header and the overlay use the active scope or label's title.
  const phoneHeaders = [...app.matchAll(/InboxHeader\([\s\S]*?desktop=(true|false)\)/g)]
    .filter(([, desktop]) => desktop === 'false');
  expect(phoneHeaders).toHaveLength(2);
  for (const [header] of phoneHeaders) {
    expect(header).toContain('title=(labelFilter == "" ? listTitle(chatList, scopeName) : activeLabelName)');
    expect(header).toContain('selecting=selecting');
    expect(header).toContain('newConversation=openNewConversation');
  }

  expect(inbox).toMatch(/if selecting\n {8}SelectTitle\(.*\)\n {6}else\n {8}TitleMenu\([^\n]*newConversation=newConversation[^\n]*\)/);
  const titleMenu = inbox.split('component TitleMenu\n')[1]?.split('\ncomponent ')[0] ?? '';
  expect(titleMenu).toMatch(/testId="title-bar"\n {6}button [^\n]*testId="title-button"/);
  expect(titleMenu).toMatch(/\n {6}if not desktop\n {8}button [^\n]*press=newConversation[^\n]*aria-label="New Chat"[^\n]*testId="new-conversation-open"\n[^\n]*min-width=44 min-height=44/);

  expect(app).toMatch(/desktop=true\)\n {18}if not selecting\n {20}button press=openNewConversation[^\n]*testId="new-conversation-open"/);
  expect(actions).toMatch(/action openNewConversation\n(?: {4}[^\n]*\n)* {4}follow\(path\("newConversation"\)\)/);
  expect(app).toMatch(/if e\.name == "newConversation"\n\s+NewConversation\(/);

  const bottomBar = inbox.split('component BottomBar\n')[1]?.split('\ncomponent ')[0] ?? '';
  expect(bottomBar).not.toMatch(/newConversation|new-conversation-open|symbol:compose/);
});
