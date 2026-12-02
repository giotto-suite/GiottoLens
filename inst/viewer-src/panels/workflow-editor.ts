// The workflow editor (experimental): the workflow of steps at full size, to
// pan and zoom, with its value nodes and wires. A dock view (dock.ts TYPES,
// `workflow`) shown by the workflow module (modules.ts, adr/0031): the data
// area shows it alone and the tray offers the library, one page whose headers
// the tray's rail lists (workflow.ts createLibPage()), so the tray's rail,
// width and fold work as for any module. The Analysis tray shows the glyphs as its outline;
// a glyph brings its step into view here. The spine is one node, moved by its
// head. Steps dragged in drop in its gaps, or beside them into the nearest gap
// within SNAP. The camera and the spine's place are saved with the config
// (store `workflowSpace`); R never sees them.
//
// Value nodes float beside the spine; wires run from a node's output port to
// the ports of parameter rows (workflow.ts), or to a step's header while its
// settings are closed, drawn as curves on an SVG under the steps in world px.
// A wire is lit while the step takes the node's value and faded when the step
// overrides it ("hide overridden" leaves those out). Dragging from a node's
// port wires it (the ports that take its type light up); dragging a wire's end
// off a port moves it to another or, dropped elsewhere, removes it; clicking
// the port of an overridden wire uses it again.
//
// View nodes draw a step's results: a step shows a port per result on its
// right edge (hollow until a view is wired to it), wired to the view nodes
// drawing it, right of the spine beside their step unless moved. A view kind
// of the library dropped on the space is a view wired to nothing; dropped on a
// step, or near a result's port it fits, a view of that result. Dragging from
// a result's port to a view wires it in, onto the space adds a view there;
// dragging from a view's port to a result wires it, off its port unwires it.
// While a view or a wire is dragged the ports it fits are lit, the others dim,
// and a drop goes to the nearest within PORT_SNAP (or the step or view under
// the pointer), shown by a glow on the port and its node. A
// view shows its result once the step has run, as a table or
// a chart (views.ts) of the kinds the table fits, with a menu per channel; a
// click on a gene (a row, a point, a bar) colours the cells by that gene as
// the step read it. Charts are kept while their kind, columns and rows stay.
//
// Steps dragged off the spine and dropped away from its gaps are detached
// (workflow.ts): each drop makes a group beside it, moved by its head, whose
// steps keep their settings and wires but do not run. A step of the library
// dropped there starts a group. A marquee on the background selects the steps
// and nodes it touches (the select tool, or Shift with the pan tool); on step
// headers Shift-click selects the run from the last one clicked, Cmd/Ctrl-click
// adds or takes out one, as on node and group heads. A drag of one selected
// step takes the selected steps, a drag of a selected node or group the
// selected nodes and groups. Copy, cut and paste go through R ($copy(),
// $paste()), which pastes the steps as a new group at the pointer and the
// nodes beside it under new names; Delete removes the selection. They are
// taken from the clipboard events as well as the keys: in an IDE's viewer pane
// (Electron) the menu's shortcuts take Cmd+C, X and V before the page sees them.
import { createIcons, icons } from 'lucide';
import { store, actions } from '../core/store.ts';
import type { WorkflowSpace } from '../core/store.ts';
// @ts-ignore: plain JS module
import { sendToR, isConnected } from '../core/comms.js';
import { editName } from '../ui/rename.ts';
import type { PanelCtx, PanelHandle } from './dock.ts';
import {
  workflowModel, workflowHelpers, workflowDragging, dragKind, draggedNodeType, stepEl, spine, inputsEl, runAllButton,
  stopButton, gapProblem, dropAt, takeDrag, nextNodeName, closeLibrary, openWorkflow, libSearch, refreshTray,
  anyStep, draggedView, viewFits,
} from './workflow.ts';
import type { ValueNode, Wire, LooseGroup, View } from './workflow.ts';
import { CHANNELS, KINDS, KIND_ICON, KIND_LABEL, autoColumns, chartRows, choices, fitKinds, viewSpec } from './views.ts';
import type { Kind, ViewTable } from './views.ts';
import { chartAxis, token } from '../ui/theme.ts';

const K_MIN = 0.25;
const K_MAX = 2;
const TOP = 56;          // px above the spine when fitted: the bar
const GRID = 20;         // px between the background's dots at zoom 1
const SNAP = 80;         // px on screen: a drop this near a gap goes there

let host: HTMLElement | null = null;      // the space
let world: HTMLElement | null = null;
let node: HTMLElement | null = null;      // the spine
let zoomLabel: HTMLElement | null = null;
let cam: WorkflowSpace = { x: 0, y: 0, k: 1, spine: [0, 0] };
let saveTimer = 0;
let pendingFocus: string | null = null;
let pendingNode: string | null = null;
let fitWanted = false;                    // fit once it has a size: no camera saved
let sized: ResizeObserver | null = null;
let svg: SVGSVGElement | null = null;
let resize: ResizeObserver | null = null;
const SVG_NS = 'http://www.w3.org/2000/svg';
const NODE_GAP = 100;    // px between value nodes placed for the first time
const GROUP_GAP = 60;    // px right of the spine, and between groups, placed for the first time

// Selected: `s:<step id>`, `n:<node name>`
const selected = new Set<string>();
let selLabel: HTMLElement | null = null;
let pointer: [number, number] | null = null;   // the pointer over the space, in client px
// What the last copy here took, as laid out: where its steps' top left and
// each node were from the top left of it all, in world px
let clipLayout: { steps: [number, number]; nodes: Record<string, [number, number]> } | null = null;
let pendingPaste: { group: string; nodes: string[] } | null = null;
let anchorStep: string | null = null;     // where a Shift-click's run starts
let keyAt = 0;                            // when a key copied, cut or pasted: its clipboard event is not again
const fresh = new Set<string>();          // groups placed here that R has not sent yet
// A view dropped that R has not sent yet: where it fell, and the views there were then
let pendingView: { step: string | null; result: string | null; at: [number, number]; known: Set<string> } | null = null;
const PORT_SNAP = 56;     // px on screen: a view or wire dropped this near a port it fits goes to it
const picked = new Map<string, string>();  // by view: the gene the cells were coloured by
// By view: its chart, kept while what it draws stays the same
const charts = new Map<string, { key: string; el: HTMLElement; view: { finalize(): void } | null }>();
const loadEmbed = () => import('vega-embed').then(m => m.default);

const el = (tag: string, className = '', text = '') =>
  Object.assign(document.createElement(tag), { className, textContent: text });
const icon = (name: string) => { const i = el('i'); i.setAttribute('data-lucide', name); return i; };
const clampK = (k: number) => Math.min(K_MAX, Math.max(K_MIN, k));
const typing = (t: Element | null) => !!t?.matches('input:not([type=checkbox]):not([type=range]), textarea');

// Whether the workflow editor is shown
export const spaceOpen = (): boolean => !!host;

// The dock view; the workflow module adds it and removes it on leaving
export function createWorkflowPanel(body: HTMLElement, ctx: PanelCtx): PanelHandle {
  closeLibrary();   // the library is the tray's while the editor is shown
  host = el('div', 'wf-space');
  world = el('div', 'wf-space-world');
  host.append(world, el('div', 'wf-space-bar'));
  body.append(host);
  ctx.setTitle('workflow editor');
  bindPan(host);
  bindWheel(host);
  bindDrop(host);
  host.addEventListener('pointerdown', onPortDown);
  host.addEventListener('click', onSelectClick, true);
  host.addEventListener('pointermove', e => { pointer = [e.clientX, e.clientY]; });
  // Before the page's own keys (ui/input.js: Delete removes an annotation)
  window.addEventListener('keydown', onKey, true);
  window.addEventListener('keyup', onKeyUp, true);
  window.addEventListener('blur', letSpaceGo);
  for (const t of ['copy', 'cut', 'paste']) document.addEventListener(t, onClipboard as EventListener);
  document.addEventListener('dragend', unmark);
  const saved = store.getState().workflowSpace;
  cam = saved ? { ...saved, spine: [...saved.spine], nodes: { ...saved.nodes }, groups: { ...saved.groups },
    views: { ...saved.views }, viewsClosed: [...saved.viewsClosed ?? []], groupsOpen: [...saved.groupsOpen ?? []] }
    : { x: 0, y: 0, k: 1, spine: [0, 0], nodes: {}, groups: {}, views: {} };
  host.classList.toggle('wf-hide-over', !!cam.hide);
  host.classList.toggle('wf-tool-select', cam.tool === 'select');
  // Fitted once laid out, when no camera was saved
  fitWanted = !saved;
  sized = new ResizeObserver(() => { if (fitWanted && host?.clientWidth) { fitWanted = false; fit(); } });
  sized.observe(host);
  openWorkflow();
  renderWorkflow();
  refreshTray();
  return {
    destroy() {
      save(true);
      window.removeEventListener('keydown', onKey, true);
      window.removeEventListener('keyup', onKeyUp, true);
      window.removeEventListener('blur', letSpaceGo);
      spaceHeld = false;
      for (const t of ['copy', 'cut', 'paste']) document.removeEventListener(t, onClipboard as EventListener);
      document.removeEventListener('dragend', unmark);
      lit = null;
      host?.remove();
      for (const c of charts.values()) c.view?.finalize();
      charts.clear();
      resize?.disconnect();
      sized?.disconnect();
      host = world = node = zoomLabel = svg = resize = sized = selLabel = null;
      refreshTray();
    },
    show: renderWorkflow,
  };
}

// Drawn again from the workflow R sent last
export function renderWorkflow(): void {
  const h = workflowHelpers();
  if (h) renderSpace(h);
}

// Bring a step into view: centred, its top below the bar (once drawn)
export function focusStep(id: string): void {
  pendingFocus = id;
}
// Bring a value node into view (once drawn)
export function focusNode(name: string): void {
  pendingNode = name;
}

