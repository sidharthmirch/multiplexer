// Runs a contract for tests: actions read the state they started with and write when they end; a failed
// request keeps the last value and runs no `then` until a new send, answer or assignment clears it.
import { readFileSync, readdirSync } from 'node:fs';

type Action = { params: string[]; body: string[] };
type Task = { name: string; when: string; key: string; ms: number; action: string; waits: boolean; max?: number };
const states: Record<string, string> = {}, derives: Record<string, string> = {}, thens: Record<string, string> = {};
const actions: Record<string, Action> = {}, tasks: Task[] = [], fns: Record<string, { params: string[]; expr: string }> = {};
const readContract = (file: string) => readFileSync(`${import.meta.dir}/${file}`, 'utf8').replaceAll('\r\n', '\n');

const closing: Record<string, string> = { '(': ')', '[': ']', '{': '}' };
// the index after the string, template or bracket group that starts at i.
function skip(src: string, i: number): number {
  const open = src[i]!;
  if (open === '"') { for (i++; src[i] !== '"'; i++) if (src[i] === '\\') i++; return i + 1; }
  if (open === '`') { for (i++; src[i] !== '`'; i++) if (src.startsWith('${', i)) i = skip(src, i + 1) - 1; return i + 1; }
  for (i++; src[i] !== closing[open]; ) {
    if (src[i] === undefined) throw new Error(`unclosed ${open} in ${src}`);
    i = /["`([{]/.test(src[i]!) ? skip(src, i) : i + 1;
  }
  return i + 1;
}
function split(src: string): string[] {
  const parts: string[] = [];
  let from = 0, i = 0;
  while (i < src.length) {
    if (src[i] === ',') { parts.push(src.slice(from, i)); from = ++i; } else i = /["`([{]/.test(src[i]!) ? skip(src, i) : i + 1;
  }
  return [...parts, src.slice(from)].map(p => p.trim()).filter(Boolean);
}
const words: Record<string, string> = { and: '&&', or: '||', not: '!' };

// a contract expression as JavaScript: an option is its value, or undefined for none.
export function js(src: string): string {
  let out = '', i = 0;
  while (i < src.length) {
    const word = /^[A-Za-z_]\w*/.exec(src.slice(i))?.[0];
    if (word && !/[\w.]$/.test(out)) {
      i += word.length;
      if (word === 'match') {
        let at = i;
        while (src[at] !== '{') at = /["`(\[]/.test(src[at]!) ? skip(src, at) : at + 1;
        const end = skip(src, at);
        const arms = split(src.slice(at + 1, end - 1)).map(a => /^case (?:some\((\w+)\)|none) => ([\s\S]+)$/.exec(a)!);
        const some = arms.find(a => a[1])!, none = arms.find(a => !a[1])!;
        out += `(($v) => $v === undefined ? (${js(none[2]!)}) : ((${some[1]}) => (${js(some[2]!)}))($v))(${js(src.slice(i, at))})`;
        i = end;
      } else if (src[i] === '(') {
        const end = skip(src, i);
        out += `${word}(${args(src.slice(i + 1, end - 1), /^(failed|pending|failure)$/.test(word))})`;
        i = end;
      } else out += words[word] ?? word;
    } else if (word) {
      out += word; i += word.length;
      if (src[i] === '(') { const end = skip(src, i); out += `(${args(src.slice(i + 1, end - 1))})`; i = end; }
    } else if (src[i] === '"') { const end = skip(src, i); out += src.slice(i, end); i = end; }
    else if (src[i] === '`') {
      const end = skip(src, i);
      for (; i < end; ) {
        if (src.startsWith('${', i)) { const e = skip(src, i + 1); out += `\${${js(src.slice(i + 2, e - 1))}}`; i = e; } else out += src[i++];
      }
    } else if (/^[=!]=/.test(src.slice(i))) { out += src[i] + '=='; i += 2; }
    else out += src[i++];
  }
  // a contract compares lists by value: each operand is a whole dotted name, spaced or not.
  return out.replace(/(?<![\w.])([A-Za-z_][\w.]*\.attachments)\s*===\s*([A-Za-z_][\w.]*)/g, 'Bun.deepEquals($1, $2, true)');
}
// named arguments go last, as one record.
function args(src: string, names = false): string {
  const at: string[] = [], named: string[] = [];
  for (const a of split(src)) {
    const m = /^(\w+)\s*=(?![=>])([\s\S]+)$/.exec(a);
    if (m) named.push(`${m[1]}: ${js(m[2]!)}`); else at.push(names ? JSON.stringify(a) : js(a));
  }
  return [...at, ...(named.length ? [`{ ${named.join(', ')} }`] : [])].join(', ');
}

function statements(lines: string[]): string {
  const out: string[] = [], open: { indent: number; end: string }[] = [];
  const kept = lines.filter(l => l.trim() && !l.trim().startsWith('//'));
  for (let i = 0; i < kept.length; i++) {
    const indent = kept[i]!.search(/\S/);
    let code = kept[i]!.trim();
    // a statement goes on over the deeper lines under it.
    while (!/^(if|else|match|case) ?/.test(code) && kept[i + 1] && kept[i + 1]!.search(/\S/) > indent) code += ` ${kept[++i]!.trim()}`;
    while (open.length && indent <= open.at(-1)!.indent) out.push(open.pop()!.end);
    let m: RegExpExecArray | null;
    if ((m = /^(else )?if (.+)$/.exec(code))) { out.push(`${m[1] ?? ''}if (${js(m[2]!)}) {`); open.push({ indent, end: '}' }); }
    else if (code === 'else') { out.push('else {'); open.push({ indent, end: '}' }); }
    else if ((m = /^match (.+)$/.exec(code))) { out.push(`{ const $m = ${js(m[1]!)};`); open.push({ indent, end: '}' }); }
    else if ((m = /^case some\((\w+)\)$/.exec(code))) { out.push(`if ($m !== undefined) { const ${m[1]} = $m;`); open.push({ indent, end: '}' }); }
    else if (code === 'case none') { out.push('if ($m === undefined) {'); open.push({ indent, end: '}' }); }
    else if ((m = /^let (\w+) = (.+)$/.exec(code))) out.push(`const ${m[1]} = ${js(m[2]!)};`);
    else if ((m = /^send (\w+) = (\w+)\((.*)\)$/.exec(code))) out.push(`$send("${m[1]}", "${m[2]}", [${args(m[3]!)}]);`);
    else if ((m = /^refresh (\w+)$/.exec(code))) out.push(`$refresh("${m[1]}");`);
    else if ((m = /^(\w+) = (.+)$/.exec(code))) out.push(`$write("${m[1]}", ${js(m[2]!)});`);
    else out.push(`${js(code)};`);
  }
  return [...out, ...open.reverse().map(o => o.end)].join('\n');
}

// the contracts' functions of one expression, which can go on over deeper lines.
for (const file of readdirSync(import.meta.dir).filter(f => f.endsWith('.contract')))
  for (const m of readContract(file).matchAll(/^fn (\w+)\((.*?)\): [\w\[\]<>]+ = (.+(?:\n +\S.*)*)/gm))
    fns[m[1]!] = { params: m[2]!.split(',').map(p => p.split(':')[0]!.trim()).filter(Boolean), expr: m[3]!.replace(/\n\s+/g, ' ') };
for (const file of ['app.contract', ...readdirSync(import.meta.dir).filter(f => f.endsWith('-members.contract'))]) {
  const lines = readContract(file).split('\n');
  const from = lines.findIndex(l => l.startsWith(file === 'app.contract' ? 'component Multiplexer' : 'members Multiplexer'));
  for (let i = from + 1; i < lines.length && !/^(\S(?!\/)|  view$)/.test(lines[i]!); i++) {
    const body: string[] = [];
    for (let k = i + 1; k < lines.length && /^(    |\s*$)/.test(lines[k]!); k++) body.push(lines[k]!);
    const joined = [lines[i]!.trim(), ...body.map(l => l.trim()).filter(l => l && !l.startsWith('//'))].join(' ');
    let m: RegExpExecArray | null;
    if ((m = /^  state (\w+)(?:: [^=]+)? = (.+?)(?: persist)?$/.exec(lines[i]!))) states[m[1]!] = m[2]!;
    else if ((m = /^derive (\w+) = ([\s\S]+)$/.exec(joined)) && lines[i]!.startsWith('  derive')) derives[m[1]!] = m[2]!;
    else if ((m = /^  mutation (\w+) .*?(?: then (\w+))?$/.exec(lines[i]!))) thens[m[1]!] = m[2] ?? '';
    else if ((m = /^  action (\w+)(?:\((.*)\))?$/.exec(lines[i]!)))
      actions[m[1]!] = { params: (m[2] ?? '').split(',').map(p => p.split(':')[0]!.trim()).filter(Boolean), body };
    else if ((m = /^task (\w+) when (.+?)(?: key=(.+?))? after\((\d+), (\w+)(, wait=scrollend)?(?:, max=(\d+))?/.exec(joined)) && lines[i]!.startsWith('  task'))
      tasks.push({ name: m[1]!, when: js(m[2]!), key: js(m[3] ?? '""'), ms: Number(m[4]), action: m[5]!, waits: !!m[6], max: m[7] ? Number(m[7]) : undefined });
  }
}

// The app's folder in memory, for app.ts's sources: `files` by path.
export function memoryFs<T>() {
  const files = new Map<string, T>();
  const missing = () => Object.assign(new Error('missing'), { code: 'ENOENT' });
  const fs = {
    mkdir: async () => {},
    readFile: async (p: string) => { if (!files.has(p)) throw missing(); return files.get(p)!; },
    readdir: async (d: string) => [...files.keys()].filter(p => p.startsWith(`${d}/`)).map(p => p.slice(d.length + 1)),
    copyFile: async (from: string, to: string) => { if (!files.has(from)) throw missing(); files.set(to, files.get(from)!); },
    atomicWriteFile: async (p: string, bytes: T) => { files.set(p, bytes); },
    rm: async (p: string) => { files.delete(p); },
  };
  return { files, fs };
}

// A view as its indented lines: enough to say where a control sits and what a state would draw.
export type Node = { code: string; children: Node[] };
// the node whose line starts with `head` (with its attributes' lines), and what is under it.
export function view(file: string, head: string): Node {
  const root: Node = { code: '', children: [] }, open = [{ indent: -1, node: root }];
  let last = root, found: Node | undefined;
  for (const line of readContract(file).split('\n')) {
    const code = line.trim(), indent = line.search(/\S/);
    if (!code || code.startsWith('//')) continue;
    // attributes and unfinished expressions go on over deeper lines.
    const unfinished = /[,(\[]$/.test(last.code) || last.code.split('(').length > last.code.split(')').length;
    if (indent > open.at(-1)!.indent && (unfinished || /^([\w-]+=|[?:])/.test(code))) { last.code += ` ${code}`; continue; }
    while (indent <= open.at(-1)!.indent) open.pop();
    last = { code, children: [] };
    open.at(-1)!.node.children.push(last);
    open.push({ indent, node: last });
    if (!found && code.startsWith(head)) found = last;
  }
  if (!found) throw new Error(`no ${head} in ${file}`);
  return found;
}
// the node and its ancestors, outermost first, for each node that matches.
export function paths(node: Node, match: (code: string) => boolean, above: Node[] = []): Node[][] {
  const here = [...above, node];
  return [...(match(node.code) ? [here] : []), ...node.children.flatMap(c => paths(c, match, here))];
}
// the expression that starts at `from`: up to the next space, comma or closing bracket.
function expression(code: string, from: number): string {
  let i = from;
  while (i < code.length && !/[\s,)]/.test(code[i]!)) i = /["`([{]/.test(code[i]!) ? skip(code, i) : i + 1;
  return code.slice(from, i);
}
export function attr(node: Node, name: string): string | undefined {
  const m = new RegExp(`(?<![\\w-])${name}=(?!=)`).exec(node.code);
  return m ? expression(node.code, m.index + m[0].length) : undefined;
}
export const content = (node: Node) => expression(node.code, node.code.indexOf(' ') + 1);
type Evaluate = (src: string, locals: Record<string, unknown>) => unknown;
export type Drawn = { node: Node; locals: Record<string, unknown> };
// the nodes under `node` that `if` and `for` leave on screen, each with its loop values.
export function draw(node: Node, evaluate: Evaluate, locals: Record<string, unknown> = {}): Drawn[] {
  let taken = false;
  return node.children.flatMap((child): Drawn[] => {
    const branch = /^(else )?if (.+)$/.exec(child.code), loop = /^for (\w+) in (.+?) key=/.exec(child.code);
    if (branch || child.code === 'else') {
      if (branch && !branch[1]) taken = false;
      if (taken) return [];
      taken = branch ? Boolean(evaluate(branch[2]!, locals)) : true;
      return taken ? draw(child, evaluate, locals) : [];
    }
    if (loop) return (evaluate(loop[2]!, locals) as unknown[]).flatMap(v => draw(child, evaluate, { ...locals, [loop[1]!]: v }));
    if (/^(match|case) /.test(child.code)) throw new Error(`draw cannot choose ${child.code}`);
    return [{ node: child, locals }, ...draw(child, evaluate, locals)];
  });
}

type Entry = { id: number; name: string; params: string[] };
type Slot = { value?: unknown; failed?: boolean; pending?: boolean };

// `world` holds what the test decides: resources' slots by name, states and derives by value. `also`
// names states whose tasks run too. `stuckScroll`: no `scrollend` comes, so a task waiting for it runs at its max.
export function contract(world: Record<string, unknown> = {}, resources: Record<string, Slot> = {}, also: string[] = [], { stuckScroll = false } = {}) {
  let entry = 1, now = 0;
  const values: Record<string, unknown> = {}, slots: Record<string, Slot> = { ...resources };
  const calls: [string, ...unknown[]][] = [], sends: { mutation: string; source: string; args: unknown[] }[] = [], refreshed: string[] = [];
  const armed = new Map<string, { key: unknown; at: number }>();
  for (const name of Object.keys(thens)) slots[name] = {};
  const open = (nav: Entry[], to: Omit<Entry, 'id'>) => [...nav, { id: entry++, ...to }];
  const go = (nav: Entry[], to: Omit<Entry, 'id'>) => {
    const prior = nav.findLastIndex(e => e.name === to.name && Bun.deepEquals(e.params, to.params));
    return prior === -1 ? open(nav, to) : nav.slice(0, prior + 1);
  };
  values.nav = [{ id: entry++, name: 'home', params: [] }, { id: entry++, name: 'room', params: ['!a'] }];
  values.roomList = { rooms: [] };
  const known: Record<string, unknown> = {
    undefined, Math, Bun, none: undefined, some: (x: unknown) => x, first: (l: unknown[]) => l[0], ...Object.fromEntries(['floor', 'round', 'max', 'min'].map(n => [n, Math[n as 'max']])),
    sortBy: (list: unknown[], key: (value: unknown) => string | number) =>
      list.map(value => ({ value, key: key(value) })).sort((a, b) => a.key < b.key ? -1 : a.key > b.key ? 1 : 0).map(item => item.value),
    top: (nav: Entry[]) => nav.at(-1), stack: (nav: Entry[]) => nav, path: (name: string, ...params: string[]) => ({ name, params }),
    push: open, go, replace: (nav: Entry[], to: Omit<Entry, 'id'>) => open(nav.slice(0, -1), to),
    failed: (n: string) => slots[n]?.failed === true, pending: (n: string) => slots[n]?.pending === true,
    failure: (n: string) => slots[n]?.failed ? { code: 'error', message: '', reason: '' } : undefined,
  };
  type Commit = { writes: Map<string, unknown>; sent: string[] };
  const read = (name: string, commit?: Commit): unknown => {
    if (name in world) return world[name];
    // back() is an action, back(nav) is the route operation.
    if (name === 'back') return (nav?: Entry[]) => nav ? nav.slice(0, -1) : run('back', [], commit!);
    if (name in known) return known[name];
    if (name in slots) return slots[name]!.value;
    if (name in values) return values[name];
    if (name in states) return values[name] = evaluate(js(states[name]!));
    if (name in derives) return evaluate(js(derives[name]!), commit);
    if (name in actions) return (...given: unknown[]) => run(name, given, commit!);
    if (name in fns) return new Function('$s', `with ($s) { return (${fns[name]!.params.join(', ')}) => (${js(fns[name]!.expr)}); }`)(scope(commit));
    // a record's constructor, else a host command.
    if (/^[A-Z]/.test(name)) return (...parts: object[]) => Object.assign({}, ...parts);
    return (...given: unknown[]) => { calls.push([name, ...given]); };
  };
  const scope = (commit?: Commit) => new Proxy({}, {
    has: (_, name) => typeof name === 'string' && !name.startsWith('$'),
    get: (_, name) => typeof name === 'string' ? read(name, commit) : undefined,
  });
  const evaluate = (code: string, commit?: Commit) => new Function('$s', `with ($s) { return (${code}); }`)(scope(commit));
  function run(name: string, given: unknown[], commit: Commit) {
    const { params, body } = actions[name]!;
    new Function('$s', '$write', '$send', '$refresh', `with ($s) { return ((${params.join(', ')}) => { ${statements(body)} }); }`)(
      scope(commit), (n: string, v: unknown) => {
        if (!(n in thens) && !(n in states) && n !== 'nav') throw new Error(`${name} writes ${n}, no state or mutation`);
        commit.writes.set(n, v);
      },
      (mutation: string, source: string, sentArgs: unknown[]) => { sends.push({ mutation, source, args: sentArgs }); commit.sent.push(mutation); },
      (n: string) => refreshed.push(n))(...given);
  }
  // the gates that read a mutation or resource in play: the rest of the app's tasks need the whole app.
  // a gate may read its mutation through a derive (`requestRefused`): follow each one once.
  const inPlay = (code: string, seen = new Set<string>()): boolean => [...code.matchAll(/\w+/g)].some(([n]) => {
    if (n in touched) return true;
    if (!Object.hasOwn(derives, n) || seen.has(n)) return false;
    seen.add(n);
    return inPlay(derives[n]!, seen);
  });
  const gates = () => tasks.filter(t => inPlay(t.when));
  const touched: Record<string, true> = Object.assign(Object.create(null), Object.fromEntries([...Object.keys(resources), ...also].map(n => [n, true])));
  function step() {
    for (const t of gates()) {
      if (!evaluate(t.when)) { armed.delete(t.name); continue; }
      const key = evaluate(t.key);
      if (armed.get(t.name)?.key !== key || !armed.has(t.name)) armed.set(t.name, { key, at: now + t.ms + (stuckScroll && t.waits ? t.max ?? Infinity : 0) });
    }
  }
  function act(name: string, ...given: unknown[]) {
    const commit: Commit = { writes: new Map(), sent: [] };
    run(name, given, commit);
    for (const [n, v] of commit.writes) if (n in thens) slots[n] = { value: v }; else if (n in world) world[n] = v; else values[n] = v;
    for (const m of commit.sent) { slots[m] = { value: slots[m]!.value, pending: true }; touched[m] = true; }
    step();
  }
  return {
    act, calls, sends, refreshed, read: (name: string) => read(name),
    // a view's expression, its props and loop values over the app's own names.
    eval(src: string, locals: Record<string, unknown> = {}): unknown {
      const over = new Proxy({}, {
        has: (_, name) => typeof name === 'string' && !name.startsWith('$'),
        get: (_, name) => typeof name !== 'string' ? undefined : Object.hasOwn(locals, name) ? locals[name] : read(name),
      });
      return new Function('$s', `with ($s) { return (${js(src)}); }`)(over);
    },
    // a view's `press=`: a call, or an action or prop by name.
    press(src: string, locals: Record<string, unknown> = {}) {
      const pressed = this.eval(src, locals);
      if (typeof pressed === 'function') pressed();
    },
    set(changes: Record<string, unknown>) { Object.assign(world, changes); step(); },
    // the request in flight for a mutation ends: with an answer (then its `then`), or refused.
    answer(mutation: string, value: unknown) {
      if (!slots[mutation]!.pending) return; // forgotten: an assignment dropped it.
      slots[mutation] = { value };
      if (thens[mutation]) act(thens[mutation]!); else step();
    },
    fail(mutation: string) {
      if (!slots[mutation]!.pending) return;
      slots[mutation] = { value: slots[mutation]!.value, failed: true };
      step();
    },
    resource(name: string, slot: Slot) { slots[name] = slot; touched[name] = true; step(); },
    // the clock moves on, and the timers due by then run in order.
    pass(ms: number) {
      const until = now + ms;
      for (let turns = 0; ; turns++) {
        const next = [...armed].filter(([, a]) => a.at <= until).sort((a, b) => a[1].at - b[1].at)[0];
        if (!next) break;
        if (turns > 100) throw new Error(`${next[0]} runs without end`);
        now = next[1].at;
        next[1].at = Infinity;
        act(tasks.find(t => t.name === next[0])!.action);
      }
      now = until;
    },
    route: () => (values.nav as Entry[]).at(-1)!.name,
  };
}
