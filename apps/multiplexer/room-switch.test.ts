import { expect, test } from 'bun:test';
import { contract } from './contract-harness.ts';

function leaving(text: string, attachments: string[], editing: string) {
  const composer = { room: 'A', text, attachments, replyTo: 'event-A' };
  const other = { room: 'B', text: 'second', attachments: ['b.jpg'], replyTo: 'event-B' };
  const state = {
    composers: [composer, other], replying: !editing, openRoom: 'A', needsBackup: false, unsaved: 'A',
    editing, editText: 'new', editOld: 'old', held: 'a', deleting: 'a', panel: true, composerFocus: true,
    tooLarge: 'a', revealing: 'a', replyVisit: 'a', replyPhase: 1, atReplyEnd: false,
    away: true, atTranscriptEnd: false, sentAway: 'a', newLine: 'a', newLineRoom: 'a', seenUnread: ['a'], placing: true,
    olderVisit: 'a', olderAsked: 'a', olderFirst: 'a', olderEmpty: 1, olderEmptyVisit: 'a',
    jumpRoom: 'a', jumpEvent: 'a', jumpedTo: 'a', jumpMissed: 'a', laterText: 'a', mediaVisit: 'a',
    peeking: true, aimed: 'A', menuOpen: true, keepEditNow: () => {}, // kept-edit.test.ts
  };
  return { state, other };
}

function depart(text: string, attachments: string[], editing: string) {
  const { state, other } = leaving(text, attachments, editing);
  const c = contract(state);
  c.act('switchMerged', 'A');
  expect(c.sends).toEqual([]);
  c.act('switchMerged', 'B');
  expect(c.read('nav')).toMatchObject([{ name: 'home' }, { name: 'room', params: ['B'] }]);
  expect(c.sends).toEqual([{ mutation: 'keptDraft', source: 'saveDraft', args: ['A', text, !editing && !text ? '' : 'event-A'] }]);
  expect(state.unsaved).toBe('');
  expect(state.composers.find(d => d.room === 'B')).toBe(other);
  return { ...state, draft: state.composers.find(d => d.room === 'A')! };
}

test.each(['follow', 'openChat', 'didStartConversation', 'markUnreadOpen', 'back', 'openFoundMessage', 'openBookmark'])(
  'leaving a chat by %s keeps its draft and ends what was open over it', way => {
    const { state } = leaving('first', ['a.jpg'], 'edit-A');
    const app = contract(Object.assign(state, {
      roomList: { rooms: [] }, waitingRows: [], session: { userId: '@me' }, openChatId: 'A', reading: false,
      conversationStarted: { owner: '@me', visit: '2', room: 'B' }, conversationVisit: '2', rememberSearch: () => {},
      nav: [{ id: 1, name: 'home', params: [] }, { id: 2, name: 'room', params: ['A'] }],
    }));
    const given: Record<string, unknown[]> = {
      follow: [{ name: 'room', params: ['B'] }], openChat: ['B'], openFoundMessage: ['B', '$e'], openBookmark: ['B', '$e'],
    };
    app.act(way, ...given[way] ?? []);
    expect(app.sends.filter(s => s.mutation === 'keptDraft').map(s => s.args)).toEqual([['A', 'first', 'event-A']]);
    expect(state).toMatchObject({ unsaved: '', editing: '', held: '', panel: false });
    const route = (app.read('nav') as { name: string; params: string[] }[]).at(-1)!;
    if (way === 'back' || way === 'markUnreadOpen') expect(route.name).toBe('home');
    else expect(route).toMatchObject({ name: 'room', params: ['B'] });
    // a found or saved message is where the new chat goes, set after the old chat's state is dropped.
    if (way === 'openFoundMessage' || way === 'openBookmark') expect([app.read('jumpRoom'), app.read('jumpEvent')]).toEqual(['B', '$e']);
  });

// the member page's direct chat replaces the chat under it, and prepares the navigation itself.
test('a chat started from a member page keeps the draft of the chat it replaces', () => {
  const { state } = leaving('first', ['a.jpg'], 'edit-A');
  const app = contract(Object.assign(state, {
    session: { userId: '@me' }, reading: false, depth: (nav: unknown[]) => nav.length,
    conversationStarted: { owner: '@me', visit: '3', room: 'B' }, conversationVisit: '3',
    nav: [{ id: 1, name: 'home', params: [] }, { id: 2, name: 'room', params: ['A'] }, { id: 3, name: 'member', params: ['A', '@sam'] }],
  }));
  app.act('didStartConversation');
  expect(app.sends.filter(s => s.mutation === 'keptDraft').map(s => s.args)).toEqual([['A', 'first', 'event-A']]);
  expect(state).toMatchObject({ unsaved: '', editing: '', held: '', panel: false });
  expect(app.read('nav')).toMatchObject([{ name: 'home' }, { name: 'room', params: ['B'] }]);
  expect(app.read('nav')).toHaveLength(2);
});

test('a tab switch flushes A before B can type, ends editing and keeps both drafts and the preview', () => {
  const state = depart('first', ['a.jpg'], 'edit-A');
  expect(state.draft).toEqual({ room: 'A', text: 'first', attachments: ['a.jpg'], replyTo: 'event-A' });
  expect(state).toMatchObject({ editing: '', editText: '', editOld: '', held: '', deleting: '', panel: false,
    composerFocus: false, tooLarge: '', revealing: '', replyVisit: '', replyPhase: 0, atReplyEnd: true,
    away: false, atTranscriptEnd: true, sentAway: '', newLine: '', newLineRoom: '', seenUnread: [], placing: false,
    olderVisit: '', olderAsked: '', olderFirst: '', olderEmpty: 0, olderEmptyVisit: '',
    jumpRoom: '', jumpEvent: '', jumpedTo: '', jumpMissed: '', laterText: '', mediaVisit: '',
    peeking: true, aimed: 'A', menuOpen: true });
});

test('only an empty focused reply is discarded on departure', () => {
  expect(depart('', [], '').draft.replyTo).toBe('');
  expect(depart('reply', [], '').draft.replyTo).toBe('event-A');
  expect(depart('', ['photo'], '').draft.replyTo).toBe('event-A');
});

test('late completions cannot use a cleared visit to scroll or clear the next draft', () => {
  const nav = [{ id: 1, name: 'home', params: [] }, { id: 2, name: 'room', params: ['A'] }];
  const queued = (mediaVisit: string) => {
    const app = contract({ nav, openRoom: 'A', mediaVisit, sentMedia: undefined, toEnd: () => app.calls.push(['toEnd']) });
    app.act('mediaQueued');
    return app.calls;
  };
  expect(queued('2/A')).toEqual([['toEnd']]);
  expect(queued('')).toEqual([]);
  expect(queued('1/A')).toEqual([]);

  const later = (laterText: string, text: string) => {
    let cleared = 0;
    const app = contract({ nav, laterFor: '', laterText, composer: { text }, clearComposer: () => cleared++ });
    app.act('laterDone', '');
    return cleared;
  };
  expect(later('See you', ' See you ')).toBe(1);
  // the visit's text was forgotten, or the field has moved on.
  expect(later('', '')).toBe(0);
  expect(later('See you', 'Another')).toBe(0);

  const jumped = (jumpRoom: string, jumpEvent: string) => {
    let finished = 0;
    const app = contract({ openRoom: 'A', jumpRoom, jumpEvent, finishJump: () => finished++ });
    app.act('afterJump');
    return finished;
  };
  expect(jumped('A', '$e')).toBe(1);
  expect([jumped('', ''), jumped('B', '$e'), jumped('A', '')]).toEqual([0, 0, 0]);
});