function renderSpace(h: NonNullable<ReturnType<typeof workflowHelpers>>): void {
  // A redraw during a drag would drop what is dragged; workflow.ts redraws when
  // it ends. Keep the box being typed in.
  if (!host || !world || workflowDragging()) return;
  if (typing(document.activeElement) && host.contains(document.activeElement)) return;
  const ch = workflowModel();
  renderBar();
  node = el('div', 'wf-spine-node');
  const hd = el('div', 'wf-node-hd');
  hd.title = 'drag to move the workflow';
  hd.append(icon('grip-vertical'), el('span', 'wf-node-title', 'workflow'),
    el('span', 'wf-node-count', ch?.ready ? `${ch.steps.length} steps` : ''));
  bindNodeDrag(hd);
  node.append(hd);
  if (!ch?.ready) node.append(el('div', 'panel-note', ch ? 'setting up the worker…' : 'waiting for R…'));
  else node.append(spine('wf-space-list', c => stepEl(c, h),
    'drag steps or a template here from the library in the tray', false, inputsEl()));
  svg = document.createElementNS(SVG_NS, 'svg');
  svg.classList.add('wf-wires');
  const nodes = (ch?.ready ? ch.nodes ?? [] : []).map((n, i) => valueNodeEl(n, i));
  const loose = ch?.ready ? ch.loose ?? [] : [];
  const groups = loose.map(g => groupEl(g, h));
  const views = (ch?.ready ? ch.views ?? [] : []).map(v => viewNodeEl(v, h));
  for (const [id, c] of charts) if (!(ch?.views ?? []).some(v => v.id === id)) { c.view?.finalize(); charts.delete(id); }
  world.replaceChildren(svg, node, ...nodes, ...views, ...groups);
  createIcons({ icons, root: host });
  place();
  if (ch?.ready) {
    placeGroups(groups);
    placeViews(views);
    keepSelected(loose);
  }
  // Wires follow steps opened and closed
  resize?.disconnect();
  resize = new ResizeObserver(() => drawWires());
  resize.observe(node);
  drawWires();
  if (pendingNode) {
    const nb = world.querySelector<HTMLElement>(`.wf-vnode[data-node="${CSS.escape(pendingNode)}"]`);
    pendingNode = null;
    if (nb) {
      const r = host.getBoundingClientRect();
      const b = nb.getBoundingClientRect();
      cam.x += r.width / 2 - (b.left - r.left + b.width / 2);
      cam.y += r.height / 2 - (b.top - r.top + b.height / 2);
      place();
      save();
      nb.classList.add('wf-focus');
    }
  }
  if (pendingFocus) {
    const step = world.querySelector<HTMLElement>(`.wf-space-world .wf-step[data-step="${CSS.escape(pendingFocus)}"]`);
    pendingFocus = null;
    if (step) {
      const r = host.getBoundingClientRect();
      const c = step.getBoundingClientRect();
      cam.x += r.width / 2 - (c.left - r.left + c.width / 2);
      cam.y += TOP + 8 - (c.top - r.top);
      place();
      save();
      step.classList.add('wf-focus');
    }
  }
}

function renderBar(): void {
  const bar = host!.querySelector<HTMLElement>('.wf-space-bar')!;
  const btn = (ic: string, title: string, on: () => void, cls = '') => {
    const b = el('button', `an-btn ${cls}`) as HTMLButtonElement;
    b.title = title;
    b.append(icon(ic));
    b.addEventListener('click', on);
    return b;
  };
  zoomLabel = el('span', 'wf-space-zoom');
  selLabel = el('span', 'wf-space-sel');
  selLabel.title = 'drag a box, or Shift-click a run of step headers (Cmd/Ctrl-click one), to select; drag one to move them all.\n' +
    'Cmd/Ctrl+C copy, Cmd/Ctrl+X cut, Cmd/Ctrl+V paste at the pointer, Delete remove, Escape clear';
  const tool = (t: 'pan' | 'select', ic: string, title: string) => {
    const b = btn(ic, title, () => {
      cam.tool = t;
      host?.classList.toggle('wf-tool-select', t === 'select');
      save();
      renderBar();
      createIcons({ icons, root: host! });
    }, 'wf-space-tool' + ((cam.tool ?? 'pan') === t ? ' active' : ''));
    b.dataset.tool = t;
    return b;
  };
  const tools = el('span', 'wf-space-tools');
  tools.append(tool('pan', 'hand', 'pan: drag the background to move around (Shift-drag selects)'),
    tool('select', 'square-dashed-mouse-pointer', 'select: drag a box over steps and values to select them'));
  bar.replaceChildren(
    el('span', 'wf-space-title', 'workflow editor'), runAllButton(true), stopButton(), libSearch(),
    tools, selLabel, el('span', 'wf-space-fill'),
    btn('minus', 'zoom out', () => zoomBy(1 / 1.25)), zoomLabel, btn('plus', 'zoom in', () => zoomBy(1.25)),
    btn('scan', 'fit the workflow in view', fit, 'wf-space-fit'),
    btn(cam.hide ? 'eye-off' : 'eye', cam.hide ? 'show overridden wires' : 'hide overridden wires', () => {
      cam.hide = !cam.hide;
      host?.classList.toggle('wf-hide-over', cam.hide);
      save();
      renderBar();
      createIcons({ icons, root: host! });
    }, 'wf-space-hide' + (cam.hide ? ' active' : '')));
}

function place(): void {
  if (!host || !world) return;
  world.style.transform = `translate(${cam.x}px, ${cam.y}px) scale(${cam.k})`;
  if (node) { node.style.left = `${cam.spine[0]}px`; node.style.top = `${cam.spine[1]}px`; }
  host.style.backgroundSize = `${GRID * cam.k}px ${GRID * cam.k}px`;
  host.style.backgroundPosition = `${cam.x}px ${cam.y}px`;
  if (zoomLabel) zoomLabel.textContent = `${Math.round(cam.k * 100)}%`;
}

// Saved a moment after the last move, and at once on closing
function save(now = false): void {
  clearTimeout(saveTimer);
  const put = () => actions.setWorkflowSpace({ ...cam, spine: [...cam.spine], nodes: { ...cam.nodes },
    groups: { ...cam.groups }, views: { ...cam.views }, viewsClosed: [...cam.viewsClosed ?? []],
    groupsOpen: [...cam.groupsOpen ?? []] });
  if (now) put(); else saveTimer = window.setTimeout(put, 400);
}

function zoomAt(px: number, py: number, f: number): void {
  const k = clampK(cam.k * f);
  cam.x = px - (px - cam.x) * k / cam.k;
  cam.y = py - (py - cam.y) * k / cam.k;
  cam.k = k;
  place();
  save();
}
function zoomBy(f: number): void {
  const r = host!.getBoundingClientRect();
  zoomAt(r.width / 2, r.height / 2, f);
}

// The workflow, its value nodes and detached groups centred, their top below
// the bar, at most full size
function fit(): void {
  if (!host || !node || !world) return;
  const r = host.getBoundingClientRect();
  const boxes = [node, ...world.querySelectorAll<HTMLElement>('.wf-vnode, .wf-view, .wf-loose')];
  const x0 = Math.min(...boxes.map(b => b.offsetLeft));
  const y0 = Math.min(...boxes.map(b => b.offsetTop));
  const w = Math.max(...boxes.map(b => b.offsetLeft + b.offsetWidth)) - x0;
  const h = Math.max(...boxes.map(b => b.offsetTop + b.offsetHeight)) - y0;
  const k = clampK(Math.min(1, (r.width - 80) / w, (r.height - TOP - 24) / h));
  cam.k = k;
  cam.x = (r.width - w * k) / 2 - x0 * k;
  cam.y = TOP - y0 * k;
  place();
  save();
}

// The background pans (the middle button anywhere); with the select tool, or
// Shift, a drag on it is a marquee, and a click on it clears the selection.
// While Space is held a drag anywhere pans, over steps and nodes too,
// whatever the tool
let spaceHeld = false;
function bindPan(h: HTMLElement): void {
  h.addEventListener('pointerdown', e => {
    if (!spaceHeld || e.button !== 0) return;
    e.preventDefault();
    e.stopPropagation();
    pan(h, e);
  }, true);
  h.addEventListener('pointerdown', e => {
    const t = e.target as HTMLElement;
    if (!(e.button === 1 || (e.button === 0 && (t === host || t === world)))) return;
    e.preventDefault();
    if (e.button === 0 && (cam.tool === 'select' || e.shiftKey)) { marquee(e); return; }
    pan(h, e);
  });
}
function holdSpace(on: boolean): void {
  if (spaceHeld === on) return;
  spaceHeld = on;
  host?.classList.toggle('wf-space-held', on);
}
function pan(h: HTMLElement, e: PointerEvent): void {
  h.setPointerCapture(e.pointerId);
  h.classList.add('wf-panning');
  const x0 = e.clientX - cam.x;
  const y0 = e.clientY - cam.y;
  let moved = false;
  const move = (m: PointerEvent) => {
    moved ||= Math.hypot(m.clientX - e.clientX, m.clientY - e.clientY) > 3;
    cam.x = m.clientX - x0; cam.y = m.clientY - y0; place();
  };
  const up = () => {
    if (!moved && e.button === 0 && !e.shiftKey && !spaceHeld) setSelection([]);
    h.classList.remove('wf-panning');
    h.removeEventListener('pointermove', move);
    h.removeEventListener('pointerup', up);
    h.removeEventListener('pointercancel', up);
    save();
  };
  h.addEventListener('pointermove', move);
  h.addEventListener('pointerup', up);
  h.addEventListener('pointercancel', up);
}

// The wheel pans, with Ctrl or Cmd (a trackpad's pinch) it zooms at the
// pointer; a step's own scrolling box keeps the wheel
function bindWheel(h: HTMLElement): void {
  h.addEventListener('wheel', e => {
    const zoom = e.ctrlKey || e.metaKey;
    if (!zoom && scrolls(e.target as HTMLElement, e.deltaX, e.deltaY)) return;
    e.preventDefault();
    if (zoom) {
      const r = h.getBoundingClientRect();
      zoomAt(e.clientX - r.left, e.clientY - r.top, Math.exp(-e.deltaY * 0.01));
    } else {
      cam.x -= e.deltaX;
      cam.y -= e.deltaY;
      place();
      save();
    }
  }, { passive: false });
}
function scrolls(t: HTMLElement | null, dx: number, dy: number): boolean {
  for (let n = t; n && n !== world && n !== host; n = n.parentElement) {
    const s = getComputedStyle(n);
    if (dy && /auto|scroll/.test(s.overflowY) && n.scrollHeight > n.clientHeight) return true;
    if (dx && /auto|scroll/.test(s.overflowX) && n.scrollWidth > n.clientWidth) return true;
  }
  return false;
}

