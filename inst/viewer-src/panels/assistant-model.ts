// The Assistant panel's model (adr/0051): the conversation as R sends it, and
// a small markdown reader for the model's replies. R holds the conversation
// (R/assistant.R): the page shows it, from `assistant_state` (all of it: on
// ready, a new message, a reset) and `assistant_turn` (the turn being
// written, as it streams). Nothing here touches the DOM.

export interface TextPart { type: 'text'; text: string }
export interface ToolPart {
  type: 'tool'; id: string; name: string; input?: Record<string, unknown>;
  code?: string | null; result?: string | null; error?: boolean | null;
}
export type Part = TextPart | ToolPart;
export interface UserTurn { role: 'user'; text: string; from?: string }
export interface AssistantTurn {
  role: 'assistant'; parts: Part[]; done?: boolean;
  error?: string | null; cost?: number | null; ms?: number | null;
}
export type Turn = UserTurn | AssistantTurn;
export interface Conversation {
  available: boolean; why?: string | null; busy: boolean;
  model?: string | null; error?: string | null; turns: Turn[];
  // The saved chat this is (adr/0052), and why it could not be saved
  chat_id?: string | null; save_error?: string | null;
  // What the assistant needs, for its options (lens_assistant_setup())
  setup: Setup;
}

// ── Setup (lens_assistant_setup(), ui/assistant-options.ts): what R has and
// lacks, the models offered and the data notice ──

export interface ModelChoice { id: string; label: string; about: string }
export interface Provider { id: string; label: string }
// A model Ollama is downloading, in bytes; or the last one's `error`
export interface Pull { model: string; completed: number; total: number; error: string | null }
export interface Setup {
  // Who answers (adr/0053), and its company, app and way of signing in
  provider: string; provider_fixed: boolean; providers: Provider[];
  label: string; company: string; cli_name: string; command: string; url: string; option: string;
  min_version: string | null; new_enough: boolean;
  sign_in: string; signs_in: boolean;
  // The R package it is reached with
  package: string; package_ok: boolean;
  // Ollama: a model on the computer running R, no account and nothing sent;
  // `running`: its server answers
  local: boolean; running: boolean; pull: Pull | null;
  cli: string | null; version: string | null;
  // null: not asked (assistant_state), or the CLI could not tell
  signed_in: boolean | null;
  // The account's name or address, when its app says
  account: string | null; auth_method: string | null;
  model: string; model_fixed: boolean; models: ModelChoice[];
  accepted: boolean; notice: string[];
  ready: boolean;
}

export const emptySetup = (): Setup => ({
  provider: 'claude', provider_fixed: false, providers: [], label: 'Claude', company: 'Anthropic',
  cli_name: 'Claude Code CLI', command: 'claude', url: '', option: '', min_version: null, new_enough: false,
  sign_in: '', signs_in: false,
  package: 'processx', package_ok: false, local: false, running: true, pull: null, cli: null, version: null, signed_in: null, account: null, auth_method: null,
  model: '', model_fixed: false, models: [], accepted: false, notice: [], ready: false,
});

const strOrNull = (v: unknown): string | null => (typeof v === 'string' && v !== '' ? v : null);

