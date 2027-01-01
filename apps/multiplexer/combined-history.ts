export type HistoryMessage = { event: string; time: number; body: string; own: boolean };
export type HistorySource = { room: string; network: string; hasOlder: boolean; failed: boolean; messages: HistoryMessage[] };

export function combinedHistoryRows(pages: HistorySource[]) {
  const sources = pages.map(({ room, network, hasOlder, failed }, index) => {
    const repeated = pages.filter((page) => page.network === network);
    const alias = repeated.length > 1 ? String(pages.slice(0, index).filter((page) => page.network === network).length + 1) : '';
    return { room, network, hasOlder, failed, alias };
  });
  const rows = new Map<string, HistoryMessage & { key: string; room: string; network: string; alias: string }>();
  for (const [index, page] of pages.entries()) {
    for (const message of page.messages) {
      // A queued local row is not part of the server's history.
      if (!message.event) continue;
      const key = JSON.stringify([page.room, message.event]);
      rows.set(key, { ...message, key, room: page.room, network: page.network, alias: sources[index].alias });
    }
  }
  const byId = (a: string, b: string) => a < b ? -1 : a > b ? 1 : 0;
  return {
    sources,
    rows: [...rows.values()].sort((a, b) => a.time - b.time || byId(a.room, b.room) || byId(a.event, b.event)),
  };
}
