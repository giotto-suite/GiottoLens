// The Analysis panel's workflow view (experimental): the workflow R holds
// (viewer$workflow(), R/workflow.R), drawn as a spine of object steps (each
// makes the object the steps below read) with result steps branching off it
// (they read the object and pass it on unchanged). The library is a flyout
// beside the left tray; its steps and templates are dragged into the gaps of
// the workflow, and steps in it are dragged to move them. Every gap takes a
// step: those where what it reads is made above it (`gaps`, the items the
// object has there, against the step's `requires`) light up, and over the
// others faded outlines show the steps it would need above it. A step placed
// where it lacks something waits (R: blocked) and offers to add the step that
// makes it above, or to move under the step below that does.
//
// The Inputs head tops the spine: what the workflow reads from the object, and
// what its steps need that nothing makes and the object does not have. R works
// it out from the steps (`inputs`); later a workflow continued from another
// fills it from that one's outputs.
//
// A step has a kind, the Giotto verb family it belongs to (filter, process,
// reduce, network, cluster, analyze), which groups the library and decides
// what it does in the viewer (R colours the cells by a cluster step's column;
// filter and cluster steps offer "colour by"), and, when the verb works by
// several methods, a method menu of those the object's expression has.
//
// A step with an operations parameter (Process expression) holds operations,
// Giotto param families (Normalize, Scale, Threshold) with their own method
// menus, listed in the library under "operations" and dragged into its gaps
// only.
//
// Value nodes (the PCs several steps use) sit beside the spine in the workflow
// editor, wired into parameters' ports (panels/workflow-editor.ts draws and
// drags the wires). Here a parameter with a port has a dot at its row: a used
// wire shows the node's value in place of the control ("override" to type
// one), an overridden one the control, the node faded on a line under it
// ("use"). The strip at the top lists the nodes; "+ value" adds one.
//
// Three modes, switched by one set of buttons (modeButtons()): `tab`, the
// workflow in the tray, in one of two layouts (store `workflowLayout`): `full`,
// each step in full, or `compact`, a line each (kind glyph, label, method, the
// values it takes), opened in place, switched in the tray's head; `rail`
// (layout `symbols`), a glyph each on the spine in a narrow tray
// (panels/drawer.ts), coloured by status, which a click opens as a line; and
// `full`, the workflow editor (panels/workflow-editor.ts), a module: its view
// alone in the data area and the library in the tray, one page whose headers
// the tray's rail lists (createLibPage()); the Analysis tray then shows the
// glyphs, as its outline, and a glyph brings its step into view. Order,
// status and what a step takes read the same in all of them, and all take
// dragged steps. The tab mode comes back in the layout it had.
//
// Steps dragged off the spine in the workflow editor are detached: R keeps
// them in groups beside it (`loose`), with their values and wires, and runs,
// keys and exports none of them until they are dropped in a gap again. A drag
// of a selected step there takes every selected step (selectedFor()).
//
// R sends the whole workflow as `workflow_state` after every change; the page
// sends workflow_add / workflow_move / workflow_attach / workflow_detach /
// workflow_remove / workflow_copy / workflow_paste / workflow_set /
// workflow_op_add / workflow_op_move / workflow_op_remove / workflow_op_set /
// workflow_node_add / workflow_node_set / workflow_node_rename /
// workflow_node_remove / workflow_connect / workflow_disconnect /
// workflow_override / workflow_run / workflow_cancel and draws what R sends
// back.
import { createIcons, icons } from 'lucide';
import { store, actions } from '../core/store.ts';
import type { WorkflowLayout } from '../core/store.ts';
import { spaceOpen, renderWorkflow, focusStep, focusNode, selectedFor } from './workflow-editor.ts';
import { setModule } from './modules.ts';
import type { TrayCtx, TrayHandle } from './tray.ts';
import { state } from '../core/state.js';
// @ts-ignore: plain JS module
import { onMessage, sendToR, isConnected, reportError, askR } from '../core/comms.js';
import { KINDS as VIEW_KINDS, KIND_ICON as VIEW_ICON, fitKinds } from './views.ts';
import { groupsSummary, groupingsOpen, showGroupingPopover, hideGroupingPopover, groupingPopoverFor } from './groups.ts';
import type { Grouping } from './groups.ts';
import type { Kind as ViewKind, ViewTable } from './views.ts';

interface Item { kind: string; name: string; by: string }
interface Need { kind: string; name?: string | null }
interface Param {
  id: string; label: string; type: string; value: string;
  port?: string[]; wire?: { node: string; override: boolean; value: string } | null;
  [k: string]: unknown;
}
// A value node: `type` and `value` (as code) wait for its first wire
// A groups node (type 'groups') also has the result it takes its input
// groups from, those groups with their first genes, its named outputs with
// the inputs each takes, whether an input may go to several (`overlap`),
// what one in none becomes, and the inputs in several (`dups`)
export interface ValueNode {
  name: string; type?: string | null; value?: string | null;
  from?: { step: string; result: string } | null;
  groups?: { group: string; feats: string[] }[];
  outputs?: { name: string; members: string[] }[];
  overlap?: boolean; unassigned?: 'na' | 'keep' | 'other'; dups?: string[];
}
export interface Wire { node: string; step: string; param: string; override: boolean }
interface LibStep {
  id: string; label: string; kind: string; fun: string; brief: string;
  object: boolean; declared: boolean; changes_cells: boolean; requires: Need[];
  methods?: string[] | null; makes?: string[];
}
// `description`, `inputs`, `outputs`: what it does at length (from the
// analysis it was ported from)
interface Template {
  id: string; label: string; brief: string; steps: string[];
  description?: string; inputs?: string[]; outputs?: string[];
}
interface LibOp { id: string; label: string; brief: string; ctor: string; methods?: string[] | null }
interface OpInst { id: string; op: string; label: string; brief: string; ctor: string; params: Param[] }
interface Table { id: string; title: string; [k: string]: unknown }
// A result a step gives (an output port): the columns playing each role, the
// view it is drawn in by default and that view's columns
export interface Output {
  id: string; label: string; roles: Record<'cell' | 'feat' | 'group', string[]>;
  view: string; columns: Record<string, string>;
}
// A view node: result `result` of step `step`, drawn as `view` with the
// columns set by channel (views.ts picks the others)
export interface View {
  id: string; step: string | null; result: string | null; view: string; columns: Record<string, string>;
}
interface Step {
  id: string; step: string; label: string; fun: string; kind: string; method?: string | null;
  columns: string[]; offer: boolean;
  object: boolean; declared: boolean; changes_cells: boolean;
  status: string; message: string; elapsed?: number; secs?: number;
  note?: string | null; note_at?: number | null;
  // A code step's code (set from R only: shown, never sent back) and whether it is accepted
  code?: string | null; accepted?: boolean | null;
  explorable?: boolean;    // a snapshot of what it made to show: a Save step's or a checkpoint
  reads_from: string[]; params: Param[]; tables: Table[]; outputs?: Output[];
  needs?: (Need & { below?: string | null })[];
}
// What the workflow reads from the object; `filled` false: what a step needs
// that nothing above it makes and the object does not have
interface Input { kind: string; name: string; filled: boolean; used_by: string[] }
// A workflow of the project: a tab, with the snapshot it continues from
// (`input`) and those its Save steps write (`saves`)
export interface Tab {
  id: string; label: string; busy: boolean; steps: number; status?: string; input?: string; saves?: string[];
}
// The snapshot the shown workflow continues from (adr/0043): `tag` the one it
// was set to, `live` the name's snapshot now (null: none), `moved` whether the
// worker is still set up for an earlier one
interface From { name: string; tag?: string | null; live?: string | null; moved?: boolean }
// A snapshot of the lineage a workflow can continue from; `by` the workflow of
// the project whose Save step writes it
interface Snap { name: string; tag: string; created: number; creator: string; by: string }
// The workflow project: `readonly` why it cannot be changed here, or null
interface Project { id: string; label: string; owner: string; readonly?: string | null; mine: boolean }
// Detached steps, by group, in order (status `detached`)
export interface LooseGroup { group: string; steps: Step[] }
interface WorkflowState {
  ready: boolean; steps: Step[]; gaps: Item[][]; busy: boolean; disk?: boolean; inputs?: Input[];
  library: LibStep[]; templates: Template[]; ops: LibOp[]; nodes?: ValueNode[]; wires?: Wire[];
  loose?: LooseGroup[]; clip?: number; views?: View[];
  tabs?: Tab[]; active?: string; input?: From | null; project?: Project; snapshots?: Snap[]; shown?: string;
}
// `move`: steps `ids` (from the spine or detached groups) by the step `id` grabbed
export type Drag = { kind: 'step'; step: string } | { kind: 'template'; id: string }
  | { kind: 'move'; id: string; ids: string[] }
  | { kind: 'op'; op: string } | { kind: 'opmove'; step: string; op: string } | { kind: 'node'; type?: 'groups' }
  | { kind: 'view'; view: ViewKind };

// What analysis.js lends the view: its parameter rows and result tables
export interface WorkflowHelpers {
  paramsBlock(step: { id: string; params: Param[] }, send: (id: string, param: string, value: string) => void,
    key: string, rerender: () => void): HTMLElement;
  tableBlock(stepId: string, t: Table, onFeat?: ((feat: string) => void) | null): HTMLElement;
  refresh(): void;
}

const KINDS: [string, string][] = [['filter', 'filter'], ['process', 'process'],
  ['reduce', 'reduce'], ['network', 'network'], ['cluster', 'cluster'], ['analyze', 'analyze'],
  ['save', 'save']];
const KIND_ICON: Record<string, string> = {
  decide: 'variable', filter: 'funnel', process: 'sliders-horizontal', reduce: 'chart-scatter',
  network: 'waypoints', cluster: 'shapes', analyze: 'microscope', save: 'save', code: 'code',
};
// The tab mode's layouts
const LAYOUTS: [WorkflowLayout, string, string][] = [
  ['full', 'rows-3', 'the steps in full'],
  ['compact', 'list', 'a line per step'],
];
type Mode = 'rail' | 'tab' | 'full';
const MODES: [Mode, string, string][] = [
  ['rail', 'panel-left-close', 'a glyph per step, in a narrow tray'],
  ['tab', 'panel-left-open', 'the steps in the tray'],
  ['full', 'maximize-2', 'the workflow editor'],
];
// The tab mode's layout, kept while another mode is shown
let tabLayout: WorkflowLayout = store.getState().workflowLayout === 'compact' ? 'compact' : 'full';
store.subscribe(s => s.workflowLayout, l => { if (l !== 'symbols') tabLayout = l; });
export const lastTabLayout = (): WorkflowLayout => tabLayout;
const KIND_LABEL: Record<string, string> = {
  expression: 'expression values', pca: 'a PCA', umap: 'a UMAP', nn_network: 'a nearest network',
  spatial_network: 'a spatial network', spatial_locs: 'spatial locations',
  cell_group: 'a categorical cell column', feat_meta: 'a feature metadata column',
  selection: 'a saved selection', spat_enrich: 'a spatial enrichment',
};

