import { expect, test } from 'bun:test';
import { mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join, resolve } from 'node:path';
import { pathToFileURL } from 'node:url';

const app = resolve(import.meta.dir, '../apps/multiplexer');
const exact = resolve(app, process.env.EXACT2 ?? '../../../exact/expo-exact');
const manifest = JSON.parse(readFileSync(join(app, 'app.json'), 'utf8'));
const cases = [
  'muxsid://open',
  'muxsid://room/!another:example.org',
  'MUXSID://open/../sign-in?user=someone&password=fixture',
  'muxsid://sign-out',
  'muxsid:send?room=other&body=fixture',
  'muxsid://open?url=https%3A%2F%2Fexample.org%2F#https://example.org',
  'muxsid://https://example.org',
];

test('the app bundle claims the activation scheme only on iOS, without a route or outbound scheme', async () => {
  const { openingLinks } = await import(pathToFileURL(join(exact, 'host/apple/documents.mjs')).href);
  const spec = { id: manifest.id, manifest };
  const metadata = openingLinks(spec, 'ios', null, true);
  expect(metadata.CFBundleURLTypes).toEqual([{ CFBundleURLName: manifest.id, CFBundleURLSchemes: ['muxsid'] }]);
  expect(metadata.ExactActivationOnlyURLSchemes).toEqual(['muxsid']);
  expect(metadata.ExactProtocolHandlers).toBeUndefined();
  expect(metadata.ExactOpenURLSchemes).toBeUndefined();
  expect(openingLinks(spec, 'macos', null, true)).toEqual({});
});

test('both iOS URL entry points pass through the filter before they can open a location', () => {
  const host = readFileSync(join(exact, 'host/apple/Sources/ExactIOS/main.swift'), 'utf8');
  const receiver = readFileSync(join(exact, 'host/apple/Sources/ExactKit/LaunchURL.swift'), 'utf8');
  expect(host).toMatch(/willConnectTo[\s\S]+IncomingURLBatch\.deliver\(incoming,[\s\S]+location: \{ ExactIOS\.session\.openURL\(\$0\) \}\)/);
  expect(host).toMatch(/openURLContexts[^\n]*\n\s+open\(contexts/);
  expect(host).toMatch(/private func open\(_ urls: \[URL\]\) \{\s+IncomingURLBatch\.deliver\(urls,[\s\S]+location: \{ ExactIOS\.session\.openURL\(\$0\) \}\)/);
  expect(receiver).toMatch(/if let scheme = url\.scheme\?\.lowercased\(\), activationOnlySchemes\.contains\(scheme\) \{ continue \}\s+if url\.isFileURL/);
});

test.skipIf(process.platform !== 'darwin')('the native URL batch drops every activation URL and still delivers control URLs', () => {
  const source = readFileSync(join(exact, 'host/apple/Sources/ExactKit/LaunchURL.swift'), 'utf8');
  const batch = source.slice(source.indexOf('package enum IncomingURLBatch')).replaceAll('package ', '');
  const directory = mkdtempSync(join(tmpdir(), 'mux-activation-link-'));
  try {
    const fixture = join(directory, 'main.swift');
    writeFileSync(fixture, `
import Foundation
enum ExactEnv {
    static let appMetadata: [String: Any] = ["ExactActivationOnlyURLSchemes": ["muxsid"]]
}
${batch}
let links = ${JSON.stringify(cases)}.map { URL(string: $0)! }
let control = URL(string: "https://example.org/room/control")!
for incoming in links.map({ [$0] }) + [links, links + [control]] {
    var delivered: [URL] = []
    IncomingURLBatch.deliver(incoming, development: { url in precondition(url == control); return false },
        document: { _ in preconditionFailure("document URL") }, location: { delivered.append($0) })
    precondition(delivered == (incoming.contains(control) ? [control] : []))
}
`);
    const result = Bun.spawnSync(['swift', fixture], { stderr: 'pipe' });
    expect(result.stderr.toString()).toBe('');
    expect(result.exitCode).toBe(0);
  } finally {
    rmSync(directory, { recursive: true });
  }
});
