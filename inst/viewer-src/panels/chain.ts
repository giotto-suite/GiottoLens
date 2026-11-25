// The Analysis panel's workflow view (experimental; "cards" in the code): the
// chain of analysis cards R holds (viewer$chain(), R/cards.R), drawn as a
// spine of object cards (each makes the object the cards below read) with
// result cards branching off it (they read the object and pass it on
// unchanged). The card library is a flyout beside the left tray; its cards and
// presets are dragged into the gaps of the chain, and cards in the chain are
// dragged to move them. Every gap takes a card: those where what it reads is
// made above it (`gaps`, the items the object has there, against the card's
// `requires`) light up, and over the others faded outlines show the cards it
// would need above it. A card placed where it lacks something waits (R:
// blocked) and offers to add the card that makes it above, or to move under
// the card below that does.
//
// The Inputs card heads the spine: what the workflow reads from the object,
// and what its cards need that nothing makes and the object does not have.
// R works it out from the cards (`inputs`); later a workflow continued from
// another fills it from that one's outputs.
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
// Value nodes (the PCs several cards use) sit beside the spine in the cards'
// space, wired into parameters' ports (panels/chain-space.ts draws and drags
// the wires). Here a parameter with a port has a dot at its row: a used wire
// shows the node's value in place of the control ("override" to type one), an
// overridden one the control with the node's value faded beside it ("use").
// The strip at the top lists the nodes; "+ value" adds one.
//
// Three layouts of the same chain (store `cardsLayout`): `cards`, each card in
// full; `compact`, a line each (kind glyph, label, method, the variables it
// takes), opened in place; `symbols`, a glyph each on the spine in a narrow
// tray (panels/drawer.ts), coloured by status, which a click opens as a line.
// Order, status and what a card takes read the same in all three, and all
// three take dragged cards. The expand button opens the workflow editor
// (panels/chain-space.ts), a module: its view alone in the data area and the
// card library in the tray, a control per section (createLibSection()); the
// Analysis tray then shows the glyphs, as its outline, and a glyph brings its
// card into view.
//
// R sends the whole chain as `chain_state` after every change; the page
// sends chain_add / chain_move / chain_remove / chain_set / chain_step_add /
// chain_step_move / chain_step_remove / chain_step_set / chain_node_add /
// chain_node_set / chain_node_rename / chain_node_remove / chain_connect /
// chain_disconnect / chain_override / chain_run / chain_cancel and draws what
// R sends back.
import { createIcons, icons } from 'lucide';
import { store, actions } from '../core/store.ts';
import type { CardsLayout } from '../core/store.ts';
import { spaceOpen, renderWorkflow, focusCard, focusNode } from './chain-space.ts';
import { setModule } from './modules.ts';
import type { PanelCtx, PanelHandle } from './dock.ts';
import { state } from '../core/state.js';
// @ts-ignore: plain JS module
import { onMessage, sendToR, isConnected, reportError } from '../core/comms.js';

interface Item { kind: string; name: string; by: string }
interface Need { kind: string; name?: string | null }
interface Param {
  id: string; label: string; type: string; value: string;
  port?: string[]; wire?: { node: string; override: boolean; value: string } | null;
  [k: string]: unknown;
}
// A value node: `type` and `value` (as code) wait for its first wire
export interface ValueNode { name: string; type?: string | null; value?: string | null }
export interface Wire { node: string; card: string; param: string; override: boolean }
interface LibCard {
  id: string; label: string; kind: string; fun: string; brief: string;
  object: boolean; declared: boolean; changes_cells: boolean; requires: Need[];
  methods?: string[] | null; makes?: string[];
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
  needs?: (Need & { below?: string | null })[];
}
// What the workflow reads from the object; `filled` false: what a card needs
// that nothing above it makes and the object does not have
interface Input { kind: string; name: string; filled: boolean; used_by: string[] }
interface ChainState {
  ready: boolean; cards: Card[]; gaps: Item[][]; busy: boolean; disk?: boolean; inputs?: Input[];
  library: LibCard[]; presets: Preset[]; steps: LibStep[]; nodes?: ValueNode[]; wires?: Wire[];
}
type Drag = { kind: 'card'; card: string } | { kind: 'preset'; id: string } | { kind: 'move'; id: string }
  | { kind: 'step'; sub: string } | { kind: 'stepmove'; card: string; step: string } | { kind: 'node' };

