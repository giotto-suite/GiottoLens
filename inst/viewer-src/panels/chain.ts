// The Analysis panel's Cards view (experimental): the chain of analysis cards
// R holds (viewer$chain(), R/cards.R), drawn as a spine of object cards (each
// makes the object the cards below read) with result cards branching off it
// (they read the object and pass it on unchanged). The card library is a
// flyout beside the left tray; its cards and presets are dragged into the
// gaps of the chain, and cards in the chain are dragged to move them. A gap
// takes a card only where what the card reads is made above it (`gaps`, the
// items the object has there, against the card's `requires`).
//
// A card has a kind, the Giotto verb family it belongs to (filter, process,
// reduce, network, cluster, analyze), which groups the library and decides
// what it does in the viewer (R colours the cells by a cluster card's column;
// filter and cluster cards offer "colour by"), and, when the verb works by
// several methods, a method menu of those the object's expression has.
//
// A card with a steps parameter (Process expression) holds sub-cards, Giotto
// param families (Normalize, Scale, Threshold) with their own method menus,
// listed in the library under "process steps" and dragged into its gaps only.
//
// A decide card (Set value) sets variables. A parameter whose type a variable
// above it fits has a menu beside it: its own value, or a variable's, shown
// in place of its control. The variables strip at the top lists them.
//
// Three layouts of the same chain (store `cardsLayout`): `cards`, each card in
// full; `compact`, a line each (kind glyph, label, method, the variables it
// takes), opened in place; `symbols`, a glyph each on the spine in a narrow
// tray (panels/drawer.ts), coloured by status, which a click opens as a line.
// Order, status and what a card takes read the same in all three, and all
// three take dragged cards.
//
// R sends the whole chain as `chain_state` after every change; the page
// sends chain_add / chain_move / chain_remove / chain_set / chain_bind / chain_step_add /
// chain_step_move / chain_step_remove / chain_step_set / chain_run /
// chain_cancel and draws what R sends back.
import { createIcons, icons } from 'lucide';
import { store, actions } from '../core/store.ts';
import type { CardsLayout } from '../core/store.ts';
import { state } from '../core/state.js';
// @ts-ignore: plain JS module
import { onMessage, sendToR, isConnected } from '../core/comms.js';

interface Item { kind: string; name: string; by: string }
interface Need { kind: string; name?: string | null }
interface Param {
  id: string; label: string; type: string; value: string;
  vars?: string[]; bound?: string | null; [k: string]: unknown;
}
interface Variable { name: string; type: string; value: string; by: string; used_by: string }
interface LibCard {
  id: string; label: string; kind: string; fun: string; brief: string;
  object: boolean; declared: boolean; changes_cells: boolean; requires: Need[];
  methods?: string[] | null;
}
interface Preset { id: string; label: string; brief: string; cards: string[] }
interface LibStep { id: string; label: string; brief: string; ctor: string; methods?: string[] | null }
interface StepInst { id: string; sub: string; label: string; brief: string; ctor: string; params: Param[] }
interface Table { id: string; title: string; [k: string]: unknown }
interface Card {
  id: string; card: string; label: string; fun: string; kind: string; method?: string | null;
  columns: string[]; offer: boolean;
  object: boolean; declared: boolean; changes_cells: boolean;
  status: string; message: string; elapsed?: number; secs?: number;
  reads_from: string[]; params: Param[]; tables: Table[];
}
interface ChainState {
  ready: boolean; cards: Card[]; gaps: Item[][]; busy: boolean; disk?: boolean;
  library: LibCard[]; presets: Preset[]; steps: LibStep[]; variables?: Variable[];
}
type Drag = { kind: 'card'; card: string } | { kind: 'preset'; id: string } | { kind: 'move'; id: string }
  | { kind: 'step'; sub: string } | { kind: 'stepmove'; card: string; step: string };

// What analysis.js lends the view: its parameter rows and result tables
export interface ChainHelpers {
  paramsBlock(step: { id: string; params: Param[] }, send: (id: string, param: string, value: string) => void,
    key: string, rerender: () => void): HTMLElement;
  tableBlock(stepId: string, t: Table): HTMLElement;
  refresh(): void;
}

const KINDS: [string, string][] = [['decide', 'decide'], ['filter', 'filter'], ['process', 'process'],
  ['reduce', 'reduce'], ['network', 'network'], ['cluster', 'cluster'], ['analyze', 'analyze']];
const KIND_ICON: Record<string, string> = {
  decide: 'variable', filter: 'funnel', process: 'sliders-horizontal', reduce: 'chart-scatter',
  network: 'waypoints', cluster: 'shapes', analyze: 'microscope',
};
const LAYOUTS: [CardsLayout, string, string][] = [
  ['cards', 'rows-3', 'the cards in full'],
  ['compact', 'list', 'a line per card'],
  ['symbols', 'panel-left-close', 'a glyph per card, in a narrow tray'],
];
const KIND_LABEL: Record<string, string> = {
  expression: 'expression values', pca: 'a PCA', umap: 'a UMAP', nn_network: 'a nearest network',
  spatial_network: 'a spatial network', spatial_locs: 'spatial locations',
  cell_group: 'a categorical cell column', feat_meta: 'a feature metadata column',
};

