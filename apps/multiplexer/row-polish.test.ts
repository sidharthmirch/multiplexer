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