// The spine's head moves it
// The spine moves by its head, with the selected nodes, views and groups when
// it is selected (its Inputs head in a marquee, or a Cmd/Ctrl-click on either)
function bindNodeDrag(hd: HTMLElement): void {
  bindFloatMove(hd, SPINE);
}

// A step dragged over the space, not over a gap: the nearest gap within SNAP.
// Away from the spine, steps and templates dropped are detached
function bindDrop(h: HTMLElement): void {
  let target: HTMLElement | null = null;
  let apart = false;
  const clear = () => { target?.classList.remove('wf-over', 'wf-port-hover'); target = null; };
  const setApart = (on: boolean) => { apart = on; host?.classList.toggle('wf-drop-apart', on); };
  h.addEventListener('dragover', e => {
    // Not e.defaultPrevented: dockview marks every drag over a panel
    // droppable (in the capture phase), so whether a gap took it is told by
    // where the pointer is
    if (!workflowDragging()) return;
    if (dragKind() === 'node') {
      if (!(e.target as HTMLElement).closest?.('.wf-gap')) e.preventDefault();
      return;
    }
    // A view kind: onto a result it fits, else on the space
    const kind = draggedView();
    if (kind) {
      e.preventDefault();
      light(snapPort(markResults(kind), e.clientX, e.clientY, '.wf-step'));
      return;
    }
    // Over a gap, the gap decides; far from every gap, away from the spine
    if ((e.target as HTMLElement).closest?.('.wf-gap')) { clear(); setApart(false); return; }
    let best: HTMLElement | null = null;
    let bd = SNAP;
    for (const g of world?.querySelectorAll<HTMLElement>('.wf-space-list .wf-gap') ?? []) {
      if (gapProblem(Number(g.dataset.at))) continue;
      const r = g.getBoundingClientRect();
      const d = Math.hypot(Math.max(r.left - e.clientX, 0, e.clientX - r.right),
        Math.max(r.top - e.clientY, 0, e.clientY - r.bottom));
      if (d < bd) { bd = d; best = g; }
    }
    if (best !== target) clear();
    if (best) {
      target = best;
      setApart(false);
      e.preventDefault();
      best.classList.add('wf-over');
      return;
    }
    setApart(['step', 'template', 'move'].includes(dragKind() ?? '') && !node?.contains(e.target as Node));
    if (apart) e.preventDefault();
  });
  h.addEventListener('dragleave', e => { if (e.target === host) { clear(); setApart(false); unmark(); } });
  h.addEventListener('drop', e => {
    const kind = draggedView();
    if (kind) {
      e.preventDefault();
      const p = snapPort(markResults(kind), e.clientX, e.clientY, '.wf-step');
      unmark();
      if (p) sendToR('workflow_view_add', { id: p.dataset.step, result: p.dataset.result, view: kind });
      else {
        pendingView = { step: null, result: null, at: toWorld(e.clientX, e.clientY - 10),
          known: new Set((workflowModel()?.views ?? []).map(v => v.id)) };
        sendToR('workflow_view_add', { view: kind });
      }
      return;
    }
    if (dragKind() === 'node') {
      e.preventDefault();
      const type = draggedNodeType();
      const name = nextNodeName(type ?? 'value');
      cam.nodes = { ...cam.nodes, [name]: toWorld(e.clientX, e.clientY) };
      save(true);
      sendToR('workflow_node_add', type ? { name, type } : { name });
      return;
    }
    if (target) {
      e.preventDefault();
      const at = Number(target.dataset.at);
      clear();
      dropAt(at);
      return;
    }
    if (!apart) return;
    e.preventDefault();
    setApart(false);
    dropApart(e.clientX, e.clientY);
  });
}

// Steps dropped away from the spine: a new group where they fell, or, all of
// one group's steps, that group moved there
function dropApart(cx: number, cy: number): void {
  const d = takeDrag();
  if (!d || !isConnected()) return;
  const [x, y] = toWorld(cx, cy);
  const at: [number, number] = [x - 16, y - 12];
  if (d.kind === 'move') {
    const whole = (workflowModel()?.loose ?? []).find(g =>
      g.steps.length === d.ids.length && g.steps.every(c => d.ids.includes(c.id)));
    if (whole) {
      cam.groups = { ...cam.groups, [whole.group]: at };
      save(true);
      renderWorkflow();
      return;
    }
  }
  const group = nextGroup();
  cam.groups = { ...cam.groups, [group]: at };
  fresh.add(group);
  save(true);
  if (d.kind === 'step') sendToR('workflow_add', { step: d.step, group });
  else if (d.kind === 'template') sendToR('workflow_add', { template: d.id, group });
  else if (d.kind === 'move') sendToR('workflow_detach', { ids: d.ids, group });
}

// A name for a new group: group_1, group_2, ...
function nextGroup(): string {
  const taken = new Set([...(workflowModel()?.loose ?? []).map(g => g.group), ...fresh]);
  let i = 1;
  while (taken.has(`group_${i}`)) i++;
  return `group_${i}`;
}


// ── Detached groups ─────────────────────────────────────────────────────────

function groupEl(g: LooseGroup, h: NonNullable<ReturnType<typeof workflowHelpers>>): HTMLElement {
  const box = el('div', 'wf-loose');
  box.dataset.group = g.group;
  const hd = el('div', 'wf-node-hd wf-loose-hd');
  hd.title = 'detached: these steps do not run. Drag here to move them; drag a step into a gap ' +
    'of the workflow to attach it; shift-click to select them all';
  hd.append(icon('grip-vertical'), el('span', 'wf-node-title', 'detached'),
    el('span', 'wf-node-count', g.steps.length === 1 ? '1 step' : `${g.steps.length} steps`));
  bindFloatMove(hd, `g:${g.group}`);
  const list = el('div', 'wf-loose-list');
  for (const c of g.steps) list.append(stepEl(c, h));
  box.append(hd, list);
  return box;
}

// Groups where they were put, the others right of the spine, one under
// another; positions of groups gone are dropped
function placeGroups(groups: HTMLElement[]): void {
  const have = new Set(groups.map(b => b.dataset.group!));
  for (const g of have) fresh.delete(g);
  for (const g of Object.keys(cam.groups ?? {})) if (!have.has(g) && !fresh.has(g)) delete cam.groups![g];
  let y = cam.spine[1] + 40;
  const x = cam.spine[0] + (node?.offsetWidth ?? 400) + GROUP_GAP;
  for (const b of groups) {
    const p = cam.groups?.[b.dataset.group!];
    b.style.left = `${p ? p[0] : x}px`;
    b.style.top = `${p ? p[1] : y}px`;
    if (!p) y += b.offsetHeight + GROUP_GAP / 2;
  }
}


// ── Selection, copy and paste ───────────────────────────────────────────────

// A box dragged from `e`: the steps and nodes it touches are selected, added to
// the selection with Shift
function marquee(e: PointerEvent): void {
  if (!host) return;
  const r = host.getBoundingClientRect();
  const box = el('div', 'wf-marquee');
  host.append(box);
  const base = e.shiftKey ? [...selected] : [];
  const x0 = e.clientX;
  const y0 = e.clientY;
  let moved = false;
  const hits = (m: PointerEvent): string[] => {
    const [l, rt] = [Math.min(x0, m.clientX), Math.max(x0, m.clientX)];
    const [t, b] = [Math.min(y0, m.clientY), Math.max(y0, m.clientY)];
    const on = (q: Element) => {
      const c = q.getBoundingClientRect();
      return c.width > 0 && c.left < rt && c.right > l && c.top < b && c.bottom > t;
    };
    return [
      ...[...world!.querySelectorAll<HTMLElement>('.wf-step[data-step]')].filter(on).map(q => `s:${q.dataset.step}`),
      ...[...world!.querySelectorAll<HTMLElement>('.wf-vnode[data-node]')].filter(on).map(q => `n:${q.dataset.node}`),
      ...[...world!.querySelectorAll<HTMLElement>('.wf-view[data-view]')].filter(on).map(q => `v:${q.dataset.view}`),
      ...[...world!.querySelectorAll<HTMLElement>('.wf-spine-node .wf-inputs')].filter(on).map(() => SPINE),
    ];
  };
  const move = (m: PointerEvent) => {
    moved ||= Math.hypot(m.clientX - x0, m.clientY - y0) > 3;
    if (!moved) return;
    Object.assign(box.style, {
      left: `${Math.min(x0, m.clientX) - r.left}px`, top: `${Math.min(y0, m.clientY) - r.top}px`,
      width: `${Math.abs(m.clientX - x0)}px`, height: `${Math.abs(m.clientY - y0)}px`,
    });
    setSelection([...base, ...hits(m)]);
  };
  const up = (m: PointerEvent) => {
    window.removeEventListener('pointermove', move);
    window.removeEventListener('pointerup', up);
    window.removeEventListener('pointercancel', up);
    box.remove();
    if (!moved) { if (!e.shiftKey) setSelection([]); return; }
    setSelection([...base, ...hits(m)]);
    const first = allSteps().find(id => selected.has(`s:${id}`));
    if (first) anchorStep = first;
  };
  window.addEventListener('pointermove', move);
  window.addEventListener('pointerup', up);
  window.addEventListener('pointercancel', up);
}

// Every step id, the spine's then the detached ones, in order
function allSteps(): string[] {
  const ch = workflowModel();
  return [...(ch?.steps ?? []), ...(ch?.loose ?? []).flatMap(g => g.steps)].map(c => c.id);
}
const selSteps = () => allSteps().filter(id => selected.has(`s:${id}`));
const selNodes = () => (workflowModel()?.nodes ?? []).map(n => n.name).filter(n => selected.has(`n:${n}`));
const selViews = () => (workflowModel()?.views ?? []).map(v => v.id).filter(v => selected.has(`v:${v}`));
const SPINE = 'w:spine';   // the selection's key for the spine

// The steps a drag of step `id` takes: the selected ones when it is one of them
export function selectedFor(id: string): string[] {
  return selected.has(`s:${id}`) ? selSteps() : [id];
}

