// For the tests: a native module's stand-in that also keeps what Swift keeps between JS realms, as
// ScreenVisits.swift does (scripts/screen-visits.test.ts runs that file itself).
import type { answer as Answered } from './app.ts';

type Answer = typeof Answered;
type Request = { op: string; [key: string]: unknown };
type Visit = { id: number; room: string; needsLatest: boolean };
type Inner = { call?: (request: never) => unknown; later?: (request: never) => Promise<unknown> };

export class NativeState {
  private visits = new Map<string, Visit>();
  private newest = new Map<string, number>();
  private lastId = 0;
  store = '';
  /** From a sign-out until `session` is asked again, which stands for the next sign-in. */
  signedOut = false;
  private inboxShown = false;

  call({ op, screen, roomId, visit, load }: Request): unknown {
    const shown = this.visits.get(screen as string);
    const room = roomId as string;
    if (op === 'inboxShow') {
      const opening = !this.inboxShown;
      this.inboxShown = true;
      return { opening };
    }
    if (op === 'threadShow') {
      if (room === '') this.visits.delete(screen as string);
      if (room === '' || shown?.room === room) return { visit: room === '' ? 0 : shown!.id, opening: false };
      this.visits.set(screen as string, { id: ++this.lastId, room, needsLatest: true });
      return { visit: this.lastId, opening: true };
    }
    if (op === 'threadLoad') {
      this.newest.set(room, ++this.lastId);
      const mine = shown?.id === visit ? shown : undefined;
      if (mine?.needsLatest === false) return { load: this.lastId, latest: false };
      const kept = screen !== 'thread' && this.visits.get('thread')?.room === room;
      if (kept && mine) mine.needsLatest = false;
      return { load: this.lastId, latest: !kept };
    }
    if (op === 'threadTurn') return { shown: shown?.id === visit, newest: this.newest.get(room) === load };
    return undefined;
  }

  wentToLatest(visit: unknown) {
    for (const v of this.visits.values()) if (v.id === visit) v.needsLatest = false;
  }

  /** Another session, or none: the screens open anew. */
  use(store: string) {
    if (store === this.store) return;
    this.store = store;
    this.visits.clear();
    this.newest.clear();
    this.inboxShown = false;
  }
}

/** app.ts's `answer`, with each test's native module answering also what Swift keeps. Realms that share one
 * `state` run on one device. */
export function onDevice(answer: Answer, state = new NativeState()): Answer {
  return ((source: never, args: never, store: never, storage: never, native: Inner | null) =>
    answer(source, args, store, storage, (native && standIn(native, state)) as never)) as Answer;
}

const standIn = (inner: Inner, state: NativeState) => new Proxy(inner, {
  get(_, key) {
    if (key === 'call') return (request: Request) => {
      if (request.op === 'store') {
        // a native that says nothing of a session leaves the one already signed in.
        const asked = inner.call?.({ op: 'session' } as never) as { store?: string } | undefined;
        if (!state.signedOut) state.use(asked?.store ?? state.store);
        return { store: state.store };
      }
      const answer = state.call(request) ?? inner.call?.(request as never);
      if (request.op === 'session') {
        state.signedOut = false;
        state.use((answer as { store: string }).store);
      }
      return answer;
    };
    if (key === 'later') return async (request: Request) => {
      const answer = await inner.later?.(request as never);
      if (request.op === 'latest') state.wentToLatest(request.visit);
      if (request.op === 'signOut') {
        state.signedOut = true;
        state.use('');
      }
      return answer;
    };
    return Reflect.get(inner, key);
  },
});