let chain: ChainState | null = null;
let opened = false;              // chain_open sent
let showWanted = false;          // R asked to show the Cards view
let dragging: Drag | null = null;
let deferred = false;            // a refresh skipped during a drag
let hover: string | null = null; // the card under the pointer
const expanded = new Set<string>();
let listEl: HTMLElement | null = null;
let anchor: HTMLElement | null = null;   // the view, which the library sits beside
let lib: HTMLElement | null = null;
let libOpen = false;
let libFilter = '';
let reveal: string | null = null;        // the card to scroll to once drawn
let refresh = () => {};

const el = (tag: string, className = '', text = '') =>
  Object.assign(document.createElement(tag), { className, textContent: text });
const icon = (name: string) => { const i = el('i'); i.setAttribute('data-lucide', name); return i; };
const kindIcon = (kind: string) => { const i = icon(KIND_ICON[kind] ?? 'square'); i.classList.add('ch-kind'); return i; };

export function initChain(opts: { refresh: () => void; place: () => void }): void {
  refresh = opts.refresh;
  onMessage('chain_state', ({ open, ...s }: ChainState & { open?: boolean }) => {
    chain = s;
    if (open) { showWanted = true; opts.place(); }
    if (dragging) { deferred = true; return; }
    refresh();
    renderLibrary();
  });
  store.subscribe(s => s.drawerWidth, placeLibrary);
  store.subscribe(s => s.cardsLayout, () => { refresh(); requestAnimationFrame(placeLibrary); });
  store.subscribe(s => s.drawer, () => { if (!store.getState().drawer) closeLibrary(); });
  window.addEventListener('resize', placeLibrary);
}

// Whether R asked to show the Cards view since the last call
export function takeShowWanted(): boolean {
  const w = showWanted;
  showWanted = false;
  return w;
}
export const chainDragging = (): boolean => !!dragging;
export const chainModel = (): ChainState | null => chain;

const libCard = (id: string) => chain?.library.find(c => c.id === id);
const kindLabel = (k: string) => KIND_LABEL[k] ?? k;

// Why a card cannot go in gap `at` (0-based: before card `at`), or null
function gapProblem(at: number): string | null {
  if (!dragging || !chain) return null;
  if (dragging.kind === 'preset') return null;
  if (dragging.kind === 'step' || dragging.kind === 'stepmove')
    return 'process steps go inside a Process expression card';
  const d = dragging;
  const card = d.kind === 'card' ? libCard(d.card)
    : libCard(chain.cards.find(c => c.id === d.id)?.card ?? '');
  if (!card) return null;
  const items = chain.gaps[at] ?? [];
  for (const n of card.requires) {
    if (!items.some(it => it.kind === n.kind && (n.name == null || it.name === n.name)))
      return `${card.label} needs ${kindLabel(n.kind)}${n.name ? ` '${n.name}'` : ''} above it`;
  }
  return null;
}

function startDrag(e: DragEvent, d: Drag): void {
  dragging = d;
  e.dataTransfer?.setData('text/plain', JSON.stringify(d));
  if (e.dataTransfer) e.dataTransfer.effectAllowed = d.kind === 'move' ? 'move' : 'copy';
  // After the browser took its drag image
  requestAnimationFrame(() => {
    document.body.classList.add('ch-dragging');
    markGaps();
  });
}
function endDrag(): void {
  dragging = null;
  document.body.classList.remove('ch-dragging');
  for (const g of listEl?.querySelectorAll<HTMLElement>('.ch-gap, .ch-subgap') ?? [])
    g.classList.remove('ch-over', 'ch-invalid');
  if (deferred) { deferred = false; refresh(); renderLibrary(); }
}
function markGaps(): void {
  for (const g of listEl?.querySelectorAll<HTMLElement>('.ch-gap') ?? []) {
    const why = gapProblem(Number(g.dataset.at));
    g.classList.toggle('ch-invalid', !!why);
    g.title = why ?? 'drop here';
  }
  for (const g of listEl?.querySelectorAll<HTMLElement>('.ch-subgap') ?? []) {
    const why = subGapProblem(g.dataset.card ?? '', (g.dataset.accepts ?? '').split(' '));
    g.classList.toggle('ch-invalid', !!why);
    g.title = why ?? 'drop the step here';
  }
}