// What analysis.js lends the view: its parameter rows and result tables
export interface ChainHelpers {
  paramsBlock(step: { id: string; params: Param[] }, send: (id: string, param: string, value: string) => void,
    key: string, rerender: () => void): HTMLElement;
  tableBlock(stepId: string, t: Table): HTMLElement;
  refresh(): void;
}

const KINDS: [string, string][] = [['filter', 'filter'], ['process', 'process'],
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
let anchor: HTMLElement | null = null;   // the view, which the library sits beside
let lib: HTMLElement | null = null;
let libOpen = false;
let libFilter = '';
let reveal: string | null = null;        // the card to scroll to once drawn
let helpers: ChainHelpers | null = null; // the Analysis panel's, for the space
let refresh = () => {};
let refreshPanel = () => {};
// The Analysis panel drawn again (its outline follows the workflow editor)
export const refreshTray = (): void => refreshPanel();

const el = (tag: string, className = '', text = '') =>
  Object.assign(document.createElement(tag), { className, textContent: text });
const icon = (name: string) => { const i = el('i'); i.setAttribute('data-lucide', name); return i; };
const kindIcon = (kind: string) => { const i = icon(KIND_ICON[kind] ?? 'square'); i.classList.add('ch-kind'); return i; };

export function initChain(opts: { refresh: () => void; place: () => void; helpers: ChainHelpers }): void {
  helpers = opts.helpers;
  refreshPanel = opts.refresh;
  // The Analysis panel's view and the workflow editor follow the chain alike
  refresh = () => { opts.refresh(); if (spaceOpen()) renderWorkflow(); };
  onMessage('chain_state', ({ open, ...s }: ChainState & { open?: boolean }) => {
    chain = s;
    if (open) { showWanted = true; opts.place(); }
    if (dragging) { deferred = true; return; }
    refresh();
    renderLibrary();
  });
  store.subscribe(s => s.drawerWidth, placeLibrary);
  store.subscribe(s => s.cardsLayout, () => { refresh(); requestAnimationFrame(placeLibrary); });
  store.subscribe(s => s.cardsLibClosed, renderLibrary);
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
export const chainHelpers = (): ChainHelpers | null => helpers;
export const chainModel = (): ChainState | null => chain;

const libCard = (id: string) => chain?.library.find(c => c.id === id);
const kindLabel = (k: string) => KIND_LABEL[k] ?? k;

// The card dragged, from the library or the chain
function draggedCard(): LibCard | undefined {
  const d = dragging;
  if (!d || !chain) return undefined;
  if (d.kind === 'card') return libCard(d.card);
  if (d.kind === 'move') return libCard(chain.cards.find(c => c.id === d.id)?.card ?? '');
  return undefined;
}
// What `card` needs that gap `at` does not have above it
function missingAt(card: LibCard, at: number): Need[] {
  const items = chain?.gaps[at] ?? [];
  return card.requires.filter(n =>
    !items.some(it => it.kind === n.kind && (n.name == null || it.name === n.name)));
}
const needLabel = (n: Need) => `${kindLabel(n.kind)}${n.name ? ` '${n.name}'` : ''}`;
// The library's cards that make what `n` names
const providers = (n: Need) => chain?.library.filter(c => c.makes?.includes(n.kind)) ?? [];

// Why a card cannot go in gap `at` (0-based: before card `at`), or null:
// only steps, which go inside a card
export function gapProblem(at: number): string | null {
  if (!dragging || !chain) return null;
  if (dragging.kind === 'step' || dragging.kind === 'stepmove')
    return 'process steps go inside a Process expression card';
  if (dragging.kind === 'node') return 'a value goes beside the cards, in the cards\' space';
  return null;
}
export const chainDragKind = (): string | null => dragging?.kind ?? null;
// A name for a new value node: value_1, value_2, ...
export function nextNodeName(): string {
  const taken = new Set((chain?.nodes ?? []).map(n => n.name));
  let i = taken.size + 1;
  while (taken.has(`value_${i}`)) i++;
  return `value_${i}`;
}
// What the card dragged would lack in gap `at`
function lacksAt(at: number): Need[] {
  const card = draggedCard();
  return card ? missingAt(card, at) : [];
}

// Faded outlines of the cards a need comes from, one per need: "after
// Nearest network (a nearest network)"
function needOutlines(needs: Need[]): HTMLElement[] {
  return needs.map(n => {
    const from = providers(n);
    const o = el('div', 'ch-ghost-need');
    o.append(kindIcon(from[0]?.kind ?? ''), el('span', 'ch-ghost-label',
      from.length ? `after ${from.map(c => c.label).join(' or ')}` : `needs ${needLabel(n)}`));
    if (from.length) o.append(el('span', 'ch-ghost-what', needLabel(n)));
    return o;
  });
}

// The drag image of a card: the card's outline, below a faded outline of each
// step it needs that the object does not have to start with
function dragImage(e: DragEvent, card: LibCard): void {
  if (!e.dataTransfer) return;
  const needs = missingAt(card, 0);
  const box = el('div', 'ch-ghost');
  const self = el('div', 'ch-ghost-card');
  self.append(kindIcon(card.kind), el('span', 'ch-ghost-label', card.label));
  box.append(...needOutlines(needs), self);
  document.body.append(box);
  createIcons({ icons, root: box });
  e.dataTransfer.setDragImage(box, 14, self.offsetTop + self.offsetHeight / 2);
  requestAnimationFrame(() => box.remove());
}

function startDrag(e: DragEvent, d: Drag): void {
  dragging = d;
  e.dataTransfer?.setData('text/plain', JSON.stringify(d));
  const card = draggedCard();
  if (card) dragImage(e, card);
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
  for (const g of document.querySelectorAll<HTMLElement>('.ch-gap, .ch-subgap'))
    g.classList.remove('ch-over', 'ch-invalid', 'ch-fits');
  for (const g of document.querySelectorAll<HTMLElement>('.ch-needs')) unshowNeeds(g);
  if (deferred) { deferred = false; refresh(); renderLibrary(); }
}
function markGaps(): void {
  for (const g of document.querySelectorAll<HTMLElement>('.ch-gap')) {
    const at = Number(g.dataset.at);
    const why = gapProblem(at);
    const lacks = why ? [] : lacksAt(at);
    g.classList.toggle('ch-invalid', !!why);
    g.classList.toggle('ch-fits', !why && !lacks.length);
    g.title = why ?? (lacks.length ? `drop here: it waits for ${lacks.map(needLabel).join(', ')}` : 'drop here');
  }
  for (const g of document.querySelectorAll<HTMLElement>('.ch-subgap')) {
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

// A port on each parameter row that takes a wire; a wired one shows the
// wire's state. A used wire: the node's value in place of the control, which
// "override" gives back. An overridden one: the control, and the node's value
// faded beside it with "use"
function wireControls(c: Card, block: HTMLElement): void {
  for (const p of c.params) {
    if (!p.port?.length) continue;
    const ctl = block.querySelector<HTMLElement>(`[data-param="${CSS.escape(p.id)}"]`);
    const row = ctl?.closest<HTMLElement>('.an-row');
    if (!row) continue;
    const w = p.wire;
    const port = el('span', 'ch-port' + (w ? (w.override ? ' ch-port-over' : ' ch-port-used') : ''));
    port.dataset.card = c.id;
    port.dataset.param = p.id;
    port.dataset.types = p.port.join(' ');
    port.title = w ? `wired from ${w.node}${w.override ? ' (overridden)' : ''}` : 'a value node can be wired here';
    row.prepend(port);
    row.classList.add('ch-has-port');
    if (!w) continue;
    const val = el('span', 'ch-wireval' + (w.override ? ' ch-wire-off' : ''),
      w.override ? w.node : `${w.node} = ${w.value}`);
    val.title = w.override ? `${w.node} = ${w.value}, overridden by its own value` : `from ${w.node}`;
    const btn = el('button', 'an-btn ch-wirebtn', w.override ? 'use' : 'override') as HTMLButtonElement;
    btn.title = w.override ? `take ${w.node} again` : 'type a value of its own; the wire stays, faded';
    btn.disabled = !isConnected();
    btn.addEventListener('click', e => {
      e.stopPropagation();
      sendToR('chain_override', { id: c.id, param: p.id, on: !w.override });
    });
    if (!w.override) {
      for (const n of row.querySelectorAll<HTMLElement>('input, select, .an-numwrap'))
        if (n.parentElement === row || n.closest('.an-numwrap')?.parentElement === row) n.style.display = 'none';
      row.classList.add('ch-wired');
    }
    row.append(val, btn);
  }
}

// The value nodes: name = value and what each is wired to; "+ value" adds one
function nodesStrip(): HTMLElement {
  const box = el('div', 'ch-vars');
  for (const n of chain?.nodes ?? []) {
    const ws = (chain?.wires ?? []).filter(w => w.node === n.name);
    const used = ws.filter(w => !w.override).length;
    const c = el('span', 'ch-var' + (n.value == null ? ' ch-var-empty' : ''),
      n.value == null ? `${n.name}: wire it to set its type` : `${n.name} = ${n.value}`);
    c.dataset.var = n.name;
    c.title = ws.length ? `${used} used, ${ws.length - used} overridden: ` +
      ws.map(w => `${chain?.cards.find(x => x.id === w.card)?.label ?? w.card} ${w.param}`).join(', ')
      : 'not wired yet: open the cards\' space to wire it';
    c.addEventListener('click', () => { focusNode(n.name); enterEditor(); });
    box.append(c);
  }
  const add = el('button', 'an-btn ch-addvar') as HTMLButtonElement;
  add.title = 'add a value node, to wire into parameters in the cards\' space';
  add.append(icon('plus'), document.createTextNode('value'));
  add.disabled = !isConnected();
  add.addEventListener('click', () => sendToR('chain_node_add', { name: nextNodeName() }));
  box.append(add);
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
    showNeeds(g, at);
    e.preventDefault();
    if (e.dataTransfer) e.dataTransfer.dropEffect = dragging.kind === 'move' ? 'move' : 'copy';
    g.classList.add('ch-over');
  });
  g.addEventListener('dragleave', () => { g.classList.remove('ch-over'); unshowNeeds(g); });
  g.addEventListener('drop', e => { e.preventDefault(); e.stopPropagation(); dropAt(at); });
  return g;
}

// Over a gap where the card would lack something: what, as faded outlines
function showNeeds(g: HTMLElement, at: number): void {
  const lacks = lacksAt(at);
  if (!lacks.length || g.classList.contains('ch-needs')) return;
  g.classList.add('ch-needs');
  g.append(...needOutlines(lacks));
  createIcons({ icons, root: g });
}
function unshowNeeds(g: HTMLElement): void {
  if (!g.classList.contains('ch-needs')) return;
  g.classList.remove('ch-needs');
  for (const o of g.querySelectorAll('.ch-ghost-need')) o.remove();
}

// The card dragged dropped into gap `at`
export function dropAt(at: number): void {
  const d = dragging;
  const why = gapProblem(at);
  endDrag();
  if (!d || why) return;
  if (d.kind === 'card') sendToR('chain_add', { card: d.card, at: at + 1 });
  else if (d.kind === 'preset') sendToR('chain_add', { preset: d.id, at: at + 1 });
  else if (d.kind === 'move') {
    const from = chain?.cards.findIndex(c => c.id === d.id) ?? -1;
    if (from < 0 || at === from || at === from + 1) return;
    sendToR('chain_move', { id: d.id, to: at < from ? at + 1 : at });
  }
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

// The parameters wired from a value node
const takes = (c: Card) => c.params.filter(p => p.wire);
function takesText(c: Card, p: Param): string {
  const w = p.wire!;
  return `${p.label} takes ${w.node} = ${w.value}` + (w.override ? ' (overridden: its own value)' : '');
}
// A Process card's steps, in order
const stepLabels = (c: Card) =>
  ((c.params.find(p => p.type === 'steps')?.value ?? []) as unknown as StepInst[]).map(st => st.label);

export function cardEl(c: Card, h: ChainHelpers): HTMLElement {
  const hd = el('div', 'an-step-hd ch-hd');
  const box = cardBox(c, 'an-step', hd);
  if (!expanded.has(c.id)) box.classList.add('an-collapsed');
  hd.title = 'drag to move; click to show its settings';
  const chev = icon('chevron-down'); chev.className = 'an-chev';
  // Where its wires end while its settings are closed
  if (takes(c).length) hd.append(el('span', 'ch-port-head' +
    (takes(c).every(p => p.wire!.override) ? ' ch-port-over' : ' ch-port-used')));
  hd.append(chev, kindIcon(c.kind), el('span', 'an-step-label', c.label));
  if (c.method) hd.append(el('span', 'ch-method', c.method));
  hd.append(el('span', 'an-fun', c.fun));
  if (!c.object) hd.append(chip('result', 'ch-chip-result',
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
  const fix = needsFix(c);
  if (fix) out.push(fix);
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
  wireControls(c, block);
  body.append(block);
  for (const t of c.tables) body.append(h.tableBlock(`chain/${c.id}`, t));
  out.push(body);
  return out;
}

// A card waiting for what it needs: add the card that makes it above, or move
// under the card below that does
function needsFix(c: Card): HTMLElement | null {
  if (c.status !== 'blocked' || !c.needs?.length || !chain) return null;
  const i = chain.cards.findIndex(x => x.id === c.id);
  const row = el('div', 'ch-fix');
  for (const n of c.needs) {
    const b = n.below ? chain.cards.findIndex(x => x.id === n.below) : -1;
    if (b > i) {
      row.append(fixButton('arrow-down-to-line', `move under ${chain.cards[b].label}`,
        `${chain.cards[b].label} below makes ${needLabel(n)}`,
        () => sendToR('chain_move', { id: c.id, to: b + 1 })));
      continue;
    }
    const from = providers(n);
    for (const p of from.slice(0, 2)) row.append(fixButton('plus', `add ${p.label} above`,
      `${p.label} makes ${needLabel(n)}`, () => sendToR('chain_add', { card: p.id, at: i + 1 })));
    if (!from.length) row.append(el('span', 'ch-fix-none', `${needLabel(n)}: not in this object`));
  }
  return row.childElementCount ? row : null;
}
function fixButton(ic: string, text: string, title: string, on: () => void): HTMLButtonElement {
  const b = el('button', 'an-btn ch-fix-btn') as HTMLButtonElement;
  b.title = title;
  b.append(icon(ic), document.createTextNode(text));
  b.disabled = !isConnected();
  b.addEventListener('click', e => { e.stopPropagation(); on(); });
  return b;
}

// The Inputs card, at the head of the spine: what the workflow reads from the
// object, and what it waits for
const inputLabel = (x: Input) => `${kindLabel(x.kind)}${x.name ? ` '${x.name}'` : ''}`;
const usedBy = (x: Input) => x.used_by.map(id => chain?.cards.find(c => c.id === id)?.label ?? id).join(', ');
function inputsTitle(): string {
  const xs = chain?.inputs ?? [];
  return xs.length ? ['from the object:', ...xs.map(x =>
    `${inputLabel(x)}${x.filled ? '' : ' (not in this object)'}: ${usedBy(x)}`)].join('\n')
    : 'the workflow reads nothing from the object yet';
}
export function inputsEl(): HTMLElement {
  const box = el('div', 'ch-inputs');
  box.dataset.card = 'inputs';
  const hd = el('div', 'ch-inputs-hd');
  hd.append(icon('database'), el('span', 'ch-inputs-title', 'From the object'));
  box.append(hd);
  const xs = chain?.inputs ?? [];
  if (!xs.length) box.append(el('div', 'ch-inputs-none', 'the cards below read nothing from it yet'));
  for (const x of xs) {
    const r = el('div', 'ch-input' + (x.filled ? '' : ' ch-input-missing'));
    r.dataset.kind = x.kind;
    r.title = x.filled ? `read by ${usedBy(x)}` : `not in this object: ${usedBy(x)} wait for it`;
    r.append(el('span', 'ch-input-what', kindLabel(x.kind)), el('span', 'ch-input-name', x.filled ? x.name || 'any' : 'missing'),
      el('span', 'ch-input-by', usedBy(x)));
    box.append(r);
  }
  return box;
}
function inputsLine(): HTMLElement {
  const box = el('div', 'ch-inputs ch-inputs-line');
  box.dataset.card = 'inputs';
  box.title = inputsTitle();
  box.append(icon('database'));
  const xs = chain?.inputs ?? [];
  if (!xs.length) box.append(el('span', 'ch-inputs-none', 'from the object: nothing yet'));
  for (const x of xs) box.append(chip(x.name || kindLabel(x.kind), x.filled ? 'ch-chip-input' : 'ch-chip-missing',
    inputLabel(x)));
  return box;
}
function inputsGlyph(): HTMLElement {
  const g = el('div', 'ch-glyph ch-glyph-inputs');
  g.dataset.card = 'inputs';
  g.title = inputsTitle();
  g.append(icon('database'));
  if ((chain?.inputs ?? []).some(x => !x.filled)) g.classList.add('ch-input-missing');
  return g;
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
  for (const p of takes(c)) hd.append(chip(p.wire!.node, 'ch-chip-var ch-wire' + (p.wire!.override ? ' ch-wire-off' : ''),
    takesText(c, p)));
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
    for (const p of t) dots.append(el('span', 'ch-wire-dot' + (p.wire!.override ? ' ch-wire-off' : '')));
    box.append(dots);
  }
  const values = c.params.filter(p => p.type !== 'steps' && !p.wire && p.default !== undefined &&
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
    if (spaceOpen()) { focusCard(c.id); refresh(); return; }
    reveal = c.id;
    actions.setCardsLayout('compact');
  });
  return box;
}

// The cards whose items the card under the pointer reads
function markSources(): void {
  const from = new Set(chain?.cards.find(x => x.id === hover)?.reads_from ?? []);
  for (const b of document.querySelectorAll<HTMLElement>('.ch-card'))
    b.classList.toggle('ch-source', from.has(b.dataset.card ?? ''));
}

export function runAllButton(text: boolean): HTMLButtonElement {
  const all = el('button', 'an-btn an-run') as HTMLButtonElement;
  all.title = 'run every stale card';
  all.append(icon('play'));
  if (text) all.append(document.createTextNode('run all'));
  all.disabled = !isConnected() || !chain?.ready || !!chain?.busy ||
    !chain?.cards.some(c => c.status === 'stale' || c.status === 'error');
  all.addEventListener('click', () => sendToR('chain_run', {}));
  return all;
}
export function stopButton(): HTMLButtonElement {
  const stop = el('button', 'an-btn') as HTMLButtonElement;
  stop.title = 'stop the running card and the cards waiting to run';
  stop.append(icon('square'));
  stop.disabled = !chain?.busy;
  stop.addEventListener('click', () => sendToR('chain_cancel', {}));
  return stop;
}
export function libButton(text: boolean): HTMLButtonElement {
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
export function spine(cls: string, card: (c: Card) => HTMLElement, emptyText: string, scroll = true,
  head: HTMLElement | null = null): HTMLElement {
  const list = el('div', `ch-list ${cls}`);
  if (head) list.append(head);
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
  if (reveal && scroll) {
    const id = reveal;
    reveal = null;
    requestAnimationFrame(() =>
      list.querySelector(`[data-card="${CSS.escape(id)}"]`)?.scrollIntoView({ block: 'nearest' }));
  }
  return list;
}

// The workflow editor: its module (modules.ts) on
function enterEditor(): void {
  if (spaceOpen()) { renderWorkflow(); return; }
  try { setModule('workflow'); } catch (e) { reportError(e, 'workflow editor'); }
}
function expandButton(): HTMLButtonElement {
  const b = el('button', 'an-btn ch-expand') as HTMLButtonElement;
  b.title = 'open the workflow editor';
  b.append(icon('maximize-2'));
  b.addEventListener('click', enterEditor);
  return b;
}

export const openChain = (): void => { if (!opened && isConnected()) { opened = true; sendToR('chain_open', {}); } };

// The Cards view, for the Analysis panel: in symbols, all the panel shows
export function chainView(h: ChainHelpers): HTMLElement {
  helpers = h;
  const layout = store.getState().cardsLayout;
  if (layout === 'symbols' || spaceOpen()) return symbolView();
  const root = el('div', 'ch-root');
  anchor = root;
  openChain();
  const bar = el('div', 'an-settings ch-bar');
  bar.append(el('span', 'an-region', chain?.busy ? 'running\u2026' : 'changes wait for Run'),
    runAllButton(true), stopButton(), libButton(true), layoutSwitch(), expandButton());
  root.append(bar);
  if (!chain?.ready) {
    root.append(el('div', 'panel-note', chain ? 'setting up the worker\u2026' : 'waiting for R\u2026'));
    return root;
  }
  root.append(nodesStrip());
  root.append(layout === 'compact'
    ? spine('ch-compact', c => lineEl(c, h), 'drag cards or a preset here from the card library', true, inputsLine())
    : spine('', c => cardEl(c, h), 'drag cards or a preset here from the card library', true, inputsEl()));
  return root;
}

// The narrow tray: back to lines (or, with the space open, close it), run,
// stop, the library, then the glyphs
function symbolView(): HTMLElement {
  const root = el('div', 'ch-root ch-symbols');
  anchor = root;
  openChain();
  const tools = el('div', 'ch-sym-tools');
  if (spaceOpen()) {
    const shut = el('button', 'an-btn ch-unexpand') as HTMLButtonElement;
    shut.title = 'leave the workflow editor';
    shut.append(icon('minimize-2'));
    shut.addEventListener('click', () => setModule(null));
    tools.append(shut);
  } else {
    const wide = el('button', 'an-btn') as HTMLButtonElement;
    wide.title = 'show the cards as lines';
    wide.dataset.layout = 'compact';
    wide.append(icon('panel-left-open'));
    wide.addEventListener('click', () => actions.setCardsLayout('compact'));
    tools.append(wide, expandButton());
  }
  tools.append(runAllButton(false), stopButton());
  // With the space open the library is beside it
  if (!spaceOpen()) tools.append(libButton(false));
  root.append(tools);
  if (!chain?.ready) {
    const wait = el('div', 'ch-sym-wait', '\u2026');
    wait.title = chain ? 'setting up the worker' : 'waiting for R';
    root.append(wait);
    return root;
  }
  root.append(spine('ch-sym-list', glyphEl, '', true, inputsGlyph()));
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

// A library view: a rail of its sections' glyphs on its left, the search and
// the sections, each closed or opened by its heading (store
// `cardsLibClosed`); a glyph of the rail opens its section and scrolls to it.
// The flyout and the cards' space (in the controls' tray's place) each keep
// one, refilled in place, so the search box keeps its focus.
interface LibView { root: HTMLElement; search: HTMLInputElement; rail: HTMLElement; list: HTMLElement }
interface Section { id: string; title: string; ic: string; items: HTMLElement[] }
let flyView: LibView | null = null;

function libView(): LibView {
  const root = el('div', 'ch-libview');
  root.dataset.panel = 'cards';   // a hook for tests
  const search = el('input', 'an-sel ch-lib-search') as HTMLInputElement;
  search.type = 'text'; search.placeholder = 'search cards'; search.spellcheck = false;
  search.value = libFilter;
  search.addEventListener('keydown', e => e.stopPropagation());
  search.addEventListener('input', () => { libFilter = search.value; renderLibrary(); });
  const main = el('div', 'ch-lib-main');
  const rail = el('div', 'ch-lib-rail');
  const list = el('div', 'ch-lib-list');
  const v = { root, search, rail, list };
  list.addEventListener('scroll', () => spy(v));
  main.append(search, list);
  root.append(rail, main);
  return v;
}

function renderLibrary(): void {
  if (flyView) fillLibrary(flyView);
  for (const id of libSections.keys()) fillSection(id);
}

const closedSections = () => store.getState().cardsLibClosed ?? [];
function setSection(id: string, open: boolean): void {
  const rest = closedSections().filter(x => x !== id);
  actions.setCardsLibClosed(open ? rest : [...rest, id]);   // refills through the store
}
function scrollToSection(v: LibView, id: string): void {
  const sec = v.list.querySelector<HTMLElement>(`.ch-lib-sec[data-sec="${CSS.escape(id)}"]`);
  if (sec) v.list.scrollTop = sec.offsetTop;
  spy(v);
}
// The rail marks the section at the top of the list
function spy(v: LibView): void {
  let top: string | null = null;
  for (const sec of v.list.querySelectorAll<HTMLElement>('.ch-lib-sec'))
    if (sec.offsetTop <= v.list.scrollTop + 4 || !top) top = sec.dataset.sec ?? null;
  for (const b of v.rail.querySelectorAll<HTMLElement>('.ch-lib-railbtn'))
    b.classList.toggle('active', b.dataset.sec === top);
}

function fillLibrary(v: LibView): void {
  if (!chain) return;
  if (document.activeElement !== v.search) v.search.value = libFilter;
  const searching = !!libFilter.trim();
  const closed = closedSections();
  const top = v.list.scrollTop;
  v.list.replaceChildren();
  v.rail.replaceChildren();
  for (const sc of librarySections()) {
    const open = searching || !closed.includes(sc.id);
    const sec = el('div', 'ch-lib-sec' + (open ? '' : ' ch-closed'));
    sec.dataset.sec = sc.id;
    const h = el('button', 'an-cat-h ch-lib-h') as HTMLButtonElement;
    h.title = open ? `close ${sc.title}` : `open ${sc.title}`;
    const chev = icon('chevron-down');
    chev.classList.add('ch-lib-chev');
    h.append(chev, icon(sc.ic), el('span', 'ch-lib-htitle', sc.title), el('span', 'ch-lib-count', String(sc.items.length)));
    h.disabled = searching;
    h.addEventListener('click', () => setSection(sc.id, !open));
    sec.append(h, ...(open ? sc.items : []));
    v.list.append(sec);
    const r = el('button', 'ch-lib-railbtn' + (open ? '' : ' ch-closed')) as HTMLButtonElement;
    r.dataset.sec = sc.id;
    r.title = `${sc.title} (${sc.items.length})`;
    r.append(icon(sc.ic));
    r.addEventListener('click', () => {
      if (!open) setSection(sc.id, true);
      scrollToSection(v, sc.id);
    });
    v.rail.append(r);
  }
  createIcons({ icons, root: v.root });
  v.list.scrollTop = top;
  spy(v);
}

// The library's sections, with what the search matches: presets, values, a
// section per kind of card, process steps
function librarySections(keepEmpty = false): Section[] {
  if (!chain) return [];
  const n = chain.cards.length;
  const q = libFilter.trim().toLowerCase();
  const match = (...s: string[]) => !q || s.some(x => x.toLowerCase().includes(q));
  const out: Section[] = [];
  const presets = chain.presets.filter(p => match(p.label, p.brief));
  out.push({ id: 'presets', title: 'presets', ic: 'layers', items: presets.map(p => {
    const names = p.cards.map(id => libCard(id)?.label ?? id).join(' \u2192 ');
    return libItem(p.label, `${p.brief} ${names}`, { kind: 'preset', id: p.id },
      () => sendToR('chain_add', { preset: p.id, at: n + 1 }),
      [chip(`${p.cards.length} cards`, '', names)]);
  }) });
  const values: HTMLElement[] = [];
  if (match('value', 'node', 'variable')) {
    const it = libItem('Value', 'A named value several cards take through wires, such as the PCs ' +
      'for UMAP and the network. Drop it in the cards\' space and wire it to their parameters.',
      { kind: 'node' }, () => sendToR('chain_node_add', { name: nextNodeName() }), [],
      'add a value node');
    it.dataset.node = 'value';
    values.push(it);
  }
  out.push({ id: 'values', title: 'values', ic: 'variable', items: values });
  for (const [g, title] of KINDS) {
    const cards = chain.library.filter(c => c.kind === g && match(c.label, c.brief, c.fun));
    out.push({ id: g, title, ic: KIND_ICON[g] ?? 'square', items: cards.map(c => {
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
      return it;
    }) });
  }
  // Steps go into a card that takes them: "+" adds to the last such card
  const steps = (chain.steps ?? []).filter(s => match(s.label, s.brief, s.ctor));
  out.push({ id: 'steps', title: 'process steps', ic: 'list-ordered', items: steps.map(s => {
    const host = [...chain!.cards].reverse().find(c =>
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
    return it;
  }) });
  return keepEmpty ? out : out.filter(sc => sc.items.length);
}

// The library as the tray's controls while the workflow editor is shown: a
// control per section (tray.ts CONTROLS `lib_<section>`), so the tray's rail
// shows and hides them. Each is refilled in place as the chain or the search
// changes.
const libSections = new Map<string, { list: HTMLElement; ctx: PanelCtx }>();
export function createLibSection(id: string, body: HTMLElement, ctx: PanelCtx): PanelHandle {
  const list = el('div', 'ch-libsec');
  body.append(list);
  libSections.set(id, { list, ctx });
  openChain();
  fillSection(id);
  return {
    destroy() { libSections.delete(id); list.remove(); },
    show() { fillSection(id); },
  };
}
function fillSection(id: string): void {
  const e = libSections.get(id);
  if (!e) return;
  if (!chain) { e.list.replaceChildren(el('div', 'panel-note', 'waiting for R\u2026')); return; }
  const sc = librarySections(true).find(x => x.id === id);
  const items = sc?.items ?? [];
  e.list.replaceChildren(...items);
  if (!items.length) e.list.append(el('div', 'panel-note',
    libFilter.trim() ? 'nothing here matches the search' : 'none for this object'));
  e.ctx.setTitle(`${sc?.title ?? id} \u00b7 ${items.length}`);
  createIcons({ icons, root: e.list });
}

// The search over the library, in the workflow editor's bar
export function libSearch(): HTMLInputElement {
  const search = el('input', 'an-sel ch-lib-search ch-space-search') as HTMLInputElement;
  search.type = 'text'; search.placeholder = 'search the library'; search.spellcheck = false;
  search.value = libFilter;
  search.addEventListener('keydown', e => e.stopPropagation());
  search.addEventListener('input', () => { libFilter = search.value; renderLibrary(); });
  return search;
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
  flyView = libView();
  body.append(flyView.root);
  lib.append(head, body);
  document.body.append(lib);
  placeLibrary();
  fillLibrary(flyView);
}

export function closeLibrary(): void {
  if (!libOpen) return;
  libOpen = false;
  lib?.remove();
  lib = null;
  flyView = null;
}

// For tests and the browser console
export const chainUi = { openLibrary, closeLibrary, get libOpen() { return libOpen; } };
