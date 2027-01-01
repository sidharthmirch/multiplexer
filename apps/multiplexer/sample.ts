import type { Result } from './app.contract.d.ts';

// fiction only. the sample has no account, store or native module.
type Conversation = {
  id: string;
  name: string;
  network: string;
  sender?: string;
  unread?: number;
  lines: string[];
};

// each conversation starts with the other person. odd indices are our replies.
const conversations: Conversation[] = [
  { id: 'maya', name: 'Maya Chen', network: 'signal', unread: 2, lines: [
    'How was the ride over?', 'Perfect weather. Hardly anyone on the trail.',
    'Are you free later?', 'Yes! I was thinking we could go to the island.',
    'That sounds great. Want to bring dinner?', 'I can pick something up on the way.',
    'I’ll bring a picnic blanket.', 'And your camera if you have room!', 'See you by the ferry at six?',
  ] },
  { id: 'studio', name: 'Studio crew', sender: 'Nora', network: 'whatsapp', unread: 1,
    lines: ['I tried the blue version.', 'How does it look at full size?', 'I just shared the new cover.'] },
  { id: 'leo', name: 'Leo Brooks', network: 'instagram',
    lines: ['How did the photos turn out?', 'I sent you the three from the roof.', 'That last shot is my favourite.'] },
  { id: 'table', name: 'The Sunday Table', sender: 'Sam', network: 'whatsapp', unread: 1,
    lines: ['Picnic in the park this week?', 'Yes! I’ll bring bread and cheese.', 'I can bring the salad.'] },
  { id: 'avery', name: 'Avery Kim', network: 'telegram',
    lines: ['Does Thursday still work?', 'Sent the invite for Thursday.'] },
  { id: 'sofia', name: 'Sofia Patel', network: 'messenger',
    lines: ['Did you get a table?', 'By the window, under the big plant.', 'I’ll be there in ten minutes.'] },
  { id: 'design', name: 'Design exchange', sender: 'Jo', network: 'discord', unread: 1,
    lines: ['Want an early look?', 'Of course!', 'The prototype is ready to try.'] },
  { id: 'ellis', name: 'Ellis Green', network: 'signal',
    lines: ['I finished it in one sitting.', 'Thanks for the book recommendation!'] },
  { id: 'hikes', name: 'Weekend hikes', sender: 'Dev', network: 'whatsapp',
    lines: ['Where should we start?', 'Somewhere near the lake?', 'What about the east trail?'] },
  { id: 'sam', name: 'Sam Rivera', network: 'matrix', unread: 1,
    lines: ['Got your bike back?', 'Yes, thanks for the ride!', 'Just got home. That was fun.'] },
  { id: 'book', name: 'Book club', sender: 'Zoe', network: 'telegram',
    lines: ['I’m on the last chapter.', 'No spoilers!', 'Are we still on for next week?'] },
  { id: 'priya', name: 'Priya Singh', network: 'whatsapp',
    lines: ['Got tickets to the film.', 'Same here!', 'Coffee after the screening?'] },
];

export function sampleInbox(active: boolean, now: number): Result<'sampleInbox'> {
  const inbox: Result<'sampleInbox'> = { rooms: [], messages: [] };
  if (!active) return inbox;
  conversations.forEach(({ id, name, network, sender, unread, lines }, index) => {
    const lastTime = now - (index * index * 360 + 90) * 1000;
    const lastIsOwn = lines.length % 2 === 0;
    inbox.rooms.push({
      id, name, roomName: name, numberLabel: '', hasCustomNumberName: false, isDirect: !sender, lastMessage: lines[lines.length - 1],
      lastSender: lastIsOwn ? 'You' : sender ?? name, lastIsOwn, lastStatus: lastIsOwn ? 'seen' : '', lastKind: '', lastSenderAvatar: '',
      lastTime, avatar: '', memberAvatars: [], initials: name.split(' ').slice(0, 2).map(word => word[0]).join('').toUpperCase(),
      unread: unread ?? 0, network, spaces: [], inboxHidden: false, numberHidden: false, listed: true, markedUnread: false, muted: false, mentions: 0,
      lowPriority: false, archived: false, reminder: 0, networks: [network], open: id, merge: '', mergeRooms: [], mergeDefault: '', mergeDefaultHidden: false, mergeAlways: false, chatKind: '',
    });
    lines.forEach((body, i) => inbox.messages.push({
      id: id + '-' + i, room: id, body, own: i % 2 === 1,
      time: lastTime - (lines.length - 1 - i) * 110000,
    }));
  });
  return inbox;
}
