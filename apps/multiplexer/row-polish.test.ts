import { expect, test } from 'bun:test';
import { attr, paths, view, type Node } from './contract-harness.ts';

// every node under a component whose line matches.
const all = (file: string, head: string, match: RegExp) => paths(view(file, head), code => match.test(code)).map(p => p.at(-1)!);
const app = (match: RegExp) => all('app.contract', 'component Multiplexer', match);

test('the composer, its sending copy and the sample composer draw at the body size', () => {
  const fields = app(/^(textarea id="(composer|sample-composer)"|text flightDraft )/);
  // the desktop and iOS fields, the sending copy that stands in for them, and the sample's.
  expect(fields.length).toBe(4);
  for (const field of fields) {
    // a line-height without its own font-size draws Exact's 16 point fallback at another size.
    expect(attr(field, 'font-size'), field.code).toBe('"-exact-body"');
    expect(attr(field, 'line-height'), field.code).toBe('1.25');
  }
  // the field's padding is what makes it as tall as the circles beside it: it does not change.
  for (const field of fields.filter(f => f.code.startsWith('textarea'))) expect(field.code).toContain('padding="13px 0"');
});

const face = (match: RegExp) => all('app.contract', 'component RoomFace', match);

test('a phone inbox row is at least 80 points from the text in the face, not from cell padding', () => {
  const [text] = face(/^column flex=1 min-width=0 gap=2/);
  // a minimum, never a height: large text grows the row. Its padding counts inside the 80.
  expect(text!.code).toContain('min-height=(desktop ? "auto" : "80px")');
  expect(attr(text!, 'box-sizing')).toBe('"border-box"');
  expect(attr(text!, 'justify-content')).toBe('"center"');
  expect(attr(text!, 'height')).toBeUndefined();
  // the parts that set the old height stay as they were: the picture, its gap and the text's padding.
  expect(face(/^view position="relative"/)[0]!.code).toContain('margin=(desktop ? "7px 10px 7px 0" : "8px 10px 8px 0")');
  expect(face(/^column flex=1 min-width=0 gap=2/)[0]!.code).toContain('padding=(desktop ? "7px 0" : "8px 0")');
  // the cells keep their 16 point side margins: a row never writes a vertical padding on them.
  const cells = app(/^(link href=path\("room"|button appearance="none" press=(toggleChosen|openExample)\(r\.id\))/);
  // selecting, desktop, the swipe row and the sample row.
  expect(cells.length).toBe(4);
  for (const cell of cells) expect(cell.code).toMatch(/padding="0 1[26]px"/);
});

test('the unread pill is 18.5 points at least each way, with no border, and grows with its count and text', () => {
  const [pill] = all('appearance.contract', 'component AccentBadge', /^row background-color=/);
  expect(attr(pill!, 'border')).toBeUndefined();
  expect(attr(pill!, 'min-height')).toBe('18.5');
  expect(attr(pill!, 'min-width')).toBe('18.5');
  // minimums only, so large text and long counts are never clipped.
  expect(attr(pill!, 'height')).toBeUndefined();
  expect(attr(pill!, 'width')).toBeUndefined();
  expect(attr(pill!, 'box-sizing')).toBe('"border-box"');
  expect(attr(pill!, 'border-radius')).toBe('999');
  expect(attr(pill!, 'align-items')).toBe('"center"');
  expect(attr(pill!, 'justify-content')).toBe('"center"');
  // the paddings are in the pill's own ems, so it needs the count's font.
  expect(attr(pill!, 'font')).toBe('"-exact-caption1"');
  expect(pill!.code).toContain('padding=(label.length > 1 ? "0 0.5em" : "0 0.28em")');
  // the fills stay: muted grey, else the accent.
  expect(pill!.code).toContain('background-color=(muted ? "-exact-tertiary-fill" : appearance.bubble)');
});

// SF's line metrics, per em: the baseline alignment sets the mark's bottom on the text's baseline,
// and a line of text is centred (ascender - descender) / 2 above it.
const ascender = 0.952, descender = 0.241;

test('the inbox receipt mark is centred on the preview line at Medium, default and large text', () => {
  const [mark] = paths(view('app.contract', 'component RoomFace'), code => code.startsWith('ReceiptMark('));
  const [row, , wrap] = mark!.slice(-4);
  expect(attr(row!, 'align-items')).toBe('"baseline"');
  expect(attr(wrap!, 'position')).toBe('"relative"');
  const drop = Number(/^"([\d.]+)em"$/.exec(attr(wrap!, 'top')!)![1]);
  // the mark keeps its size.
  expect(mark!.at(-1)!.code).toContain('size=0.95');
  // subheadline at Medium, at the default, and at the two large sizes above it.
  for (const size of [14, 15, 19, 21]) {
    const markCentre = 0.95 * size / 2 - drop * size;
    const textCentre = (ascender - descender) / 2 * size;
    expect(Math.abs(markCentre - textCentre), `${size}`).toBeLessThanOrEqual(0.5);
  }
});

test("a merged chat's logos share one capsule, divided, at 11 points", () => {
  const badges = view('network.contract', 'component NetworkBadges');
  const [pill] = paths(badges, code => code.startsWith('row position="absolute"')).map(p => p.at(-1)!);
  expect(attr(pill!, 'border-radius')).toBe('999');
  expect(attr(pill!, 'right')).toBe('-6');
  expect(attr(pill!, 'bottom')).toBe('-2');
  expect(pill!.code).toContain('padding="2px 3px"');
  expect(pill!.code).toContain('border="1px solid -exact-background"');
  expect(attr(pill!, 'background-color')).toBe('"-exact-secondary-background"');
  expect(attr(pill!, 'testId')).toBe('identifier');
  // both networks, in their order, each spoken by its name, with a hairline between them.
  const [loop] = pill!.children;
  expect(loop!.code).toBe('for n, i in networks key=n');
  const [between, logo] = loop!.children;
  expect(between!.code).toBe('if i > 0');
  expect(between!.children[0]!.code).toContain('width="-exact-hairline" height=11');
  expect(between!.children[0]!.code).toContain('margin="0 1.5px"');
  expect(logo!.code).toBe('image `assets/networks/${n}.png` width=11 height=11 flex-shrink=0 aria-label=networkName(n)');
});

test('a single network badge is as it was', () => {
  const single = view('network.contract', 'component NetworkBadge');
  const [box] = paths(single, code => code.startsWith('view position="absolute"')).map(p => p.at(-1)!);
  expect(box!.code).toBe('view position="absolute" right=-1 bottom=-1 padding=2 border-radius=6 background-color="-exact-background" display="flex" testId=identifier');
  expect(box!.children.map(c => c.code)).toEqual(['image `assets/networks/${network}.png` width=16 height=16 aria-label=networkName(network)']);
});

test('the composer glass is never shorter than the 48 point circles beside it', () => {
  const glasses = app(/^column .*backgroundMaterial="glass" .*press=(pressField|focusExample)/);
  // the chat's and the sample's; the sending copy sits in the chat's, so it takes the same height.
  expect(glasses.length).toBe(2);
  for (const glass of glasses) {
    expect(attr(glass, 'min-height'), glass.code).toBe('48');
    expect(attr(glass, 'justify-content'), glass.code).toBe('"center"');
    // a height would stop it growing with its lines and the text size.
    expect(attr(glass, 'height'), glass.code).toBeUndefined();
  }
  const copy = paths(view('app.contract', 'component Multiplexer'), code => code.startsWith('text flightDraft'));
  expect(copy.length).toBe(1);
  expect(copy[0]!.some(n => n.code === glasses[1]!.code)).toBe(true);
});
