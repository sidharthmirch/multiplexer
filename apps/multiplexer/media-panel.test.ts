import { expect, test } from 'bun:test';
import { attr, contract, paths, view } from './contract-harness.ts';

const draft = {
  room: '!sample', text: 'A synthetic reply\nwith a second line', replyTo: '$original',
  attachments: [{ photo: false, file: { path: 'app:/tmp/sample.txt', name: 'sample.txt', size: 12 } }],
};

function fixture(focused = false) {
  return contract({
    composerFocus: focused, composerReady: true, composerSurface: { desktop: false },
    composers: [draft], threadShown: true, cameraOffered: false,
    viewport: { height: 844, accessibilityTextSize: false },
  }, {}, ['panelReturning', 'panelAnimating']);
}

test('the media panel reserves space until the keyboard has returned', () => {
  const app = fixture(true);
  app.act('togglePanel');
  app.act('composerBlurred');
  expect(app.read('panel')).toBe(true);
  expect(app.read('panelDock')).toBe(166);
  app.act('replyBarResized', 393, 226);
  expect(app.read('replyBarHeight')).toBe(60);
  app.act('togglePanel');
  expect(app.read('panel')).toBe(false);
  expect(app.read('panelReturning')).toBe(true);
  expect(app.read('panelDock')).toBe(166);
  app.act('composerFocused');
  app.act('panelKeyboardShown', 'shown');
  expect(app.read('panelDock')).toBe(0);
  expect(app.calls).toEqual([['blur', 'composer'], ['focus', 'composer']]);
  expect(app.read('composers')).toEqual([draft]);
  expect(app.sends).toEqual([]);
});

test('opening without a keyboard returns to rest, while tapping the field requests one', () => {
  const app = fixture();
  app.act('togglePanel');
  app.act('togglePanel');
  expect(app.read('panelDock')).toBe(0);
  expect(app.calls).toEqual([['blur', 'composer']]);
  app.pass(220);
  expect(app.read('panelAnimating')).toBe(false);
  app.act('togglePanel');
  app.act('pressField');
  expect(app.read('panelReturning')).toBe(true);
  expect(app.calls.at(-1)).toEqual(['focus', 'composer']);
  app.pass(700);
  expect(app.read('panelDock')).toBe(0);
});

test('reopening and leaving cancel a pending keyboard handoff', () => {
  const app = fixture(true);
  app.act('togglePanel');
  app.act('composerBlurred');
  app.act('togglePanel');
  app.act('togglePanel');
  app.pass(700);
  expect(app.read('panel')).toBe(true);
  expect(app.read('panelDock')).toBe(166);
  app.act('togglePanel');
  app.act('dismissComposerControls');
  app.pass(700);
  expect(app.read('panelDock')).toBe(0);
  expect(app.read('composers')).toEqual([draft]);
  expect(app.sends).toEqual([]);
});

test('the panel shares the keyboard toolbar and can scroll at large text sizes', () => {
  const toolbar = view('app.contract', 'column inert=(held != "") flex-shrink=0');
  expect(attr(toolbar, 'toolbarPlacement')).toBe('"keyboard"');
  expect(attr(toolbar, 'padding-bottom')).toBe('panelDock');
  expect(paths(toolbar, code => code.startsWith('AddPanel('))).toHaveLength(1);

  const app = fixture();
  app.act('togglePanel');
  app.set({ cameraOffered: true });
  expect(app.read('panelHeight')).toBe(208);
  app.set({ viewport: { height: 375, accessibilityTextSize: true } });
  expect(app.read('panelHeight')).toBe(120);

  const panel = view('attach.contract', 'column testId="add-panel"');
  const scroll = panel.children.find(node => node.code.startsWith('scroll '))!;
  expect(attr(scroll, 'overflow-y')).toBe('"auto"');
  expect(attr(scroll, 'inert')).toBe('closing');
  const row = view('attach.contract', 'button appearance="none" press=press testId=identifier');
  expect(attr(row, 'min-height')).toBe('46');
  expect(attr(row.children.at(-1)!, 'flex')).toBe('1');
});

const userId = '@synthetic:example.test';
const photoPath = 'app:/tmp/mux-recents/photo.heic';
const videoPath = 'app:/tmp/mux-recents/video.mov';

function recentsFixture({ text = '', status = 'limited', enabled = true, limit = 1_000, schedule = true } = {}) {
  return contract({
    composerReady: true, composerSurface: { desktop: false, ios: true },
    composers: [{ ...draft, text, attachments: [] }], threadShown: true, openRoom: '!sample',
    session: { userId }, uploadLimit: { bytes: limit }, laterInfo: { room: '!sample', can: schedule },
    recentMediaAccess: { enabled, status }, mergeNeedsChoice: false, sendViaHolds: false,
    sendViaBusy: false, sendViaChoices: [], replyRoom: '',
    viewport: { height: 844, accessibilityTextSize: false },
    encodeURIComponent, parseNumber: (value: string) => value === '' || !Number.isFinite(Number(value)) ? undefined : Number(value),
  });
}

test('opening the panel cannot opt in, and Photos always invokes the system picker', () => {
  const app = recentsFixture({ status: 'undetermined', enabled: false });
  app.act('togglePanel');
  expect(app.read('recentStrip')).toBe(false);
  expect(app.sends).toEqual([]);
  app.act('choosePhotos');
  expect(app.calls.at(-1)).toEqual(['showPicker', 'pick-photos']);
  app.act('changeRecentMediaAccess');
  expect(app.sends).toEqual([{ mutation: 'recentMediaChanged', source: 'changeRecentMediaAccess', args: [true] }]);
  app.set({ recentMediaAccess: { enabled: false, status: 'denied' } });
  expect(app.read('recentStrip')).toBe(false);
  app.set({ recentMediaAccess: { enabled: true, status: 'limited' } });
  expect(app.read('recentStrip')).toBe(true);
});