// Why the step dragged cannot go among the steps of card `card`, or null
function subGapProblem(card: string, accepts: string[]): string | null {
  if (!dragging) return null;
  if (dragging.kind === 'step')
    return accepts.includes(dragging.sub) ? null : 'this card does not take that step';
  if (dragging.kind === 'stepmove')
    return dragging.card === card ? null : 'steps move within their card';
  return 'cards go between cards, not among steps';
}

function subGap(c: Card, sp: Param & { accepts: string[] }, at: number, empty: boolean): HTMLElement {
  const g = el('div', 'ch-subgap' + (empty ? ' ch-subempty' : ''));
  g.dataset.card = c.id;
  g.dataset.at = String(at);
  g.dataset.accepts = sp.accepts.join(' ');
  if (empty) g.textContent = 'drag steps here from the card library (process steps)';
  g.addEventListener('dragover', e => {
    if (!dragging || subGapProblem(c.id, sp.accepts)) return;
    e.preventDefault();
    e.stopPropagation();
    if (e.dataTransfer) e.dataTransfer.dropEffect = dragging.kind === 'stepmove' ? 'move' : 'copy';
    g.classList.add('ch-over');
  });
  g.addEventListener('dragleave', () => g.classList.remove('ch-over'));
  g.addEventListener('drop', e => {
    e.preventDefault();
    e.stopPropagation();
    const d = dragging;
    endDrag();
    if (!d || subGapProblem(c.id, sp.accepts)) return;
    if (d.kind === 'step') sendToR('chain_step_add', { id: c.id, sub: d.sub, at: at + 1 });
    else if (d.kind === 'stepmove') {
      const steps = sp.value as unknown as StepInst[];
      const from = steps.findIndex(s => s.id === d.step);
      if (from < 0 || at === from || at === from + 1) return;
      sendToR('chain_step_move', { id: c.id, step: d.step, to: at < from ? at + 1 : at });
    }
  });
  return g;
}

// Beside each parameter a variable above the card fits: a menu of its own
// value or a variable's; bound, the parameter's control shows the variable
function bindControls(c: Card, block: HTMLElement): void {
  for (const p of c.params) {
    if (!p.vars?.length && !p.bound) continue;
    const ctl = block.querySelector<HTMLElement>(`[data-param="${CSS.escape(p.id)}"]`);
    const row = ctl?.closest<HTMLElement>('.an-row');
    if (!row) continue;
    const sel = el('select', 'an-sel ch-bind') as HTMLSelectElement;
    sel.dataset.bind = p.id;
    sel.title = 'take this value from a variable set above';
    sel.append(Object.assign(el('option', '', 'value'), { value: '' }));
    for (const v of new Set([...(p.vars ?? []), ...(p.bound ? [p.bound] : [])]))
      sel.append(Object.assign(el('option', '', `= ${v}`), { value: v }));
    sel.value = p.bound ?? '';
    sel.disabled = !isConnected();
    sel.addEventListener('click', e => e.stopPropagation());
    sel.addEventListener('change', () => sendToR('chain_bind', { id: c.id, param: p.id, var: sel.value || null }));
    if (p.bound) {
      const v = chain?.variables?.find(x => x.name === p.bound);
      for (const n of row.querySelectorAll<HTMLElement>('input, select:not(.ch-bind), .an-numwrap'))
        if (n.parentElement === row || n.closest('.an-numwrap')?.parentElement === row) n.style.display = 'none';
      row.append(el('span', 'ch-boundval', v ? `${v.name} = ${v.value}` : `${p.bound} (not set above)`));
      row.classList.add('ch-bound');
    }
    row.append(sel);
  }
}

// The variables the chain sets: name = value, where, and which cards use it
function variablesStrip(): HTMLElement | null {
  const vs = chain?.variables ?? [];
  if (!vs.length) return null;
  const box = el('div', 'ch-vars');
  for (const v of vs) {
    const chipEl = el('span', 'ch-var', `${v.name} = ${v.value}`);
    chipEl.dataset.var = v.name;
    chipEl.title = `set by ${v.by}` + (v.used_by ? `; used by ${v.used_by}` : '; not used yet');
    box.append(chipEl);
  }
  return box;
}

// Whether a parameter applies given its step's values (its `show_if`)
function paramApplies(params: Param[], p: Param): boolean {
  const si = p.show_if as Record<string, string[]> | undefined;
  if (!si) return true;
  return Object.entries(si).every(([k, vs]) => vs.includes(String(params.find(q => q.id === k)?.value)));
}

// "Colour by" for a column, once the page has it
function colorButton(column: string): HTMLElement {
  const b = el('button', 'an-btn ch-color') as HTMLButtonElement;
  b.title = `colour the cells by ${column}`;
  b.append(icon('palette'), document.createTextNode(column));
  b.disabled = !state.metaInfo?.has(column);
  b.addEventListener('click', e => { e.stopPropagation(); actions.setColorBy(column); });
  return b;
}