let wf: WorkflowState | null = null;
let opened = false;              // workflow_open sent
let showWanted = false;          // R asked to show the workflow view
let dragging: Drag | null = null;
let deferred = false;            // a refresh skipped during a drag or a note's edit
let noting: string | null = null; // the step whose note is being edited
let hover: string | null = null; // the step under the pointer
const expanded = new Set<string>();
let anchor: HTMLElement | null = null;   // the view, which the library sits beside
let lib: HTMLElement | null = null;
let libOpen = false;
let libFilter = '';
let reveal: string | null = null;        // the step to scroll to once drawn
let helpers: WorkflowHelpers | null = null; // the Analysis panel's, for the space
let refresh = () => {};
let refreshPanel = () => {};
// The Analysis panel drawn again (its outline follows the workflow editor)
export const refreshTray = (): void => refreshPanel();

const el = (tag: string, className = '', text = '') =>
  Object.assign(document.createElement(tag), { className, textContent: text });
const icon = (name: string) => { const i = el('i'); i.setAttribute('data-lucide', name); return i; };
const kindIcon = (kind: string) => { const i = icon(KIND_ICON[kind] ?? 'square'); i.classList.add('wf-kind'); return i; };

export function initWorkflow(opts: { refresh: () => void; place: () => void; helpers: WorkflowHelpers }): void {
  helpers = opts.helpers;
  refreshPanel = opts.refresh;
  // The Analysis panel's view and the workflow editor follow the workflow alike
  refresh = () => { opts.refresh(); if (spaceOpen()) renderWorkflow(); };
  onMessage('workflow_state', ({ open, ...s }: WorkflowState & { open?: boolean }) => {
    wf = s;
    if (open) { showWanted = true; opts.place(); }
    if (dragging || noting) { deferred = true; return; }
    refresh();
    renderLibrary();
  });
  // A drag whose source was redrawn away gets no dragend (Chrome fires none at
  // a removed node) and would hold R's updates back for good; no pointer goes
  // down during a drag, so one that does ends it
  window.addEventListener('pointerdown', () => { if (dragging) endDrag(); }, true);
  store.subscribe(s => s.drawerWidth, placeLibrary);
  store.subscribe(s => s.workflowLayout, () => { refresh(); requestAnimationFrame(placeLibrary); });
  store.subscribe(s => s.libraryClosed, renderLibrary);
  store.subscribe(s => s.drawer, () => { if (!store.getState().drawer) closeLibrary(); });
  window.addEventListener('resize', placeLibrary);
}

// Whether R asked to show the workflow view since the last call
export function takeShowWanted(): boolean {
  const w = showWanted;
  showWanted = false;
  return w;
}
export const workflowDragging = (): boolean => !!dragging;
// A drag or a note's edit under way: a redraw would drop it
export const workflowHeld = (): boolean => !!dragging || !!noting;
export const workflowHelpers = (): WorkflowHelpers | null => helpers;
export const workflowModel = (): WorkflowState | null => wf;

// A message for the workflow shown: R takes it to the active tab's workflow
export function toR(type: string, data: Record<string, unknown> = {}): void {
  sendToR(type, { ...data, wf: wf?.active });
}

const libStep = (id: string) => wf?.library.find(c => c.id === id);
// A step of the workflow, on the spine or detached
export const anyStep = (id: string): Step | undefined =>
  wf?.steps.find(c => c.id === id) ?? wf?.loose?.flatMap(g => g.steps).find(c => c.id === id);
const kindLabel = (k: string) => KIND_LABEL[k] ?? k;

// The step dragged, from the library or the workflow
function draggedStep(): LibStep | undefined {
  const d = dragging;
  if (!d || !wf) return undefined;
  if (d.kind === 'step') return libStep(d.step);
  if (d.kind === 'move') return libStep(anyStep(d.id)?.step ?? '');
  return undefined;
}
// What `step` needs that gap `at` does not have above it
function missingAt(step: LibStep, at: number): Need[] {
  const items = wf?.gaps[at] ?? [];
  return step.requires.filter(n =>
    !items.some(it => it.kind === n.kind && (n.name == null || it.name === n.name)));
}
const needLabel = (n: Need) => `${kindLabel(n.kind)}${n.name ? ` '${n.name}'` : ''}`;
// The library's steps that make what `n` names
const providers = (n: Need) => wf?.library.filter(c => c.makes?.includes(n.kind)) ?? [];

// Why a step cannot go in gap `at` (0-based: before step `at`), or null:
// only operations, which go inside a step
export function gapProblem(at: number): string | null {
  if (!dragging || !wf) return null;
  if (dragging.kind === 'op' || dragging.kind === 'opmove')
    return 'operations go inside a Process expression step';
  if (dragging.kind === 'node') return 'a value goes beside the steps, in the workflow editor';
  if (dragging.kind === 'view') return "a view goes on a step's result, in the workflow editor";
  return null;
}
export const dragKind = (): string | null => dragging?.kind ?? null;
// The type of the value node dragged from the library ('groups'), or null
export const draggedNodeType = (): string | null => dragging?.kind === 'node' ? dragging.type ?? null : null;
// The view kind dragged from the library, or null
export const draggedView = (): ViewKind | null => dragging?.kind === 'view' ? dragging.view : null;
// Whether result `result` of step `step` can be drawn as `kind`: by its
// table's columns once it has run, else any kind
export function viewFits(step: string, result: string, kind: ViewKind): boolean {
  const c = anyStep(step);
  if (!c?.outputs?.some(o => o.id === result)) return false;
  const t = c.tables.find(x => x.id === result) as unknown as ViewTable | undefined;
  return !t || fitKinds(t).includes(kind);
}
// A name for a new value node: value_1, value_2, ...
export function nextNodeName(base = 'value'): string {
  const taken = new Set((wf?.nodes ?? []).map(n => n.name));
  let i = taken.size + 1;
  while (taken.has(`${base}_${i}`)) i++;
  return `${base}_${i}`;
}
// What the step dragged would lack in gap `at`
function lacksAt(at: number): Need[] {
  const step = draggedStep();
  return step ? missingAt(step, at) : [];
}

// Faded outlines of the steps a need comes from, one per need: "after
// Nearest network (a nearest network)"
function needOutlines(needs: Need[]): HTMLElement[] {
  return needs.map(n => {
    const from = providers(n);
    const o = el('div', 'wf-ghost-need');
    o.append(kindIcon(from[0]?.kind ?? ''), el('span', 'wf-ghost-label',
      from.length ? `after ${from.map(c => c.label).join(' or ')}` : `needs ${needLabel(n)}`));
    if (from.length) o.append(el('span', 'wf-ghost-what', needLabel(n)));
    return o;
  });
}

// The drag image of a step: the step's outline, below a faded outline of each
// step it needs that the object does not have to start with
function dragImage(e: DragEvent, step: LibStep): void {
  if (!e.dataTransfer) return;
  const needs = missingAt(step, 0);
  const box = el('div', 'wf-ghost');
  const self = el('div', 'wf-ghost-step');
  self.append(kindIcon(step.kind), el('span', 'wf-ghost-label', step.label));
  box.append(...needOutlines(needs), self);
  document.body.append(box);
  createIcons({ icons, root: box });
  e.dataTransfer.setDragImage(box, 14, self.offsetTop + self.offsetHeight / 2);
  requestAnimationFrame(() => box.remove());
}

// The drag image of several steps: their outlines, stacked
function stepsImage(e: DragEvent, ids: string[]): void {
  if (!e.dataTransfer) return;
  const box = el('div', 'wf-ghost');
  for (const id of ids) {
    const c = anyStep(id);
    const o = el('div', 'wf-ghost-step');
    o.append(kindIcon(c?.kind ?? ''), el('span', 'wf-ghost-label', c?.label ?? id));
    box.append(o);
  }
  document.body.append(box);
  createIcons({ icons, root: box });
  e.dataTransfer.setDragImage(box, 14, 12);
  requestAnimationFrame(() => box.remove());
}

function startDrag(e: DragEvent, d: Drag): void {
  dragging = d;
  e.dataTransfer?.setData('text/plain', JSON.stringify(d));
  const step = draggedStep();
  if (d.kind === 'move' && d.ids.length > 1) stepsImage(e, d.ids);
  else if (step) dragImage(e, step);
  if (e.dataTransfer) e.dataTransfer.effectAllowed = d.kind === 'move' ? 'move' : 'copy';
  // After the browser took its drag image
  requestAnimationFrame(() => {
    document.body.classList.add('wf-dragging');
    markGaps();
  });
}
function endDrag(): void {
  dragging = null;
  document.body.classList.remove('wf-dragging');
  for (const g of document.querySelectorAll<HTMLElement>('.wf-gap, .wf-opgap'))
    g.classList.remove('wf-over', 'wf-invalid', 'wf-fits');
  for (const g of document.querySelectorAll<HTMLElement>('.wf-needs')) unshowNeeds(g);
  if (deferred) { deferred = false; refresh(); renderLibrary(); }
}
function markGaps(): void {
  for (const g of document.querySelectorAll<HTMLElement>('.wf-gap')) {
    const at = Number(g.dataset.at);
    const why = gapProblem(at);
    const lacks = why ? [] : lacksAt(at);
    g.classList.toggle('wf-invalid', !!why);
    g.classList.toggle('wf-fits', !why && !lacks.length);
    g.title = why ?? (lacks.length ? `drop here: it waits for ${lacks.map(needLabel).join(', ')}` : 'drop here');
  }
  for (const g of document.querySelectorAll<HTMLElement>('.wf-opgap')) {
    const why = opGapProblem(g.dataset.step ?? '', (g.dataset.accepts ?? '').split(' '));
    g.classList.toggle('wf-invalid', !!why);
    g.title = why ?? 'drop the operation here';
  }
}

// Why the operation dragged cannot go among the operations of step `step`, or null
function opGapProblem(step: string, accepts: string[]): string | null {
  if (!dragging) return null;
  if (dragging.kind === 'op')
    return accepts.includes(dragging.op) ? null : 'this step does not take that operation';
  if (dragging.kind === 'opmove')
    return dragging.step === step ? null : 'operations move within their step';
  return 'steps go between steps, not among operations';
}

function opGap(c: Step, sp: Param & { accepts: string[] }, at: number, empty: boolean): HTMLElement {
  const g = el('div', 'wf-opgap' + (empty ? ' wf-opempty' : ''));
  g.dataset.step = c.id;
  g.dataset.at = String(at);
  g.dataset.accepts = sp.accepts.join(' ');
  if (empty) g.textContent = 'drag operations here from the library';
  g.addEventListener('dragover', e => {
    if (!dragging || opGapProblem(c.id, sp.accepts)) return;
    e.preventDefault();
    e.stopPropagation();
    if (e.dataTransfer) e.dataTransfer.dropEffect = dragging.kind === 'opmove' ? 'move' : 'copy';
    g.classList.add('wf-over');
  });
  g.addEventListener('dragleave', () => g.classList.remove('wf-over'));
  g.addEventListener('drop', e => {
    e.preventDefault();
    e.stopPropagation();
    const d = dragging;
    endDrag();
    if (!d || opGapProblem(c.id, sp.accepts)) return;
    if (d.kind === 'op') toR('workflow_op_add', { id: c.id, op: d.op, at: at + 1 });
    else if (d.kind === 'opmove') {
      const ops = sp.value as unknown as OpInst[];
      const from = ops.findIndex(s => s.id === d.op);
      if (from < 0 || at === from || at === from + 1) return;
      toR('workflow_op_move', { id: c.id, operation: d.op, to: at < from ? at + 1 : at });
    }
  });
  return g;
}