test('mixed recents stage in event order, retain the panel and remove through the existing tray', () => {
  const app = recentsFixture({ text: 'A caption' });
  app.act('togglePanel');
  const scope = app.read('recentScope');
  app.act('recentMediaEvent', `busy|${scope}`);
  expect(app.read('recentImporting')).toBe(true);
  app.act('post');
  expect(app.sends).toEqual([]);
  const photoEvent = `stage|${scope}|${photoPath}|image/heic|Photo.heic|1030|600|900`;
  app.act('recentMediaEvent', photoEvent);
  app.act('recentMediaEvent', photoEvent);
  app.act('recentMediaEvent', `stage|${scope}|${videoPath}|video/quicktime|Video.mov|900|800|600`);
  app.act('recentMediaEvent', `ready|${scope}`);
  expect(app.read('recentImporting')).toBe(false);
  expect(app.read('panel')).toBe(true);
  expect(app.read('composer')).toMatchObject({
    text: 'A caption',
    attachments: [
      { photo: true, file: { path: photoPath, width: 600, height: 900 } },
      { photo: false, file: { path: videoPath, width: 800, height: 600 } },
    ],
  });
  app.act('recentMediaEvent', `remove|${scope}|${photoPath}`);
  expect(app.read('composer')).toMatchObject({ attachments: [{ file: { path: videoPath } }] });
  app.act('unpick', videoPath);
  expect(app.read('composer')).toMatchObject({ attachments: [] });
  expect(app.calls).toEqual([['blur', 'composer']]);
  expect(app.sends.map(s => s.source)).toEqual(['stageMedia', 'stageMedia']);
});

test('a closed, replaced or revoked media visit cannot stage a late file', () => {
  const app = recentsFixture();
  app.act('togglePanel');
  const scope = app.read('recentScope');
  const stage = (visit: unknown) => `stage|${visit}|${videoPath}|video/quicktime|Video.mov|900|800|600`;
  app.act('recentMediaEvent', `busy|${scope}`);
  app.act('dismissComposerControls');
  app.act('recentMediaEvent', stage(scope));
  app.set({ openRoom: '!another' });
  app.act('togglePanel');
  app.act('recentMediaEvent', stage(scope));
  expect(app.read('recentImporting')).toBe(false);
  const nextScope = app.read('recentScope');
  app.set({ session: { userId: '@another:example.test' } });
  app.act('recentMediaEvent', stage(nextScope));
  const currentScope = app.read('recentScope');
  app.act('recentMediaEvent', `busy|${currentScope}`);
  app.set({ recentMediaAccess: { enabled: false, status: 'denied' } });
  app.act('recentMediaEvent', stage(currentScope));
  expect(app.read('recentImporting')).toBe(false);
  expect(app.read('composers')).toEqual([{ ...draft, text: '', attachments: [] }]);
  expect(app.sends).toEqual([]);
});

test('oversized video stays out of the draft and a failed copy can be retried', () => {
  const app = recentsFixture({ limit: 500 });
  app.act('togglePanel');
  const scope = app.read('recentScope');
  app.act('recentMediaEvent', `stage|${scope}|${videoPath}|video/quicktime|Video.mov|900|800|600`);
  expect(app.read('tooLarge')).toBe('Video.mov');
  app.act('recentMediaEvent', `notice|${scope}|This item couldn’t download. Tap it to retry.`);
  expect(app.read('recentProblem')).toContain('Tap it to retry');
  app.act('recentMediaEvent', `notice|${scope}|`);
  app.act('recentMediaEvent', `stage|${scope}|${videoPath}|video/quicktime|Video.mov|400|800|600`);
  expect(app.read('recentProblem')).toBe('');
  expect(app.read('tooLarge')).toBe('');
  expect(app.sends.map(s => s.source)).toEqual(['stageMedia']);
});

test('Send Later appears only for eligible drafts and guides empty text back to the composer', () => {
  const empty = recentsFixture();
  empty.act('togglePanel');
  expect(empty.read('panelLater')).toBe(true);
  empty.act('panelSendLater');
  expect(empty.read('panel')).toBe(false);
  expect(empty.read('laterComposeFirst')).toBe(true);
  expect(empty.calls.at(-1)).toEqual(['focus', 'composer']);
  empty.act('saveDraftLater');
  expect(empty.sends).toEqual([]);

  const text = recentsFixture({ text: 'Send this later' });
  text.act('togglePanel');
  text.act('panelSendLater');
  expect(text.read('nav')).toMatchObject([{}, {}, { name: 'later', params: ['!sample'] }]);
  expect(text.read('panelDock')).toBe(0);
  expect(text.sends).toEqual([]);

  const unsupported = recentsFixture({ text: 'Draft stays here', schedule: false });
  unsupported.act('togglePanel');
  expect(unsupported.read('panelLater')).toBe(false);
  unsupported.act('panelSendLater');
  expect(unsupported.read('panel')).toBe(true);
  unsupported.set({ composerSurface: { desktop: true, ios: false }, laterInfo: { room: '!sample', can: true } });
  expect(unsupported.read('panelLater')).toBe(false);
});
