import { expect, test } from 'bun:test';
import { contract } from './contract-harness.ts';

test.each([
  'composer.attachments == sent', 'composer.attachments==sent',
  'composer.attachments == saved.attachments', 'composer.attachments==saved.attachments',
])('%s compares the lists by value, strictly', src => {
  const equal = (attachments: object[], sent: object[]) =>
    contract().eval(src, { composer: { attachments }, sent, saved: { attachments: sent } });
  expect(equal([{ name: 'a' }], [{ name: 'a' }])).toBe(true);
  expect(equal([{ name: 'a' }], [{ name: 'b' }])).toBe(false);
  // a field that is missing is not one that holds undefined.
  expect(equal([{ name: 'a' }], [{ name: 'a', caption: undefined }])).toBe(false);
});