// A step's own grouping (a `labels` parameter: Cell types' cell types): its
// summary in the row, a control that opens it in a popover. A groups node
// wired in takes over until it is overridden.
function groupingControls(c: Step, block: HTMLElement): void {
  for (const p of c.params) {
    if (p.type !== 'labels') continue;
    // Not the row's port, which wireControls() put first
    const ctl = block.querySelector<HTMLElement>(`.wf-grouping[data-param="${CSS.escape(p.id)}"]`);
    const row = ctl?.closest<HTMLElement>('.an-row');
    if (!ctl || !row) continue;
    const g: Grouping = { name: `${c.id}$${p.id}`, step: c.id,
      groups: p.groups as Grouping['groups'], outputs: p.outputs as Grouping['outputs'],
      overlap: p.overlap as boolean, unassigned: p.unassigned as Grouping['unassigned'],
      dups: p.dups as string[] };
    const open = groupingsOpen.has(g.name);
    // A control like the step's menus, marked when it is what keeps the step
    // from running
    const tog = el('button', 'an-sel wf-gopen' + (p.problem ? ' wf-gproblem' : '') + (open ? ' wf-open' : '')) as HTMLButtonElement;
    tog.type = 'button';
    tog.dataset.grouping = g.name;
    tog.title = open ? 'close' : p.problem ? 'open to put the groups into outputs: this step waits for it'
      : 'open: put the groups into outputs, named';
    tog.append(groupsSummary(g), icon(open ? 'chevron-left' : 'chevron-right'));
    const close = () => { groupingsOpen.delete(g.name); hideGroupingPopover(); refresh(); };
    tog.addEventListener('click', e => {
      e.preventDefault();
      e.stopPropagation();
      if (open) { close(); return; }
      groupingsOpen.clear();
      groupingsOpen.add(g.name);
      refresh();
    });
    ctl.replaceChildren(tog);
    if (open && !(p.wire && !p.wire.override)) showGroupingPopover(g, `${c.label}: ${p.label}`, refresh, close);
    else if (groupingPopoverFor() === g.name) hideGroupingPopover();
  }
}

// A port on each parameter row that takes a wire; a wired one shows the
// wire's state. A used wire: the node's value in place of the control, which
// "override" gives back. An overridden one: the control, and on a line under
// it the node faded, with "use"
function wireControls(c: Step, block: HTMLElement): void {
  for (const p of c.params) {
    if (!p.port?.length) continue;
    const ctl = block.querySelector<HTMLElement>(`[data-param="${CSS.escape(p.id)}"]`);
    const row = ctl?.closest<HTMLElement>('.an-row');
    if (!row) continue;
    const w = p.wire;
    const port = el('span', 'wf-port' + (w ? (w.override ? ' wf-port-over' : ' wf-port-used') : ''));
    port.dataset.step = c.id;
    port.dataset.param = p.id;
    port.dataset.types = p.port.join(' ');
    port.title = w ? `wired from ${w.node}${w.override ? ' (overridden)' : ''}` : 'a value node can be wired here';
    row.prepend(port);
    row.classList.add('wf-has-port');
    if (!w) continue;
    const val = el('span', 'wf-wireval' + (w.override ? ' wf-wire-off' : ''),
      w.override ? w.node : `${w.node} = ${w.value}`);
    val.title = w.override ? `${w.node} = ${w.value}, overridden by its own value` : `from ${w.node}`;
    const btn = el('button', 'an-btn wf-wirebtn', w.override ? 'use' : 'override') as HTMLButtonElement;
    btn.title = w.override ? `take ${w.node} again` : 'type a value of its own; the wire stays, faded';
    btn.disabled = !isConnected();
    btn.addEventListener('click', e => {
      e.stopPropagation();
      toR('workflow_override', { id: c.id, param: p.id, on: !w.override });
    });
    if (w.override) {
      // Under the row, so its control keeps its room
      const line = el('div', 'wf-wireline');
      line.append(el('span', 'wf-wireline-note', 'over'), val, btn);
      row.after(line);
      continue;
    }
    for (const n of row.querySelectorAll<HTMLElement>('input, select, .an-numwrap, .an-summary'))
      if (n.parentElement === row || n.closest('.an-numwrap')?.parentElement === row) n.style.display = 'none';
    row.classList.add('wf-wired');
    row.append(val, btn);
  }
}

// The value nodes: name = value and what each is wired to; "+ value" adds one
function nodesStrip(): HTMLElement {
  const box = el('div', 'wf-vars');
  for (const n of wf?.nodes ?? []) {
    const ws = (wf?.wires ?? []).filter(w => w.node === n.name);
    const used = ws.filter(w => !w.override).length;
    const c = el('span', 'wf-var' + (n.value == null ? ' wf-var-empty' : ''),
      n.value == null ? `${n.name}: wire it to set its type` : `${n.name} = ${n.value}`);
    c.dataset.var = n.name;
    c.title = ws.length ? `${used} used, ${ws.length - used} overridden: ` +
      ws.map(w => `${wf?.steps.find(x => x.id === w.step)?.label ?? w.step} ${w.param}`).join(', ')
      : 'not wired yet: open the workflow editor to wire it';
    c.addEventListener('click', () => { focusNode(n.name); enterEditor(); });
    box.append(c);
  }
  const add = el('button', 'an-btn wf-addvar') as HTMLButtonElement;
  add.title = 'add a value node, to wire into parameters in the workflow editor';
  add.append(icon('plus'), document.createTextNode('value'));
  add.disabled = !isConnected();
  add.addEventListener('click', () => toR('workflow_node_add', { name: nextNodeName() }));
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
  const b = el('button', 'an-btn wf-color') as HTMLButtonElement;
  b.title = `colour the cells by ${column}`;
  b.append(icon('palette'), document.createTextNode(column));
  b.disabled = !state.metaInfo?.has(column);
  b.addEventListener('click', e => { e.stopPropagation(); actions.setColorBy(column); });
  return b;
}

// The operations of a step, in order, between gaps that take dragged operations
function opsBlock(c: Step, sp: Param & { accepts: string[] }, h: WorkflowHelpers): HTMLElement {
  const box = el('div', 'wf-ops');
  const ops = sp.value as unknown as OpInst[];
  if (!ops.length) { box.append(opGap(c, sp, 0, true)); return box; }
  ops.forEach((st, i) => {
    box.append(opGap(c, sp, i, false));
    const key = `${c.id}/${st.id}`;
    const s = el('div', 'wf-op' + (expanded.has(key) ? '' : ' an-collapsed'));
    s.dataset.op = st.id;
    const hd = el('div', 'wf-op-hd');
    hd.draggable = true;
    hd.title = 'drag to move; click to show its fields';
    hd.addEventListener('dragstart', e => { e.stopPropagation(); startDrag(e, { kind: 'opmove', step: c.id, op: st.id }); });
    hd.addEventListener('dragend', endDrag);
    const chev = icon('chevron-down'); chev.className = 'an-chev';
    const rm = el('button', 'an-btn wf-remove') as HTMLButtonElement;
    rm.title = 'remove this operation';
    rm.append(icon('x'));
    rm.disabled = !isConnected();
    rm.addEventListener('click', e => { e.stopPropagation(); toR('workflow_op_remove', { id: c.id, operation: st.id }); });
    const mp = st.params.find(p => p.id === 'method');
    const mlab = (mp?.choices as { value: string; label: string }[] | undefined)
      ?.find(c => c.value === mp?.value)?.label ?? mp?.value ?? '';
    const vals = st.params.filter(p => p.id !== 'method' && paramApplies(st.params, p) &&
        (p.type !== 'choice' || p.value !== p.default))
      .map(p => `${p.id} ${p.value}`).join(', ');
    hd.append(chev, el('span', 'wf-op-label', `${i + 1}. ${st.label}`),
      el('span', 'wf-method', mlab), el('span', 'an-fun', vals), rm);
    hd.addEventListener('click', () => {
      if (expanded.has(key)) expanded.delete(key); else expanded.add(key);
      s.classList.toggle('an-collapsed');
    });
    const body = el('div', 'an-step-body wf-op-body');
    body.append(el('div', 'an-note', `${st.brief} Giotto::${st.ctor}`));
    const send = (op: string, param: string, value: string) => {
      const p = st.params.find(q => q.id === param);
      if (p) p.value = value;
      toR('workflow_op_set', { id: c.id, operation: op, param, value });
    };
    body.append(h.paramsBlock({ id: st.id, params: st.params }, send, `wf/${key}`, h.refresh));
    s.append(hd, body);
    box.append(s);
  });
  box.append(opGap(c, sp, ops.length, false));
  return box;
}

function gap(at: number, last: boolean): HTMLElement {
  const g = el('div', 'wf-gap' + (last ? ' wf-gap-last' : ''));
  g.dataset.at = String(at);
  g.addEventListener('dragover', e => {
    if (!dragging || gapProblem(at)) return;
    showNeeds(g, at);
    e.preventDefault();
    if (e.dataTransfer) e.dataTransfer.dropEffect = dragging.kind === 'move' ? 'move' : 'copy';
    g.classList.add('wf-over');
  });
  g.addEventListener('dragleave', () => { g.classList.remove('wf-over'); unshowNeeds(g); });
  g.addEventListener('drop', e => { e.preventDefault(); e.stopPropagation(); dropAt(at); });
  return g;
}

// Over a gap where the step would lack something: what, as faded outlines
function showNeeds(g: HTMLElement, at: number): void {
  const lacks = lacksAt(at);
  if (!lacks.length || g.classList.contains('wf-needs')) return;
  g.classList.add('wf-needs');
  g.append(...needOutlines(lacks));
  createIcons({ icons, root: g });
}
function unshowNeeds(g: HTMLElement): void {
  if (!g.classList.contains('wf-needs')) return;
  g.classList.remove('wf-needs');
  for (const o of g.querySelectorAll('.wf-ghost-need')) o.remove();
}

// The step dragged dropped into gap `at`. Steps moved go in before the step
// now below the gap, in workflow order; a run of spine steps dropped beside
// itself stays
export function dropAt(at: number): void {
  const d = dragging;
  const why = gapProblem(at);
  endDrag();
  if (!d || why) return;
  if (d.kind === 'step') toR('workflow_add', { step: d.step, at: at + 1 });
  else if (d.kind === 'template') toR('workflow_add', { template: d.id, at: at + 1 });
  else if (d.kind === 'move') {
    const pos = d.ids.map(id => wf?.steps.findIndex(c => c.id === id) ?? -1).sort((a, b) => a - b);
    const run = pos[0] >= 0 && pos.every((p, i) => p === pos[0] + i);
    if (run && at >= pos[0] && at <= pos[pos.length - 1] + 1) return;
    toR('workflow_attach', { ids: d.ids, at: at + 1 });
  }
}

// The drag going on, ended: for a drop the workflow editor takes itself
// (beside the spine, where the steps dropped are detached)
export function takeDrag(): Drag | null {
  const d = dragging;
  endDrag();
  return d;
}

function statusText(c: Step): string {
  if (c.status === 'done') return c.secs != null ? `done ${c.secs.toFixed(1)} s` : 'done';
  if (c.status === 'running') return 'running';
  return c.status;
}

function chip(text: string, cls: string, title: string, ic?: string): HTMLElement {
  const s = el('span', `wf-chip ${cls}`);
  if (ic) s.append(icon(ic));
  s.append(document.createTextNode(text));
  s.title = title;
  return s;
}

