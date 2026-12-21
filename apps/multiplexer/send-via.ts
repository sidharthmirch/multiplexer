export type SendViaTab = {
  id: string;
  network: string;
  numberLabel: string;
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

const baseLabel = (tab: SendViaTab): string => {
  const named = tab.numberLabel.trim();
  return named !== '' ? named : networkName(tab.network);
};

/**
 * Other rooms of a merged chat offered as one-shot "Send via <label>" items.
 * Uses #8's tab label (numberLabel before networkName) and disambiguates
 * collisions across the merged chat's tabs so every item stays distinct from
 * siblings and from the active tab.
 */
export function sendViaChoices(tabs: readonly SendViaTab[], openRoom: string): SendViaChoice[] {
  if (!openRoom || tabs.length < 2) return [];
  const seen = new Set<string>();
  const unique = tabs.filter((tab) => {
    if (!tab.id || seen.has(tab.id)) return false;
    seen.add(tab.id);
    return true;
  });
  if (unique.length < 2 || !unique.some((tab) => tab.id === openRoom)) return [];

  const bases = unique.map(baseLabel);
  const networksByBase = new Map<string, Set<string>>();
  for (let i = 0; i < unique.length; i++) {
    const base = bases[i]!;
    let networks = networksByBase.get(base);
    if (!networks) {
      networks = new Set<string>();
      networksByBase.set(base, networks);
    }
    networks.add(unique[i]!.network);
  }

  const expanded = unique.map((tab, i) => {
    const base = bases[i]!;
    return (networksByBase.get(base)?.size ?? 0) > 1
      ? `${base} (${networkName(tab.network)})`
      : base;
  });

  const totalByLabel = new Map<string, number>();
  for (const label of expanded) {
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
    const raw = expanded[i]!;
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
