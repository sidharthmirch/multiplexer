import { networkName } from './network-name.ts';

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

// Numbering includes the active tab so switching tabs keeps every label stable.
export function sendViaChoices(tabs: readonly SendViaTab[], openRoom: string): SendViaChoice[] {
  if (!openRoom || tabs.length < 2) return [];
  const unique = new Map<string, SendViaChoice>();
  const networkByLabel = new Map<string, string | null>();
  for (const { id, network, numberLabel } of tabs) {
    if (!id || unique.has(id)) continue;
    const label = numberLabel.trim() || networkName(network);
    unique.set(id, { id, network, label });
    if (!networkByLabel.has(label)) networkByLabel.set(label, network);
    else if (networkByLabel.get(label) !== network) networkByLabel.set(label, null);
  }
  if (unique.size < 2 || !unique.has(openRoom)) return [];

  const counts = new Map<string, number>();
  for (const choice of unique.values()) {
    if (networkByLabel.get(choice.label) === null) choice.label += ` (${networkName(choice.network)})`;
    counts.set(choice.label, (counts.get(choice.label) ?? 0) + 1);
  }

  // Reserve unique custom labels such as "Work 1" before numbering duplicates.
  const used = new Set([...counts].filter(([, count]) => count === 1).map(([label]) => label));
  const nextOrdinal = new Map<string, number>();
  for (const choice of unique.values()) {
    const base = choice.label;
    if (counts.get(base) === 1) continue;
    let n = nextOrdinal.get(base) ?? 1;
    while (used.has(`${base} ${n}`)) n++;
    choice.label = `${base} ${n}`;
    used.add(choice.label);
    nextOrdinal.set(base, n + 1);
  }
  unique.delete(openRoom);
  return [...unique.values()];
}