function runButton(c: Step): HTMLButtonElement {
  const run = el('button', 'an-btn an-run wf-run') as HTMLButtonElement;
  run.title = 'run this step and the stale steps above it';
  run.append(icon('play'));
  run.disabled = !isConnected() || wf?.busy || isReadonly() || c.status === 'done' || c.status === 'blocked' ||
    c.status === 'detached';
  if (c.status === 'detached') run.title = 'detached: drop it in a gap of the workflow to run it';
  run.addEventListener('click', e => { e.stopPropagation(); toR('workflow_run', { through: c.id }); });
  return run;
}
// Shows the object the step made in the viewer, from its snapshot (R's
// explore()); the work on the object shown is kept with its own (adr/0044)
function exploreButton(c: Step): HTMLButtonElement | null {
  if (!c.explorable) return null;
  const b = el('button', 'an-btn wf-explore') as HTMLButtonElement;
  b.title = 'explore: show the object this step made in the viewer';
  b.append(icon('scan-eye'));
  b.disabled = !isConnected();
  b.addEventListener('click', e => { e.stopPropagation(); toR('workflow_explore', { id: c.id }); });
  return b;
}
function removeButton(c: Step): HTMLButtonElement {
  const rm = el('button', 'an-btn wf-remove') as HTMLButtonElement;
  rm.title = 'remove this step';
  rm.append(icon('x'));
  rm.disabled = !isConnected();
  rm.addEventListener('click', e => { e.stopPropagation(); toR('workflow_remove', { id: c.id }); });
  return rm;
}

// What every layout's step element shares: its id, dragging it to move it, and
// marking the steps it reads from while the pointer is over it
function stepBox(c: Step, cls: string, handle: HTMLElement): HTMLElement {
  const box = el('div', `wf-step ${cls} an-${c.status} ${c.object ? 'wf-object' : 'wf-result'}`);
  box.dataset.step = c.id;
  handle.draggable = true;
  handle.addEventListener('dragstart', e =>
    startDrag(e, { kind: 'move', id: c.id, ids: spaceOpen() ? selectedFor(c.id) : [c.id] }));
  handle.addEventListener('dragend', endDrag);
  box.addEventListener('mouseenter', () => { hover = c.id; markSources(); });
  box.addEventListener('mouseleave', () => { if (hover === c.id) { hover = null; markSources(); } });
  return box;
}

// The parameters wired from a value node
const takes = (c: Step) => c.params.filter(p => p.wire);
function takesText(c: Step, p: Param): string {
  const w = p.wire!;
  return `${p.label} takes ${w.node} = ${w.value}` + (w.override ? ' (overridden: its own value)' : '');
}
// A Process step's operations, in order
const opLabels = (c: Step) =>
  ((c.params.find(p => p.type === 'operations')?.value ?? []) as unknown as OpInst[]).map(st => st.label);

export function stepEl(c: Step, h: WorkflowHelpers): HTMLElement {
  const hd = el('div', 'an-step-hd wf-hd');
  const box = stepBox(c, 'an-step', hd);
  if (!expanded.has(c.id)) box.classList.add('an-collapsed');
  hd.title = 'drag to move; click to show its settings';
  const chev = icon('chevron-down'); chev.className = 'an-chev';
  // Where its wires end while its settings are closed
  if (takes(c).length) hd.append(el('span', 'wf-port-head' +
    (takes(c).every(p => p.wire!.override) ? ' wf-port-over' : ' wf-port-used')));
  hd.append(chev, kindIcon(c.kind), el('span', 'an-step-label', c.label));
  if (c.method) hd.append(el('span', 'wf-method', c.method));
  hd.append(el('span', 'an-fun', c.fun));
  if (!c.object && c.kind !== 'save') hd.append(chip('result', 'wf-chip-result',
    'a result step: it reads the object and passes it on unchanged', 'corner-down-right'));
  if (c.changes_cells) hd.append(chip('cells', 'wf-chip-cells', 'can drop cells: every step below reruns when it does'));
  if (!c.declared && c.kind !== 'save') hd.append(chip('reads all', 'wf-chip-undeclared',
    'does not declare what it reads: it reruns on any change above it'));
  // A Save step: the workflows of the project continuing from what it saves
  const follow = followers(c);
  if (follow.length) hd.append(chip(`${follow.length}`, 'wf-chip-follow',
    `${follow.join(', ')} continue${follow.length === 1 ? 's' : ''} from this save, and run${follow.length === 1 ? 's' : ''} when it saves anew`,
    'git-branch'));
  const ex = exploreButton(c);
  hd.append(el('span', 'an-badge', statusText(c)), ...(ex ? [ex] : []), runButton(c), removeButton(c));
  hd.addEventListener('click', () => {
    if (expanded.has(c.id)) expanded.delete(c.id); else expanded.add(c.id);
    box.classList.toggle('an-collapsed');
  });
  box.append(hd, ...stepDetail(c, h));
  // In the editor: its results, each a port a view node is wired from
  if (spaceOpen() && c.outputs?.length) {
    const outs = el('div', 'wf-outs');
    for (const o of c.outputs) {
      const p = el('span', 'wf-port wf-port-res' +
        ((wf?.views ?? []).some(v => v.step === c.id && v.result === o.id) ? ' wf-port-used' : ''));
      p.dataset.step = c.id;
      p.dataset.result = o.id;
      p.title = `${o.label}: drag out to draw it`;
      outs.append(p);
    }
    box.append(outs);
  }
  return box;
}

// A step's note: why it is there or why its values, from R's note() or typed
// here. Double-clicked, it is edited in place (not in a project open read only);
// R's updates wait meanwhile, as during a drag.
const NOTE_MAX = 2000;   // .note_max in R/workflow.R
function noteEl(c: Step, cls = ''): HTMLElement {
  const n = el('div', `wf-note ${cls}`.trim(), c.note ?? '');
  n.title = isReadonly() ? 'why this step is here' : 'why this step is here; double-click to edit';
  if (!isReadonly()) n.addEventListener('dblclick', e => { e.stopPropagation(); editNote(c, n); });
  return n;
}
function addNoteButton(c: Step): HTMLButtonElement {
  const b = el('button', 'wf-note-add', 'add a note') as HTMLButtonElement;
  b.type = 'button';
  b.title = 'say why this step is here, or why its values';
  b.addEventListener('click', e => {
    e.stopPropagation();
    const n = noteEl(c);
    b.replaceWith(n);
    editNote(c, n);
  });
  return b;
}
function editNote(c: Step, shown: HTMLElement): void {
  const box = Object.assign(document.createElement('textarea'), {
    className: 'wf-note-edit', value: c.note ?? '', maxLength: NOTE_MAX, rows: 3 });
  box.placeholder = 'why this step is here, or why its values';
  noting = c.id;
  let finished = false;
  const finish = (take: boolean) => {
    if (finished) return;
    finished = true;
    const text = box.value.trim();
    box.replaceWith(shown);
    noting = null;
    if (take && text !== (c.note ?? '')) {
      c.note = text || null;
      toR('workflow_note', { id: c.id, text });
    }
    deferred = false;
    refresh();
    renderLibrary();
  };
  // Its keys are its own: Enter takes it, Shift+Enter a new line, Escape drops it
  box.addEventListener('keydown', e => {
    e.stopPropagation();
    if (e.key === 'Enter' && !e.shiftKey) { e.preventDefault(); finish(true); }
    else if (e.key === 'Escape') finish(false);
  });
  box.addEventListener('blur', () => finish(true));
  for (const t of ['click', 'dblclick', 'mousedown', 'pointerdown'] as const)
    box.addEventListener(t, e => e.stopPropagation());
  shown.replaceWith(box);
  box.focus();
  box.setSelectionRange(box.value.length, box.value.length);
}

// The labels of the other workflows continuing from what Save step `c` writes
function followers(c: Step): string[] {
  if (c.kind !== 'save') return [];
  const name = c.params.find(p => p.id === 'name')?.value;
  return (wf?.tabs ?? []).filter(t => t.id !== wf?.active && name && t.input === name).map(t => t.label);
}

// Below a step's header: its message, "colour by", its operations, progress, and
// (shown when opened) its parameters and result tables
function stepDetail(c: Step, h: WorkflowHelpers): HTMLElement[] {
  const out: HTMLElement[] = [];
  if (c.note) out.push(noteEl(c));
  const sub = c.status === 'error' || c.status === 'blocked' ? c.message
    : c.status === 'running' ? '' : c.message;
  if (sub) out.push(el('div', c.status === 'error' ? 'an-error wf-sub' : 'an-summary wf-sub', sub));
  const fix = needsFix(c);
  if (fix) out.push(fix);
  if (c.offer && c.status === 'done') {
    const row = el('div', 'wf-offer');
    for (const col of c.columns) row.append(colorButton(col));
    out.push(row);
  }
  const sp = c.params.find(p => p.type === 'operations') as (Param & { accepts: string[] }) | undefined;
  if (sp) out.push(opsBlock(c, sp, h));
  if (c.status === 'running') out.push(progressBar());
  const body = el('div', 'an-step-body');
  if (!c.note && !isReadonly()) body.append(addNoteButton(c));
  // A code step's code, read only: it is set from R (add_code(), set_code())
  if (c.code != null) {
    const pre = el('pre', 'wf-code' + (c.accepted ? '' : ' wf-code-new'), c.code);
    pre.title = c.accepted ? 'set from R with set_code(); read only here'
      : `not accepted yet: wf$accept("${c.id}") in R shows it and accepts it`;
    body.append(pre);
  }
  const send = (id: string, param: string, value: string) => {
    const p = c.params.find(q => q.id === param);
    if (p) p.value = value;
    toR('workflow_set', { id, param, value });
  };
  const block = h.paramsBlock({ id: c.id, params: c.params.filter(p => p.type !== 'operations') }, send,
    `wf/${c.id}`, h.refresh);
  wireControls(c, block);
  groupingControls(c, block);
  body.append(block);
  // In the editor a result with a view node is drawn there
  const viewed = (t: Table) => spaceOpen() && (wf?.views ?? []).some(v => v.step === c.id && v.result === t.id);
  for (const t of c.tables) if (!viewed(t)) body.append(h.tableBlock(`wf/${c.id}`, t));
  out.push(body);
  return out;
}

// A step waiting for what it needs: add the step that makes it above, or move
// under the step below that does
function needsFix(c: Step): HTMLElement | null {
  if (c.status !== 'blocked' || !c.needs?.length || !wf) return null;
  const i = wf.steps.findIndex(x => x.id === c.id);
  const row = el('div', 'wf-fix');
  for (const n of c.needs) {
    const b = n.below ? wf.steps.findIndex(x => x.id === n.below) : -1;
    if (b > i) {
      row.append(fixButton('arrow-down-to-line', `move under ${wf.steps[b].label}`,
        `${wf.steps[b].label} below makes ${needLabel(n)}`,
        () => toR('workflow_move', { id: c.id, to: b + 1 })));
      continue;
    }
    const from = providers(n);
    for (const p of from.slice(0, 2)) row.append(fixButton('plus', `add ${p.label} above`,
      `${p.label} makes ${needLabel(n)}`, () => toR('workflow_add', { step: p.id, at: i + 1 })));
    if (!from.length) row.append(el('span', 'wf-fix-none', `${needLabel(n)}: not in this object`));
  }
  return row.childElementCount ? row : null;
}
function fixButton(ic: string, text: string, title: string, on: () => void): HTMLButtonElement {
  const b = el('button', 'an-btn wf-fix-btn') as HTMLButtonElement;
  b.title = title;
  b.append(icon(ic), document.createTextNode(text));
  b.disabled = !isConnected();
  b.addEventListener('click', e => { e.stopPropagation(); on(); });
  return b;
}

