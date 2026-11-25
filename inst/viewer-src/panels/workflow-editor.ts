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
import { createIcons, icons } from 'lucide';
import { store, actions } from '../core/store.ts';
import type { WorkflowSpace } from '../core/store.ts';
// @ts-ignore: plain JS module
import { sendToR, isConnected } from '../core/comms.js';
import { editName } from '../ui/rename.ts';
import type { PanelCtx, PanelHandle } from './dock.ts';
import { setModule } from './modules.ts';
import {
  workflowModel, workflowHelpers, workflowDragging, dragKind, stepEl, spine, inputsEl, runAllButton,
  stopButton, gapProblem, dropAt, nextNodeName, closeLibrary, openWorkflow, libSearch, refreshTray,
} from './workflow.ts';
import type { ValueNode, Wire } from './workflow.ts';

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
  const saved = store.getState().workflowSpace;
  cam = saved ? { ...saved, spine: [...saved.spine], nodes: { ...saved.nodes } }
    : { x: 0, y: 0, k: 1, spine: [0, 0], nodes: {} };
  host.classList.toggle('wf-hide-over', !!cam.hide);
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
      host?.remove();
      resize?.disconnect();
      sized?.disconnect();
      host = world = node = zoomLabel = svg = resize = sized = null;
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
  world.replaceChildren(svg, node, ...nodes);
  createIcons({ icons, root: host });
  place();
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
    const step = world.querySelector<HTMLElement>(`.wf-step[data-step="${CSS.escape(pendingFocus)}"]`);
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
  bar.replaceChildren(
    el('span', 'wf-space-title', 'workflow editor'), runAllButton(true), stopButton(), libSearch(),
    el('span', 'wf-space-fill'),
    btn('minus', 'zoom out', () => zoomBy(1 / 1.25)), zoomLabel, btn('plus', 'zoom in', () => zoomBy(1.25)),
    btn('scan', 'fit the workflow in view', fit, 'wf-space-fit'),
    btn(cam.hide ? 'eye-off' : 'eye', cam.hide ? 'show overridden wires' : 'hide overridden wires', () => {
      cam.hide = !cam.hide;
      host?.classList.toggle('wf-hide-over', cam.hide);
      save();
      renderBar();
      createIcons({ icons, root: host! });
    }, 'wf-space-hide' + (cam.hide ? ' active' : '')),
    btn('log-out', 'leave the workflow editor: the tray and the panes as they were', () => setModule(null),
      'wf-space-close'));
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
  const put = () => actions.setWorkflowSpace({ ...cam, spine: [...cam.spine], nodes: { ...cam.nodes } });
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

