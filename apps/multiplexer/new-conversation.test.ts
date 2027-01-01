import { expect, mock, test } from 'bun:test';
import { contract } from './contract-harness';

mock.module('@exact/clipboard', () => ({ ClipboardItem: class {}, write: async () => {} }));
mock.module('@exact/notifications', () => ({
  clearAppBadge: async () => {}, closeNotification: async () => {}, notificationStatus: async () => ({}),
  setAppBadge: async () => {}, showNotification: async () => {},
}));
const { answer } = await import('./app');

const owner = '@viewer:example.test';
const existing = { id: 'merge:m', name: 'Álina', directRoom: '!actual:example.test',
  accountId: '', identifier: '', phone: '', endpoint: '', detail: '', network: 'matrix', avatar: '' };
const saved = { ...existing, id: 'book:1', name: 'Alina', directRoom: '', phone: '+12025550101', network: '' };
const accountItems = [
  { id: 'matrix', name: 'Matrix', network: 'matrix' },
  { id: 'wa-personal', name: 'Personal', network: 'whatsapp' },
  { id: 'wa-work', name: 'Work', network: 'whatsapp' },
];
const local = {
  contacts: [existing, saved],
  rooms: ['!actual:example.test'], endpoints: [], access: 'limited', problem: '',
};

function picker(query = '') {
  const app = contract({ session: { userId: owner } }, {
    conversationAccounts: { value: { owner, accounts: accountItems, problem: '' } },
    conversationContacts: { value: {} },
    localConversationContacts: { value: {} },
  });
  app.act('openNewConversation');
  if (query) app.act('typeContactQuery', query);
  return app;
}

function showLocal(app: ReturnType<typeof picker>, contacts = local.contacts) {
  app.resource('localConversationContacts', { value: {
    ...local, contacts, owner, account: app.read('conversationAccount'),
    query: app.read('contactQuery'), lookup: app.read('conversationLookup'),
  } });
}

test.each(['ali', 'alin'])('local rooms and people appear during directory search and survive failure for "%s"', async query => {
  const directory = Promise.withResolvers<unknown>();
  const topics = new Set<string>();
  const requests: string[] = [];
  const later = ({ op }: { op: string }) => {
    requests.push(op);
    return op === 'localConversationContacts' ? Promise.resolve(local) : directory.promise;
  };
  const app = picker(query);
  const args = [owner, true, '', query, app.read('conversationLookup') as number] as const;
  const remote = answer('loadConversationContacts', [...args], {} as never, {} as never,
    { available: true, watch: (topic: string) => topics.add(topic), later } as never);
  const found = await answer('loadLocalConversationContacts', [...args, false], {} as never, {} as never,
    { available: true, watch: (topic: string) => topics.add(topic), later } as never);
  app.resource('conversationContacts', { value: {}, pending: true });
  app.resource('localConversationContacts', { value: found });
  expect(found.contacts).toEqual(local.contacts);
  expect(app.read('localContacts')).toEqual(local.contacts);
  expect(topics.has('rooms')).toBe(false);
  expect(topics.has('contacts')).toBe(true);
  directory.reject(new Error('offline'));
  app.resource('conversationContacts', { value: await remote });
  expect(app.read('contactProblem')).toContain('Try again');
  expect(app.read('localContacts')).toEqual(local.contacts);
  expect(requests).toEqual(['conversationContacts', 'localConversationContacts']);
});

test('an existing match follows the actual room and sends no mutation', () => {
  const app = picker('ali');
  showLocal(app);
  app.act('pickConversationContact', existing.id);
  expect(app.sends).toEqual([]);
  expect(app.read('nav')).toMatchObject([
    { name: 'home', params: [] },
    { name: 'room', params: [existing.directRoom] },
  ]);
});

test('the Mac shortcut opens the same picker from an active chat', () => {
  const app = contract({ session: { userId: owner }, composerSurface: { desktop: true } });
  app.act('desktopShortcut', 'n', { metaKey: true });
  expect(app.route()).toBe('newConversation');
  app.act('typeContactQuery', 'ali');
  showLocal(app);
  app.act('pickConversationContact', existing.id);
  expect(app.read('nav')).toMatchObject([
    { name: 'home', params: [] },
    { name: 'room', params: [existing.directRoom] },
  ]);
  expect(app.sends).toEqual([]);
});