// The Inputs head, at the head of the spine: what the workflow reads from the
// object, and what it waits for
const inputLabel = (x: Input) => `${kindLabel(x.kind)}${x.name ? ` '${x.name}'` : ''}`;
const usedBy = (x: Input) => x.used_by.map(id => wf?.steps.find(c => c.id === id)?.label ?? id).join(', ');
function inputsTitle(): string {
  const xs = wf?.inputs ?? [];
  return xs.length ? ['inputs, from the object and the viewer:', ...xs.map(x =>
    `${inputLabel(x)}${x.filled ? '' : ' (not in this object)'}: ${usedBy(x)}`)].join('\n')
    : 'the workflow reads nothing from the object yet';
}
export function inputsEl(): HTMLElement {
  const box = el('div', 'wf-inputs');
  box.dataset.step = 'inputs';
  const hd = el('div', 'wf-inputs-hd');
  hd.append(icon('database'), el('span', 'wf-inputs-title', 'Inputs'));
  box.append(hd);
  const from = fromEl();
  if (from) box.append(from);
  const xs = wf?.inputs ?? [];
  if (!xs.length) box.append(el('div', 'wf-inputs-none', 'the steps below read nothing from the object or the viewer yet'));
  for (const x of xs) {
    const r = el('div', 'wf-input' + (x.filled ? '' : ' wf-input-missing'));
    r.dataset.kind = x.kind;
    r.title = x.filled ? `read by ${usedBy(x)}` : `not in this object: ${usedBy(x)} wait for it`;
    r.append(el('span', 'wf-input-what', kindLabel(x.kind)),
      el('span', 'wf-input-name', x.filled ? x.name || 'any' : 'missing'), el('span', 'wf-input-by', usedBy(x)));
    box.append(r);
  }
  return box;
}
// Where the workflow starts: the snapshot it continues from, by name, with a
// menu of the lineage's snapshots. A new snapshot of that name makes every
// step stale (adr/0043).
const isReadonly = (): boolean => !!wf?.project?.readonly;
function fromEl(): HTMLElement | null {
  const x = wf?.input;
  if (!x) return null;
  const row = el('div', 'wf-from');
  row.append(icon('git-commit-horizontal'), el('span', 'wf-from-what', 'continues from'));
  const sel = el('select', 'an-sel wf-from-sel') as HTMLSelectElement;
  const snaps = wf?.snapshots ?? [];
  const names = snaps.some(s => s.name === x.name) ? snaps : [{ name: x.name, tag: '', created: 0, creator: '', by: '' }, ...snaps];
  for (const s of names) {
    const o = el('option', '', snapLabel(s)) as HTMLOptionElement;
    o.value = s.name;
    o.selected = s.name === x.name;
    sel.append(o);
  }
  sel.title = 'the snapshot this workflow continues from; a new save of it makes every step stale';
  sel.disabled = !isConnected() || isReadonly();
  sel.addEventListener('click', e => e.stopPropagation());
  sel.addEventListener('change', () => toR('workflow_tab', { op: 'input', id: wf?.active, name: sel.value }));
  row.append(sel);
  if (!x.live) row.append(el('span', 'wf-from-note wf-from-gone', 'no snapshot of this name now'));
  else if (x.moved) row.append(el('span', 'wf-from-note', 'saved again: setting up\u2026'));
  return row;
}
const snapLabel = (s: Snap): string => s.by ? `${s.name} \u2190 ${s.by}`
  : s.name === wf?.shown ? `${s.name} (shown)` : s.name;

// The workflow project: its name (double-click renames it), a menu of the
// lineage's workflow projects (open one, a new one, a copy, delete), and why
// it cannot be changed here when it cannot
export function projectBar(): HTMLElement {
  const bar = el('div', 'wf-project');
  const p = wf?.project;
  if (!p) return bar;
  const name = el('button', 'wf-project-name') as HTMLButtonElement;
  name.append(icon('folder-git-2'), el('span', '', p.label));
  name.title = `workflow project ${p.label}, ${p.mine ? 'yours' : `${p.owner}'s`}\nclick for the others of this object` +
    (p.mine && !p.readonly ? '; double-click to rename' : '');
  name.disabled = !isConnected();
  name.addEventListener('click', e => { e.stopPropagation(); projectMenu(name); });
  name.addEventListener('dblclick', () => {
    if (!p.mine || p.readonly) return;
    const v = window.prompt('Name of the workflow project', p.label)?.trim();
    if (v && v !== p.label) sendToR('workflow_project', { op: 'rename', label: v });
  });
  bar.append(name);
  if (p.readonly) {
    const ro = el('span', 'wf-project-ro', 'read only');
    ro.title = p.readonly;
    const copy = el('button', 'an-btn wf-project-copy') as HTMLButtonElement;
    copy.append(icon('copy'), document.createTextNode('copy to mine'));
    copy.title = 'a workflow project of yours with these workflows, values and results';
    copy.disabled = !isConnected();
    copy.addEventListener('click', () => sendToR('workflow_project', { op: 'copy' }));
    bar.append(ro, copy);
  }
  return bar;
}
interface ProjectRow { id: string; label: string; owner: string; tabs: number; updated: number; live: boolean;
  open: boolean; mine: boolean }
let menuEl: HTMLElement | null = null;
function closeProjectMenu(): void {
  menuEl?.remove();
  menuEl = null;
}
async function projectMenu(anchorEl: HTMLElement): Promise<void> {
  if (menuEl) { closeProjectMenu(); return; }
  const m = el('div', 'wf-project-menu');
  menuEl = m;
  m.append(el('div', 'wf-project-menu-note', 'loading\u2026'));
  const r = anchorEl.getBoundingClientRect();
  m.style.left = `${r.left}px`;
  m.style.top = `${r.bottom + 2}px`;
  document.body.append(m);
  const away = (e: Event) => {
    if (!m.contains(e.target as Node)) { closeProjectMenu(); document.removeEventListener('pointerdown', away, true); }
  };
  document.addEventListener('pointerdown', away, true);
  let rows: ProjectRow[] = [];
  try { rows = (await askR('workflow_projects', {})) as ProjectRow[]; } catch (err) {
    reportError(err);
  }
  if (menuEl !== m) return;
  m.replaceChildren();
  const item = (label: string, title: string, on: () => void, cls = '') => {
    const b = el('button', 'wf-project-item' + cls) as HTMLButtonElement;
    b.textContent = label;
    b.title = title;
    b.addEventListener('click', () => { closeProjectMenu(); on(); });
    m.append(b);
    return b;
  };
  for (const x of rows) {
    const who = x.mine ? '' : ` \u00b7 ${x.owner}'s, read only`;
    const b = item(`${x.label} (${x.tabs} workflow${x.tabs === 1 ? '' : 's'})${who}`,
      `${x.open ? 'open' : 'open this one'}; changed ${new Date(x.updated * 1000).toLocaleString()}` +
      (x.live && !x.open ? '\nopen in another session: it opens read only' : ''),
      () => { if (!x.open) sendToR('workflow_project', { op: 'open', id: x.id }); }, x.open ? ' wf-project-open' : '');
    b.dataset.project = x.id;
  }
  m.append(el('div', 'wf-project-sep'));
  item('new workflow project', 'an empty workflow project of yours over this object',
    () => sendToR('workflow_project', { op: 'new' }));
  item('copy to mine', 'a workflow project of yours with these workflows, values and results',
    () => sendToR('workflow_project', { op: 'copy' }));
  const cur = rows.find(x => x.open);
  if (cur?.mine) item('delete this workflow project', 'its workflows, results and selections go; the snapshots its Save steps wrote stay',
    () => {
      if (window.confirm(`Delete the workflow project "${cur.label}"? The snapshots its Save steps wrote stay.`))
        sendToR('workflow_project', { op: 'delete', id: cur.id });
    }, ' wf-project-del');
}

// A new workflow continues from a snapshot: the one the viewer shows unless
// another is picked
function newTabPicker(anchorEl: HTMLElement): void {
  if (menuEl) { closeProjectMenu(); return; }
  const m = el('div', 'wf-project-menu wf-newtab');
  menuEl = m;
  m.append(el('div', 'wf-project-menu-note', 'continue from'));
  const snaps = wf?.snapshots ?? [];
  const first = snaps.find(s => s.name === wf?.shown) ?? snaps[0];
  for (const s of [first, ...snaps.filter(x => x !== first)].filter(Boolean) as Snap[]) {
    const b = el('button', 'wf-project-item' + (s === first ? ' wf-project-open' : '')) as HTMLButtonElement;
    b.textContent = snapLabel(s);
    b.title = `${s.tag}, saved ${new Date(s.created * 1000).toLocaleString()} by ${s.by || s.creator}`;
    b.dataset.snapshot = s.name;
    b.addEventListener('click', () => { closeProjectMenu(); toR('workflow_tab', { op: 'add', input: s.name }); });
    m.append(b);
  }
  const r = anchorEl.getBoundingClientRect();
  m.style.left = `${Math.max(4, r.right - 220)}px`;
  m.style.top = `${r.bottom + 2}px`;
  document.body.append(m);
  const away = (e: Event) => {
    if (!m.contains(e.target as Node)) { closeProjectMenu(); document.removeEventListener('pointerdown', away, true); }
  };
  document.addEventListener('pointerdown', away, true);
}