function setSelection(keys: string[]): void {
  selected.clear();
  for (const k of keys) selected.add(k);
  showSelection();
}
function showSelection(): void {
  if (!world) return;
  for (const e of world.querySelectorAll<HTMLElement>('.wf-step[data-step]'))
    e.classList.toggle('wf-selected', selected.has(`s:${e.dataset.step}`));
  for (const e of world.querySelectorAll<HTMLElement>('.wf-vnode[data-node]'))
    e.classList.toggle('wf-selected', selected.has(`n:${e.dataset.node}`));
  for (const e of world.querySelectorAll<HTMLElement>('.wf-view[data-view]'))
    e.classList.toggle('wf-selected', selected.has(`v:${e.dataset.view}`));
  node?.classList.toggle('wf-selected', selected.has(SPINE));
  if (selLabel) selLabel.textContent = selected.size ? `${selected.size} selected` : '';
}

// After a redraw: what is gone leaves the selection; what was just pasted is it
function keepSelected(loose: LooseGroup[]): void {
  if (pendingPaste) {
    const g = loose.find(x => x.group === pendingPaste!.group);
    const names = new Set((workflowModel()?.nodes ?? []).map(n => n.name));
    if (g || pendingPaste.nodes.some(n => names.has(n))) {
      setSelection([...(g?.steps ?? []).map(c => `s:${c.id}`),
        ...pendingPaste.nodes.filter(n => names.has(n)).map(n => `n:${n}`)]);
      pendingPaste = null;
      return;
    }
  }
  const keep = new Set([...allSteps().map(id => `s:${id}`),
    ...(workflowModel()?.nodes ?? []).map(n => `n:${n.name}`),
    ...(workflowModel()?.views ?? []).map(v => `v:${v.id}`), SPINE]);
  for (const k of [...selected]) if (!keep.has(k)) selected.delete(k);
  showSelection();
}

// On a step's header (before its own click opens it): Shift-click selects the
// steps from the last one clicked to it, in the same list (the spine or a
// group); Cmd/Ctrl-click adds it or takes it out. On a node's, view's or
// group's head, either adds it or takes it out
function onSelectClick(e: MouseEvent): void {
  const toggle = e.metaKey || e.ctrlKey;
  if (!e.shiftKey && !toggle) return;
  const t = e.target as HTMLElement;
  if (t.closest('button, input, select, textarea, .wf-port')) return;
  let keys: string[] = [];
  const step = t.closest('.wf-hd, .wf-line-hd')?.closest<HTMLElement>('.wf-step[data-step]');
  const vnode = t.closest('.wf-vnode-hd')?.closest<HTMLElement>('.wf-vnode[data-node]');
  const view = t.closest('.wf-view-hd')?.closest<HTMLElement>('.wf-view[data-view]');
  const spineHd = t.closest('.wf-spine-node > .wf-node-hd, .wf-spine-node .wf-inputs-hd');
  const group = t.closest('.wf-loose-hd')?.closest<HTMLElement>('.wf-loose[data-group]');
  if (step && e.shiftKey && !toggle) {
    e.preventDefault();
    e.stopPropagation();
    window.getSelection()?.removeAllRanges();
    const id = step.dataset.step!;
    const list = [...(step.closest('.wf-space-list, .wf-loose-list')
      ?.querySelectorAll<HTMLElement>('.wf-step[data-step]') ?? [])].map(q => q.dataset.step!);
    const a = anchorStep ? list.indexOf(anchorStep) : -1;
    const b = list.indexOf(id);
    if (a < 0) anchorStep = id;
    const run = a < 0 ? [id] : list.slice(Math.min(a, b), Math.max(a, b) + 1);
    for (const k of [...selected]) if (k.startsWith('s:')) selected.delete(k);
    for (const x of run) selected.add(`s:${x}`);
    showSelection();
    return;
  }
  if (step) { keys = [`s:${step.dataset.step}`]; anchorStep = step.dataset.step!; }
  else if (vnode) keys = [`n:${vnode.dataset.node}`];
  else if (view) keys = [`v:${view.dataset.view}`];
  else if (spineHd) keys = [SPINE];
  else if (group) keys = (workflowModel()?.loose ?? []).find(g => g.group === group.dataset.group)
    ?.steps.map(c => `s:${c.id}`) ?? [];
  if (!keys.length) return;
  e.preventDefault();
  e.stopPropagation();
  window.getSelection()?.removeAllRanges();
  const on = !keys.every(k => selected.has(k));
  for (const k of keys) if (on) selected.add(k); else selected.delete(k);
  showSelection();
}

function onKey(e: KeyboardEvent): void {
  if (!host?.isConnected || !host.offsetParent || typing(document.activeElement)) return;
  // Space held: pan, until it is let go
  if (e.code === 'Space' && !e.metaKey && !e.ctrlKey && !e.altKey) {
    e.preventDefault();
    e.stopPropagation();
    holdSpace(true);
    return;
  }
  const mod = e.metaKey || e.ctrlKey;
  const key = e.key.toLowerCase();
  const done = () => { e.preventDefault(); e.stopPropagation(); };
  if (e.key === 'Escape' && selected.size) { done(); setSelection([]); return; }
  if (!isConnected()) return;
  if ((e.key === 'Delete' || e.key === 'Backspace') && !mod && selected.size) { done(); removeSelected(); return; }
  if (!mod || e.altKey || e.shiftKey) return;
  if ((key === 'c' || key === 'x') && selected.size && window.getSelection()?.isCollapsed !== false) {
    done();
    keyAt = Date.now();
    copySelected();
    if (key === 'x') removeSelected();
  } else if (key === 'v' && workflowModel()?.clip) {
    done();
    keyAt = Date.now();
    pasteAt();
  }
}

function onKeyUp(e: KeyboardEvent): void {
  if (e.code === 'Space') letSpaceGo();
}
const letSpaceGo = () => holdSpace(false);

// Copy, cut and paste as clipboard events: what an IDE's viewer pane sends
// for its menu's shortcuts
function onClipboard(e: ClipboardEvent): void {
  if (!host?.isConnected || !host.offsetParent || typing(document.activeElement) || !isConnected()) return;
  if (Date.now() - keyAt < 500) return;
  if (e.type === 'paste') {
    if (!workflowModel()?.clip) return;
    e.preventDefault();
    pasteAt();
    return;
  }
  if (!selected.size || window.getSelection()?.isCollapsed === false) return;
  e.preventDefault();
  copySelected();
  if (e.type === 'cut') removeSelected();
}

function removeSelected(): void {
  const ids = selSteps();
  if (ids.length) sendToR('workflow_remove', { ids });
  for (const name of selNodes()) {
    if (cam.nodes) delete cam.nodes[name];
    sendToR('workflow_node_remove', { name });
  }
  for (const view of selViews()) {
    if (cam.views) delete cam.views[view];
    sendToR('workflow_view_remove', { view });
  }
  save(true);
  setSelection([]);
}

// R takes the selection as it is now; the page keeps how it was laid out
function copySelected(): void {
  if (!world) return;
  const ids = selSteps();
  const nodes = selNodes();
  // Views go with the steps they draw; selected alone, nothing to copy
  if (!ids.length && !nodes.length) return;
  const at = (e: Element | null): [number, number] | null => {
    if (!e?.getClientRects().length) return null;
    const b = e.getBoundingClientRect();
    return toWorldF(b.left, b.top);
  };
  const steps = ids.map(id => at(world!.querySelector(`.wf-step[data-step="${CSS.escape(id)}"]`)))
    .filter((p): p is [number, number] => !!p);
  const pos = Object.fromEntries(nodes.map(n =>
    [n, at(world!.querySelector(`.wf-vnode[data-node="${CSS.escape(n)}"]`)) ?? [0, 0]])) as Record<string, [number, number]>;
  const all = [...steps, ...Object.values(pos)];
  const o: [number, number] = all.length ? [Math.min(...all.map(p => p[0])), Math.min(...all.map(p => p[1]))] : [0, 0];
  const rel = (p: [number, number]): [number, number] => [Math.round(p[0] - o[0]), Math.round(p[1] - o[1])];
  clipLayout = {
    steps: steps.length ? rel([Math.min(...steps.map(p => p[0])), Math.min(...steps.map(p => p[1]))]) : [0, 0],
    nodes: Object.fromEntries(Object.entries(pos).map(([n, p]) => [n, rel(p)])),
  };
  sendToR('workflow_copy', { ids, nodes });
}

// What was copied, at the pointer (or the middle of the space): the steps as a
// new group, the nodes copied here under new names, laid out as they were
function pasteAt(): void {
  if (!host) return;
  const r = host.getBoundingClientRect();
  const inside = pointer && pointer[0] >= r.left && pointer[0] <= r.right && pointer[1] >= r.top && pointer[1] <= r.bottom;
  const [cx, cy] = inside ? pointer! : [r.left + r.width / 2, r.top + r.height / 2];
  const [x, y] = toWorld(cx, cy);
  const group = nextGroup();
  const off = clipLayout?.steps ?? [0, 0];
  cam.groups = { ...cam.groups, [group]: [x + off[0], y + off[1]] };
  fresh.add(group);
  const taken = new Set((workflowModel()?.nodes ?? []).map(n => n.name));
  const rename: Record<string, string> = {};
  for (const [name, p] of Object.entries(clipLayout?.nodes ?? {})) {
    let i = 2;
    while (taken.has(`${name}_${i}`)) i++;
    const to = `${name}_${i}`;
    taken.add(to);
    rename[name] = to;
    cam.nodes = { ...cam.nodes, [to]: [x + p[0], y + p[1]] };
  }
  save(true);
  pendingPaste = { group, nodes: Object.values(rename) };
  sendToR('workflow_paste', { group, rename });
}


// ── Value nodes and wires ───────────────────────────────────────────────────

const toWorld = (cx: number, cy: number): [number, number] => {
  const r = host!.getBoundingClientRect();
  return [Math.round((cx - r.left - cam.x) / cam.k), Math.round((cy - r.top - cam.y) / cam.k)];
};
// Where a node is: as placed, else in a column left of the spine
function nodePos(name: string, i: number): [number, number] {
  return cam.nodes?.[name] ?? [cam.spine[0] - 250, cam.spine[1] + 40 + i * NODE_GAP];
}
const NAME_OK = /^[A-Za-z][A-Za-z0-9._]*$/;
function nameProblem(name: string, current: string): string | null {
  if (!NAME_OK.test(name)) return 'a name starts with a letter: letters, digits, . and _';
  if (name === 'g') return 'g is the giotto object';
  if (name !== current && (workflowModel()?.nodes ?? []).some(n => n.name === name)) return 'taken';
  return null;
}

