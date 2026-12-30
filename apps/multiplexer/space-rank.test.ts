import { expect, test } from 'bun:test';
import { planReorder, rankBetween, type RankedRow } from './space-rank.ts';

const inbox: RankedRow = { kind: 'list', id: 'inbox', order: 'a' };
const row = (id: string, order: string): RankedRow => ({ kind: 'label', id, order });

function expectRank(value: string) {
  expect(value).toMatch(/^[a-z]{1,64}$/);
  expect(value.endsWith('a')).toBe(false);
}

function apply(rows: RankedRow[], writes: RankedRow[]): RankedRow[] {
  for (const write of writes) {
    expectRank(write.order);
    expect([write.kind, write.id]).not.toEqual(['list', 'inbox']);
  }
  return rows.map(r => writes.find(w => w.kind === r.kind && w.id === r.id) ?? r)
    .sort((a, b) => a.order < b.order ? -1 : a.order > b.order ? 1 : 0);
}

test('rankBetween handles empty bounds, adjacent letters, and prefixes', () => {
  for (const [prev, next] of [
    ['', ''], ['', 'b'], ['z', ''], ['b', 'd'], ['b', 'c'], ['b', 'bb'],
    ['b', 'baaab'], ['baaab', 'baabb'], ['azz', 'b'],
  ] as const) {
    const rank = rankBetween(prev, next)!;
    expectRank(rank);
    expect(rank > prev).toBe(true);
    if (next) expect(rank < next).toBe(true);
  }
  expect(rankBetween('b', 'd')).toBe('c');
  expect(rankBetween('h', 'h')).toBeNull();
  expect(rankBetween('j', 'h')).toBeNull();
  expect(rankBetween('b', `b${'a'.repeat(62)}b`)).toBeNull();
  expect(rankBetween('z'.repeat(64), '')).toBeNull();
});

test('open gaps at the start, middle and end need exactly one write', () => {
  const rows = [inbox, row('archive', 'b'), row('work', 'd'), row('family', 'h'), row('friends', 'j')];
  for (const [to, want] of [
    [1, ['inbox', 'friends', 'archive', 'work', 'family']],
    [2, ['inbox', 'archive', 'friends', 'work', 'family']],
  ] as const) {
    const writes = planReorder(rows, 4, to);
    expect(writes.map(w => w.id)).toEqual(['friends']);
    expect(apply(rows, writes).map(r => r.id)).toEqual([...want]);
  }
  const writes = planReorder(rows, 1, 4);
  expect(writes.map(w => w.id)).toEqual(['archive']);
  expect(apply(rows, writes).map(r => r.id)).toEqual(['inbox', 'work', 'family', 'friends', 'archive']);
});

test('a tied or saturated gap re-ranks only the smallest run that fits', () => {
  for (const [lastLeft, firstRight] of [['h', 'h'], ['h', `h${'a'.repeat(62)}b`]]) {
    const rows = [inbox, row('early', 'b'), row('left', lastLeft), row('right', firstRight), row('moved', 'k'), row('late', 'z')];
    const writes = planReorder(rows, 4, 3);
    expect(writes.map(w => w.id)).toEqual(['left', 'moved']);
    const updated = apply(rows, writes);
    expect(updated.map(r => r.id)).toEqual(['inbox', 'early', 'left', 'moved', 'right', 'late']);
    expect(updated.filter(r => ['inbox', 'early', 'right', 'late'].includes(r.id))).toEqual([rows[0]!, rows[1]!, rows[3]!, rows[5]!]);
  }
});

test('200 consecutive drops into a narrowing gap preserve the requested order and valid ranks', () => {
  let rows = [inbox, row('left', 'b'), row('right', `b${'a'.repeat(61)}zb`), row('one', 'h'), row('two', 'j')];
  let rebalanced = false;
  for (let i = 0; i < 200; i++) {
    const from = rows.length - 1;
    const expected = rows.map(r => r.id);
    expected.splice(2, 0, expected.pop()!);
    const writes = planReorder(rows, from, 2);
    expect(writes.length).toBeGreaterThan(0);
    rebalanced ||= writes.length > 1;
    rows = apply(rows, writes);
    expect(rows.map(r => r.id)).toEqual(expected);
    expect(rows[0]).toEqual(inbox);
  }
  expect(rebalanced).toBe(true);
});

test('Inbox cannot be moved or displaced, and no-op and invalid indices emit no writes', () => {
  const rows = [inbox, row('inbox', 'b'), row('other', 'h')];
  for (const [from, to] of [[0, 1], [2, 0], [1, 1], [-1, 1], [1, 3], [1, 1.5]] as const) {
    expect(planReorder(rows, from, to)).toEqual([]);
  }
  expect(planReorder(rows, 1, 2).map(r => [r.kind, r.id])).toEqual([['label', 'inbox']]);
});