// R's setup status (`assistant_state`'s `setup`, the `assistant_setup` ask)
export function fromSetup(msg: unknown): Setup {
  const m = (msg && typeof msg === 'object' ? msg : {}) as Record<string, unknown>;
  const models = (Array.isArray(m.models) ? m.models : [])
    .filter((x): x is Record<string, unknown> => !!x && typeof x === 'object' && typeof (x as { id?: unknown }).id === 'string')
    .map(x => ({ id: x.id as string, label: typeof x.label === 'string' ? x.label : x.id as string,
      about: typeof x.about === 'string' ? x.about : '' }));
  const none = emptySetup();
  const str = (k: 'provider' | 'label' | 'company' | 'cli_name' | 'command' | 'url' | 'option' | 'sign_in' | 'package') =>
    strOrNull(m[k]) ?? none[k];
  return {
    provider: str('provider'), provider_fixed: m.provider_fixed === true,
    providers: (Array.isArray(m.providers) ? m.providers : [])
      .filter((x): x is Provider => !!x && typeof x.id === 'string' && typeof x.label === 'string'),
    label: str('label'), company: str('company'), cli_name: str('cli_name'), command: str('command'),
    // Only a web address becomes a link
    url: /^https:\/\//.test(str('url')) ? str('url') : '', option: str('option'),
    min_version: strOrNull(m.min_version), new_enough: m.new_enough === true,
    sign_in: str('sign_in'), signs_in: m.signs_in === true,
    package: str('package'), package_ok: m.package_ok === true, local: m.local === true, running: m.running !== false, pull: fromPull(m.pull),
    cli: strOrNull(m.cli), version: strOrNull(m.version),
    account: strOrNull(m.account),
    signed_in: typeof m.signed_in === 'boolean' ? m.signed_in : null,
    auth_method: strOrNull(m.auth_method),
    model: strOrNull(m.model) ?? '', model_fixed: m.model_fixed === true, models,
    accepted: m.accepted === true,
    notice: Array.isArray(m.notice) ? m.notice.filter((x): x is string => typeof x === 'string')
      : typeof m.notice === 'string' ? [m.notice] : [],
    ready: m.ready === true,
  };
}

export function fromPull(d: unknown): Pull | null {
  const m = (d ?? {}) as Record<string, unknown>;
  const n = (v: unknown) => (typeof v === 'number' && v > 0 ? v : 0);
  if (typeof m.model !== 'string') return null;
  return { model: m.model, completed: n(m.completed), total: n(m.total), error: strOrNull(m.error) };
}
// How far a download is: "1.2 of 3.3 GB"
export const pullText = (p: Pull): string => {
  const gb = (v: number) => (v / 1e9).toFixed(1);
  return p.total ? `${gb(p.completed)} of ${gb(p.total)} GB` : 'starting…';
};

// Whether the models are offered: once signed in. Claude Code may not be able to
// say (an API key, a cloud provider), which does not hide them
export const showModels = (s: Setup, checking: boolean): boolean =>
  s.cli !== null && s.new_enough
  && (s.signed_in === true || (s.signed_in === null && !s.signs_in && !checking));