function valueNodeEl(n: ValueNode, i: number): HTMLElement {
  const box = el('div', 'wf-vnode' + (n.type ? '' : ' wf-vnode-untyped'));
  box.dataset.node = n.name;
  const [x, y] = nodePos(n.name, i);
  box.style.left = `${x}px`;
  box.style.top = `${y}px`;
  const hd = el('div', 'wf-vnode-hd');
  hd.title = 'drag to move';
  const name = el('span', 'wf-vnode-name', n.name);
  name.title = 'double-click to rename';
  name.addEventListener('dblclick', e => {
    e.stopPropagation();
    editName(name, n.name, v => nameProblem(v, n.name), to => {
      if (cam.nodes?.[n.name]) { cam.nodes[to] = cam.nodes[n.name]; delete cam.nodes[n.name]; save(true); }
      sendToR('workflow_node_rename', { name: n.name, to });
    }, () => {});
  });
  const rm = el('button', 'an-btn wf-remove') as HTMLButtonElement;
  rm.title = 'remove this value and its wires';
  rm.append(icon('x'));
  rm.disabled = !isConnected();
  rm.addEventListener('click', e => {
    e.stopPropagation();
    if (cam.nodes) { delete cam.nodes[n.name]; save(true); }
    sendToR('workflow_node_remove', { name: n.name });
  });
  const grouping = n.type === 'groups';
  const open = grouping && !!cam.groupsOpen?.includes(n.name);
  if (grouping) box.classList.add('wf-vnode-groups', ...(open ? ['wf-open'] : []));
  const ic = icon(grouping ? 'combine' : 'variable');
  hd.append(ic, name, el('span', 'wf-vnode-type', n.type ?? 'no type yet'));
  if (grouping) {
    const fold = el('button', 'an-btn wf-gfold') as HTMLButtonElement;
    fold.title = open ? 'close' : 'open: assign its input groups to outputs';
    fold.append(icon(open ? 'chevron-up' : 'chevron-down'));
    fold.addEventListener('click', e => {
      e.stopPropagation();
      const rest = (cam.groupsOpen ?? []).filter(x => x !== n.name);
      cam.groupsOpen = open ? rest : [...rest, n.name];
      save(true);
      renderWorkflow();
    });
    hd.append(fold);
  }
  hd.append(rm);
  bindFloatMove(hd, `n:${n.name}`);
  const ws = (workflowModel()?.wires ?? []).filter(w => w.node === n.name);
  const over = ws.filter(w => w.override).length;
  const uses = el('div', 'wf-vnode-uses', !ws.length ? 'not wired' :
    `${ws.length - over} used` + (over ? `, ${over} overridden` : ''));
  const out = el('span', 'wf-port wf-port-out');
  out.dataset.node = n.name;
  out.title = 'drag to a parameter\'s port to wire this value into it';
  if (grouping) {
    // Its input groups come in on the left, from a result with a group column
    const inp = el('span', 'wf-port wf-port-in wf-port-groups' + (n.from ? ' wf-port-used' : ''));
    inp.dataset.node = n.name;
    inp.title = n.from ? `input groups from ${n.from.step} (${n.from.result}); drag off to unwire`
      : 'drag a result with groups here (Markers, each group vs rest)';
    box.append(hd, groupsSummary(n), ...(open ? [groupsBody(n)] : []), uses, inp, out);
    return box;
  }
  const input = el('input', 'an-sel wf-vnode-value') as HTMLInputElement;
  input.type = 'text';
  input.spellcheck = false;
  input.value = n.value ?? '';
  input.placeholder = n.type ? (n.type === 'range' ? 'from:to' : 'value') : 'wire it to a parameter first';
  input.disabled = !n.type || !isConnected();
  const commit = () => {
    const v = input.value.trim();
    if (v && v !== (n.value ?? '')) sendToR('workflow_node_set', { name: n.name, value: v });
  };
  input.addEventListener('keydown', e => { e.stopPropagation(); if (e.key === 'Enter') input.blur(); });
  input.addEventListener('change', commit);
  box.append(hd, input, uses, out);
  return box;
}

// A groups node closed: how many inputs go to how many outputs, and what is
// wrong (an input in several outputs where that is not allowed)
function groupsSummary(n: ValueNode): HTMLElement {
  const ins = n.groups ?? [];
  const outs = n.outputs ?? [];
  const placed = new Set(outs.flatMap(o => o.members));
  const none = ins.filter(g => !placed.has(g.group)).length;
  const what = { na: 'NA', keep: 'their own names', other: 'other' }[n.unassigned ?? 'na'];
  const line = el('div', 'wf-gsum', !ins.length
    ? (n.from ? 'its input groups show once that step has run' : 'drag a result with groups onto its left port')
    : `${ins.length} group${ins.length === 1 ? '' : 's'} → ${outs.length} output${outs.length === 1 ? '' : 's'}` +
      (none ? ` · ${none} unassigned (${what})` : ''));
  if (n.dups?.length) {
    const warn = el('div', 'wf-gwarn', `${n.dups.join(', ')} in more than one output`);
    warn.title = 'a step writing one value per cell takes one output per group: turn overlap off or move them';
    const box = el('div', 'wf-gsumbox');
    box.append(line, warn);
    return box;
  }
  return line;
}

// What is dragged inside a groups node: input groups, from an output or from
// the inputs
let gDrag: { node: string; groups: string[]; from: string | null } | null = null;
const gSelected = new Map<string, Set<string>>();   // by node: the inputs picked
const gSend = (name: string, op: string, more: Record<string, unknown> = {}) =>
  sendToR('workflow_groups', { name, op, ...more });
function nextOutput(n: ValueNode): string {
  const taken = new Set((n.outputs ?? []).map(o => o.name));
  let i = taken.size + 1;
  while (taken.has(`group_${i}`)) i++;
  return `group_${i}`;
}

// A groups node opened: its inputs on the left (each with its first genes),
// dragged one or picked several at a time onto its named outputs on the
// right, or onto "new output"; a chip's × takes it out again
function groupsBody(n: ValueNode): HTMLElement {
  const body = el('div', 'wf-gbody');
  const live = isConnected();
  const tools = el('div', 'wf-gtools');
  const all = el('button', 'an-btn', 'assign all') as HTMLButtonElement;
  all.title = 'each input group into an output of its own, named as it is, in place of the outputs';
  all.disabled = !live || !(n.groups ?? []).length;
  all.addEventListener('click', e => { e.stopPropagation(); gSend(n.name, 'assign_all'); });
  const clear = el('button', 'an-btn', 'clear') as HTMLButtonElement;
  clear.title = 'remove every output';
  clear.disabled = !live || !(n.outputs ?? []).length;
  clear.addEventListener('click', e => { e.stopPropagation(); gSend(n.name, 'remove_output'); });
  const ov = el('label', 'wf-gopt');
  const cb = el('input') as HTMLInputElement;
  cb.type = 'checkbox';
  cb.checked = !!n.overlap;
  cb.disabled = !live;
  cb.addEventListener('change', () => gSend(n.name, 'overlap', { on: cb.checked }));
  ov.title = 'let an input group go to several outputs (for steps comparing sets of groups); ' +
    'turned off, each keeps its first';
  ov.append(cb, document.createTextNode('overlap'));
  const un = el('label', 'wf-gopt');
  const sel = el('select', 'an-sel') as HTMLSelectElement;
  for (const [v, t] of [['na', 'NA'], ['keep', 'own name'], ['other', 'other']]) {
    const o = el('option', '', t) as HTMLOptionElement;
    o.value = v;
    sel.append(o);
  }
  sel.value = n.unassigned ?? 'na';
  sel.disabled = !live;
  sel.addEventListener('change', () => gSend(n.name, 'unassigned', { how: sel.value }));
  un.title = 'what an input group in no output becomes';
  un.append(document.createTextNode('unassigned'), sel);
  tools.append(all, clear, ov, un);

  const picked = gSelected.get(n.name) ?? new Set<string>();
  gSelected.set(n.name, picked);
  const outsOf = (g: string) => (n.outputs ?? []).filter(o => o.members.includes(g)).map(o => o.name);
  const dups = new Set(n.dups ?? []);
  const startDrag = (e: DragEvent, groups: string[], from: string | null) => {
    e.stopPropagation();
    gDrag = { node: n.name, groups, from };
    e.dataTransfer?.setData('text/plain', groups.join(','));
    if (e.dataTransfer) e.dataTransfer.effectAllowed = 'move';
  };
  const target = (zone: HTMLElement, drop: (d: NonNullable<typeof gDrag>) => void) => {
    zone.addEventListener('dragover', e => {
      if (gDrag?.node !== n.name) return;
      e.preventDefault();
      e.stopPropagation();
      zone.classList.add('wf-gover');
    });
    zone.addEventListener('dragleave', () => zone.classList.remove('wf-gover'));
    zone.addEventListener('drop', e => {
      zone.classList.remove('wf-gover');
      if (gDrag?.node !== n.name) return;
      e.preventDefault();
      e.stopPropagation();
      const d = gDrag;
      gDrag = null;
      picked.clear();
      drop(d);
    });
  };

  const ins = el('div', 'wf-gins');
  ins.append(el('div', 'wf-ghd', 'inputs'));
  let last: string | null = null;
  const order = (n.groups ?? []).map(g => g.group);
  for (const g of n.groups ?? []) {
    const o = outsOf(g.group);
    const row = el('div', 'wf-gin' + (o.length ? ' wf-gin-placed' : '') + (dups.has(g.group) ? ' wf-gin-dup' : '') +
      (picked.has(g.group) ? ' wf-picked' : ''));
    row.dataset.group = g.group;
    row.draggable = live;
    row.title = (o.length ? `in ${o.join(', ')}` : 'in no output') +
      '; click to pick (Shift: a run), drag onto an output';
    row.append(el('span', 'wf-ggroup', g.group), el('span', 'wf-lfeats', g.feats.join(' ')));
    row.addEventListener('pointerdown', e => e.stopPropagation());
    row.addEventListener('click', e => {
      e.stopPropagation();
      if (e.shiftKey && last) {
        const [a, b] = [order.indexOf(last), order.indexOf(g.group)].sort((x, y) => x - y);
        for (const k of order.slice(a, b + 1)) picked.add(k);
      } else if (picked.has(g.group)) picked.delete(g.group);
      else picked.add(g.group);
      last = g.group;
      renderWorkflow();
    });
    row.addEventListener('dragstart', e =>
      startDrag(e, picked.has(g.group) ? order.filter(k => picked.has(k)) : [g.group], null));
    ins.append(row);
  }
  // Dropped back on the inputs: in no output
  target(ins, d => gSend(n.name, d.from ? 'take_out' : 'assign', d.from
    ? { groups: d.groups, output: d.from } : { groups: d.groups, output: null }));

  const outs = el('div', 'wf-gouts');
  outs.append(el('div', 'wf-ghd', 'outputs'));
  for (const o of n.outputs ?? []) {
    const box = el('div', 'wf-gout');
    box.dataset.output = o.name;
    const head = el('div', 'wf-gout-hd');
    const nm = el('span', 'wf-gout-name', o.name);
    nm.title = 'double-click to rename';
    nm.addEventListener('dblclick', e => {
      e.stopPropagation();
      editName(nm, o.name, v => !v.trim() ? 'a name is needed'
        : v !== o.name && (n.outputs ?? []).some(x => x.name === v) ? 'taken' : null,
        to => gSend(n.name, 'rename_output', { output: o.name, to }), () => {});
    });
    const x = el('button', 'an-btn wf-remove') as HTMLButtonElement;
    x.title = 'remove this output; its groups go unassigned';
    x.append(icon('x'));
    x.disabled = !live;
    x.addEventListener('click', e => { e.stopPropagation(); gSend(n.name, 'remove_output', { output: o.name }); });
    head.append(nm, el('span', 'wf-lfeats', String(o.members.length)), x);
    const chips = el('div', 'wf-gchips');
    for (const m of o.members) {
      const chip = el('span', 'wf-gchip' + (dups.has(m) ? ' wf-gin-dup' : ''));
      chip.draggable = live;
      chip.dataset.group = m;
      chip.append(document.createTextNode(m));
      const cx = el('button', 'wf-gchip-x', '×') as HTMLButtonElement;
      cx.title = `take ${m} out of ${o.name}`;
      cx.addEventListener('click', e => {
        e.stopPropagation();
        gSend(n.name, 'take_out', { groups: [m], output: o.name });
      });
      chip.append(cx);
      chip.addEventListener('pointerdown', e => e.stopPropagation());
      chip.addEventListener('dragstart', e => startDrag(e, [m], o.name));
      chips.append(chip);
    }
    if (!o.members.length) chips.append(el('span', 'wf-gempty', 'drop groups here'));
    box.append(head, chips);
    // From another output it moves unless overlap keeps it there too
    target(box, d => {
      if (d.from === o.name) return;
      gSend(n.name, 'assign', { groups: d.groups, output: o.name });
      if (d.from && n.overlap) gSend(n.name, 'take_out', { groups: d.groups, output: d.from });
    });
    outs.append(box);
  }
  const fresh = el('div', 'wf-gout wf-gnew', '+ new output');
  fresh.title = 'drop groups here for a new output, or click for an empty one';
  fresh.addEventListener('click', e => { e.stopPropagation(); if (live) gSend(n.name, 'add_output', { output: nextOutput(n) }); });
  target(fresh, d => {
    gSend(n.name, 'assign', { groups: d.groups, output: nextOutput(n) });
    if (d.from && n.overlap) gSend(n.name, 'take_out', { groups: d.groups, output: d.from });
  });
  outs.append(fresh);
  const cols = el('div', 'wf-gcols');
  cols.append(ins, outs);
  body.append(tools, cols);
  return body;
}

