export function connectionNotice(issues: { network: string; label: string; status: string }[]): string {
  if (!issues.length) return '';
  const display = new Map([
    ['whatsapp', 'WhatsApp'], ['instagram', 'Instagram'], ['messenger', 'Messenger'],
    ['telegram', 'Telegram'], ['signal', 'Signal'], ['discord', 'Discord'],
    ['linkedin', 'LinkedIn'], ['matrix', 'Matrix'],
  ]);
  const names = issues.map(({ network, label }) =>
    `${display.get(network) ?? network}${label ? ` (${label})` : ''}`);
  if (names.length === 1) return `${names[0]} is disconnected. Messages won’t send or arrive until it’s signed in again.`;
  return `${names.length} accounts are disconnected: ${names.join(', ')}.`;
}
