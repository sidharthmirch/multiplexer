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

export const networkName = (network: string): string => NETWORK_NAMES.get(network) ?? network;
