export type RankedRow = { kind: string; id: string; order: string };

const alphabet = 'abcdefghijklmnopqrstuvwxyz';
const maxLength = 64;
const base = BigInt(alphabet.length);
const limit = base ** BigInt(maxLength);
const zero = BigInt(0);
const one = BigInt(1);
const two = BigInt(2);

// Right-padding with a's maps lexical order to integer order. Since stored ranks
// cannot end in 'a', trimming that padding gives each positive value one spelling.
function rankValue(rank: string): bigint {
  let value = zero;
  for (const letter of rank) value = value * base + BigInt(alphabet.indexOf(letter));
  return value * base ** BigInt(maxLength - rank.length);
}

function rankString(value: bigint, length: number): string {
  let rank = '';
  for (let i = 0; i < length; i++) {
    rank = alphabet[Number(value % base)] + rank;
    value /= base;
  }
  return rank.replace(/a+$/, '');
}

function spreadRanks(lower: bigint, upper: bigint, count: number): string[] | null {
  const size = BigInt(count);
  if (upper - lower <= size) return null;

  // Use the shortest precision with room, and space the new ranks evenly on its grid.
  let step = limit;
  for (let length = 1; length <= maxLength; length++) {
    step /= base;
    const first = lower / step + one;
    const last = (upper - one) / step;
    if (last - first + one >= size) {
      return Array.from({ length: count }, (_, i) =>
        rankString(first - one + (last - first + two) * BigInt(i + 1) / (size + one), length));
    }
  }
  return null;
}

export function rankBetween(prev: string, next: string): string | null {
  return spreadRanks(rankValue(prev), next === '' ? limit : rankValue(next), 1)?.[0] ?? null;
}

const isInbox = (row: RankedRow) => row.kind === 'list' && row.id === 'inbox';

// Indices refer to the current sorted rows and the moved row's final position.
export function planReorder(rows: readonly RankedRow[], fromIndex: number, toIndex: number): RankedRow[] {
  const firstMovable = rows.findIndex(isInbox) + 1;
  if (fromIndex === toIndex || !Number.isInteger(fromIndex) || !Number.isInteger(toIndex) ||
      fromIndex < firstMovable || toIndex < firstMovable || fromIndex >= rows.length || toIndex >= rows.length) return [];

  const reordered = rows.slice();
  const [moved] = reordered.splice(fromIndex, 1);
  reordered.splice(toIndex, 0, moved!);
  const values = reordered.map(row => rankValue(row.order));

  // First try writing just the moved row. If the gap is tied or full, find the
  // smallest contiguous run around the insertion that can fit between its neighbours.
  for (let size = 1; size <= rows.length - firstMovable; size++) {
    const firstStart = Math.max(firstMovable, toIndex - size + 1);
    const lastStart = Math.min(toIndex, rows.length - size);
    for (let start = firstStart; start <= lastStart; start++) {
      const end = start + size;
      const ranks = spreadRanks(values[start - 1] ?? zero, values[end] ?? limit, size);
      if (ranks) {
        return reordered.slice(start, end).flatMap(({ kind, id, order }, i) =>
          order === ranks[i] ? [] : [{ kind, id, order: ranks[i]! }]);
      }
    }
  }
  return [];
}
