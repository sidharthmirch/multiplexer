import { expect, test } from 'bun:test';
import { contract, view } from './contract-harness.ts';
import { linkOf, runsFromSpans, siteOf } from './links.ts';

const href = 'https://example.com/docs';
const rich = (text: string, target = href) => runsFromSpans([{ kind: 'link', text, href: target }])[0];
const plain = (text: string) => runsFromSpans([{ kind: 'text', text }]);

test('mentions keep their text and kind without becoming clickable or generating previews', () => {
  const runs = runsFromSpans([
    { kind: 'text', text: '👋 ' },
    { kind: 'mentionOwn', text: '@Zoë', href: 'https://matrix.to/#/@zoe:example.org' },
    { kind: 'text', text: ', ' },
    { kind: 'mention', text: '@www.example.org' },
    { kind: 'roomMention', text: '@room' },
  ]);
  expect(runs.map(({ kind, text, href }) => [kind, text, href])).toEqual([
    ['text', '👋 ', ''], ['mentionOwn', '@Zoë', ''], ['text', ', ', ''],
    ['mention', '@www.example.org', ''], ['roomMention', '@room', ''],
  ]);
  expect(linkOf(runs).previewUrl).toBe('');
});
const shown = (text: string, target = href) => {
  const { kind, text: label, confirm } = rich(text, target);
  return { kind, label, confirm };
};

test.each([
  ['harmless prose', 'Read the documentation', href, 'Read the documentation', false],
  ['PDF filename', 'report.pdf', href, 'report.pdf', false],
  ['technical name', 'Node.js', href, 'Node.js', false],
  ['Markdown filename', 'README.md', href, 'README.md', false],
  ['matching URL', href, href, href, false],
  ['www. still matches', 'www.example.com', href, 'www.example.com', false],
  ['mismatched domain in prose', 'Read the guide on bank.example', href, 'Read the guide on bank.example (example.com)', false],
  ['mismatched whole URL', 'https://bank.example', href, 'https://bank.example (example.com)', true],
  ['mismatched whole domain', 'bank.example', href, 'bank.example (example.com)', true],
  ['trailing DNS dot', 'HTTPS://EXAMPLE.COM.', 'https://www.example.com./docs', 'HTTPS://EXAMPLE.COM.', false],
  ['username in authority', 'Read the guide', 'https://bank.example@example.com/docs', 'Read the guide (example.com)', true],
  ['username and password', 'Read the guide', 'https://user:pass@example.com/docs', 'Read the guide (example.com)', true],
  ['HTTPS downgrade', href, 'http://example.com/docs', `${href} (example.com)`, true],
  ['Cyrillic homograph', 'https://apple.com', 'https://аpple.com', 'https://apple.com (xn--pple-43d.com)', true],
  ['bidi RLO', 'Read \u202Ethe guide\u200B', href, 'Read the guide (example.com)', true],
  ['mismatched mail address', 'help@bank.example', 'mailto:other@example.com?subject=Hello', 'help@bank.example (other@example.com)', true],
  ['harmless mail label', 'Email support', 'mailto:help@example.com', 'Email support', false],
] as const)('%s', (_, label, target, display, confirm) => {
  expect(shown(label, target)).toEqual({ kind: 'link', label: display, confirm });
});

test('javascript is inert even if its label is a web URL', () => {
  expect(rich(href, '\t\x7fJaVaScRiPt:alert(1)\r')).toMatchObject({ kind: 'text', text: href, href: '', confirm: false });
});

test('data and file anchors remain inert', () => {
  for (const target of ['data:text/plain,example', 'file:///example.txt']) {
    expect(shown('Open the example', target)).toEqual({ kind: 'text', label: 'Open the example', confirm: false });
  }
});

test('a mixed-script address visibly discloses its own punycode destination', () => {
  expect(shown('https://аpple.com', 'https://xn--pple-43d.com')).toEqual({
    kind: 'link', label: 'https://аpple.com (xn--pple-43d.com)', confirm: true,
  });
});

test('the allowlist accepts exact schemes and requires a web host', () => {
  for (const target of [
    'vbscript:example', 'blob:https://example.com/id', 'about:blank', 'matrix:u/example', 'custom:example',
    '//example.com', 'https://', 'https:///example.com', 'ht\ttps://example.com',
  ]) expect(rich('Open', target).href).toBe('');
  expect(rich('Open', '\x00  hTTps://example.com\x7f ').href).toBe('hTTps://example.com');
  expect(rich('Call support', 'TEL:+12125550123')).toMatchObject({ kind: 'link', confirm: false });
  expect(rich('+1 (212) 555-0123', 'tel:+12125550124')).toMatchObject({
    text: '+1 (212) 555-0123 (+12125550124)', confirm: true,
  });
});

test('autolinking stays outside anchor, mention and literal boundaries', () => {
  const spans = [
    { kind: 'link', text: 'Read https://bank.example', href },
    { kind: 'mention', text: ' https://example.org ' },
    { kind: 'literal', text: 'https://example.net' },
    { kind: 'text', text: ' and www.example.edu.' },
  ] as const;
  const runs = runsFromSpans([...spans]);
  expect(runs.filter((run) => run.kind === 'link').map(({ href }) => href)).toEqual([href, 'https://www.example.edu']);
  expect(runs[0].text).toBe('Read https://bank.example (example.com)');
  expect(runs[4].text).toBe('www.example.edu');
  expect(runs[5].text).toBe('.');
});

test('Matrix mention display names stay inert even when written as web addresses', () => {
  const labels = ['@alice:company.com', 'company.com', 'www.company.com', 'https://company.com'];
  for (const kind of ['literal', 'mention'] as const) {
    const runs = runsFromSpans(labels.map((text) => ({ kind, text })));
    expect(runs).toEqual(labels.map((text, id) => ({
      id: String(id), kind: kind === 'literal' ? 'text' : kind, text, href: '', confirm: false, destination: '',
    })));
    expect(linkOf(runs).previewUrl).toBe('');
  }
});