// The workflows as chips on one line, scrolling sideways when they do not
// fit: a dot for each one's status; a click shows one, a double-click renames
// it, x removes it (asked first); "+ workflow" adds a blank one
const TAB_STATUS: Record<string, string> = {
  running: 'running', done: 'every step done', stale: 'steps wait for Run', error: 'a step failed or is blocked',
  empty: 'no steps yet',
};
export function tabsBar(): HTMLElement {
  const bar = el('div', 'wf-tabs');
  const strip = el('div', 'wf-tabs-scroll');
  const tabs = wf?.tabs ?? [];
  for (const tb of tabs) {
    const on = tb.id === wf?.active;
    const status = tb.status ?? (tb.busy ? 'running' : 'stale');
    const b = el('button', 'wf-tab' + (on ? ' wf-tab-on' : '')) as HTMLButtonElement;
    b.dataset.wf = tb.id;
    b.title = `${tb.label}: ${tb.steps} step${tb.steps === 1 ? '' : 's'}, ${TAB_STATUS[status] ?? status}` +
      (tb.input ? `\ncontinues from ${tb.input}` : '') + (tb.saves?.length ? `; saves ${tb.saves.join(', ')}` : '') +
      (isReadonly() ? '' : '\ndouble-click to rename');
    b.append(el('span', `wf-tab-dot wf-tab-${status}`), el('span', 'wf-tab-label', tb.label));
    b.addEventListener('click', () => { if (!on) toR('workflow_tab', { op: 'activate', id: tb.id }); });
    b.addEventListener('dblclick', () => {
      if (isReadonly()) return;
      const inp = el('input', 'an-sel wf-tab-name') as HTMLInputElement;
      inp.value = tb.label;
      const done = (keep: boolean) => {
        const v = inp.value.trim();
        if (keep && v && v !== tb.label) toR('workflow_tab', { op: 'rename', id: tb.id, label: v });
        else refresh();
      };
      inp.addEventListener('keydown', e => {
        e.stopPropagation();
        if (e.key === 'Enter') done(true);
        if (e.key === 'Escape') done(false);
      });
      inp.addEventListener('blur', () => done(true));
      b.replaceWith(inp);
      inp.focus();
      inp.select();
    });
    if (tabs.length > 1 && !isReadonly()) {
      const x = el('span', 'wf-tab-x');
      x.append(icon('x'));
      x.title = `remove ${tb.label} and its steps`;
      x.addEventListener('click', e => {
        e.stopPropagation();
        if (window.confirm(`Remove the workflow "${tb.label}" and its steps?`))
          toR('workflow_tab', { op: 'remove', id: tb.id });
      });
      b.append(x);
    }
    strip.append(b);
  }
  const add = el('button', 'wf-tab-add') as HTMLButtonElement;
  add.append(icon('plus'), el('span', '', 'workflow'));
  add.title = 'a new workflow, continuing from a snapshot of this object: the one shown, or one a workflow saves';
  add.disabled = !isConnected() || !wf?.ready || isReadonly();
  add.addEventListener('click', e => { e.stopPropagation(); newTabPicker(add); });
  bar.append(strip, add);
  // The shown tab in view
  requestAnimationFrame(() => strip.querySelector('.wf-tab-on')?.scrollIntoView({ block: 'nearest', inline: 'nearest' }));
  return bar;
}
function inputsLine(): HTMLElement {
  const box = el('div', 'wf-inputs wf-inputs-line');
  box.dataset.step = 'inputs';
  box.title = inputsTitle();
  box.append(icon('database'));
  const xs = wf?.inputs ?? [];
  if (!xs.length) box.append(el('span', 'wf-inputs-none', 'inputs: none yet'));
  for (const x of xs) box.append(chip(x.name || kindLabel(x.kind), x.filled ? 'wf-chip-input' : 'wf-chip-missing',
    inputLabel(x)));
  return box;
}
function inputsGlyph(): HTMLElement {
  const g = el('div', 'wf-glyph wf-glyph-inputs');
  g.dataset.step = 'inputs';
  g.title = inputsTitle();
  g.append(icon('database'));
  if ((wf?.inputs ?? []).some(x => !x.filled)) g.classList.add('wf-input-missing');
  return g;
}

function progressBar(): HTMLElement {
  const bar = el('div', 'an-progress an-indet');
  const pb = el('div', 'an-pbar');
  pb.append(el('div', 'an-pfill'));
  bar.append(pb);
  return bar;
}

// Compact: one line (kind glyph, label, method or operations, the variables it
// takes, run), opened in place to the step in full
function lineEl(c: Step, h: WorkflowHelpers): HTMLElement {
  const open = expanded.has(c.id);
  const hd = el('div', 'wf-line-hd');
  const box = stepBox(c, 'an-step wf-line' + (open ? ' wf-open' : ''), hd);
  const msg = c.status === 'error' || c.status === 'blocked' ? `\n${c.message}` : '';
  hd.title = `${c.label}: ${statusText(c)}${msg}\ndrag to move; click to ${open ? 'close' : 'open'}`;
  hd.append(kindIcon(c.kind), el('span', 'wf-line-label', c.label));
  const how = c.method ?? opLabels(c).join(' \u00b7 ');
  if (how) hd.append(el('span', 'wf-method', how));
  hd.append(el('span', 'wf-line-fill'));
  for (const p of takes(c)) hd.append(chip(p.wire!.node, 'wf-chip-var wf-wire' + (p.wire!.override ? ' wf-wire-off' : ''),
    takesText(c, p)));
  const ex = exploreButton(c);
  if (ex) hd.append(ex);
  hd.append(runButton(c), removeButton(c));
  hd.addEventListener('click', () => {
    if (open) expanded.delete(c.id); else { expanded.add(c.id); reveal = c.id; }
    refresh();
  });
  box.append(hd);
  if (open) box.append(...stepDetail(c, h));
  else {
    if (c.note) box.append(noteEl(c, 'wf-note-line'));
    if (c.status === 'running') box.append(progressBar());
  }
  return box;
}

// Symbols: the step's kind glyph, its border the status; a dot per variable
// it takes. A click opens it as a line.
function glyphEl(c: Step): HTMLElement {
  const g = el('div');
  const box = stepBox(c, 'wf-glyph', g);
  box.append(kindIcon(c.kind));
  const t = takes(c);
  if (t.length) {
    const dots = el('span', 'wf-glyph-wires');
    for (const p of t) dots.append(el('span', 'wf-wire-dot' + (p.wire!.override ? ' wf-wire-off' : '')));
    box.append(dots);
  }
  const values = c.params.filter(p => p.type !== 'operations' && !p.wire && p.default !== undefined &&
      JSON.stringify(p.value) !== JSON.stringify(p.default))
    .map(p => `${p.label}: ${typeof p.value === 'string' ? p.value : JSON.stringify(p.value)}`);
  const ops = opLabels(c);
  box.title = [
    c.label + (c.method ? ` \u00b7 ${c.method}` : ''),
    statusText(c) + (c.status === 'error' || c.status === 'blocked' ? `: ${c.message}` : ''),
    ...(ops.length ? [`operations: ${ops.join(', ')}`] : []),
    ...t.map(p => takesText(c, p)),
    ...values,
    ...(c.note ? [`why: ${c.note}`] : []),
  ].join('\n');
  box.addEventListener('click', () => {
    expanded.add(c.id);
    if (spaceOpen()) { focusStep(c.id); refresh(); return; }
    reveal = c.id;
    actions.setWorkflowLayout('compact');
  });
  return box;
}

// What the step under the pointer reads from: the steps above it, and the
// Inputs head for what it reads from the object. The pipes into it stand out
// and the others fade; in the glyph strip every glyph but its own and theirs
// fades, and a line over the spine joins them.
function markSources(): void {
  const from = new Set(wf?.steps.find(x => x.id === hover)?.reads_from ?? []);
  if (hover && (wf?.inputs ?? []).some(x => x.used_by.includes(hover!))) from.add('inputs');
  for (const list of document.querySelectorAll<HTMLElement>('.wf-sym-list')) {
    list.querySelector('.wf-sym-link')?.remove();
    const glyphs = [...list.querySelectorAll<HTMLElement>(':scope > .wf-glyph[data-step]')];
    for (const g of glyphs) g.classList.toggle('wf-dim', !!hover && g.dataset.step !== hover && !from.has(g.dataset.step!));
    const me = glyphs.find(g => g.dataset.step === hover);
    const src = glyphs.filter(g => from.has(g.dataset.step!));
    if (!me || !src.length) continue;
    const mid = (g: HTMLElement) => g.offsetTop + g.offsetHeight / 2;
    const top = Math.min(...src.map(mid));
    const link = el('div', 'wf-sym-link');
    link.style.top = `${top}px`;
    link.style.height = `${Math.max(0, mid(me) - top)}px`;
    list.append(link);
  }
  for (const svg of document.querySelectorAll<SVGSVGElement>('svg.wf-arcs')) {
    svg.classList.toggle('wf-arcs-focus', !!hover);
    for (const a of svg.querySelectorAll<SVGPathElement>('path'))
      a.classList.toggle('wf-arc-on', !!hover && a.dataset.to === hover);
  }
}

// Pipes in a gutter right of the spine, from each step to the steps it reads
// from (and the Inputs head, for what it reads from the object): out of the
// step read, down a lane, into the step reading, with rounded corners; pipes
// out of one step share their way out. Drawn once the list is
// laid out, again as its steps open and close. Longer spans run further out.
const ARC_LANE = 5;      // px between lanes
const ARC_LANES = 4;
const SVG_NS = 'http://www.w3.org/2000/svg';
function arcs(list: HTMLElement): void {
  const deps: { from: string; to: string }[] = [];
  for (const c of wf?.steps ?? []) for (const f of c.reads_from) deps.push({ from: f, to: c.id });
  for (const x of wf?.inputs ?? []) for (const u of x.used_by) deps.push({ from: 'inputs', to: u });
  if (!deps.length) return;
  list.classList.add('wf-has-arcs');
  const svg = document.createElementNS(SVG_NS, 'svg');
  svg.classList.add('wf-arcs');
  list.append(svg);
  const draw = () => {
    if (!list.isConnected) { obs.disconnect(); return; }
    const order = [...list.querySelectorAll<HTMLElement>(':scope > [data-step]')];
    const at = new Map(order.map((e, i) => [e.dataset.step!, { e, i }]));
    const seen = new Set<string>();
    // In the gutter (.wf-has-arcs), past the widest step
    const x0 = Math.max(list.clientWidth - 24, ...order.map(e => e.offsetLeft + e.offsetWidth)) + 2;
    svg.replaceChildren();
    for (const d of deps) {
      const a = at.get(d.from);
      const b = at.get(d.to);
      const key = `${d.from}>${d.to}`;
      if (!a || !b || a.i >= b.i || seen.has(key)) continue;
      seen.add(key);
      const y = (e: HTMLElement) => e.offsetTop + Math.min(13, e.offsetHeight / 2);
      const xl = x0 + 5 + Math.min(b.i - a.i - 1, ARC_LANES - 1) * ARC_LANE;
      const y1 = y(a.e);
      const y2 = y(b.e);
      const r = Math.min(4, (y2 - y1) / 2);
      const p = document.createElementNS(SVG_NS, 'path');
      p.setAttribute('d', `M${x0},${y1} H${xl - r} Q${xl},${y1} ${xl},${y1 + r} V${y2 - r} ` +
        `Q${xl},${y2} ${xl - r},${y2} H${x0 + 3}`);
      p.dataset.from = d.from;
      p.dataset.to = d.to;
      svg.append(p);
    }
    markSources();
  };
  const obs = new ResizeObserver(draw);
  obs.observe(list);
}