// The steps of a card, in order, between gaps that take dragged steps
function stepsBlock(c: Card, sp: Param & { accepts: string[] }, h: ChainHelpers): HTMLElement {
  const box = el('div', 'ch-steps');
  const steps = sp.value as unknown as StepInst[];
  if (!steps.length) { box.append(subGap(c, sp, 0, true)); return box; }
  steps.forEach((st, i) => {
    box.append(subGap(c, sp, i, false));
    const key = `${c.id}/${st.id}`;
    const s = el('div', 'ch-step' + (expanded.has(key) ? '' : ' an-collapsed'));
    s.dataset.step = st.id;
    const hd = el('div', 'ch-step-hd');
    hd.draggable = true;
    hd.title = 'drag to move; click to show its fields';
    hd.addEventListener('dragstart', e => { e.stopPropagation(); startDrag(e, { kind: 'stepmove', card: c.id, step: st.id }); });
    hd.addEventListener('dragend', endDrag);
    const chev = icon('chevron-down'); chev.className = 'an-chev';
    const rm = el('button', 'an-btn ch-remove') as HTMLButtonElement;
    rm.title = 'remove this step';
    rm.append(icon('x'));
    rm.disabled = !isConnected();
    rm.addEventListener('click', e => { e.stopPropagation(); sendToR('chain_step_remove', { id: c.id, step: st.id }); });
    const mp = st.params.find(p => p.id === 'method');
    const mlab = (mp?.choices as { value: string; label: string }[] | undefined)
      ?.find(c => c.value === mp?.value)?.label ?? mp?.value ?? '';
    const vals = st.params.filter(p => p.id !== 'method' && paramApplies(st.params, p) &&
        (p.type !== 'choice' || p.value !== p.default))
      .map(p => `${p.id} ${p.value}`).join(', ');
    hd.append(chev, el('span', 'ch-step-label', `${i + 1}. ${st.label}`),
      el('span', 'ch-method', mlab), el('span', 'an-fun', vals), rm);
    hd.addEventListener('click', () => {
      if (expanded.has(key)) expanded.delete(key); else expanded.add(key);
      s.classList.toggle('an-collapsed');
    });
    const body = el('div', 'an-step-body ch-step-body');
    body.append(el('div', 'an-note', `${st.brief} Giotto::${st.ctor}`));
    const send = (step: string, param: string, value: string) => {
      const p = st.params.find(q => q.id === param);
      if (p) p.value = value;
      sendToR('chain_step_set', { id: c.id, step, param, value });
    };
    body.append(h.paramsBlock({ id: st.id, params: st.params }, send, `chain/${key}`, h.refresh));
    s.append(hd, body);
    box.append(s);
  });
  box.append(subGap(c, sp, steps.length, false));
  return box;
}

function gap(at: number, last: boolean): HTMLElement {
  const g = el('div', 'ch-gap' + (last ? ' ch-gap-last' : ''));
  g.dataset.at = String(at);
  g.addEventListener('dragover', e => {
    if (!dragging || gapProblem(at)) return;
    e.preventDefault();
    if (e.dataTransfer) e.dataTransfer.dropEffect = dragging.kind === 'move' ? 'move' : 'copy';
    g.classList.add('ch-over');
  });
  g.addEventListener('dragleave', () => g.classList.remove('ch-over'));
  g.addEventListener('drop', e => {
    e.preventDefault();
    const d = dragging;
    endDrag();
    if (!d || gapProblem(at)) return;
    if (d.kind === 'card') sendToR('chain_add', { card: d.card, at: at + 1 });
    else if (d.kind === 'preset') sendToR('chain_add', { preset: d.id, at: at + 1 });
    else if (d.kind === 'move') {
      const from = chain?.cards.findIndex(c => c.id === d.id) ?? -1;
      if (from < 0 || at === from || at === from + 1) return;
      sendToR('chain_move', { id: d.id, to: at < from ? at + 1 : at });
    }
  });
  return g;
}

function statusText(c: Card): string {
  if (c.status === 'done') return c.secs != null ? `done ${c.secs.toFixed(1)} s` : 'done';
  if (c.status === 'running') return 'running';
  return c.status;
}

function chip(text: string, cls: string, title: string, ic?: string): HTMLElement {
  const s = el('span', `ch-chip ${cls}`);
  if (ic) s.append(icon(ic));
  s.append(document.createTextNode(text));
  s.title = title;
  return s;
}

function runButton(c: Card): HTMLButtonElement {
  const run = el('button', 'an-btn an-run ch-run') as HTMLButtonElement;
  run.title = 'run this card and the stale cards above it';
  run.append(icon('play'));
  run.disabled = !isConnected() || chain?.busy || c.status === 'done' || c.status === 'blocked';
  run.addEventListener('click', e => { e.stopPropagation(); sendToR('chain_run', { through: c.id }); });
  return run;
}
function removeButton(c: Card): HTMLButtonElement {
  const rm = el('button', 'an-btn ch-remove') as HTMLButtonElement;
  rm.title = 'remove this card';
  rm.append(icon('x'));
  rm.disabled = !isConnected();
  rm.addEventListener('click', e => { e.stopPropagation(); sendToR('chain_remove', { id: c.id }); });
  return rm;
}