test('link labels preserve emoji and word joiners while spoof checks ignore them', () => {
  for (const label of ['👨‍👩‍👧‍👦', '🧑‍💻', '🏳️‍🌈', 'می\u200Cروم']) {
    expect(rich(label)).toMatchObject({ text: label, confirm: false });
  }
  for (const joiner of ['\u200C', '\u200D']) {
    const label = `bank.${joiner}example`;
    expect(rich(label)).toMatchObject({ text: `${label} (example.com)`, confirm: true });
  }
});

test('credentials are absent from the visible label and a raw credential link keeps its text above the card', () => {
  const target = 'https://user:pass@example.com/docs';
  const runs = plain(target);
  expect(runs[0]).toMatchObject({ text: `${href} (example.com)`, href: target, confirm: true, destination: 'example.com' });
  expect(linkOf(runs).linkOnly).toBe(false);
  expect(rich('Read this', 'https://@example.com').confirm).toBe(true);
});

test('only the bare URL itself can be replaced by the card', () => {
  expect(linkOf(plain('  www.example.com/docs\n')).linkOnly).toBe(true);
  expect(linkOf([rich(href)])).toEqual({ previewUrl: href, linkOnly: true, linkSite: 'example.com' });
  expect(linkOf([rich('The docs')])).toEqual({ previewUrl: href, linkOnly: false, linkSite: 'example.com' });
  expect(linkOf([rich('https://example.com')]).linkOnly).toBe(false);
  expect(linkOf(plain(`See ${href}`)).linkOnly).toBe(false);
  expect(linkOf(plain(`${href} https://other.example`))).toEqual({ previewUrl: href, linkOnly: false, linkSite: 'example.com' });
  expect(linkOf([rich('Email', 'mailto:help@example.com'), rich(href)])).toEqual({
    previewUrl: href, linkOnly: false, linkSite: 'example.com',
  });
});

test('only actual web link runs supply a preview and the site comes from the destination', () => {
  expect(linkOf(plain('hello'))).toEqual({ previewUrl: '', linkOnly: false, linkSite: '' });
  expect(linkOf([{ ...rich('Label'), kind: 'text' }]).previewUrl).toBe('');
  expect(siteOf('mailto:a@b.c')).toBe('');
  expect(siteOf('not a url')).toBe('');
  expect(siteOf('https://WWW.Example.COM./x')).toBe('example.com');
});

test('the held-message menu copies the preview URL or falls back to the first actual link', async () => {
  const app = await Bun.file(new URL('./app.contract', import.meta.url)).text();
  const menu = await Bun.file(new URL('./menu.contract', import.meta.url)).text();
  expect(app).toContain('canCopyLink=(heldLink != "")');
  expect(app).toContain('copyLink=copyHeldLink');
  expect(menu).toMatch(/if canCopyLink\s+MenuRow\(label="Copy Link", .*press=copyLink/u);

  const mail = rich('Email', 'mailto:help@example.com');
  const ui = contract({ heldMessage: { previewUrl: href, runs: [mail, rich('Docs')] } });
  ui.act('copyHeldLink');
  expect(ui.calls).toContainEqual(['copyText', href]);
  ui.set({ heldMessage: { previewUrl: '', runs: [...plain('Intro '), mail] } });
  ui.act('copyHeldLink');
  expect(ui.calls).toContainEqual(['copyText', mail.href]);
  ui.set({ heldMessage: { previewUrl: '', runs: plain('No link') } });
  expect(ui.read('heldLink')).toBe('');
});

test('rich link taps dispatch to the confirmation dialog and its Open, Copy Link and Cancel actions', async () => {
  const [app, details] = await Promise.all(['app', 'details']
    .map((name) => Bun.file(new URL(`./${name}.contract`, import.meta.url)).text()));
  expect(app).toContain('open=openMessageLink');
  expect(details.match(/press=open\(r\)/gu)).toHaveLength(2);
  const dialog = view('app.contract', 'dialog id="confirm-link"');
  expect(dialog.code).toContain('role="alertdialog" aria-label="Open Link?" close=clearLinkConfirmation');
  expect(dialog.children.slice(0, 2).map(({ code }) => code)).toEqual([
    'text `Destination: ${confirmLinkDestination}`', 'text confirmLinkHref',
  ]);
  expect(dialog.children.slice(2).map(({ code, children }) => [code.split(' ')[1], children[0].code])).toEqual([
    ['press=openConfirmedLink', 'text "Open"'],
    ['press=copyConfirmedLink', 'text "Copy Link"'],
    ['commandfor="confirm-link"', 'text "Cancel"'],
  ]);
  expect(dialog.children.at(-1)?.code).toContain('command="close"');

  const ui = contract({ browser: { overApp: false } });
  ui.act('openMessageLink', rich('https://bank.example'));
  expect(ui.calls).toEqual([['showModal', 'confirm-link']]);
  expect(ui.read('confirmLinkHref')).toBe(href);
  expect(ui.read('confirmLinkDestination')).toBe('example.com');
  ui.act('copyConfirmedLink');
  expect(ui.calls.at(-1)).toEqual(['copyText', href]);
  ui.act('openConfirmedLink');
  expect(ui.calls.at(-1)).toEqual(['openURL', href]);
  ui.act('clearLinkConfirmation');
  expect(ui.read('confirmLinkHref')).toBe('');
  ui.calls.length = 0;
  ui.act('openMessageLink', rich('The docs'));
  expect(ui.calls).toEqual([['openURL', href]]);
});
