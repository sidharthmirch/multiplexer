import { expect, test } from 'bun:test';
import { existsSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join, resolve } from 'node:path';

const platform = process.platform === 'darwin' && Bun.which('xcrun')
  ? Bun.spawnSync(['xcrun', '--show-sdk-platform-path', '--sdk', 'macosx'])
  : null;
const platformPath = platform?.exitCode === 0 ? platform.stdout.toString().trim() : '';
const frameworks = join(platformPath, 'Developer/Library/Frameworks');
const libraries = join(platformPath, 'Developer/usr/lib');
const hasXCTest = platformPath !== '' && existsSync(join(frameworks, 'XCTest.framework/XCTest'));
// kept between runs: a new cache per run compiles the system modules again.
const moduleCache = join(tmpdir(), 'mux-swift-module-cache');

test.skipIf(!hasXCTest)('pure MatrixCore XCTest cases run offline', () => {
  const core = resolve(import.meta.dir, '../matrix-core');
  const directory = mkdtempSync(join(tmpdir(), 'mux-matrix-core-pure-'));
  try {
    const swiftc = ['xcrun', '--sdk', 'macosx', 'swiftc', '-module-cache-path', moduleCache];

    // The Exact build compiles the bindings in the same module, so canImport alone
    // cannot tell the production build from this offline build.
    const sources = ['Reminders', 'ChatActions', 'RoomSummary', 'SavedSession', 'RoomNetwork', 'Merges', 'PhoneNumber', 'NumberMask', 'Labels', 'GroupMute',
      'ScopeSettings', 'PushRulesServer', 'MessageExpiry', 'MessageWindow', 'SendEchoes']
      .map(name => join(core, 'Sources/MatrixCore', name + '.swift'));
    const roomKinds = join(directory, 'RoomKinds.swift');
    writeFileSync(roomKinds, readFileSync(join(core, 'Sources/MatrixCore/RoomKinds.swift'), 'utf8').split('extension MatrixAccount')[0]!);
    sources.push(roomKinds);
    // the address book's search, without its bridge requests.
    const coreSource = (name: string) => readFileSync(join(core, 'Sources/MatrixCore', name + '.swift'), 'utf8');
    const addressBook = join(directory, 'AddressBook.swift');
    const fold = coreSource('Search').match(/^    static func fold\([\s\S]*?^    \}/m)![0];
    const bridgePeople = coreSource('AddressBook').match(/^struct BridgePeople \{[\s\S]*?^\}/m)![0];
    writeFileSync(addressBook, `${coreSource('AddressBook').split('extension ConversationResolved')[0]}
${bridgePeople}
enum SearchIndex {
${fold}
}
enum MatrixAccount {
${coreSource('Search').match(/^    static func recentChats\([\s\S]*?^    \}/m)![0]}
${coreSource('Search').match(/^    static func searchable\([\s\S]*?^    \}/m)![0]}
${coreSource('Search').match(/^    public static func chatsNamed\([\s\S]*?^    \}/m)![0]}
}
`);
    // a message's html as text, without the sdk's message kinds.
    const formattedText = join(directory, 'FormattedText.swift');
    writeFileSync(formattedText, `${coreSource('FormattedText').split('extension FormattedText')[0]}
struct FormattedBody {
    enum Format { case html, unknown(format: String) }
    var format: Format
    var body: String
}
`);
    sources.push(formattedText, addressBook, join(core, 'Sources/MatrixCore/EditableText.swift'), join(core, 'Sources/MatrixCore/RoomName.swift'));
    const compile = Bun.spawnSync([...swiftc, '-D', 'MATRIX_CORE_PURE_TESTS', '-module-name', 'MatrixCore',
      '-emit-module', '-emit-library', '-enable-testing', ...sources, '-o', join(directory, 'libMatrixCore.dylib')]);
    if (compile.exitCode !== 0) throw new Error(compile.stderr.toString());

    const runner = join(directory, 'main.swift');
    const suites = ['InboxStateTests', 'GroupMuteTests', 'ScopeSettingsTests', 'MessageExpiryStateTests', 'ChannelSenderTests', 'MergeSuggestionsTests', 'NumberMaskTests', 'MessageWindowTests', 'RoomKindsTests',
      'PeopleSearchTests', 'LabelSnapshotTests', 'FormattedTextTests', 'EditableTextTests', 'SendEchoTests'];
    writeFileSync(runner, `
import XCTest

let suite = XCTestSuite(name: "MatrixCore offline")
for testClass in [${suites.map(name => name + '.self').join(', ')}] as [XCTestCase.Type] {
    let cases = XCTestSuite(forTestCaseClass: testClass)
    guard cases.testCaseCount > 0 else {
        print("No tests found in \\(testClass)")
        exit(1)
    }
    suite.addTest(cases)
}
suite.run()
exit(suite.testRun?.hasSucceeded == true ? 0 : 1)
`);
    const binary = join(directory, 'check');
    const tests = suites.map(name => join(core, 'Tests/MatrixCoreTests', name + '.swift'));
    const build = Bun.spawnSync([...swiftc, '-I', directory, '-L', directory, '-lMatrixCore',
      '-F', frameworks, '-I', libraries, '-L', libraries,
      ...[directory, frameworks, libraries].flatMap(path => ['-Xlinker', '-rpath', '-Xlinker', path]),
      ...tests, runner, '-o', binary]);
    if (build.exitCode !== 0) throw new Error(build.stderr.toString());
    const run = Bun.spawnSync([binary]);
    expect(run.exitCode, run.stdout.toString() + run.stderr.toString()).toBe(0);
  } finally {
    rmSync(directory, { recursive: true, force: true });
  }
}, 60_000);