// What every layout's card element shares: its id, dragging it to move it, and
// marking the cards it reads from while the pointer is over it
function cardBox(c: Card, cls: string, handle: HTMLElement): HTMLElement {
  const box = el('div', `ch-card ${cls} an-${c.status} ${c.object ? 'ch-object' : 'ch-result'}`);
  box.dataset.card = c.id;
  if (hover && chain?.cards.find(x => x.id === hover)?.reads_from.includes(c.id)) box.classList.add('ch-source');
  handle.draggable = true;
  handle.addEventListener('dragstart', e => startDrag(e, { kind: 'move', id: c.id }));
  handle.addEventListener('dragend', endDrag);
  box.addEventListener('mouseenter', () => { hover = c.id; markSources(); });
  box.addEventListener('mouseleave', () => { if (hover === c.id) { hover = null; markSources(); } });
  return box;
}

// The variables a card takes, by the parameter that takes each
const takes = (c: Card) => c.params.filter(p => p.bound);
function takesText(c: Card, p: Param): string {
  const v = chain?.variables?.find(x => x.name === p.bound);
  return `${p.label} takes ${p.bound}` + (v ? ` = ${v.value}` : ' (not set above)');
}
// A Process card's steps, in order
const stepLabels = (c: Card) =>
  ((c.params.find(p => p.type === 'steps')?.value ?? []) as unknown as StepInst[]).map(st => st.label);

function cardEl(c: Card, h: ChainHelpers): HTMLElement {
  const hd = el('div', 'an-step-hd ch-hd');
  const box = cardBox(c, 'an-step', hd);
  if (!expanded.has(c.id)) box.classList.add('an-collapsed');
  hd.title = 'drag to move; click to show its settings';
  const chev = icon('chevron-down'); chev.className = 'an-chev';
  hd.append(chev, kindIcon(c.kind), el('span', 'an-step-label', c.label));
  if (c.method) hd.append(el('span', 'ch-method', c.method));
  hd.append(el('span', 'an-fun', c.fun));
  if (c.kind === 'decide') hd.append(chip('variable', 'ch-chip-var',
    'sets a variable the cards below can take values from', 'variable'));
  else if (!c.object) hd.append(chip('result', 'ch-chip-result',
    'a result card: it reads the object and passes it on unchanged', 'corner-down-right'));
  if (c.changes_cells) hd.append(chip('cells', 'ch-chip-cells', 'can drop cells: every card below reruns when it does'));
  if (!c.declared) hd.append(chip('reads all', 'ch-chip-undeclared',
    'does not declare what it reads: it reruns on any change above it'));
  hd.append(el('span', 'an-badge', statusText(c)), runButton(c), removeButton(c));
  hd.addEventListener('click', () => {
    if (expanded.has(c.id)) expanded.delete(c.id); else expanded.add(c.id);
    box.classList.toggle('an-collapsed');
  });
  box.append(hd, ...cardDetail(c, h));
  return box;
}

// Below a card's header: its message, "colour by", its steps, progress, and
// (shown when opened) its parameters and result tables
function cardDetail(c: Card, h: ChainHelpers): HTMLElement[] {
  const out: HTMLElement[] = [];
  const sub = c.status === 'error' || c.status === 'blocked' ? c.message
    : c.status === 'running' ? '' : c.message;
  if (sub) out.push(el('div', c.status === 'error' ? 'an-error ch-sub' : 'an-summary ch-sub', sub));
  if (c.offer && c.status === 'done') {
    const row = el('div', 'ch-offer');
    for (const col of c.columns) row.append(colorButton(col));
    out.push(row);
  }
  const sp = c.params.find(p => p.type === 'steps') as (Param & { accepts: string[] }) | undefined;
  if (sp) out.push(stepsBlock(c, sp, h));
  if (c.status === 'running') out.push(progressBar());
  const body = el('div', 'an-step-body');
  const send = (id: string, param: string, value: string) => {
    const p = c.params.find(q => q.id === param);
    if (p) p.value = value;
    sendToR('chain_set', { id, param, value });
  };
  const block = h.paramsBlock({ id: c.id, params: c.params.filter(p => p.type !== 'steps') }, send,
    `chain/${c.id}`, h.refresh);
  bindControls(c, block);
  body.append(block);
  for (const t of c.tables) body.append(h.tableBlock(`chain/${c.id}`, t));
  out.push(body);
  return out;
}