test('book selection and People hand-off both require an eligible login before start', () => {
  for (const fromSearch of [false, true]) {
    const app = picker('ali');
    if (fromSearch) app.act('openFoundPerson', saved.phone, '', '');
    else {
      showLocal(app);
      app.act('pickConversationContact', saved.id);
    }
    expect(app.read('contactQuery')).toBe(saved.phone);
    expect(app.read('conversationAccount')).toBe('');
    expect(app.read('contactAccounts')).toEqual(accountItems.slice(1));
    app.act('chooseConversationAccount', 'matrix');
    app.act('startPhoneConversation');
    expect(app.sends).toEqual([]);
    app.act('chooseConversationAccount', 'wa-work');
    expect(app.read('conversationAccount')).toBe('wa-work');
    expect(app.sends).toEqual([]);
    showLocal(app, []);
    app.act('startPhoneConversation');
    expect(app.sends).toHaveLength(1);
    expect(app.sends[0]!.args.slice(2)).toEqual(['wa-work', saved.phone]);
  }
});

test('scope, repeated text, reopening, permission changes and a new owner hide stale answers', () => {
  const app = picker('ali');
  const result = (account = '', query = 'ali') =>
    ({ ...local, owner, account, query, lookup: app.read('conversationLookup') });
  const old = result();
  app.resource('localConversationContacts', { value: old });
  expect(app.read('localContacts')).toEqual(local.contacts);
  app.act('typeContactQuery', '');
  app.act('typeContactQuery', 'ali');
  expect(app.read('localContacts')).toEqual([]);
  app.resource('localConversationContacts', { value: result() });
  app.act('chooseConversationAccount', 'matrix');
  expect(app.read('localContacts')).toEqual([]);
  app.resource('localConversationContacts', { value: result('matrix') });
  expect(app.read('localContacts')).toEqual([existing]);
  app.resource('localConversationContacts', { value: result('matrix'), pending: true });
  expect(app.read('localContacts')).toEqual([]);
  app.resource('localConversationContacts', { value: { ...result('matrix'), contacts: [], access: 'denied' } });
  expect(app.read('localContacts')).toEqual([]);
  app.act('pickConversationContact', existing.id);
  expect(app.route()).toBe('newConversation');
  app.act('closeNewConversation');
  app.act('openNewConversation');
  app.act('typeContactQuery', 'ali');
  app.resource('localConversationContacts', { value: old });
  app.resource('conversationContacts', { value: old });
  expect(app.read('localContacts')).toEqual([]);
  expect(app.read('directoryContacts')).toEqual([]);
  const current = result();
  app.resource('localConversationContacts', { value: current });
  app.resource('conversationContacts', { value: current });
  app.set({ session: { userId: '@another:example.test' } });
  expect(app.read('localContacts')).toEqual([]);
  expect(app.read('directoryContacts')).toEqual([]);
});

test('deduplication uses room and endpoint identity and preserves matching names across logins', () => {
  const app = picker('ali');
  const remote = (accountId: string, identifier: string, directRoom = '') =>
    ({ ...existing, id: accountId + identifier, accountId, identifier, endpoint: accountId + '|' + identifier, directRoom });
  const one = remote('wa-work', 'handle');
  const other = remote('wa-personal', 'handle');
  const envelope = { owner, account: '', query: 'ali', lookup: app.read('conversationLookup') };
  app.resource('localConversationContacts', {
    value: { ...local, ...envelope, rooms: [...local.rooms, '!folded:example.test'], contacts: [...local.contacts, one] },
  });
  app.resource('conversationContacts', {
    value: { ...envelope, contacts: [one, other, remote('wa-personal', 'other', '!folded:example.test')] },
  });
  expect(app.read('directoryContacts')).toEqual([other]);
});

test('full Matrix IDs and member Message still send the established mutations', () => {
  const id = '@new:example.test';
  const app = picker(id);
  showLocal(app, []);
  app.act('startMatrixConversation');
  expect(app.sends[0]!.args.slice(2)).toEqual(['matrix', id]);
  const member = contract({ session: { userId: owner } });
  member.act('chooseConversationContact', 'person', id);
  expect(member.sends[0]!.args.slice(2)).toEqual(['person', id]);
});
