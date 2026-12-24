import { expect, test } from 'bun:test';

const contract = (name: string) => Bun.file(new URL(`./${name}.contract`, import.meta.url)).text();
const app = await contract('app');

test('merged chat info edits the current default and flag together', async () => {
  expect(await contract('info')).toMatch(/if merged\s+button press=editMerge .*testId="info-more-edit-merge"/);
  expect(app).toContain('editMerge "/merge/edit"');
  expect(app).toMatch(/if e.name == "editMerge"\s+EditMergeSheet\(/);
  const sheet = await contract('merge');
  expect(sheet).toMatch(/derive cannotSave = \(saving or \(not defaultChanged and always == alwaysInitial\)\s+or \(defaultChanged and not chats.map\(c => c.id\).includes\(defaultRoom\)\)\)/);
  expect(sheet).toContain('button press=save disabled=cannotSave');
  const members = await contract('merge-members');
  expect(members).toContain('let initialDefault = m.mergeDefault != "" ? m.mergeDefault : m.open');
  expect(members).toMatch(/action editMergeOpen[\s\S]*?mergeDefault = initialDefault\s+mergeDefaultInitial = m\.mergeDefault\s+mergeDefaultChanged = false\s+mergeAlways = m.mergeAlways\s+mergeAlwaysInitial = m.mergeAlways/);
  expect(members).toMatch(/action chooseMergeDefault\(id: string\)\s+mergeDefault = id\s+mergeDefaultChanged = id != mergeDefaultInitial/);
  expect(app).toContain('defaultChanged=mergeDefaultChanged');
  expect(app).toContain('alwaysInitial=mergeAlwaysInitial');
});

test('automatic Send uses an available alternate tab exclusively and keeps replies and edits local', async () => {
  const later = await contract('send-later-members');
  expect(later).toContain('m.mergeAlways and m.mergeDefault != "" and m.mergeDefault != openRoom ? m.mergeDefault : ""');
  expect(later).toContain('derive replyVia = first(sendViaChoices.filter(c => c.id == replyRoom))');
  expect(later).toContain('derive replyLabel = match replyVia { case some(c) => c.label');
  expect(app).toMatch(/action post\s+if composerReady\s+if replyRoom != "" and editing == "" and composer.replyTo == ""\s+if not sendViaBusy and replyVia != none\s+sendVia\(replyRoom, replyLabel\)\s+else if editing != ""/);
  expect(app).toContain('replyRoom != "" and editing == "" and composer.replyTo == "" and (sendViaBusy or replyVia == none)');
});