function progressBar(): HTMLElement {
  const bar = el('div', 'an-progress an-indet');
  const pb = el('div', 'an-pbar');
  pb.append(el('div', 'an-pfill'));
  bar.append(pb);
  return bar;
}

// Compact: one line (kind glyph, label, method or steps, the variables it
// takes, run), opened in place to the card in full
function lineEl(c: Card, h: ChainHelpers): HTMLElement {
  const open = expanded.has(c.id);
  const hd = el('div', 'ch-line-hd');
  const box = cardBox(c, 'an-step ch-line' + (open ? ' ch-open' : ''), hd);
  const msg = c.status === 'error' || c.status === 'blocked' ? `\n${c.message}` : '';
  hd.title = `${c.label}: ${statusText(c)}${msg}\ndrag to move; click to ${open ? 'close' : 'open'}`;
  hd.append(kindIcon(c.kind), el('span', 'ch-line-label', c.label));
  const how = c.method ?? stepLabels(c).join(' \u00b7 ');
  if (how) hd.append(el('span', 'ch-method', how));
  hd.append(el('span', 'ch-line-fill'));
  for (const p of takes(c)) hd.append(chip(p.bound!, 'ch-chip-var ch-wire', takesText(c, p)));
  hd.append(runButton(c), removeButton(c));
  hd.addEventListener('click', () => {
    if (open) expanded.delete(c.id); else { expanded.add(c.id); reveal = c.id; }
    refresh();
  });
  box.append(hd);
  if (open) box.append(...cardDetail(c, h));
  else if (c.status === 'running') box.append(progressBar());
  return box;
}

// Symbols: the card's kind glyph, its border the status; a dot per variable
// it takes. A click opens it as a line.
function glyphEl(c: Card): HTMLElement {
  const g = el('div');
  const box = cardBox(c, 'ch-glyph', g);
  box.append(kindIcon(c.kind));
  const t = takes(c);
  if (t.length) {
    const dots = el('span', 'ch-glyph-wires');
    for (const p of t) dots.append(el('span', 'ch-wire-dot'));
    box.append(dots);
  }
  const values = c.params.filter(p => p.type !== 'steps' && !p.bound && p.default !== undefined &&
      JSON.stringify(p.value) !== JSON.stringify(p.default))
    .map(p => `${p.label}: ${typeof p.value === 'string' ? p.value : JSON.stringify(p.value)}`);
  const steps = stepLabels(c);
  box.title = [
    c.label + (c.method ? ` \u00b7 ${c.method}` : ''),
    statusText(c) + (c.status === 'error' || c.status === 'blocked' ? `: ${c.message}` : ''),
    ...(steps.length ? [`steps: ${steps.join(', ')}`] : []),
    ...t.map(p => takesText(c, p)),
    ...values,
  ].join('\n');
  box.addEventListener('click', () => {
    expanded.add(c.id);
    reveal = c.id;
    actions.setCardsLayout('compact');
  });
  return box;
}

// The cards whose items the card under the pointer reads
function markSources(): void {
  const from = new Set(chain?.cards.find(x => x.id === hover)?.reads_from ?? []);
  for (const b of listEl?.querySelectorAll<HTMLElement>('.ch-card') ?? [])
    b.classList.toggle('ch-source', from.has(b.dataset.card ?? ''));
}

function runAllButton(text: boolean): HTMLButtonElement {
  const all = el('button', 'an-btn an-run') as HTMLButtonElement;
  all.title = 'run every stale card';
  all.append(icon('play'));
  if (text) all.append(document.createTextNode('run all'));
  all.disabled = !isConnected() || !chain?.ready || !!chain?.busy ||
    !chain?.cards.some(c => c.status === 'stale' || c.status === 'error');
  all.addEventListener('click', () => sendToR('chain_run', {}));
  return all;
}
function stopButton(): HTMLButtonElement {
  const stop = el('button', 'an-btn') as HTMLButtonElement;
  stop.title = 'stop the running card and the cards waiting to run';
  stop.append(icon('square'));
  stop.disabled = !chain?.busy;
  stop.addEventListener('click', () => sendToR('chain_cancel', {}));
  return stop;
}
function libButton(text: boolean): HTMLButtonElement {
  const b = el('button', 'an-btn ch-libbtn' + (libOpen ? ' active' : '')) as HTMLButtonElement;
  b.title = libOpen ? 'hide the card library' : 'show the card library: drag cards into the chain';
  if (text) b.append(document.createTextNode('cards'));
  b.append(icon(libOpen ? 'chevrons-left' : 'chevrons-right'));
  b.addEventListener('click', () => { libOpen ? closeLibrary() : openLibrary(); refresh(); });
  return b;
}
function layoutSwitch(): HTMLElement {
  const box = el('span', 'ch-layouts');
  const now = store.getState().cardsLayout;
  for (const [l, ic, title] of LAYOUTS) {
    const b = el('button', 'an-btn' + (l === now ? ' active' : '')) as HTMLButtonElement;
    b.dataset.layout = l;
    b.title = title;
    b.append(icon(ic));
    b.addEventListener('click', () => actions.setCardsLayout(l));
    box.append(b);
  }
  return box;
}