// The workflow and its value nodes centred, their top below the bar, at
// most full size
function fit(): void {
  if (!host || !node || !world) return;
  const r = host.getBoundingClientRect();
  const boxes = [node, ...world.querySelectorAll<HTMLElement>('.wf-vnode')];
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

// A drag on the background pans, as does the middle button anywhere
function bindPan(h: HTMLElement): void {
  h.addEventListener('pointerdown', e => {
    const t = e.target as HTMLElement;
    if (!(e.button === 1 || (e.button === 0 && (t === host || t === world)))) return;
    e.preventDefault();
    h.setPointerCapture(e.pointerId);
    h.classList.add('wf-panning');
    const x0 = e.clientX - cam.x;
    const y0 = e.clientY - cam.y;
    const move = (m: PointerEvent) => { cam.x = m.clientX - x0; cam.y = m.clientY - y0; place(); };
    const up = () => {
      h.classList.remove('wf-panning');
      h.removeEventListener('pointermove', move);
      h.removeEventListener('pointerup', up);
      h.removeEventListener('pointercancel', up);
      save();
    };
    h.addEventListener('pointermove', move);
    h.addEventListener('pointerup', up);
    h.addEventListener('pointercancel', up);
  });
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
function bindNodeDrag(hd: HTMLElement): void {
  hd.addEventListener('pointerdown', e => {
    if (e.button !== 0) return;
    e.preventDefault();
    e.stopPropagation();
    hd.setPointerCapture(e.pointerId);
    const [sx, sy] = cam.spine;
    const x0 = e.clientX;
    const y0 = e.clientY;
    const move = (m: PointerEvent) => {
      cam.spine = [Math.round(sx + (m.clientX - x0) / cam.k), Math.round(sy + (m.clientY - y0) / cam.k)];
      place();
      drawWires();
    };
    const up = () => {
      hd.removeEventListener('pointermove', move);
      hd.removeEventListener('pointerup', up);
      hd.removeEventListener('pointercancel', up);
      save();
    };
    hd.addEventListener('pointermove', move);
    hd.addEventListener('pointerup', up);
    hd.addEventListener('pointercancel', up);
  });
}

// A step dragged over the space, not over a gap: the nearest gap within SNAP
function bindDrop(h: HTMLElement): void {
  let target: HTMLElement | null = null;
  const clear = () => { target?.classList.remove('wf-over'); target = null; };
  h.addEventListener('dragover', e => {
    // Not e.defaultPrevented: dockview marks every drag over a panel
    // droppable (in the capture phase), so whether a gap took it is told by
    // where the pointer is
    if (!workflowDragging()) return;
    if (dragKind() === 'node') {
      if (!(e.target as HTMLElement).closest?.('.wf-gap')) e.preventDefault();
      return;
    }
    // Over a gap, the gap decides; far from every gap, nothing takes it
    if ((e.target as HTMLElement).closest?.('.wf-gap')) { clear(); return; }
    let best: HTMLElement | null = null;
    let bd = SNAP;
    for (const g of world?.querySelectorAll<HTMLElement>('.wf-gap') ?? []) {
      if (gapProblem(Number(g.dataset.at))) continue;
      const r = g.getBoundingClientRect();
      const d = Math.hypot(Math.max(r.left - e.clientX, 0, e.clientX - r.right),
        Math.max(r.top - e.clientY, 0, e.clientY - r.bottom));
      if (d < bd) { bd = d; best = g; }
    }
    if (best !== target) clear();
    if (!best) return;
    target = best;
    e.preventDefault();
    best.classList.add('wf-over');
  });
  h.addEventListener('dragleave', e => { if (e.target === host) clear(); });
  h.addEventListener('drop', e => {
    if (dragKind() === 'node') {
      e.preventDefault();
      const name = nextNodeName();
      cam.nodes = { ...cam.nodes, [name]: toWorld(e.clientX, e.clientY) };
      save(true);
      sendToR('workflow_node_add', { name });
      return;
    }
    if (!target) return;
    e.preventDefault();
    const at = Number(target.dataset.at);
    clear();
    dropAt(at);
  });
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
  const ic = icon('variable');
  hd.append(ic, name, el('span', 'wf-vnode-type', n.type ?? 'no type yet'), rm);
  bindNodeMove(hd, box, n.name);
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
  const ws = (workflowModel()?.wires ?? []).filter(w => w.node === n.name);
  const over = ws.filter(w => w.override).length;
  const uses = el('div', 'wf-vnode-uses', !ws.length ? 'not wired' :
    `${ws.length - over} used` + (over ? `, ${over} overridden` : ''));
  const out = el('span', 'wf-port wf-port-out');
  out.dataset.node = n.name;
  out.title = 'drag to a parameter\'s port to wire this value into it';
  box.append(hd, input, uses, out);
  return box;
}

// A node's head moves it. No pointer capture: it would send the double-click
// that renames the node to the head, not its name; the window follows the drag
function bindNodeMove(hd: HTMLElement, box: HTMLElement, name: string): void {
  hd.addEventListener('pointerdown', e => {
    if (e.button !== 0 || (e.target as HTMLElement).closest('button, input')) return;
    e.preventDefault();
    e.stopPropagation();
    const [sx, sy] = [box.offsetLeft, box.offsetTop];
    const x0 = e.clientX;
    const y0 = e.clientY;
    let moved = false;
    const move = (m: PointerEvent) => {
      moved ||= Math.hypot(m.clientX - x0, m.clientY - y0) > 3;
      if (!moved) return;
      const p: [number, number] = [Math.round(sx + (m.clientX - x0) / cam.k), Math.round(sy + (m.clientY - y0) / cam.k)];
      box.style.left = `${p[0]}px`;
      box.style.top = `${p[1]}px`;
      cam.nodes = { ...cam.nodes, [name]: p };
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
  const step = world?.querySelector(`.wf-space-list .wf-step[data-step="${CSS.escape(w.step)}"]`);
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
    const p = pathEl(curve(a, b), `wf-wire-path ${w.override ? 'wf-wire-over' : 'wf-wire-used'}`);
    p.dataset.node = w.node;
    p.dataset.step = w.step;
    p.dataset.param = w.param;
    svg.append(p);
  }
  if (keep) svg.append(keep);
}

// A drag from a node's output port, or from the port at a wire's end
function onPortDown(e: PointerEvent): void {
  if (e.button !== 0) return;
  const port = (e.target as HTMLElement).closest<HTMLElement>('.wf-port');
  if (!port || !world?.contains(port) || !isConnected()) return;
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
  const ports = [...world!.querySelectorAll<HTMLElement>('.wf-space-list .wf-port[data-param]')];
  for (const p of ports) p.classList.add(takes(p) ? 'wf-port-ok' : 'wf-port-no');
  host!.classList.add('wf-wiring');
  const a = anchor(outPort(node));
  temp = pathEl('', 'wf-wire-path wf-wire-temp');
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
    ?.closest<HTMLElement>('.wf-space-list .wf-port[data-param]') ?? null;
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
