type ReplyMessage = {
  id: string; event: string; presentationId: string; replyEvent: string;
  isDeleted: boolean; waitingForKey: boolean; isOwn: boolean;
  body?: string; senderName?: string;
  isImage?: boolean; isVideo?: boolean; isSticker?: boolean; isAudio?: boolean; fileName?: string;
  hasReply: boolean; replyName: string; replyBody: string; replyOwn?: boolean;
  senderPicture?: string; senderInitials?: string; replyPicture?: string; replyInitials?: string;
};

type ReplyNode = {
  key: string; target: string; message: ReplyMessage; hidden: boolean; parent?: ReplyNode;
  // why a reply to it cannot quote it, or "".
  note: '' | 'Message deleted' | 'Encrypted message';
  remaining: number; count: number; root: string;
};

// the one line that names a message in a quote: its text, else what it is.
export function quoteLine(m: Pick<ReplyMessage, 'body' | 'isImage' | 'isVideo' | 'isSticker' | 'isAudio' | 'fileName'>): string {
  return m.body || (m.isAudio ? 'Voice message' : m.isImage ? 'Photo' : m.isVideo ? 'Video' : m.isSticker ? 'Sticker' : m.fileName || '');
}

// identity comes from the event, or from the local presentation while a send is pending.
// use one node for each message, even if a page boundary repeats its event.
export function withReplyThreads<T extends ReplyMessage>(messages: T[]) {
  const events = new Map<string, ReplyNode>();
  const pending = new Map<string, ReplyNode>();
  const locals = new Map<string, ReplyNode | undefined>();
  const nodes: ReplyNode[] = [];
  const rows = messages.map(m => {
    const key = m.event || m.presentationId || m.id;
    const index = m.event ? events : pending;
    let node = index.get(key);
    if (!node) {
      node = { key, target: m.replyEvent, message: m, hidden: false, note: '', remaining: 0, count: 0, root: '' };
      if (key) index.set(key, node);
      nodes.push(node);
    }
    if (!m.event && m.id) {
      // an ambiguous item id is not evidence for either pending message.
      const conflict = locals.has(m.id) && locals.get(m.id) !== node;
      locals.set(m.id, conflict ? undefined : node);
    }
    if (m.isDeleted || m.waitingForKey) node.hidden = true;
    if (m.isDeleted) node.note = 'Message deleted';
    else if (m.waitingForKey) node.note ||= 'Encrypted message';
    return node;
  });
  for (const node of nodes) {
    if (!node.target) continue;
    node.parent = events.get(node.target) ?? pending.get(node.target) ?? locals.get(node.target);
    if (node.parent) node.parent.remaining++;
  }

  // count from the leaves up. a parent becomes ready once all of its branches have
  // contributed, so even a very long chain takes two linear walks and no recursion.
  const order = nodes.filter(node => !node.remaining);
  for (const node of order) {
    const parent = node.parent;
    if (parent) {
      parent.count += 1 + node.count;
      if (--parent.remaining === 0) order.push(parent);
    }
  }
  // only cycles still have unprocessed children. cut those edges but keep real replies
  // attached to each member. an unloaded parent is itself the oldest known event.
  for (const node of nodes) {
    if (node.remaining) node.root = node.count ? node.key : '';
  }
  for (let i = order.length - 1; i >= 0; i--) {
    const node = order[i];
    node.root = node.parent ? node.parent.root : node.target || (node.count ? node.key : '');
  }

  return messages.map((m, i) => {
    const node = rows[i];
    const parent = node.remaining ? undefined : node.parent;
    // a quote can be resolved outside the loaded page, but never resurface the old
    // text of a deleted or inaccessible message from an earlier snapshot.
    const hide = node.hidden || parent?.hidden || node.remaining > 0;
    const original = parent?.message;
    const fallback = !m.hasReply && original ? quoteLine(original) : '';
    return {
      ...m,
      hasReply: !hide && (m.hasReply || !!fallback),
      replyBody: hide ? '' : fallback || m.replyBody,
      replyName: hide ? '' : (original?.isOwn ? 'You' : original?.senderName || m.replyName),
      replyOwn: original?.isOwn ?? m.replyOwn ?? false,
      replyNote: parent?.note ?? '',
      // the quoted sender's face: the loaded original's, else the initials of the name the quote carries.
      replyPicture: hide ? '' : original?.senderPicture ?? m.replyPicture ?? '',
      replyInitials: hide ? '' : original?.senderInitials ?? m.replyInitials ?? '',
      replyRoot: node.root, replyCount: node.count,
      replyAdjacent: parent !== undefined && parent === rows[i - 1],
    };
  });
}