// The spine: a gap before each card and after the last, which take dragged cards
function spine(cls: string, card: (c: Card) => HTMLElement, emptyText: string): HTMLElement {
  const list = el('div', `ch-list ${cls}`);
  listEl = list;
  if (!chain?.cards.length) {
    const empty = gap(0, true);
    empty.classList.add('ch-empty');
    empty.textContent = emptyText;
    empty.title = 'drag cards or a preset here from the card library';
    list.append(empty);
  } else {
    chain.cards.forEach((c, i) => list.append(gap(i, false), card(c)));
    list.append(gap(chain.cards.length, true));
  }
  if (dragging) markGaps();
  if (reveal) {
    const id = reveal;
    reveal = null;
    requestAnimationFrame(() =>
      list.querySelector(`[data-card="${CSS.escape(id)}"]`)?.scrollIntoView({ block: 'nearest' }));
  }
  return list;
}

const openChain = () => { if (!opened && isConnected()) { opened = true; sendToR('chain_open', {}); } };

// The Cards view, for the Analysis panel: in symbols, all the panel shows
export function chainView(h: ChainHelpers): HTMLElement {
  const layout = store.getState().cardsLayout;
  if (layout === 'symbols') return symbolView();
  const root = el('div', 'ch-root');
  anchor = root;
  openChain();
  const bar = el('div', 'an-settings ch-bar');
  bar.append(el('span', 'an-region', chain?.busy ? 'running\u2026' : 'changes wait for Run'),
    runAllButton(true), stopButton(), libButton(true), layoutSwitch());
  root.append(bar);
  if (!chain?.ready) {
    root.append(el('div', 'panel-note', chain ? 'setting up the worker\u2026' : 'waiting for R\u2026'));
    listEl = null;
    return root;
  }
  const strip = variablesStrip();
  if (strip) root.append(strip);
  root.append(layout === 'compact'
    ? spine('ch-compact', c => lineEl(c, h), 'drag cards or a preset here from the card library')
    : spine('', c => cardEl(c, h), 'drag cards or a preset here from the card library'));
  return root;
}

// The narrow tray: back to lines, run, stop, the library, then the glyphs
function symbolView(): HTMLElement {
  const root = el('div', 'ch-root ch-symbols');
  anchor = root;
  openChain();
  const tools = el('div', 'ch-sym-tools');
  const wide = el('button', 'an-btn') as HTMLButtonElement;
  wide.title = 'show the cards as lines';
  wide.dataset.layout = 'compact';
  wide.append(icon('panel-left-open'));
  wide.addEventListener('click', () => actions.setCardsLayout('compact'));
  tools.append(wide, runAllButton(false), stopButton(), libButton(false));
  root.append(tools);
  if (!chain?.ready) {
    const wait = el('div', 'ch-sym-wait', '\u2026');
    wait.title = chain ? 'setting up the worker' : 'waiting for R';
    root.append(wait);
    listEl = null;
    return root;
  }
  root.append(spine('ch-sym-list', glyphEl, ''));
  return root;
}

// ── The library flyout ──────────────────────────────────────────────────────

function libItem(text: string, brief: string, drag: Drag, add: (() => void) | null, chips: HTMLElement[],
  addTitle = 'add at the end of the chain', none = false): HTMLElement {
  const it = el('div', 'ch-lib-item' + (none ? ' ch-none' : ''));
  it.draggable = !none;
  it.addEventListener('dragstart', e => startDrag(e, drag));
  it.addEventListener('dragend', endDrag);
  const top = el('div', 'ch-lib-top');
  top.append(el('span', 'ch-lib-label', text), ...chips);
  const plus = el('button', 'an-btn ch-lib-add') as HTMLButtonElement;
  plus.title = addTitle;
  plus.append(icon('plus'));
  plus.disabled = !add || !isConnected() || !chain?.ready;
  if (add) plus.addEventListener('click', add);
  top.append(plus);
  it.append(top, el('div', 'ch-lib-brief', brief));
  return it;
}

function renderLibrary(): void {
  if (!lib || !chain) return;
  const body = lib.querySelector<HTMLElement>('.flyout-body')!;
  const focused = document.activeElement;
  if (focused instanceof HTMLInputElement && body.contains(focused)) {
    fillLibrary(body.querySelector<HTMLElement>('.ch-lib-list')!);
    return;
  }
  body.replaceChildren();
  const search = el('input', 'an-sel ch-lib-search') as HTMLInputElement;
  search.type = 'text'; search.placeholder = 'search cards'; search.spellcheck = false;
  search.value = libFilter;
  search.addEventListener('input', () => { libFilter = search.value; fillLibrary(listBox); });
  const listBox = el('div', 'ch-lib-list');
  body.append(search, listBox);
  fillLibrary(listBox);
}

