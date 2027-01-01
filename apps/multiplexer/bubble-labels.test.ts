import { expect, test } from 'bun:test';
import { contract as harness } from './contract-harness.ts';

test('message bubbles speak the sender, content and pending delivery state', async () => {
  const contract = await Bun.file(new URL('./app.contract', import.meta.url)).text();
  const voice = await Bun.file(new URL('./voice.contract', import.meta.url)).text();
  const details = await Bun.file(new URL('./details.contract', import.meta.url)).text();
  const label = harness().read('bubbleLabel') as (sender: string, content: string, state: string) => string;

  expect(label('Ana', 'Same words', 'sent')).toBe('Ana, Same words');
  expect(label('You', 'Same words', 'failed')).toBe('You, Same words, not delivered');
  expect(label('You', 'Voice message, 0:14', 'sending')).toBe('You, Voice message, 0:14, sending');
  expect(label('', 'Channel post', 'sent')).toBe('Channel post');

  // the rest is source text: which label each kind of bubble is given is wiring the harness cannot draw.
  // An outgoing inbox preview can have lastSender set to "You"; it does not identify incoming bubbles.
  expect(contract).toContain('label=bubbleLabel(m.own ? "You" : (r.isDirect ? r.name : r.lastSender), m.body, "sent")');

  const transcript = contract.split('// a photo keeps its shape')[1].split('if m.isEdited')[0];
  for (const kind of ['photo', 'video', 'sticker', 'file', 'voice', 'bubble']) {
    const end = transcript.indexOf('identifier=`' + kind + '-');
    expect(end).toBeGreaterThan(0);
    const label = transcript.slice(0, end).trimEnd().split('\n').slice(-2).join(' ');
    expect(label).toContain('label=bubbleLabel(');
  }
  expect(transcript).toContain('aria-label=bubbleLabel(m.isOwn ? "You" : m.senderName, mentionLabel(m.displayBody, m.runs, m.isOwn), m.state)');
  expect(transcript).toMatch(/RichBalloon\([\s\S]*?label=bubbleLabel\(/);
  expect(contract).toMatch(/identifier="held-big-emoji",\s+label=\(match heldMessage \{ case some\(m\) => bubbleLabel\(m.isOwn \? "You" : m.senderName, m.displayBody, m.state\)/u);
  expect(details).toContain('text id=`${identifier}-text` aria-label=mentionLabel(label, runs, outgoing)');
  expect(details).toContain('", mentioned you"');
  expect(details).toContain('", mentioned everyone"');
  expect(voice).toContain('press=play aria-label=`${label}, ${playing ? "Pause" : "Play"}`');
});
