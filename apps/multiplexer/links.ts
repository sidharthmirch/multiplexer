type MentionKind = 'mention' | 'mentionOwn' | 'roomMention';
export type TextSpan = { kind: 'text' | 'link' | 'literal' | MentionKind; text: string; href?: string };

export type Run = { id: string; kind: 'text' | 'link' | MentionKind; text: string; href: string; confirm: boolean; destination: string };
export type MessageLink = { previewUrl: string; linkOnly: boolean; linkSite: string };

export const noLink: MessageLink = { previewUrl: '', linkOnly: false, linkSite: '' };

const BIDI = /[\u061C\u200E\u200F\u202A-\u202E\u2066-\u2069]/u;
const INVISIBLE = /[\u061C\u200B\u200E\u200F\u202A-\u202E\u2066-\u2069\uFEFF]/gu;
const JOINERS = /[\u200C\u200D]/gu;
const FILE_EXTENSIONS = new Set((
  'pdf md txt js mjs cjs ts tsx jsx py rb go rs swift kt java c cpp h sh json yaml yml toml xml csv html css svg ' +
  'png jpg jpeg gif webp mp4 mp3 wav zip tar gz dmg pkg exe doc docx xls xlsx ppt pptx log env lock'
).split(' '));

// Prefer an explicit URL or address over a bare domain. Unicode labels go through URL's IDNA
// conversion before comparison, so lookalike characters cannot match an ASCII hostname.
const ADDRESS = /(?:https?:\/\/|www\.|mailto:|tel:)[^\s<>"“”]+|[\p{L}\p{N}.!#$%&'*+/=?^_`{|}~-]+@[\p{L}\p{N}\p{M}.-]+|[\p{L}\p{N}](?:[\p{L}\p{N}\p{M}-]*[\p{L}\p{N}\p{M}])?(?:[.\u3002\uFF0E\uFF61][\p{L}\p{N}\p{M}-]+)+(?:[.:/?#][^\s<>"“”]*)?/giu;
const PHONE = /^\+?[\d(). -]+$/u;
const LINK = /\b(?:https?:\/\/|www\.)[^\s<>"\x00-\x1f\x7f]+/giu;

const hostOf = (url: URL): string => url.hostname.toLowerCase().replace(/\.$/u, '');
const comparableHost = (host: string): string => host.replace(/^www\./u, '');
const phoneNumber = (text: string): string => text.replace(/[(). -]/gu, '');
const mailAddress = (text: string): string => {
  const at = text.lastIndexOf('@');
  if (at < 0) return text;
  const host = webUrl('https://' + text.slice(at + 1));
  return text.slice(0, at + 1) + (host ? hostOf(host) : text.slice(at + 1));
};

function webUrl(href: string): URL | undefined {
  if (!/^https?:\/\/[^/\\]/iu.test(href) || href.includes('\\')) return undefined;
  try {
    const url = new URL(href);
    return hostOf(url) !== '' ? url : undefined;
  } catch {
    return undefined;
  }
}

/** The site of a web link, using the link's ASCII host without "www.". */
export const siteOf = (href: string): string => {
  const url = webUrl(href);
  return url ? comparableHost(hostOf(url)) : '';
};

const count = (text: string, c: string): number => text.split(c).length - 1;
const linkEnd = (url: string): string => {
  let end = url;
  for (;;) {
    if (/[.,;:!?'"’”]$/u.test(end)) end = end.slice(0, -1);
    else if (end.endsWith(')') && count(end, ')') > count(end, '(')) end = end.slice(0, -1);
    else if (end.endsWith(']') && count(end, ']') > count(end, '[')) end = end.slice(0, -1);
    else return end;
  }
};

function labelAddresses(label: string, telephone: boolean) {
  if (telephone && PHONE.test(label) && /\d/u.test(label)) return [{ text: label, address: label, kind: 'tel' }];
  return Array.from(label.matchAll(ADDRESS), (match) => {
    const text = match[0];
    const address = linkEnd(text);
    if (/^mailto:/iu.test(address)) return { text, address: address.slice(7).split('?')[0], kind: 'mail' };
    if (/^tel:/iu.test(address)) return { text, address: address.slice(4), kind: 'tel' };
    if (/^https?:\/\/|^www\./iu.test(address)) return { text, address, kind: 'web' };
    if (address.includes('@') && !/[/:?#]/u.test(address.slice(address.lastIndexOf('@') + 1))) {
      return { text, address, kind: 'mail' };
    }
    const extension = address.match(/\.([a-z]+)$/iu)?.[1]?.toLowerCase();
    return { text, address, kind: extension && FILE_EXTENSIONS.has(extension) ? 'file' : 'web' };
  }).filter(({ kind }) => kind !== 'file');
}

function hasMixedScriptHost(address: string): boolean {
  const authority = address.replace(/^https?:\/\//iu, '').split(/[/?#]/u)[0];
  const host = authority.slice(authority.lastIndexOf('@') + 1);
  return host.split(/[.\u3002\uFF0E\uFF61]/u).some((part) =>
    /\p{Script=Latin}/u.test(part) && /[\p{Script=Cyrillic}\p{Script=Greek}]/u.test(part));
}

const plainRun = (text: string): Omit<Run, 'id'> => ({ kind: 'text', text, href: '', confirm: false, destination: '' });

function linkRun(label: string, decodedHref: string): Omit<Run, 'id'> {
  const href = decodedHref.replace(/^[\x00-\x20\x7f]+|[\x00-\x20\x7f]+$/gu, '');
  if (/[\x00-\x1f\x7f]/u.test(href)) return plainRun(label);

  const web = webUrl(href);
  const realScheme = href.slice(0, href.indexOf(':') + 1).toLowerCase();
  if (!web && realScheme !== 'mailto:' && realScheme !== 'tel:') return plainRun(label);

  const target = href.slice(realScheme.length).split('?')[0];
  const realHost = web ? hostOf(web) : '';
  const realCmpHost = comparableHost(realHost);
  // The parser normalizes empty credentials away. The authority still tells us an @ was written.
  const hasUserinfo = !!web && /^https?:\/\/[^/\\?#]*@/iu.test(href);
  const realMail = realScheme === 'mailto:' ? mailAddress(target) : '';
  const realTel = realScheme === 'tel:' ? phoneNumber(target) : '';
  const destination = realHost || realMail || realTel || realScheme;
  const hasBidi = BIDI.test(label);
  const cleanLabel = label.replace(INVISIBLE, '');
  const visible = cleanLabel.replace(JOINERS, '').trim();
  const addresses = labelAddresses(visible, realScheme === 'tel:');
  const wholeLabelIsAddress = addresses.length === 1 && addresses[0].text === visible;
  const schemeDowngrade = realScheme === 'http:' && addresses.some(({ address }) => /^https:\/\//iu.test(address));
  const addressMismatch = addresses.some(({ address, kind }) => {
    if (kind === 'tel') return realScheme !== 'tel:' || phoneNumber(address) !== realTel;
    if (kind === 'mail') return realScheme !== 'mailto:' || mailAddress(address) !== realMail;
    const url = webUrl(/^https?:\/\//iu.test(address) ? address : `https://${address}`);
    return !web || !url || comparableHost(hostOf(url)) !== realCmpHost || hasMixedScriptHost(address);
  });
  const showRealHost = addressMismatch || hasBidi || hasUserinfo || schemeDowngrade;
  const confirm = (wholeLabelIsAddress && addressMismatch) || hasBidi || hasUserinfo || schemeDowngrade;
  const displayLabel = (cleanLabel || href).replace(/(https?:\/\/)[^/\\\s?#]*@/giu, '$1');
  return {
    kind: 'link', href, destination, confirm,
    text: showRealHost ? `${displayLabel} (${destination})` : cleanLabel || href,
  };
}

function plainRuns(body: string): Omit<Run, 'id'>[] {
  const runs: Omit<Run, 'id'>[] = [];
  let at = 0;
  for (const found of body.matchAll(LINK)) {
    const start = found.index;
    const label = linkEnd(found[0]);
    const href = /^https?:/iu.test(label) ? label : `https://${label}`;
    const run = linkRun(label, href);
    if (run.kind !== 'link') continue;
    if (start > at) runs.push(plainRun(body.slice(at, start)));
    runs.push(run);
    at = start + label.length;
  }
  if (at < body.length || runs.length === 0) runs.push(plainRun(body.slice(at)));
  return runs;
}

/** Only unformatted text participates in autolinking. Even a rejected anchor keeps its label inert. */
export function runsFromSpans(spans: TextSpan[]): Run[] {
  return spans.flatMap((span) => {
    if (span.kind === 'text') return plainRuns(span.text);
    if (span.kind === 'link') return [linkRun(span.text, span.href ?? '')];
    if (span.kind === 'mention' || span.kind === 'mentionOwn' || span.kind === 'roomMention') {
      return [{ ...plainRun(span.text), kind: span.kind }];
    }
    return [plainRun(span.text)];
  }).map((run, id) => ({ id: String(id), ...run }));
}

/** The first web link previews. A single URL written out by itself can use the card as its text. */
export const linkOf = (runs: Run[]): MessageLink => {
  const links = runs.filter((run) => run.kind === 'link');
  const first = links.find((run) => siteOf(run.href) !== '');
  if (!first) return noLink;
  const label = first.text.trim();
  const showsUrl = label === first.href || (/^www\./iu.test(label) && `https://${label}` === first.href);
  const linkOnly = links.length === 1 && showsUrl && !first.confirm
    && runs.every((run) => run === first || run.text.trim() === '');
  return { previewUrl: first.href, linkOnly, linkSite: siteOf(first.href) };
};