function fillLibrary(box: HTMLElement): void {
  if (!chain) return;
  const n = chain.cards.length;
  const q = libFilter.trim().toLowerCase();
  const match = (...s: string[]) => !q || s.some(x => x.toLowerCase().includes(q));
  box.replaceChildren();
  const presets = chain.presets.filter(p => match(p.label, p.brief));
  if (presets.length) {
    box.append(el('div', 'an-cat-h ch-lib-h', 'presets'));
    for (const p of presets) {
      const names = p.cards.map(id => libCard(id)?.label ?? id).join(' → ');
      box.append(libItem(p.label, `${p.brief} ${names}`, { kind: 'preset', id: p.id },
        () => sendToR('chain_add', { preset: p.id, at: n + 1 }),
        [chip(`${p.cards.length} cards`, '', names)]));
    }
  }
  for (const [g, title] of KINDS) {
    const cards = chain.library.filter(c => c.kind === g && match(c.label, c.brief, c.fun));
    if (!cards.length) continue;
    const h = el('div', 'an-cat-h ch-lib-h');
    h.append(kindIcon(g), document.createTextNode(title));
    box.append(h);
    for (const c of cards) {
      const chips = [
        ...(c.object ? [] : [chip('result', 'ch-chip-result', 'a result card: passes the object on unchanged', 'corner-down-right')]),
        ...(c.changes_cells ? [chip('cells', 'ch-chip-cells', 'can drop cells')] : []),
      ];
      const none = Array.isArray(c.methods) && !c.methods.length;
      const brief = c.methods?.length ? `${c.brief} Methods: ${c.methods.join(', ')}.` : c.brief;
      const it = libItem(c.label, brief, { kind: 'card', card: c.id },
        none ? null : () => sendToR('chain_add', { card: c.id, at: n + 1 }), chips,
        'add at the end of the chain', none);
      it.dataset.card = c.id;
      it.title = none ? 'no method of this card works on this object\'s expression'
        : c.requires.length ? `needs ${c.requires.map(r => kindLabel(r.kind) +
        (r.name ? ` '${r.name}'` : '')).join(', ')} above it` : '';
      box.append(it);
    }
  }
  // Steps go into a card that takes them: "+" adds to the last such card
  const steps = (chain.steps ?? []).filter(s => match(s.label, s.brief, s.ctor));
  if (steps.length) {
    box.append(el('div', 'an-cat-h ch-lib-h', 'process steps'));
    for (const s of steps) {
      const host = [...chain.cards].reverse().find(c =>
        (c.params.find(p => p.type === 'steps') as { accepts?: string[] } | undefined)?.accepts?.includes(s.id));
      const none = Array.isArray(s.methods) && !s.methods.length;
      const brief = s.methods?.length ? `${s.brief} Methods: ${s.methods.join(', ')}.` : s.brief;
      const it = libItem(s.label, brief, { kind: 'step', sub: s.id },
        host && !none ? () => sendToR('chain_step_add', { id: host.id, sub: s.id }) : null,
        [chip('step', 'ch-chip-step', `Giotto::${s.ctor}: goes inside a Process expression card`)],
        host ? `add to the steps of ${host.label} (${host.id})` : 'add a Process expression card first',
        none);
      it.dataset.step = s.id;
      if (none) it.title = 'no method of this step works on this object\'s expression';
      box.append(it);
    }
  }
  createIcons({ icons, root: box });
}

// Beside the left tray, level with its top, down to the bottom bar
function placeLibrary(): void {
  if (!lib || !anchor) return;
  const host = anchor.closest<HTMLElement>('#drawer') ?? anchor;
  const r = host.getBoundingClientRect();
  if (!r.width) { closeLibrary(); return; }
  lib.style.left = `${r.right + 4}px`;
  lib.style.top = `${Math.max(4, r.top)}px`;
}

function openLibrary(): void {
  if (libOpen) return;
  libOpen = true;
  lib = el('div', 'flyout ch-lib');
  const head = el('div', 'flyout-head');
  const x = el('button', 'flyout-close', '×') as HTMLButtonElement;
  x.title = 'close';
  x.addEventListener('click', () => { closeLibrary(); refresh(); });
  head.append(el('span', 'flyout-title', 'card library'), x);
  const body = el('div', 'flyout-body');
  body.dataset.panel = 'cards';   // a hook for tests
  lib.append(head, body);
  document.body.append(lib);
  placeLibrary();
  renderLibrary();
}

export function closeLibrary(): void {
  if (!libOpen) return;
  libOpen = false;
  lib?.remove();
  lib = null;
}

// For tests and the browser console
export const chainUi = { openLibrary, closeLibrary, get libOpen() { return libOpen; } };