export function runAllButton(text: boolean): HTMLButtonElement {
  const all = el('button', 'an-btn an-run') as HTMLButtonElement;
  all.title = 'run every stale step';
  all.append(icon('play'));
  if (text) all.append(document.createTextNode('run all'));
  all.disabled = !isConnected() || !wf?.ready || !!wf?.busy || isReadonly() ||
    !wf?.steps.some(c => c.status === 'stale' || c.status === 'error');
  all.addEventListener('click', () => toR('workflow_run', {}));
  return all;
}
export function stopButton(): HTMLButtonElement {
  const stop = el('button', 'an-btn') as HTMLButtonElement;
  stop.title = 'stop the running step and the steps waiting to run';
  stop.append(icon('square'));
  stop.disabled = !wf?.busy;
  stop.addEventListener('click', () => toR('workflow_cancel', {}));
  return stop;
}
export function libButton(text: boolean): HTMLButtonElement {
  const b = el('button', 'an-btn wf-libbtn' + (libOpen ? ' active' : '')) as HTMLButtonElement;
  b.title = libOpen ? 'hide the library' : 'show the library: drag steps into the wf';
  if (text) b.append(document.createTextNode('library'));
  b.append(icon(libOpen ? 'chevrons-left' : 'chevrons-right'));
  b.addEventListener('click', () => { libOpen ? closeLibrary() : openLibrary(); refresh(); });
  return b;
}
// For the tray's head (drawer.ts setTools()): the tab's layouts, then the
// modes, as the narrow tray has the modes at its top
export function layoutTools(): HTMLElement {
  const box = el('span', 'wf-head-tools');
  box.append(layoutSwitch(), modeButtons());
  createIcons({ icons, root: box });
  return box;
}
const modeNow = (): Mode => spaceOpen() ? 'full' : store.getState().workflowLayout === 'symbols' ? 'rail' : 'tab';
function setMode(m: Mode): void {
  if (m === 'full') { enterEditor(); return; }
  if (spaceOpen()) setModule(null);
  actions.setWorkflowLayout(m === 'rail' ? 'symbols' : tabLayout);
}
// The modes, the one shown marked
function modeButtons(): HTMLElement {
  const box = el('span', 'wf-layouts wf-modes-sw');
  const now = modeNow();
  for (const [m, ic, title] of MODES) {
    const b = el('button', 'an-btn' + (m === now ? ' active' : '') + (m === 'full' ? ' wf-expand' : '')) as HTMLButtonElement;
    b.dataset.wfmode = m;
    b.title = title;
    b.append(icon(ic));
    b.addEventListener('click', () => { if (m !== modeNow()) setMode(m); });
    box.append(b);
  }
  return box;
}
function layoutSwitch(): HTMLElement {
  const box = el('span', 'wf-layouts');
  const now = store.getState().workflowLayout;
  for (const [l, ic, title] of LAYOUTS) {
    const b = el('button', 'an-btn' + (l === now ? ' active' : '')) as HTMLButtonElement;
    b.dataset.layout = l;
    b.title = title;
    b.append(icon(ic));
    b.addEventListener('click', () => actions.setWorkflowLayout(l));
    box.append(b);
  }
  return box;
}

// The spine: a gap before each step and after the last, which take dragged steps
export function spine(cls: string, step: (c: Step) => HTMLElement, emptyText: string, scroll = true,
  head: HTMLElement | null = null): HTMLElement {
  const list = el('div', `wf-list ${cls}`);
  if (head) list.append(head);
  if (!wf?.steps.length) {
    const empty = gap(0, true);
    empty.classList.add('wf-empty');
    empty.textContent = emptyText;
    empty.title = 'drag steps or a template here from the library';
    list.append(empty);
  } else {
    wf.steps.forEach((c, i) => list.append(gap(i, false), step(c)));
    list.append(gap(wf.steps.length, true));
  }
  if (dragging) markGaps();
  if (cls !== 'wf-sym-list') arcs(list);
  if (reveal && scroll) {
    const id = reveal;
    reveal = null;
    requestAnimationFrame(() =>
      list.querySelector(`[data-step="${CSS.escape(id)}"]`)?.scrollIntoView({ block: 'nearest' }));
  }
  return list;
}

// The workflow editor: its module (modules.ts) on
function enterEditor(): void {
  if (spaceOpen()) { renderWorkflow(); return; }
  try { setModule('workflow'); } catch (e) { reportError(e, 'workflow editor'); }
}

export const openWorkflow = (): void => { if (!opened && isConnected()) { opened = true; sendToR('workflow_open', {}); } };

// The workflow view, for the Analysis panel: in symbols, all the panel shows
export function workflowView(h: WorkflowHelpers): HTMLElement {
  helpers = h;
  const layout = store.getState().workflowLayout;
  if (layout === 'symbols' || spaceOpen()) return symbolView();
  const root = el('div', 'wf-root' + (isReadonly() ? ' wf-ro' : ''));
  anchor = root;
  openWorkflow();
  if (wf?.ready) root.append(projectBar(), tabsBar());
  const bar = el('div', 'an-settings wf-bar');
  bar.append(el('span', 'an-region', wf?.busy ? 'running\u2026' : 'changes wait for Run'),
    runAllButton(true), stopButton(), libButton(true));
  root.append(bar);
  if (!wf?.ready) {
    root.append(el('div', 'panel-note', wf ? 'setting up the worker\u2026' : 'waiting for R\u2026'));
    return root;
  }
  root.append(nodesStrip());
  root.append(layout === 'compact'
    ? spine('wf-compact', c => lineEl(c, h), 'drag steps or a template here from the library', true, inputsLine())
    : spine('', c => stepEl(c, h), 'drag steps or a template here from the library', true, inputsEl()));
  return root;
}

// The narrow tray: the modes, run, stop, the library, then the glyphs
function symbolView(): HTMLElement {
  const root = el('div', 'wf-root wf-symbols');
  anchor = root;
  openWorkflow();
  const tools = el('div', 'wf-sym-tools');
  tools.append(modeButtons(), runAllButton(false), stopButton());
  // With the space open the library is beside it
  if (!spaceOpen()) tools.append(libButton(false));
  root.append(tools);
  if (!wf?.ready) {
    const wait = el('div', 'wf-sym-wait', '\u2026');
    wait.title = wf ? 'setting up the worker' : 'waiting for R';
    root.append(wait);
    return root;
  }
  root.append(spine('wf-sym-list', glyphEl, '', true, inputsGlyph()));
  return root;
}

// ── The library flyout ──────────────────────────────────────────────────────

function libItem(text: string, brief: string, drag: Drag, add: (() => void) | null, chips: HTMLElement[],
  addTitle = 'add at the end of the wf', none = false): HTMLElement {
  const it = el('div', 'wf-lib-item' + (none ? ' wf-none' : ''));
  it.draggable = !none;
  it.addEventListener('dragstart', e => startDrag(e, drag));
  it.addEventListener('dragend', endDrag);
  const top = el('div', 'wf-lib-top');
  top.append(el('span', 'wf-lib-label', text), ...chips);
  const plus = el('button', 'an-btn wf-lib-add') as HTMLButtonElement;
  plus.title = addTitle;
  plus.append(icon('plus'));
  plus.disabled = !add || !isConnected() || !wf?.ready;
  if (add) plus.addEventListener('click', add);
  top.append(plus);
  it.append(top, el('div', 'wf-lib-brief', brief));
  return it;
}

// A library view: a rail of its sections' glyphs on its left, the search and
// the sections, each closed or opened by its heading (store
// `libraryClosed`); a glyph of the rail opens its section and scrolls to it.
// The flyout and the workflow editor (in the controls' tray's place) each keep
// one, refilled in place, so the search box keeps its focus.
interface LibView { root: HTMLElement; search: HTMLInputElement; rail: HTMLElement; list: HTMLElement }
interface Section { id: string; title: string; ic: string; items: HTMLElement[] }
let flyView: LibView | null = null;

function libView(): LibView {
  const root = el('div', 'wf-libview');
  root.dataset.panel = 'library-flyout';   // a hook for tests
  const search = el('input', 'an-sel wf-lib-search') as HTMLInputElement;
  search.type = 'text'; search.placeholder = 'search the library'; search.spellcheck = false;
  search.value = libFilter;
  search.addEventListener('keydown', e => e.stopPropagation());
  search.addEventListener('input', () => { libFilter = search.value; renderLibrary(); });
  const main = el('div', 'wf-lib-main');
  const rail = el('div', 'wf-lib-rail');
  const list = el('div', 'wf-lib-list');
  const v = { root, search, rail, list };
  list.addEventListener('scroll', () => spy(v));
  main.append(search, list);
  root.append(rail, main);
  return v;
}

function renderLibrary(): void {
  if (flyView) fillLibrary(flyView);
  fillPage();
}

// ── Templates: a bin of their own ───────────────────────────────────────────
//
// Ready-made runs of steps, apart from the library: a control of their own in
// the workflow editor's tray (createTemplatePage()), a tab of the library
// flyout. Hovering one shows at once what it does at length: the description,
// inputs and outputs of the analysis it was ported from, and its steps.

function templateItems(): HTMLElement[] {
  if (!wf) return [];
  const n = wf.steps.length;
  const q = libFilter.trim().toLowerCase();
  return wf.templates.filter(p => !q || [p.label, p.brief, p.description ?? ''].some(x => x.toLowerCase().includes(q)))
    .map(p => {
      const names = p.steps.map(id => libStep(id)?.label ?? id).join(' \u2192 ');
      const it = libItem(p.label, p.brief, { kind: 'template', id: p.id },
        () => toR('workflow_add', { template: p.id, at: n + 1 }), [chip(`${p.steps.length} steps`, '', names)]);
      it.dataset.template = p.id;
      it.addEventListener('mouseenter', () => showAbout(it, p, names));
      it.addEventListener('mouseleave', hideAbout);
      it.addEventListener('dragstart', hideAbout);
      return it;
    });
}

let about: HTMLElement | null = null;
function showAbout(it: HTMLElement, p: Template, names: string): void {
  hideAbout();
  about = el('div', 'wf-about');
  about.append(el('div', 'wf-about-title', p.label), el('div', 'wf-about-desc', p.description || p.brief));
  const list = (title: string, xs: string[] | undefined) => {
    if (!xs?.length) return;
    const ul = el('ul', 'wf-about-list');
    for (const x of xs) ul.append(el('li', '', x));
    about!.append(el('div', 'wf-about-h', title), ul);
  };
  list('inputs', p.inputs);
  list('outputs', p.outputs);
  about.append(el('div', 'wf-about-h', 'steps'), el('div', 'wf-about-steps', names));
  document.body.append(about);
  // Beside the item: right of it where there is room, else left
  const r = it.getBoundingClientRect();
  const w = about.offsetWidth;
  const h = about.offsetHeight;
  const x = r.right + 8 + w <= window.innerWidth ? r.right + 8 : Math.max(8, r.left - 8 - w);
  const y = Math.min(Math.max(8, r.top), window.innerHeight - h - 8);
  about.style.left = `${x}px`;
  about.style.top = `${y}px`;
}
function hideAbout(): void {
  about?.remove();
  about = null;
}

let tplPage: HTMLElement | null = null;
export function createTemplatePage(body: HTMLElement): TrayHandle {
  const list = el('div', 'wf-libsec wf-libpage wf-tplpage');
  body.append(list);
  tplPage = list;
  openWorkflow();
  fillTemplates();
  return {
    destroy() { if (tplPage === list) tplPage = null; hideAbout(); list.remove(); },
    show() { fillTemplates(); },
  };
}
function fillTemplates(): void {
  const list = tplPage;
  if (!list) return;
  hideAbout();
  if (!wf) { list.replaceChildren(el('div', 'panel-note', 'waiting for R\u2026')); return; }
  const top = list.scrollTop;
  const items = templateItems();
  list.replaceChildren(...items);
  if (!items.length) list.append(el('div', 'panel-note wf-lib-none',
    libFilter.trim() ? 'nothing here matches the search' : 'none for this object'));
  createIcons({ icons, root: list });
  list.scrollTop = top;
}

const closedSections = () => store.getState().libraryClosed ?? [];
function setSection(id: string, open: boolean): void {
  const rest = closedSections().filter(x => x !== id);
  actions.setLibraryClosed(open ? rest : [...rest, id]);   // refills through the store
}
function scrollToSection(v: LibView, id: string): void {
  const sec = v.list.querySelector<HTMLElement>(`.wf-lib-sec[data-sec="${CSS.escape(id)}"]`);
  if (sec) v.list.scrollTop = sec.offsetTop;
  spy(v);
}
// The rail marks the section at the top of the list
function spy(v: LibView): void {
  let top: string | null = null;
  for (const sec of v.list.querySelectorAll<HTMLElement>('.wf-lib-sec'))
    if (sec.offsetTop <= v.list.scrollTop + 4 || !top) top = sec.dataset.sec ?? null;
  for (const b of v.rail.querySelectorAll<HTMLElement>('.wf-lib-railbtn'))
    b.classList.toggle('active', b.dataset.sec === top);
}

