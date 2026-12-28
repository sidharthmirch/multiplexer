import { expect, test } from 'bun:test';
import { contract } from './contract-harness.ts';

const source = (await Promise.all(['app', 'merge-members', 'new-conversation-members', 'details-members',
  'search-members', 'bookmarks-members', 'send-later-members'].map(name =>
  Bun.file(new URL(`./${name}.contract`, import.meta.url)).text()))).join('\n');

function action(name: string) {
  const body = source.match(new RegExp(`^  action ${name}\\b[^\\n]*\\n((?:    .*\\n)+)`, 'm'))?.[1];
  if (!body) throw new Error(`Missing action ${name}`);
  return body.replace(/^ +\/\/.*\n/gm, '').trim();
}

test('every room replacement prepares navigation before changing the route', () => {
  for (const name of ['follow', 'openChat', 'didStartConversation', 'markUnreadOpen']) {
    expect(action(name)).toMatch(/prepareNavigation\(\)[\s\S]*nav = /);
  }
  expect(action('back')).toContain('if top(nav).name == "room"\n      prepareNavigation()\n    else');
  for (const name of ['openFoundMessage', 'openBookmark']) {
    expect(action(name)).toMatch(/follow\(path\("room", room\)\)\s+jumpRoom = room\s+jumpEvent = event/);
  }
});

function depart(text: string, attachments: string[], editing: string) {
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
  expect(action('mediaQueued')).toMatch(/if mediaVisit != "" and mediaVisit == roomVisit\s+toEnd\(\)/);
  expect(action('laterDone')).toMatch(/laterText != "" and composer.text.trim\(\) == laterText\s+clearComposer\(\)/);
  expect(action('afterJump')).toMatch(/if jumpRoom == openRoom and jumpEvent != ""\s+finishJump\(\)/);
});