// A node's or group's head moves it, with the selected nodes and groups when
// it is one of them (a group is when a step of it is selected). No pointer
// capture: it would send the double-click that renames a node to the head,
// not its name; the window follows the drag
function bindFloatMove(hd: HTMLElement, key: string): void {
  hd.addEventListener('pointerdown', e => {
    if (e.button !== 0 || (e.target as HTMLElement).closest('button, input, select')) return;
    e.preventDefault();
    e.stopPropagation();
    const items = floating(key).map(k => {
      const box = k.startsWith('n:')
        ? world?.querySelector<HTMLElement>(`.wf-vnode[data-node="${CSS.escape(k.slice(2))}"]`)
        : k.startsWith('v:')
        ? world?.querySelector<HTMLElement>(`.wf-view[data-view="${CSS.escape(k.slice(2))}"]`)
        : k === SPINE ? node
        : world?.querySelector<HTMLElement>(`.wf-loose[data-group="${CSS.escape(k.slice(2))}"]`);
      return box ? { k, box, x: box.offsetLeft, y: box.offsetTop } : null;
    }).filter((x): x is NonNullable<typeof x> => !!x);
    const x0 = e.clientX;
    const y0 = e.clientY;
    let moved = false;
    const move = (m: PointerEvent) => {
      moved ||= Math.hypot(m.clientX - x0, m.clientY - y0) > 3;
      if (!moved) return;
      const dx = (m.clientX - x0) / cam.k;
      const dy = (m.clientY - y0) / cam.k;
      for (const it of items) {
        const p: [number, number] = [Math.round(it.x + dx), Math.round(it.y + dy)];
        it.box.style.left = `${p[0]}px`;
        it.box.style.top = `${p[1]}px`;
        if (it.k.startsWith('n:')) cam.nodes = { ...cam.nodes, [it.k.slice(2)]: p };
        else if (it.k.startsWith('v:')) cam.views = { ...cam.views, [it.k.slice(2)]: p };
        else if (it.k === SPINE) cam.spine = p;
        else cam.groups = { ...cam.groups, [it.k.slice(2)]: p };
      }
      drawWires();
    };
    const up = () => {
      window.removeEventListener('pointermove', move);
      window.removeEventListener('pointerup', up);
      window.removeEventListener('pointercancel', up);
      if (moved) save();
    };
    window.addEventListener('pointermove', move);
    window.addEventListener('pointerup', up);
    window.addEventListener('pointercancel', up);
  });
}
// What a drag of node, view, group or the spine `key` (`n:` / `v:` / `g:` /
// SPINE) moves: with the selected ones when it is one of them
function floating(key: string): string[] {
  const loose = workflowModel()?.loose ?? [];
  const groupOn = (g: LooseGroup) => g.steps.some(c => selected.has(`s:${c.id}`));
  const on = key.startsWith('g:') ? loose.some(g => `g:${g.group}` === key && groupOn(g)) : selected.has(key);
  if (!on) return [key];
  return [...selNodes().map(n => `n:${n}`), ...selViews().map(v => `v:${v}`),
    ...loose.filter(groupOn).map(g => `g:${g.group}`), ...(selected.has(SPINE) ? [SPINE] : [])];
}

// The middle of `e` in world px, or null when it is not shown
function anchor(e: Element | null, left = false): [number, number] | null {
  if (!e || !host || !e.getClientRects().length) return null;
  const b = e.getBoundingClientRect();
  return toWorldF(left ? b.left : b.left + b.width / 2, b.top + b.height / 2);
}
const toWorldF = (cx: number, cy: number): [number, number] => {
  const r = host!.getBoundingClientRect();
  return [(cx - r.left - cam.x) / cam.k, (cy - r.top - cam.y) / cam.k];
};
const outPort = (node: string) =>
  world?.querySelector(`.wf-vnode[data-node="${CSS.escape(node)}"] .wf-port-out`) ?? null;
// A wire's end: its parameter's port, or the step's header while that is closed
function inAnchor(w: Wire): [number, number] | null {
  const step = world?.querySelector(`.wf-step[data-step="${CSS.escape(w.step)}"]`);
  if (!step) return null;
  return anchor(step.querySelector(`.wf-port[data-param="${CSS.escape(w.param)}"]`)) ??
    anchor(step.querySelector('.wf-port-head')) ?? anchor(step.querySelector('.wf-hd'), true);
}
function curve(a: [number, number], b: [number, number]): string {
  const dx = Math.max(40, Math.abs(b[0] - a[0]) / 2);
  return `M${a[0]},${a[1]} C${a[0] + dx},${a[1]} ${b[0] - dx},${b[1]} ${b[0]},${b[1]}`;
}
function pathEl(d: string, cls: string): SVGPathElement {
  const p = document.createElementNS(SVG_NS, 'path');
  p.setAttribute('d', d);
  p.setAttribute('class', cls);
  return p;
}

let temp: SVGPathElement | null = null;   // the wire being dragged
function drawWires(): void {
  if (!svg || !world) return;
  const keep = temp;
  svg.replaceChildren();
  for (const w of workflowModel()?.wires ?? []) {
    const a = anchor(outPort(w.node));
    const b = inAnchor(w);
    if (!a || !b) continue;
    const loose = !!world.querySelector(`.wf-loose .wf-step[data-step="${CSS.escape(w.step)}"]`);
    const p = pathEl(curve(a, b), `wf-wire-path ${w.override ? 'wf-wire-over' : 'wf-wire-used'}` +
      (loose ? ' wf-wire-loose' : ''));
    p.dataset.node = w.node;
    p.dataset.step = w.step;
    p.dataset.param = w.param;
    svg.append(p);
  }
  // From a step's result to the views drawing it; faded until it has run
  for (const v of workflowModel()?.views ?? []) {
    if (!v.step || !v.result) continue;
    const a = anchor(resPort(v.step, v.result));
    const b = anchor(world.querySelector(`.wf-view[data-view="${CSS.escape(v.id)}"] .wf-port-in`));
    if (!a || !b) continue;
    const shown = !!anyStep(v.step)?.tables.some(t => t.id === v.result);
    const p = pathEl(curve(a, b), 'wf-wire-path wf-wire-view' + (shown ? '' : ' wf-wire-stale'));
    p.dataset.view = v.id;
    svg.append(p);
  }
  // From a step's result to the labels nodes taking their groups from it
  for (const n of workflowModel()?.nodes ?? []) {
    if (!n.from) continue;
    const a = anchor(resPort(n.from.step, n.from.result));
    const b = anchor(groupsPort(n.name));
    if (!a || !b) continue;
    const p = pathEl(curve(a, b), 'wf-wire-path wf-wire-view' + (n.groups?.length ? '' : ' wf-wire-stale'));
    p.dataset.labels = n.name;
    svg.append(p);
  }
  if (keep) svg.append(keep);
}
const groupsPort = (node: string) =>
  world?.querySelector(`.wf-vnode[data-node="${CSS.escape(node)}"] .wf-port-groups`) ?? null;