// R's `assistant_sign_in`: the company's sign-in page, to open on any computer,
// and the code to type there, or whether it ends with one to paste here.
// null when it is not a web page, which must not become a link
export interface SignInPrompt { provider: string; url: string; code: string | null; paste: boolean }
export function fromPrompt(d: unknown): SignInPrompt | null {
  const m = (d ?? {}) as Record<string, unknown>;
  if (typeof m.url !== 'string' || !/^https:\/\//.test(m.url) || typeof m.provider !== 'string') return null;
  return { provider: m.provider, url: m.url, code: strOrNull(m.code), paste: m.paste === true };
}

// A model as the panel's foot shows it
export const modelName = (m: string | null | undefined): string => (m ?? '').replace(/^claude-/, '');

export const emptyConversation = (): Conversation => ({ available: false, busy: false, turns: [], setup: emptySetup() });

// `assistant_state`: the whole conversation
export function fromState(msg: Partial<Conversation> | null | undefined): Conversation {
  return {
    available: !!msg?.available, why: msg?.why ?? null, busy: !!msg?.busy,
    model: msg?.model ?? null, error: msg?.error ?? null,
    turns: Array.isArray(msg?.turns) ? msg!.turns.map(normTurn) : [],
    chat_id: typeof msg?.chat_id === 'string' ? msg.chat_id : null,
    save_error: typeof msg?.save_error === 'string' ? msg.save_error : null,
    setup: fromSetup(msg?.setup),
  };
}

// ── Saved chats (adr/0052): R keeps each conversation in a file; the page
// lists them (the `chats` ask) and shows one read-only (the `chat` ask) ──

export interface ChatSummary {
  id: string; title: string; created: number; updated: number; messages: number; model?: string | null;
}
export interface ChatList { current: string | null; chats: ChatSummary[] }
export interface SavedChat { id: string; title: string; created: number; updated: number; model?: string | null; turns: Turn[] }

const num = (v: unknown): number => (typeof v === 'number' && Number.isFinite(v) ? v : NaN);
const str = (v: unknown): string => (typeof v === 'string' ? v : '');

export function fromChatList(msg: unknown): ChatList {
  const m = (msg ?? {}) as { current?: unknown; chats?: unknown };
  const chats = (Array.isArray(m.chats) ? m.chats : [])
    .filter((c): c is Record<string, unknown> => !!c && typeof c === 'object' && typeof (c as { id?: unknown }).id === 'string')
    .map(c => ({ id: c.id as string, title: str(c.title), created: num(c.created), updated: num(c.updated),
      messages: typeof c.messages === 'number' ? c.messages : 0, model: str(c.model) || null }));
  return { current: typeof m.current === 'string' ? m.current : null, chats };
}

export function fromSavedChat(msg: unknown): SavedChat {
  const m = (msg ?? {}) as Record<string, unknown>;
  const turns = Array.isArray(m.turns) ? (m.turns as Turn[]).filter(t => t && (t.role === 'user' || t.role === 'assistant')) : [];
  return { id: str(m.id), title: str(m.title), created: num(m.created), updated: num(m.updated),
    model: str(m.model) || null, turns: turns.map(t => (t.role === 'assistant' ? { ...normTurn(t), done: true } : normTurn(t))) };
}

// When a chat was last written, short: a time today, else a date
export function chatWhen(ms: number, now: Date = new Date()): string {
  if (!Number.isFinite(ms)) return '';
  const d = new Date(ms);
  const sameDay = d.getFullYear() === now.getFullYear() && d.getMonth() === now.getMonth() && d.getDate() === now.getDate();
  if (sameDay) return d.toLocaleTimeString([], { hour: '2-digit', minute: '2-digit' });
  return d.toLocaleDateString([], d.getFullYear() === now.getFullYear()
    ? { month: 'short', day: 'numeric' } : { year: 'numeric', month: 'short', day: 'numeric' });
}

// `assistant_turn`: turn `index` (1-based, as R counts) replaced or added
export function withTurn(c: Conversation, msg: { index: number; turn: Turn; busy?: boolean; model?: string | null }):
    Conversation {
  const turns = c.turns.slice();
  const i = msg.index - 1;
  if (i < 0 || i > turns.length) return c;   // a turn we never had: wait for the next state
  turns[i] = normTurn(msg.turn);
  return { ...c, available: true, busy: !!msg.busy, model: msg.model ?? c.model, turns };
}

function normTurn(t: Turn): Turn {
  if (t.role === 'user') return { role: 'user', text: String(t.text ?? ''), from: t.from };
  return { ...t, parts: Array.isArray(t.parts) ? t.parts : [] };
}

// The turn still being written: the last one, an assistant turn not done
export function pending(c: Conversation): AssistantTurn | null {
  const t = c.turns[c.turns.length - 1];
  return t && t.role === 'assistant' && !t.done ? t : null;
}

// A tool call in one line: its name and arguments, e.g. `colour_by gene=Cd3e`
export function toolLabel(p: ToolPart): string {
  const args = Object.entries(p.input ?? {}).map(([k, v]) =>
    `${k}=${Array.isArray(v) ? v.join(',') : typeof v === 'object' && v !== null ? JSON.stringify(v) : String(v)}`);
  const s = [p.name.replace(/_/g, ' '), ...args].join(' ');
  return s.length > 80 ? `${s.slice(0, 79)}…` : s;
}

// ── Markdown, the subset Claude's short replies use ──
// Blocks: paragraphs, `#` headings, fenced code, `-`/`*` and `1.` lists,
// `|` tables (a header row, its `---` line, then rows).
// Inline: `code`, **bold**, *em*. Everything else is text: nothing becomes
// HTML, so the panel builds nodes from these with textContent alone.

export interface Inline { t: 'text' | 'code' | 'bold' | 'em'; s: string }
export type Block =
  | { t: 'p'; inl: Inline[] }
  | { t: 'h'; inl: Inline[] }
  | { t: 'code'; s: string }
  | { t: 'ul' | 'ol'; items: Inline[][] }
  | { t: 'table'; head: Inline[][]; rows: Inline[][][] };

export function parseMarkdown(src: string): Block[] {
  const out: Block[] = [];
  const lines = src.replace(/\r\n?/g, '\n').split('\n');
  let para: string[] = [];
  let list: { t: 'ul' | 'ol'; items: Inline[][] } | null = null;
  const flush = () => {
    if (para.length) out.push({ t: 'p', inl: parseInline(para.join(' ')) });
    para = [];
    if (list) out.push(list);
    list = null;
  };
  for (let i = 0; i < lines.length; i++) {
    const line = lines[i];
    if (/^\s*```/.test(line)) {
      flush();
      const body: string[] = [];
      for (i++; i < lines.length && !/^\s*```/.test(lines[i]); i++) body.push(lines[i]);
      out.push({ t: 'code', s: body.join('\n') });
      continue;
    }
    // A table: a `|` row followed by its |---| line
    if (/^\s*\|/.test(line) && i + 1 < lines.length && /^\s*\|?\s*:?-{2,}/.test(lines[i + 1])) {
      flush();
      const head = cells(line).map(parseInline);
      const rows: Inline[][][] = [];
      for (i += 2; i < lines.length && /^\s*\|/.test(lines[i]); i++) rows.push(cells(lines[i]).map(parseInline));
      i--;
      out.push({ t: 'table', head, rows });
      continue;
    }
    const h = /^\s*#{1,6}\s+(.*)$/.exec(line);
    if (h) { flush(); out.push({ t: 'h', inl: parseInline(h[1]) }); continue; }
    const ul = /^\s*[-*]\s+(.*)$/.exec(line);
    const ol = /^\s*\d+[.)]\s+(.*)$/.exec(line);
    if (ul || ol) {
      const t = ul ? 'ul' : 'ol';
      if (para.length) { out.push({ t: 'p', inl: parseInline(para.join(' ')) }); para = []; }
      if (list && list.t !== t) { out.push(list); list = null; }
      list ??= { t, items: [] };
      list.items.push(parseInline((ul ?? ol)![1]));
      continue;
    }
    if (!line.trim()) { flush(); continue; }
    if (list) {   // a continuation line of the last item
      const items = (list as { items: Inline[][] }).items;
      items[items.length - 1].push({ t: 'text', s: ' ' }, ...parseInline(line.trim()));
      continue;
    }
    para.push(line.trim());
  }
  flush();
  return out;
}

// A table row's cells: split on `|`, the outer ones dropped
const cells = (row: string): string[] =>
  row.trim().replace(/^\|/, '').replace(/\|$/, '').split('|').map(c => c.trim());

export function parseInline(s: string): Inline[] {
  const out: Inline[] = [];
  const re = /`([^`]+)`|\*\*([^*]+)\*\*|\*([^*\s][^*]*)\*/g;
  let last = 0;
  for (let m = re.exec(s); m; m = re.exec(s)) {
    if (m.index > last) out.push({ t: 'text', s: s.slice(last, m.index) });
    if (m[1] != null) out.push({ t: 'code', s: m[1] });
    else if (m[2] != null) out.push({ t: 'bold', s: m[2] });
    else out.push({ t: 'em', s: m[3] });
    last = re.lastIndex;
  }
  if (last < s.length) out.push({ t: 'text', s: s.slice(last) });
  return out;
}
