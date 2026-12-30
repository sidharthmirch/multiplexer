import { expect, test } from 'bun:test';
import { attr, content, contract, paths, view } from './contract-harness.ts';

const filenames = [
  { length: 'two-line', name: 'Fixture address book export.vcf' },
  { length: 'very long', name: `${'FixtureAddressBookExport'.repeat(8)}.vcf` },
];
const app = contract();
const transcript = view('app.contract', 'list id="transcript"');
const [filePath] = paths(transcript, code => code.startsWith('FileBubble('));
const file = filePath!.at(-1)!;
const column = view('attach.contract', 'column min-width=0 max-width="100%" align-self=(stacked');
const [filename, detail] = column.children;

const cases = filenames.flatMap(fixture => ['sent', 'received'].map(direction => ({ ...fixture, direction })));
test.each(cases)('$direction file bubble sizes its $length filename above the detail', ({ name, direction }) => {
  const isOwn = direction === 'sent';
  const m = { fileName: name, fileSize: 1200, isOwn };
  const props = {
    name: app.eval(attr(file, 'name')!, { m }),
    size: app.eval(attr(file, 'size')!, { m }),
    outgoing: app.eval(attr(file, 'outgoing')!, { m }),
  };
  expect(props).toEqual({ name, size: 1200, outgoing: isOwn });
  expect(app.eval(content(filename!), props)).toBe(name);
  expect(attr(filename!, 'font-size')).toBe('"1rem"');
  expect(attr(filename!, 'overflow-wrap')).toBe('"break-word"');
  expect(app.eval(content(detail!), props)).toBe('VCF · 1 KB');
  expect(attr(detail!, 'font')).toBe('"-exact-footnote"');
});