const resPort = (step: string, result: string) => world?.querySelector(
  `.wf-step[data-step="${CSS.escape(step)}"] .wf-port-res[data-result="${CSS.escape(result)}"]`) ?? null;

// A drag from a node's output port, or from the port at a wire's end
function onPortDown(e: PointerEvent): void {
  if (e.button !== 0) return;
  const port = (e.target as HTMLElement).closest<HTMLElement>('.wf-port');
  if (!port || !world?.contains(port) || !isConnected()) return;
  if (port.classList.contains('wf-port-res')) {
    e.preventDefault();
    e.stopPropagation();
    resultDrag(port.dataset.step!, port.dataset.result!, e);
    return;
  }
  if (port.classList.contains('wf-port-groups')) {
    e.preventDefault();
    e.stopPropagation();
    groupsDrag(port.dataset.node!, e);
    return;
  }
  if (port.classList.contains('wf-port-in')) {
    e.preventDefault();
    e.stopPropagation();
    viewDrag(port.closest<HTMLElement>('.wf-view')!.dataset.view!, e);
    return;
  }
  let node: string | undefined;
  let from: { step: string; param: string } | null = null;
  if (port.classList.contains('wf-port-out')) node = port.dataset.node;
  else {
    const w = (workflowModel()?.wires ?? []).find(x => x.step === port.dataset.step && x.param === port.dataset.param);
    if (!w) return;
    node = w.node;
    from = { step: w.step, param: w.param };
  }
  if (!node) return;
  e.preventDefault();
  e.stopPropagation();
  wireDrag(node, from, e);
}

function wireDrag(node: string, from: { step: string; param: string } | null, e: PointerEvent): void {
  const nd = workflowModel()?.nodes?.find(n => n.name === node);
  const takes = (p: HTMLElement) => !nd?.type || (p.dataset.types ?? '').split(' ').includes(nd.type);
  const ports = [...world!.querySelectorAll<HTMLElement>('.wf-port[data-param]')];
  for (const p of ports) p.classList.add(takes(p) ? 'wf-port-ok' : 'wf-port-no');
  host!.classList.add('wf-wiring');
  const a = anchor(outPort(node));
  temp = pathEl('', 'wf-wire-path wf-wire-temp wf-wire-temp-value');
  svg?.append(temp);
  // The wire picked up leaves its port while it is dragged
  const picked = from ? svg?.querySelector<SVGPathElement>(
    `path[data-step="${CSS.escape(from.step)}"][data-param="${CSS.escape(from.param)}"]`) : null;
  picked?.classList.add('wf-wire-lifted');
  const x0 = e.clientX;
  const y0 = e.clientY;
  let moved = false;
  let over: HTMLElement | null = null;
  const at = (m: PointerEvent) => document.elementFromPoint(m.clientX, m.clientY)
    ?.closest<HTMLElement>('.wf-space-world .wf-port[data-param]') ?? null;
  const move = (m: PointerEvent) => {
    moved ||= Math.hypot(m.clientX - x0, m.clientY - y0) > 4;
    if (a && temp) temp.setAttribute('d', curve(a, toWorldF(m.clientX, m.clientY)));
    const p = at(m);
    if (p !== over) { over?.classList.remove('wf-port-hover'); over = p; p?.classList.add('wf-port-hover'); }
  };
  const up = (m: PointerEvent) => {
    window.removeEventListener('pointermove', move);
    window.removeEventListener('pointerup', up);
    window.removeEventListener('pointercancel', cancel);
    const p = at(m);
    finish();
    if (from && !moved) {
      // A click on the port of an overridden wire uses it again
      const w = workflowModel()?.wires?.find(x => x.step === from!.step && x.param === from!.param);
      if (w?.override) sendToR('workflow_override', { id: from.step, param: from.param, on: false });
      return;
    }
    if (p && takes(p)) {
      const to = { step: p.dataset.step!, param: p.dataset.param! };
      if (from && from.step === to.step && from.param === to.param) return;
      sendToR('workflow_connect', { node, id: to.step, param: to.param });
      if (from) sendToR('workflow_disconnect', { id: from.step, param: from.param });
    } else if (from && moved) sendToR('workflow_disconnect', { id: from.step, param: from.param });
  };
  const cancel = () => {
    window.removeEventListener('pointermove', move);
    window.removeEventListener('pointerup', up);
    window.removeEventListener('pointercancel', cancel);
    finish();
  };
  const finish = () => {
    for (const p of ports) p.classList.remove('wf-port-ok', 'wf-port-no', 'wf-port-hover');
    host?.classList.remove('wf-wiring');
    picked?.classList.remove('wf-wire-lifted');
    temp?.remove();
    temp = null;
  };
  window.addEventListener('pointermove', move);
  window.addEventListener('pointerup', up);
  window.addEventListener('pointercancel', cancel);
}

// ── View nodes ───────────────────────────────────────────────────────────────

// A view node: its step's result, drawn once the step has run
function viewNodeEl(v: View, h: NonNullable<ReturnType<typeof workflowHelpers>>): HTMLElement {
  const box = el('div', 'wf-view');
  box.dataset.view = v.id;
  const c = v.step ? anyStep(v.step) : undefined;
  const out = c?.outputs?.find(o => o.id === v.result);
  const t = c?.tables.find(x => x.id === v.result) as unknown as ViewTable | undefined;
  const kind = (KINDS.includes(v.view as Kind) ? v.view : 'table') as Kind;
  const hd = el('div', 'wf-view-hd');
  hd.title = 'drag to move';
  const rm = el('button', 'an-btn wf-remove') as HTMLButtonElement;
  rm.title = 'remove this view';
  rm.append(icon('x'));
  rm.disabled = !isConnected();
  rm.addEventListener('click', e => {
    e.stopPropagation();
    if (cam.views) { delete cam.views[v.id]; save(true); }
    sendToR('workflow_view_remove', { view: v.id });
  });
  // Drawn as: the kinds its table fits (all of them before it has run)
  const kindSel = el('select', 'an-sel wf-view-kind') as HTMLSelectElement;
  kindSel.title = 'draw it as';
  const fit = t ? fitKinds(t) : KINDS;
  for (const k of KINDS) if (fit.includes(k) || k === kind) {
    const o = el('option', '', KIND_LABEL[k]) as HTMLOptionElement;
    o.value = k;
    kindSel.append(o);
  }
  kindSel.value = kind;
  kindSel.disabled = !isConnected();
  kindSel.addEventListener('change', () => sendToR('workflow_view_set', { view: v.id, kind: kindSel.value }));
  // Folded: its header only
  const closed = !!cam.viewsClosed?.includes(v.id);
  const fold = el('button', 'an-btn wf-view-fold') as HTMLButtonElement;
  fold.title = closed ? 'show it' : 'fold it to its header';
  fold.append(icon(closed ? 'chevron-right' : 'chevron-down'));
  fold.addEventListener('click', e => {
    e.stopPropagation();
    const rest = (cam.viewsClosed ?? []).filter(x => x !== v.id);
    cam.viewsClosed = closed ? rest : [...rest, v.id];
    save(true);
    renderWorkflow();
  });
  hd.append(fold, icon(KIND_ICON[kind]), el('span', 'wf-view-name',
    v.step ? `${c?.label ?? v.step} · ${out?.label ?? v.result}` : `${KIND_LABEL[kind]} view`), kindSel, rm);
  bindFloatMove(hd, `v:${v.id}`);
  const port = el('span', 'wf-port wf-port-in' + (v.step ? ' wf-port-used' : ''));
  port.title = v.step ? 'drag to wire another result into it; off, to unwire it'
    : "drag to a step's result to wire it in";
  box.append(hd, port);
  if (closed) { box.classList.add('wf-view-closed'); return box; }
  if (!t) {
    box.classList.add('wf-view-empty');
    box.append(el('div', 'wf-view-note', !v.step ? "wired to nothing: drag from its port to a step's result"
      : !c ? 'its step is gone'
      : c.status === 'detached' ? 'its step is detached: it does not run'
      : c.status === 'done' && !out ? `${c.label} no longer gives ${v.result}`
      : `shown when ${c.label} has run`));
    return box;
  }
  const pick = (feat: string) => {
    picked.set(v.id, feat);
    sendToR('workflow_pick', { id: v.step, feat });
    renderWorkflow();
  };
  if (kind === 'table') box.append(h.tableBlock(`wfv/${v.id}`, t as never, pick));
  else {
    const cols = autoColumns(kind, t, v.columns ?? {});
    box.append(channelRow(v, kind, t, cols), chartEl(v, kind, cols, t, pick));
  }
  const g = picked.get(v.id);
  if (g) box.append(el('div', 'wf-view-note', `cells coloured by ${g}`));
  return box;
}

// A menu per channel of the view's kind: the columns it can take
function channelRow(v: View, kind: Kind, t: ViewTable, cols: Record<string, string>): HTMLElement {
  const row = el('div', 'wf-view-chans');
  for (const ch of CHANNELS[kind]) {
    const sel = el('select', 'an-sel') as HTMLSelectElement;
    sel.dataset.channel = ch.id;
    if (ch.optional) sel.append(Object.assign(el('option', '', 'none'), { value: '' }));
    for (const c of choices(ch, t)) sel.append(Object.assign(el('option', '', c), { value: c }));
    sel.value = cols[ch.id] ?? '';
    sel.disabled = !isConnected();
    sel.addEventListener('change', () =>
      sendToR('workflow_view_set', { view: v.id, columns: { [ch.id]: sel.value } }));
    const lab = el('label', 'wf-view-chan');
    lab.append(el('span', '', ch.label), sel);
    row.append(lab);
  }
  return row;
}

