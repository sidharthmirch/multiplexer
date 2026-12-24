import { networkName } from './network-name.ts';

export function connectionNotice(issues: { network: string; label: string; status: string }[]): string {
  if (!issues.length) return '';
  const names = issues.map(({ network, label }) =>
    `${networkName(network)}${label ? ` (${label})` : ''}`);
  if (names.length === 1) return `${names[0]} is disconnected. Messages won’t send or arrive until it’s signed in again.`;
  return `${names.length} accounts are disconnected: ${names.join(', ')}.`;
}
