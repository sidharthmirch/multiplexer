export type SendViaTab = {
  id: string;
  network: string;
};

export type SendViaChoice = {
  id: string;
  network: string;
  label: string;
};

// a Map, not a record: Exact 3's runtime refuses dynamic keys on records, and a network named
// like an Object property ("constructor") must not find one.
const NETWORK_NAMES = new Map<string, string>([
  ['whatsapp', 'WhatsApp'],
  ['instagram', 'Instagram'],
  ['messenger', 'Messenger'],
  ['telegram', 'Telegram'],
  ['signal', 'Signal'],
  ['discord', 'Discord'],
  ['linkedin', 'LinkedIn'],
  ['matrix', 'Matrix'],
]);

const networkName = (network: string): string => NETWORK_NAMES.get(network) ?? network;

// Count the active tab too so duplicate networks keep stable ordinals when switching tabs.
export function sendViaChoices(tabs: readonly SendViaTab[], openRoom: string): SendViaChoice[] {
  if (!openRoom || tabs.length < 2) return [];
  const seen = new Set<string>();
  const unique = tabs.filter((tab) => {
    if (!tab.id || seen.has(tab.id)) return false;
    seen.add(tab.id);
    return true;
  });
  if (unique.length < 2 || !unique.some((tab) => tab.id === openRoom)) return [];

  const labels = unique.map(t => networkName(t.network));
  const totalByLabel = new Map<string, number>();
  for (const label of labels) {
    totalByLabel.set(label, (totalByLabel.get(label) ?? 0) + 1);
  }

  const used = new Set<string>();
  for (const [label, count] of totalByLabel) {
    if (count === 1) used.add(label);
  }

  const nextOrdinal = new Map<string, number>();
  const result: SendViaChoice[] = [];
  for (let i = 0; i < unique.length; i++) {
    const tab = unique[i]!;
    const raw = labels[i]!;
    let label = raw;
    if ((totalByLabel.get(raw) ?? 0) > 1) {
      let n = (nextOrdinal.get(raw) ?? 0) + 1;
      label = `${raw} ${n}`;
      while (used.has(label)) {
        n++;
        label = `${raw} ${n}`;
      }
      nextOrdinal.set(raw, n);
      used.add(label);
    }
    if (tab.id !== openRoom) {
      result.push({ id: tab.id, network: tab.network, label });
    }
  }
  return result;
}
