import { expect, test } from 'bun:test';

const source = (await Promise.all(['app', 'merge-members', 'new-conversation-members', 'details-members',
  'search-members', 'bookmarks-members', 'send-later-members'].map(name =>
  Bun.file(new URL(`./${name}.contract`, import.meta.url)).text()))).join('\n');

function action(name: string) {
  const body = source.match(new RegExp(`^  action ${name}\\b[^\\n]*\\n((?:    .*\\n)+)`, 'm'))?.[1];
  if (!body) throw new Error(`Missing action ${name}`);
  return body.replace(/^ +\/\/.*\n/gm, '').trim();
}

test('every room replacement prepares navigation before changing the route', () => {
  expect(action('switchMerged')).toBe('if id != openRoom\n      prepareNavigation()\n      nav = replace(nav, path("room", id))');
  for (const name of ['follow', 'openChat', 'didStartConversation', 'markUnreadOpen']) {
    expect(action(name)).toMatch(/prepareNavigation\(\)[\s\S]*nav = /);
  }
  expect(action('back')).toContain('if top(nav).name == "room"\n      prepareNavigation()\n    else');
  for (const name of ['openFoundMessage', 'openBookmark']) {
    expect(action(name)).toMatch(/follow\(path\("room", room\)\)\s+jumpRoom = room\s+jumpEvent = event/);
  }
});

// Run the contract's departure actions, including the real save arguments.
// Like Exact, reads see the outgoing snapshot until all writes commit.
function depart(text: string, attachments: string[], editing: string) {
  const composer = { room: 'A', text, attachments, replyTo: 'event-A' };
  const other = { room: 'B', text: 'second', attachments: ['b.jpg'], replyTo: 'event-B' };
  const saved: unknown[][] = [];
  const before = {
    composer, composers: [composer, other], composerReady: true, replying: !editing,
    openRoom: 'A', needsBackup: false, unsaved: 'A', unsavedComposer: composer, editing, composerFocus: true,
    peeking: true, aimed: 'A', menuOpen: true,
    keepEditNow: () => {}, // kept-edit.test.ts
    saveDraft: (...args: unknown[]) => saved.push(args), blur: () => {},
    Composer: (c: typeof composer, replyTo: string) => ({ ...c, replyTo }),
    withComposer: (cs: typeof composer[], next: typeof composer) => cs.map(c => c.room === next.room ? next : c),
  };
  const writes: Record<string, unknown> = {};
  const scope = new Proxy(before, {
    has: () => true,
    set: (_, key, value) => Reflect.set(writes, key, value),
  });
  for (const name of ['prepareNavigation', 'dismissComposerControls', 'cancelEdit', 'forgetNewLine', 'keepDraftNow']) {
    const code = action(name).replace(/\band\b/g, '&&').replace(/\bnot /g, '!')
      .replace(/send keptDraft = /g, '').replace('Composer(composer, replyTo=', 'Composer(composer, ')
      .replace(/^ *if (.*)((?:\n      .*)+)/gm, 'if ($1) {$2\n}');
    Object.assign(before, { [name]: new Function('s', `with (s) { ${code} }`).bind(null, scope) });
  }
  Reflect.get(scope, 'prepareNavigation')();
  expect(saved).toEqual([['A', text, !editing && !text ? '' : 'event-A']]);
  expect(writes.unsaved).toBe('');
  const result = { ...before, ...writes };
  expect(result.composers[1]).toBe(other);
  return result;
}

test('a tab switch flushes A before B can type, ends editing and keeps both drafts and the preview', () => {
  const state = depart('first', ['a.jpg'], 'edit-A');
  expect(state.composers[0]).toEqual({ room: 'A', text: 'first', attachments: ['a.jpg'], replyTo: 'event-A' });
  expect(state).toMatchObject({ editing: '', editText: '', editOld: '', held: '', deleting: '', panel: false,
    composerFocus: false, tooLarge: '', revealing: '', replyVisit: '', replyPhase: 0, atReplyEnd: true,
    away: false, atTranscriptEnd: true, sentAway: '', newLine: '', newLineRoom: '', seenUnread: [], placing: false,
    olderVisit: '', olderAsked: '', olderFirst: '', olderEmpty: 0, olderEmptyVisit: '',
    jumpRoom: '', jumpEvent: '', jumpedTo: '', jumpMissed: '', laterText: '', mediaVisit: '',
    peeking: true, aimed: 'A', menuOpen: true });
});

test('only an empty focused reply is discarded on departure', () => {
  expect(depart('', [], '').composers[0].replyTo).toBe('');
  expect(depart('reply', [], '').composers[0].replyTo).toBe('event-A');
  expect(depart('', ['photo'], '').composers[0].replyTo).toBe('event-A');
});

test('late completions cannot use a cleared visit to scroll or clear the next draft', () => {
  expect(action('mediaQueued')).toMatch(/if mediaVisit != "" and mediaVisit == roomVisit\s+toEnd\(\)/);
  expect(action('laterDone')).toMatch(/laterText != "" and composer.text.trim\(\) == laterText\s+clearComposer\(\)/);
  expect(action('afterJump')).toMatch(/if jumpRoom == openRoom and jumpEvent != ""\s+finishJump\(\)/);
});
