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