// The chart: kept from the last drawing when what it draws is the same
function chartEl(v: View, kind: Kind, cols: Record<string, string>, t: ViewTable,
  pick: (feat: string) => void): HTMLElement {
  const rows = chartRows(kind, cols, t);
  const key = JSON.stringify([kind, cols, t.columns, t.n, rows.length, rows[0], rows[rows.length - 1]]);
  const had = charts.get(v.id);
  if (had && had.key === key) return had.el;
  had?.view?.finalize();
  const area = el('div', 'wf-chart');
  const entry: { key: string; el: HTMLElement; view: { finalize(): void } | null } = { key, el: area, view: null };
  charts.set(v.id, entry);
  const spec = viewSpec(kind, cols, t, { axis: chartAxis(), text: token('fg-2'), title: token('fg-1') },
    { width: 340, height: 220 });
  if (!spec) { area.append(el('div', 'wf-view-note', 'pick a column for each axis')); return area; }
  const feat = t.feat ?? null;
  void loadEmbed().then(embed => embed(area, spec as never, { actions: false, renderer: 'svg' })).then(res => {
    if (charts.get(v.id) !== entry) { res.view.finalize(); return; }
    entry.view = res.view;
    res.view.data('rows', rows);
    if (feat) res.view.addSignalListener('pick', (_: string, val: Record<string, unknown[]> | null) => {
      const g = val?.[feat]?.[0];
      if (g != null) pick(String(g));
    });
    return res.view.runAsync();
  }).catch(e => { area.replaceChildren(el('div', 'an-error', `could not draw it: ${e?.message ?? e}`)); });
  return area;
}

// Views where they were put (a view just dropped where it fell), the others
// right of the spine level with their step; positions of views gone are dropped
function placeViews(views: HTMLElement[]): void {
  const have = new Set(views.map(b => b.dataset.view!));
  for (const id of Object.keys(cam.views ?? {})) if (!have.has(id)) delete cam.views![id];
  if (workflowModel()?.views) cam.viewsClosed = (cam.viewsClosed ?? []).filter(id => have.has(id));
  const x = cam.spine[0] + (node?.offsetWidth ?? 400) + GROUP_GAP;
  const below = new Map<string, number>();   // by step: where its next view goes
  for (const b of views) {
    const v = workflowModel()?.views?.find(w => w.id === b.dataset.view);
    if (!v) continue;
    let p = cam.views?.[v.id];
    if (!p && pendingView && pendingView.step === v.step && pendingView.result === v.result &&
        !pendingView.known.has(v.id)) {
      p = pendingView.at;
      pendingView = null;
      cam.views = { ...cam.views, [v.id]: p };
      save();
    }
    if (!p) {
      const key = v.step ?? '';
      const step = v.step ? world?.querySelector(`.wf-step[data-step="${CSS.escape(v.step)}"]`) : null;
      const at = step ? anchor(step, true) : null;
      const y = below.get(key) ?? (at ? at[1] - 14 : cam.spine[1] + 40);
      p = [x, Math.round(y)];
      below.set(key, y + b.offsetHeight + 12);
    }
    b.style.left = `${p[0]}px`;
    b.style.top = `${p[1]}px`;
  }
}

// The port of `ports` a drop at (x, y) goes to: the nearest within PORT_SNAP,
// else the one of the node (`box`) under the pointer
function snapPort(ports: HTMLElement[], x: number, y: number, box: string): HTMLElement | null {
  let best: HTMLElement | null = null;
  let bd = PORT_SNAP;
  for (const p of ports) {
    const r = p.getBoundingClientRect();
    const d = Math.hypot(r.left + r.width / 2 - x, r.top + r.height / 2 - y);
    if (d < bd) { bd = d; best = p; }
  }
  if (best) return best;
  const over = document.elementFromPoint(x, y)?.closest(`.wf-space-world ${box}`);
  return over ? ports.find(p => over.contains(p)) ?? null : null;
}

// The ports a drag can go to lit, the others dim (in `wf-wiring`); the one it
// would go to glows, with its node
let lit: HTMLElement | null = null;
let marked: HTMLElement[] | null = null;
function mark(all: HTMLElement[], ok: (p: HTMLElement) => boolean): HTMLElement[] {
  if (marked) return marked;
  host?.classList.add('wf-wiring');
  marked = all.filter(ok);
  for (const p of all) p.classList.add(marked.includes(p) ? 'wf-port-ok' : 'wf-port-no');
  return marked;
}
function light(p: HTMLElement | null): void {
  if (p === lit) return;
  lit?.classList.remove('wf-port-target');
  lit?.closest('.wf-step, .wf-view')?.classList.remove('wf-drop-target');
  lit = p;
  p?.classList.add('wf-port-target');
  p?.closest('.wf-step, .wf-view')?.classList.add('wf-drop-target');
}
function unmark(): void {
  light(null);
  if (!marked) return;
  marked = null;
  host?.classList.remove('wf-wiring');
  for (const p of world?.querySelectorAll<HTMLElement>('.wf-port-res, .wf-port-in') ?? [])
    p.classList.remove('wf-port-ok', 'wf-port-no');
}
const resPorts = () => [...world?.querySelectorAll<HTMLElement>('.wf-port-res') ?? []];
// While view kind `kind` is dragged from the library: the results it fits
function markResults(kind: Kind): HTMLElement[] {
  return mark(resPorts(), p => viewFits(p.dataset.step!, p.dataset.result!, kind));
}
const viewOf = (id: string) => workflowModel()?.views?.find(v => v.id === id);

// A wire dragged from a port: `ends` the ports it can go to, `box` their
// nodes; `drop(port)` on one, `away(over, x, y)` elsewhere (over: what is
// under the pointer at x, y) after it moved
function dragWire(from: [number, number] | null, ends: HTMLElement[], box: string, e: PointerEvent,
  drop: (p: HTMLElement) => void, away: (over: Element | null, x: number, y: number) => void,
  lifted: SVGPathElement | null = null): void {
  temp = pathEl('', 'wf-wire-path wf-wire-temp wf-wire-temp-result');
  svg?.append(temp);
  lifted?.classList.add('wf-wire-lifted');
  const x0 = e.clientX;
  const y0 = e.clientY;
  let moved = false;
  const move = (m: PointerEvent) => {
    moved ||= Math.hypot(m.clientX - x0, m.clientY - y0) > 4;
    const p = snapPort(ends, m.clientX, m.clientY, box);
    light(p);
    const to = p ? anchor(p) : toWorldF(m.clientX, m.clientY);
    if (from && temp && to) temp.setAttribute('d', from[0] <= to[0] ? curve(from, to) : curve(to, from));
  };
  const end = (m: PointerEvent | null) => {
    window.removeEventListener('pointermove', move);
    window.removeEventListener('pointerup', up);
    window.removeEventListener('pointercancel', cancel);
    const p = m ? snapPort(ends, m.clientX, m.clientY, box) : null;
    unmark();
    temp?.remove();
    temp = null;
    lifted?.classList.remove('wf-wire-lifted');
    if (!m || !moved) return;
    if (p) drop(p);
    else away(document.elementFromPoint(m.clientX, m.clientY), m.clientX, m.clientY);
  };
  const up = (m: PointerEvent) => end(m);
  const cancel = () => end(null);
  window.addEventListener('pointermove', move);
  window.addEventListener('pointerup', up);
  window.addEventListener('pointercancel', cancel);
}

// Whether result `result` of step `step` has a group column, which a labels
// node takes its groups from
function grouped(step: string, result: string): boolean {
  return !!anyStep(step)?.outputs?.find(o => o.id === result)?.roles?.group?.length;
}

// From a step's result port: to a view it fits, or a labels node when it has
// groups, wired in; onto the space, a view of it there (its preset)
function resultDrag(step: string, result: string, e: PointerEvent): void {
  const ins = [...world?.querySelectorAll<HTMLElement>('.wf-view .wf-port-in, .wf-vnode .wf-port-groups') ?? []];
  const ends = mark(ins, p => {
    if (p.classList.contains('wf-port-groups')) return grouped(step, result);
    const v = viewOf(p.closest<HTMLElement>('.wf-view')!.dataset.view!);
    return !!v && viewFits(step, result, v.view as Kind);
  });
  dragWire(anchor(resPort(step, result)), ends, '.wf-view, .wf-vnode', e,
    p => p.classList.contains('wf-port-groups')
      ? gSend(p.dataset.node!, 'from', { id: step, result })
      : sendToR('workflow_view_connect', { view: p.closest<HTMLElement>('.wf-view')!.dataset.view, id: step, result }),
    (over, x, y) => {
      if (over !== host && over !== world) return;
      pendingView = { step, result, at: toWorld(x, y - 10),
        known: new Set((workflowModel()?.views ?? []).map(v => v.id)) };
      sendToR('workflow_view_add', { id: step, result });
    });
}

// From a labels node's groups port: to a result with groups, wired in its
// place; off, unwired
function groupsDrag(name: string, e: PointerEvent): void {
  const n = workflowModel()?.nodes?.find(x => x.name === name);
  if (!n) return;
  const ends = mark(resPorts(), p => grouped(p.dataset.step!, p.dataset.result!));
  const lifted = n.from ? svg?.querySelector<SVGPathElement>(`path[data-labels="${CSS.escape(name)}"]`) ?? null : null;
  dragWire(anchor(groupsPort(name)), ends, '.wf-step', e,
    p => gSend(name, 'from', { id: p.dataset.step, result: p.dataset.result }),
    () => { if (n.from) gSend(name, 'from'); }, lifted);
}

// From a view's port: to a result it fits, wired in its place; off, unwired
function viewDrag(id: string, e: PointerEvent): void {
  const v = viewOf(id);
  if (!v) return;
  const ends = mark(resPorts(), p => viewFits(p.dataset.step!, p.dataset.result!, v.view as Kind));
  const lifted = v.step ? svg?.querySelector<SVGPathElement>(`path[data-view="${CSS.escape(id)}"]`) ?? null : null;
  dragWire(anchor(world!.querySelector(`.wf-view[data-view="${CSS.escape(id)}"] .wf-port-in`)), ends, '.wf-step', e,
    p => sendToR('workflow_view_connect', { view: id, id: p.dataset.step, result: p.dataset.result }),
    () => { if (v.step) sendToR('workflow_view_disconnect', { view: id }); }, lifted);
}
