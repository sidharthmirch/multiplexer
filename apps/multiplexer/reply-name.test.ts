import { expect, test } from 'bun:test';

const read = (name: string) => Bun.file(new URL(`./${name}.contract`, import.meta.url)).text();
const app = await read('app');
const bubble = await read('bubble');

const js = (expr: string) => expr.replace(/\bnot\b/g, '!').replace(/\band\b/g, '&&').replace(/(!=|==)/g, '$1=');
const inset = (name: string) => new Function('m', `return (${js(app.match(new RegExp(`^fn ${name}\\(m: Message\\): number = (.*)$`, 'm'))![1]!)});`);
// the sender name's end padding, as the transcript sets it.
const nameRow = app.match(/^ +text m\.senderName .*padding-left=\(thread\.group .*$/m)![0];
const nameEnd = (m: object): number => {
  const call = nameRow.match(/padding-right=(\w+)\(m\)/)?.[1];
  return call === undefined ? 0 : inset(call)(m) as number;
};

// how far in from the quote's outer edge the connector's stroke reaches: its box centres the drawing.
const quote = bubble.split('component Quote\n')[1]!.split('\ncomponent ')[0]!;
const box = Number(quote.match(/view width=(\d+) height=44/)![1]);
const drawing = Number(quote.match(/svg width=(\d+) height=26/)![1]);
const reach = (box - drawing) / 2 + drawing;

const reply = { replyRoot: '$root', replyEvent: '$parent', replyOwn: true, isOwn: false, isDeleted: false, waitingForKey: false };

test('a sender name under a quote of your message ends before the connector', () => {
  expect(reach).toBe(50);
  expect(nameEnd(reply)).toBeGreaterThan(reach);
});

test('a sender name keeps the full width with no connector on the right', () => {
  // a quote of someone else's message has its connector on the left.
  expect(nameEnd({ ...reply, replyOwn: false })).toBe(0);
  for (const none of [{ replyRoot: '' }, { replyEvent: '' }, { isDeleted: true }, { waitingForKey: true }]) {
    expect(nameEnd({ ...reply, ...none })).toBe(0);
  }
});