// The flyout's tab: the library's steps, values and views, or the templates
let flyTab: 'library' | 'templates' = 'library';
function fillLibrary(v: LibView): void {
  if (!wf) return;
  hideAbout();
  if (document.activeElement !== v.search) v.search.value = libFilter;
  for (const b of lib?.querySelectorAll<HTMLElement>('.wf-flytab') ?? [])
    b.classList.toggle('active', b.dataset.flytab === flyTab);
  v.search.placeholder = flyTab === 'templates' ? 'search the templates' : 'search the library';
  if (flyTab === 'templates') {
    const top = v.list.scrollTop;
    v.rail.replaceChildren();
    v.list.replaceChildren(...templateItems());
    createIcons({ icons, root: v.root });
    v.list.scrollTop = top;
    return;
  }
  const searching = !!libFilter.trim();
  const closed = closedSections();
  const top = v.list.scrollTop;
  v.list.replaceChildren();
  v.rail.replaceChildren();
  for (const sc of librarySections()) {
    const open = searching || !closed.includes(sc.id);
    const sec = el('div', 'wf-lib-sec' + (open ? '' : ' wf-closed'));
    sec.dataset.sec = sc.id;
    const h = el('button', 'an-cat-h wf-lib-h') as HTMLButtonElement;
    h.title = open ? `close ${sc.title}` : `open ${sc.title}`;
    const chev = icon('chevron-down');
    chev.classList.add('wf-lib-chev');
    h.append(chev, icon(sc.ic), el('span', 'wf-lib-htitle', sc.title), el('span', 'wf-lib-count', String(sc.items.length)));
    h.disabled = searching;
    h.addEventListener('click', () => setSection(sc.id, !open));
    sec.append(h, ...(open ? sc.items : []));
    v.list.append(sec);
    const r = el('button', 'wf-lib-railbtn' + (open ? '' : ' wf-closed')) as HTMLButtonElement;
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

// The library's sections, with what the search matches: templates, values, a
// section per kind of step, operations
function librarySections(keepEmpty = false): Section[] {
  if (!wf) return [];
  const n = wf.steps.length;
  const q = libFilter.trim().toLowerCase();
  const match = (...s: string[]) => !q || s.some(x => x.toLowerCase().includes(q));
  const out: Section[] = [];
  const values: HTMLElement[] = [];
  if (match('value', 'node', 'variable')) {
    const it = libItem('Value', 'A named value several steps take through wires, such as the PCs ' +
      'for UMAP and the network. Drop it in the workflow editor and wire it to their parameters.',
      { kind: 'node' }, () => toR('workflow_node_add', { name: nextNodeName() }), [],
      'add a value node');
    it.dataset.node = 'value';
    values.push(it);
  }
  if (match('groups', 'labels', 'cell types', 'merge', 'node')) {
    const it = libItem('Groups', 'Puts the groups of a result, such as the clusters of Markers ' +
      '(each shown with its first genes), into named outputs: one each, several merged into one, ' +
      'or some left out. Wire a result into its left port and its output into Cell types, which ' +
      'writes the output names as a column.',
      { kind: 'node', type: 'groups' },
      () => toR('workflow_node_add', { name: nextNodeName('groups'), type: 'groups' }), [],
      'add a groups node');
    it.dataset.node = 'groups';
    values.push(it);
  }
  out.push({ id: 'values', title: 'values', ic: 'variable', items: values });
  const VIEW_BRIEF: Record<ViewKind, string> = {
    table: 'Any result, row by row, to filter and sort.',
    bar: 'A label or ordered column against a number: variance per component, top genes.',
    scatter: 'Two numbers per row, coloured by a third column: a volcano of fold change and significance.',
    heatmap: 'Two categories against a number: enrichment by pair, composition by niche.',
  };
  const views = VIEW_KINDS.filter(k => match(k, VIEW_BRIEF[k], 'view', 'chart', 'plot')).map(k => {
    const it = libItem(k[0].toUpperCase() + k.slice(1), `${VIEW_BRIEF[k]} Drop it on a step's result ` +
      'in the workflow editor; a click on a gene colours the cells by it.', { kind: 'view', view: k }, null,
      [], "drop it on a step's result in the workflow editor");
    it.dataset.view = k;
    return it;
  });
  out.push({ id: 'views', title: 'views', ic: 'chart-column', items: views });
  for (const [g, title] of KINDS) {
    const steps = wf.library.filter(c => c.kind === g && match(c.label, c.brief, c.fun));
    out.push({ id: g, title, ic: KIND_ICON[g] ?? 'square', items: steps.map(c => {
      const chips = [
        ...(c.object ? [] : [chip('result', 'wf-chip-result', 'a result step: passes the object on unchanged', 'corner-down-right')]),
        ...(c.changes_cells ? [chip('cells', 'wf-chip-cells', 'can drop cells')] : []),
      ];
      const none = Array.isArray(c.methods) && !c.methods.length;
      const brief = c.methods?.length ? `${c.brief} Methods: ${c.methods.join(', ')}.` : c.brief;
      const it = libItem(c.label, brief, { kind: 'step', step: c.id },
        none ? null : () => toR('workflow_add', { step: c.id, at: n + 1 }), chips,
        'add at the end of the wf', none);
      it.dataset.step = c.id;
      it.title = none ? 'no method of this step works on this object\'s expression'
        : c.requires.length ? `needs ${c.requires.map(r => kindLabel(r.kind) +
        (r.name ? ` '${r.name}'` : '')).join(', ')} above it` : '';
      return it;
    }) });
  }
  // Steps go into a step that takes them: "+" adds to the last such step
  const ops = (wf.ops ?? []).filter(s => match(s.label, s.brief, s.ctor));
  out.push({ id: 'operations', title: 'operations', ic: 'list-ordered', items: ops.map(s => {
    const host = [...wf!.steps].reverse().find(c =>
      (c.params.find(p => p.type === 'operations') as { accepts?: string[] } | undefined)?.accepts?.includes(s.id));
    const none = Array.isArray(s.methods) && !s.methods.length;
    const brief = s.methods?.length ? `${s.brief} Methods: ${s.methods.join(', ')}.` : s.brief;
    const it = libItem(s.label, brief, { kind: 'op', op: s.id },
      host && !none ? () => toR('workflow_op_add', { id: host.id, op: s.id }) : null,
      [chip('operation', 'wf-chip-op', `Giotto::${s.ctor}: goes inside a Process expression step`)],
      host ? `add to the operations of ${host.label} (${host.id})` : 'add a Process expression step first',
      none);
    it.dataset.op = s.id;
    if (none) it.title = 'no method of this operation works on this object\'s expression';
    return it;
  }) });
  return keepEmpty ? out : out.filter(sc => sc.items.length);
}

// The library in the tray while the workflow editor is shown: one page, a
// header per section, the tray's rail listing the headers (tray.ts anchors)
// and marking the one at the top. Refilled in place as the workflow or the
// search changes.
// (A function: tray.ts, which imports this module as it imports tray.ts, asks
// for them when it builds its rail)
export function libAnchors(): { id: string; title: string; icon: string }[] {
  return [
    { id: 'values', title: 'values', icon: 'variable' },
    { id: 'views', title: 'views', icon: 'chart-column' },
    ...KINDS.map(([k, t]) => ({ id: k, title: t, icon: KIND_ICON[k] ?? 'square' })),
    { id: 'operations', title: 'operations', icon: 'list-ordered' },
  ];
}
let libPage: { list: HTMLElement; ctx: TrayCtx } | null = null;
export function createLibPage(body: HTMLElement, ctx: TrayCtx): TrayHandle {
  const list = el('div', 'wf-libsec wf-libpage');
  body.append(list);
  const page = { list, ctx };
  libPage = page;
  list.addEventListener('scroll', () => pageSpy(page));
  openWorkflow();
  fillPage();
  return {
    destroy() { if (libPage === page) libPage = null; list.remove(); },
    show() { fillPage(); },
    scrollTo(id) {
      const m = list.querySelector<HTMLElement>(`.wf-lib-mark[data-sec="${CSS.escape(id)}"]`);
      if (m) list.scrollTop = m.offsetTop;
      pageSpy(page);
    },
  };
}
function fillPage(): void {
  fillTemplates();
  const p = libPage;
  if (!p) return;
  if (!wf) { p.list.replaceChildren(el('div', 'panel-note', 'waiting for R\u2026')); return; }
  const top = p.list.scrollTop;
  p.list.replaceChildren();
  const secs = librarySections(true);
  for (const sc of secs) {
    const h = el('div', 'an-cat-h wf-lib-h wf-lib-anchor');
    h.dataset.sec = sc.id;
    h.append(icon(sc.ic), el('span', 'wf-lib-htitle', sc.title), el('span', 'wf-lib-count', String(sc.items.length)));
    // Where the header is when not stuck: a stuck header's offsetTop is where
    // it sticks, so jumps and the rail's mark go by this instead
    const mark = el('div', 'wf-lib-mark');
    mark.dataset.sec = sc.id;
    p.list.append(mark, h, ...sc.items);
    if (!sc.items.length) p.list.append(el('div', 'panel-note wf-lib-none',
      libFilter.trim() ? 'nothing here matches the search' : 'none for this object'));
  }
  createIcons({ icons, root: p.list });
  p.list.scrollTop = top;
  pageSpy(p);
}
// The header at the top of the page, marked on the rail
function pageSpy(p: { list: HTMLElement; ctx: TrayCtx }): void {
  let top: string | null = null;
  for (const m of p.list.querySelectorAll<HTMLElement>('.wf-lib-mark'))
    if (m.offsetTop <= p.list.scrollTop + 4 || !top) top = m.dataset.sec ?? null;
  p.ctx.setAnchor(top);
}

// The search over the library, in the workflow editor's bar
export function libSearch(): HTMLInputElement {
  const search = el('input', 'an-sel wf-lib-search wf-space-search') as HTMLInputElement;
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
  lib = el('div', 'flyout wf-lib');
  const head = el('div', 'flyout-head');
  const x = el('button', 'flyout-close', '×') as HTMLButtonElement;
  x.title = 'close';
  x.addEventListener('click', () => { closeLibrary(); refresh(); });
  const tabs = el('span', 'wf-flytabs');
  for (const t of ['library', 'templates'] as const) {
    const b = el('button', 'an-btn wf-flytab', t) as HTMLButtonElement;
    b.dataset.flytab = t;
    b.addEventListener('click', () => { flyTab = t; if (flyView) fillLibrary(flyView); });
    tabs.append(b);
  }
  head.append(tabs, x);
  const body = el('div', 'flyout-body');
  flyView = libView();
  body.append(flyView.root);
  lib.append(head, body);
  document.body.append(lib);
  placeLibrary();
  fillLibrary(flyView);
}

export function closeLibrary(): void {
  hideAbout();
  if (!libOpen) return;
  libOpen = false;
  lib?.remove();
  lib = null;
  flyView = null;
}

// For tests and the browser console
export const libraryUi = { openLibrary, closeLibrary, get libOpen() { return libOpen; } };
