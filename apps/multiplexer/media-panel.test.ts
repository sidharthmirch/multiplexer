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
