import { expect, test } from 'bun:test';
import { readFileSync } from 'node:fs';
import { join } from 'node:path';

function source(name: string) {
  return readFileSync(join(import.meta.dir, '../matrix-core/Sources/MatrixCore', name + '.swift'), 'utf8');
}

test('rooms resolves after raw deletion checks and before receipts and merges', () => {
  const rooms = source('MatrixAccount').split('private func readRooms(')[1].split('return rooms')[0];
  let offset = 0;
  for (const step of [
    'case .remote(', 'summary.fillLast(timestamp: timestamp', 'latest.fill(&summary)',
    'if summary.lastMessage != "Message deleted"', 'case .callInvite, .rtcNotification:',
    'break', 'case .msgLike, .roomMembership, .profileChange, .state,',
    '.failedToParseMessageLike, .failedToParseState:', 'hasNewestSendEcho(at: timestamp)', 'found.seen == timestamp', 'if case .msgLike = content',
    'if !ownEcho { summary.lastTimestamp = found.timestamp }', 'found.fill(&summary)', 'raw: timestamp',
    'if !ownEcho {', 'summary.lastTimestamp = held ?? timestamp', 'unknown.append(request)', 'case .local(',
    'case .none:', '(found.seen ?? 0) == 0', 'found.fill(&summary)', 'raw: 0',
    'previewStatus(room, info: info, timestamp: summary.lastTimestamp', 'rooms.append(summary)', 'rooms = inMessageOrder(rooms)',
    'receipts.remember(rooms)', 'fillMerges(&rooms, loading: loading)',
  ]) {
    const index = rooms.indexOf(step, offset);
    expect(index, step).toBeGreaterThanOrEqual(offset);
    offset = index + step.length;
  }
});
