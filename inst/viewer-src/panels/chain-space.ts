// The cards' space (experimental): the chain over the views at full size, to
// pan and zoom, and the room phase 3's value nodes and wires will need.
// Opened by the Cards view's expand button, it is a module of its own: it
// takes the dock's place and the controls' tray's, where the card library is
// (its sections' rail on its left, as the tray's), and the Analysis tray shows
// the glyphs as its outline; a glyph brings its card into view here. The
// spine is one node, moved by its head. Cards dragged in drop in its gaps, or
// beside them into the nearest gap within SNAP. The camera and the spine's
// place are saved with the config (store `cardsSpace`); R never sees them.
//
// Value nodes float beside the spine; wires run from a node's output port to
// the ports of parameter rows (chain.ts), or to a card's header while its
// settings are closed, drawn as curves on an SVG under the cards in world px.
// A wire is lit while the card takes the node's value and faded when the card
// overrides it ("hide overridden" leaves those out). Dragging from a node's
// port wires it (the ports that take its type light up); dragging a wire's end
// off a port moves it to another or, dropped elsewhere, removes it; clicking
// the port of an overridden wire uses it again.
import { createIcons, icons } from 'lucide';
import { store, actions } from '../core/store.ts';
import type { CardsSpace } from '../core/store.ts';
import { TRAY_WIDTH } from './tray.ts';
import { onDrawerLayout } from './drawer.ts';
// @ts-ignore: plain JS module
import { sendToR, isConnected } from '../core/comms.js';
import { editName } from '../ui/rename.ts';
import {
  chainModel, chainHelpers, chainDragging, chainDragKind, cardEl, spine, inputsEl, runAllButton,
  stopButton, gapProblem, dropAt, nextNodeName, closeLibrary, sideLibrary,
} from './chain.ts';
import type { ChainHelpers, ValueNode, Wire } from './chain.ts';

const K_MIN = 0.25;
const K_MAX = 2;
const TOP = 56;          // px above the spine when fitted: the bar
const GRID = 20;         // px between the background's dots at zoom 1
const SNAP = 80;         // px on screen: a drop this near a gap goes there

let frame: HTMLElement | null = null;     // the space and the library beside it
let side: HTMLElement | null = null;      // the library's column
let host: HTMLElement | null = null;      // the space
let world: HTMLElement | null = null;
let node: HTMLElement | null = null;      // the spine
let zoomLabel: HTMLElement | null = null;
let cam: CardsSpace = { x: 0, y: 0, k: 1, spine: [0, 0] };
let saveTimer = 0;
let pendingFocus: string | null = null;
let pendingNode: string | null = null;
let unfollow = () => {};
let place_frame = () => {};
let svg: SVGSVGElement | null = null;
let resize: ResizeObserver | null = null;
const SVG_NS = 'http://www.w3.org/2000/svg';
const NODE_GAP = 100;    // px between value nodes placed for the first time

const el = (tag: string, className = '', text = '') =>
  Object.assign(document.createElement(tag), { className, textContent: text });
const icon = (name: string) => { const i = el('i'); i.setAttribute('data-lucide', name); return i; };
const clampK = (k: number) => Math.min(K_MAX, Math.max(K_MIN, k));
const typing = (t: Element | null) => !!t?.matches('input:not([type=checkbox]):not([type=range]), textarea');

export const spaceOpen = (): boolean => !!host;

export function openSpace(): void {
  const dock = document.getElementById('dock');
  const area = dock?.parentElement;
  if (host || !dock || !area) return;
  closeLibrary();   // the library is beside the space while it is open
  frame = el('div', 'ch-space-frame');
  host = el('div', 'ch-space');
  host.dataset.panel = 'cards-space';   // a hook for tests
  world = el('div', 'ch-space-world');
  host.append(world, el('div', 'ch-space-bar'));
  side = el('div', 'ch-space-side');
  side.style.setProperty('--side-width', `${store.getState().trayWidth ?? TRAY_WIDTH}px`);
  frame.append(host, side);
  area.append(frame);
  // Over the dock and the controls' tray: from the dock's left edge, moved at
  // once as the Analysis tray changes, so nothing is clicked where it was
  place_frame = () => { if (frame) frame.style.left = `${dock.offsetLeft}px`; };
  place_frame();
  unfollow = onDrawerLayout(place_frame);
  window.addEventListener('resize', place_frame);
  bindPan(host);
  bindWheel(host);
  bindDrop(host);
  document.addEventListener('keydown', onKey);
  const saved = store.getState().cardsSpace;
  cam = saved ? { ...saved, spine: [...saved.spine], nodes: { ...saved.nodes } }
    : { x: 0, y: 0, k: 1, spine: [0, 0], nodes: {} };
  host.classList.toggle('ch-hide-over', !!cam.hide);
  host.addEventListener('pointerdown', onPortDown);
  const h = chainHelpers();
  if (h) renderSpace(h);
  if (!saved) fit();
}

export function closeSpace(): void {
  if (!host) return;
  save(true);
  frame?.remove();
  resize?.disconnect();
  unfollow();
  window.removeEventListener('resize', place_frame);
  frame = side = host = world = node = zoomLabel = svg = resize = null;
  document.removeEventListener('keydown', onKey);
}
const closeAndRefresh = () => { closeSpace(); chainHelpers()?.refresh(); };

// Bring a card into view: centred, its top below the bar (once drawn)
export function focusCard(id: string): void {
  pendingFocus = id;
}
// Bring a value node into view (once drawn)
export function focusNode(name: string): void {
  pendingNode = name;
}

export function renderSpace(h: ChainHelpers): void {
  if (!host || !world) return;
  // Keep the box being typed in
  if (typing(document.activeElement) && host.contains(document.activeElement)) return;
  const ch = chainModel();
  renderBar();
  const lib = sideLibrary();
  if (side && lib.parentElement !== side) {
    const head = el('div', 'tray-head');
    head.append(el('span', 'tray-title', 'card library'));
    side.replaceChildren(head, lib);
  }
  node = el('div', 'ch-spine-node');
  const hd = el('div', 'ch-node-hd');
  hd.title = 'drag to move the workflow';
  hd.append(icon('grip-vertical'), el('span', 'ch-node-title', 'workflow'),
    el('span', 'ch-node-count', ch?.ready ? `${ch.cards.length} cards` : ''));
  bindNodeDrag(hd);
  node.append(hd);
  if (!ch?.ready) node.append(el('div', 'panel-note', ch ? 'setting up the worker…' : 'waiting for R…'));
  else node.append(spine('ch-space-list', c => cardEl(c, h),
    'drag cards or a preset here from the card library', false, inputsEl()));
  svg = document.createElementNS(SVG_NS, 'svg');
  svg.classList.add('ch-wires');
  const nodes = (ch?.ready ? ch.nodes ?? [] : []).map((n, i) => valueNodeEl(n, i));
  world.replaceChildren(svg, node, ...nodes);
  createIcons({ icons, root: host });
  place();
  // Wires follow cards opened and closed
  resize?.disconnect();
  resize = new ResizeObserver(() => drawWires());
  resize.observe(node);
  drawWires();
  if (pendingNode) {
    const nb = world.querySelector<HTMLElement>(`.ch-vnode[data-node="${CSS.escape(pendingNode)}"]`);
    pendingNode = null;
    if (nb) {
      const r = host.getBoundingClientRect();
      const b = nb.getBoundingClientRect();
      cam.x += r.width / 2 - (b.left - r.left + b.width / 2);
      cam.y += r.height / 2 - (b.top - r.top + b.height / 2);
      place();
      save();
      nb.classList.add('ch-focus');
    }
  }
  if (pendingFocus) {
    const card = world.querySelector<HTMLElement>(`.ch-card[data-card="${CSS.escape(pendingFocus)}"]`);
    pendingFocus = null;
    if (card) {
      const r = host.getBoundingClientRect();
      const c = card.getBoundingClientRect();
      cam.x += r.width / 2 - (c.left - r.left + c.width / 2);
      cam.y += TOP + 8 - (c.top - r.top);
      place();
      save();
      card.classList.add('ch-focus');
    }
  }
}

function renderBar(): void {
  const bar = host!.querySelector<HTMLElement>('.ch-space-bar')!;
  const btn = (ic: string, title: string, on: () => void, cls = '') => {
    const b = el('button', `an-btn ${cls}`) as HTMLButtonElement;
    b.title = title;
    b.append(icon(ic));
    b.addEventListener('click', on);
    return b;
  };
  zoomLabel = el('span', 'ch-space-zoom');
  bar.replaceChildren(
    el('span', 'ch-space-title', 'analysis cards'), runAllButton(true), stopButton(),
    el('span', 'ch-space-fill'),
    btn('minus', 'zoom out', () => zoomBy(1 / 1.25)), zoomLabel, btn('plus', 'zoom in', () => zoomBy(1.25)),
    btn('scan', 'fit the workflow in view', fit, 'ch-space-fit'),
    btn(cam.hide ? 'eye-off' : 'eye', cam.hide ? 'show overridden wires' : 'hide overridden wires', () => {
      cam.hide = !cam.hide;
      host?.classList.toggle('ch-hide-over', cam.hide);
      save();
      renderBar();
      createIcons({ icons, root: host! });
    }, 'ch-space-hide' + (cam.hide ? ' active' : '')),
    btn('minimize-2', 'close the space (Escape)', closeAndRefresh, 'ch-space-close'));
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
  const put = () => actions.setCardsSpace({ ...cam, spine: [...cam.spine], nodes: { ...cam.nodes } });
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
  const boxes = [node, ...world.querySelectorAll<HTMLElement>('.ch-vnode')];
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

function onKey(e: KeyboardEvent): void {
  if (e.key !== 'Escape' || typing(document.activeElement) || document.activeElement?.matches('select')) return;
  closeAndRefresh();
}

// A drag on the background pans, as does the middle button anywhere
function bindPan(h: HTMLElement): void {
  h.addEventListener('pointerdown', e => {
    const t = e.target as HTMLElement;
    if (!(e.button === 1 || (e.button === 0 && (t === host || t === world)))) return;
    e.preventDefault();
    h.setPointerCapture(e.pointerId);
    h.classList.add('ch-panning');
    const x0 = e.clientX - cam.x;
    const y0 = e.clientY - cam.y;
    const move = (m: PointerEvent) => { cam.x = m.clientX - x0; cam.y = m.clientY - y0; place(); };
    const up = () => {
      h.classList.remove('ch-panning');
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
// pointer; a card's own scrolling box keeps the wheel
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

// A card dragged over the space, not over a gap: the nearest gap within SNAP
function bindDrop(h: HTMLElement): void {
  let target: HTMLElement | null = null;
  const clear = () => { target?.classList.remove('ch-over'); target = null; };
  h.addEventListener('dragover', e => {
    if (!chainDragging() || e.defaultPrevented) return;   // a gap took it
    if (chainDragKind() === 'node') {
      if (!(e.target as HTMLElement).closest?.('.ch-gap')) e.preventDefault();
      return;
    }
    // Over a gap, the gap decides; far from every gap, nothing takes it
    if ((e.target as HTMLElement).closest?.('.ch-gap')) { clear(); return; }
    let best: HTMLElement | null = null;
    let bd = SNAP;
    for (const g of world?.querySelectorAll<HTMLElement>('.ch-gap') ?? []) {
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
    best.classList.add('ch-over');
  });
  h.addEventListener('dragleave', e => { if (e.target === host) clear(); });
  h.addEventListener('drop', e => {
    if (chainDragKind() === 'node') {
      e.preventDefault();
      const name = nextNodeName();
      cam.nodes = { ...cam.nodes, [name]: toWorld(e.clientX, e.clientY) };
      save(true);
      sendToR('chain_node_add', { name });
      return;
    }
    if (!target) return;
    e.preventDefault();
    const at = Number(target.dataset.at);
    clear();
    dropAt(at);
  });
}

// Its tray closed, the space goes too
store.subscribe(s => s.drawer, d => { if (!d) closeSpace(); });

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
  if (name !== current && (chainModel()?.nodes ?? []).some(n => n.name === name)) return 'taken';
  return null;
}

function valueNodeEl(n: ValueNode, i: number): HTMLElement {
  const box = el('div', 'ch-vnode' + (n.type ? '' : ' ch-vnode-untyped'));
  box.dataset.node = n.name;
  const [x, y] = nodePos(n.name, i);
  box.style.left = `${x}px`;
  box.style.top = `${y}px`;
  const hd = el('div', 'ch-vnode-hd');
  hd.title = 'drag to move';
  const name = el('span', 'ch-vnode-name', n.name);
  name.title = 'double-click to rename';
  name.addEventListener('dblclick', e => {
    e.stopPropagation();
    editName(name, n.name, v => nameProblem(v, n.name), to => {
      if (cam.nodes?.[n.name]) { cam.nodes[to] = cam.nodes[n.name]; delete cam.nodes[n.name]; save(true); }
      sendToR('chain_node_rename', { name: n.name, to });
    }, () => {});
  });
  const rm = el('button', 'an-btn ch-remove') as HTMLButtonElement;
  rm.title = 'remove this value and its wires';
  rm.append(icon('x'));
  rm.disabled = !isConnected();
  rm.addEventListener('click', e => {
    e.stopPropagation();
    if (cam.nodes) { delete cam.nodes[n.name]; save(true); }
    sendToR('chain_node_remove', { name: n.name });
  });
  const ic = icon('variable');
  hd.append(ic, name, el('span', 'ch-vnode-type', n.type ?? 'no type yet'), rm);
  bindNodeMove(hd, box, n.name);
  const input = el('input', 'an-sel ch-vnode-value') as HTMLInputElement;
  input.type = 'text';
  input.spellcheck = false;
  input.value = n.value ?? '';
  input.placeholder = n.type ? (n.type === 'range' ? 'from:to' : 'value') : 'wire it to a parameter first';
  input.disabled = !n.type || !isConnected();
  const commit = () => {
    const v = input.value.trim();
    if (v && v !== (n.value ?? '')) sendToR('chain_node_set', { name: n.name, value: v });
  };
  input.addEventListener('keydown', e => { e.stopPropagation(); if (e.key === 'Enter') input.blur(); });
  input.addEventListener('change', commit);
  const ws = (chainModel()?.wires ?? []).filter(w => w.node === n.name);
  const over = ws.filter(w => w.override).length;
  const uses = el('div', 'ch-vnode-uses', !ws.length ? 'not wired' :
    `${ws.length - over} used` + (over ? `, ${over} overridden` : ''));
  const out = el('span', 'ch-port ch-port-out');
  out.dataset.node = n.name;
  out.title = 'drag to a parameter\'s port to wire this value into it';
  box.append(hd, input, uses, out);
  return box;
}

// A node's head moves it
function bindNodeMove(hd: HTMLElement, box: HTMLElement, name: string): void {
  hd.addEventListener('pointerdown', e => {
    if (e.button !== 0 || (e.target as HTMLElement).closest('button, input')) return;
    e.preventDefault();
    e.stopPropagation();
    hd.setPointerCapture(e.pointerId);
    const [sx, sy] = [box.offsetLeft, box.offsetTop];
    const x0 = e.clientX;
    const y0 = e.clientY;
    const move = (m: PointerEvent) => {
      const p: [number, number] = [Math.round(sx + (m.clientX - x0) / cam.k), Math.round(sy + (m.clientY - y0) / cam.k)];
      box.style.left = `${p[0]}px`;
      box.style.top = `${p[1]}px`;
      cam.nodes = { ...cam.nodes, [name]: p };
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
  world?.querySelector(`.ch-vnode[data-node="${CSS.escape(node)}"] .ch-port-out`) ?? null;
// A wire's end: its parameter's port, or the card's header while that is closed
function inAnchor(w: Wire): [number, number] | null {
  const card = world?.querySelector(`.ch-space-list .ch-card[data-card="${CSS.escape(w.card)}"]`);
  if (!card) return null;
  return anchor(card.querySelector(`.ch-port[data-param="${CSS.escape(w.param)}"]`)) ??
    anchor(card.querySelector('.ch-port-head')) ?? anchor(card.querySelector('.ch-hd'), true);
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
  for (const w of chainModel()?.wires ?? []) {
    const a = anchor(outPort(w.node));
    const b = inAnchor(w);
    if (!a || !b) continue;
    const p = pathEl(curve(a, b), `ch-wire-path ${w.override ? 'ch-wire-over' : 'ch-wire-used'}`);
    p.dataset.node = w.node;
    p.dataset.card = w.card;
    p.dataset.param = w.param;
    svg.append(p);
  }
  if (keep) svg.append(keep);
}

// A drag from a node's output port, or from the port at a wire's end
function onPortDown(e: PointerEvent): void {
  if (e.button !== 0) return;
  const port = (e.target as HTMLElement).closest<HTMLElement>('.ch-port');
  if (!port || !world?.contains(port) || !isConnected()) return;
  let node: string | undefined;
  let from: { card: string; param: string } | null = null;
  if (port.classList.contains('ch-port-out')) node = port.dataset.node;
  else {
    const w = (chainModel()?.wires ?? []).find(x => x.card === port.dataset.card && x.param === port.dataset.param);
    if (!w) return;
    node = w.node;
    from = { card: w.card, param: w.param };
  }
  if (!node) return;
  e.preventDefault();
  e.stopPropagation();
  wireDrag(node, from, e);
}

function wireDrag(node: string, from: { card: string; param: string } | null, e: PointerEvent): void {
  const nd = chainModel()?.nodes?.find(n => n.name === node);
  const takes = (p: HTMLElement) => !nd?.type || (p.dataset.types ?? '').split(' ').includes(nd.type);
  const ports = [...world!.querySelectorAll<HTMLElement>('.ch-space-list .ch-port[data-param]')];
  for (const p of ports) p.classList.add(takes(p) ? 'ch-port-ok' : 'ch-port-no');
  host!.classList.add('ch-wiring');
  const a = anchor(outPort(node));
  temp = pathEl('', 'ch-wire-path ch-wire-temp');
  svg?.append(temp);
  // The wire picked up leaves its port while it is dragged
  const picked = from ? svg?.querySelector<SVGPathElement>(
    `path[data-card="${CSS.escape(from.card)}"][data-param="${CSS.escape(from.param)}"]`) : null;
  picked?.classList.add('ch-wire-lifted');
  const x0 = e.clientX;
  const y0 = e.clientY;
  let moved = false;
  let over: HTMLElement | null = null;
  const at = (m: PointerEvent) => document.elementFromPoint(m.clientX, m.clientY)
    ?.closest<HTMLElement>('.ch-space-list .ch-port[data-param]') ?? null;
  const move = (m: PointerEvent) => {
    moved ||= Math.hypot(m.clientX - x0, m.clientY - y0) > 4;
    if (a && temp) temp.setAttribute('d', curve(a, toWorldF(m.clientX, m.clientY)));
    const p = at(m);
    if (p !== over) { over?.classList.remove('ch-port-hover'); over = p; p?.classList.add('ch-port-hover'); }
  };
  const up = (m: PointerEvent) => {
    window.removeEventListener('pointermove', move);
    window.removeEventListener('pointerup', up);
    window.removeEventListener('pointercancel', cancel);
    const p = at(m);
    finish();
    if (from && !moved) {
      // A click on the port of an overridden wire uses it again
      const w = chainModel()?.wires?.find(x => x.card === from!.card && x.param === from!.param);
      if (w?.override) sendToR('chain_override', { id: from.card, param: from.param, on: false });
      return;
    }
    if (p && takes(p)) {
      const to = { card: p.dataset.card!, param: p.dataset.param! };
      if (from && from.card === to.card && from.param === to.param) return;
      sendToR('chain_connect', { node, id: to.card, param: to.param });
      if (from) sendToR('chain_disconnect', { id: from.card, param: from.param });
    } else if (from && moved) sendToR('chain_disconnect', { id: from.card, param: from.param });
  };
  const cancel = () => {
    window.removeEventListener('pointermove', move);
    window.removeEventListener('pointerup', up);
    window.removeEventListener('pointercancel', cancel);
    finish();
  };
  const finish = () => {
    for (const p of ports) p.classList.remove('ch-port-ok', 'ch-port-no', 'ch-port-hover');
    host?.classList.remove('ch-wiring');
    picked?.classList.remove('ch-wire-lifted');
    temp?.remove();
    temp = null;
  };
  window.addEventListener('pointermove', move);
  window.addEventListener('pointerup', up);
  window.addEventListener('pointercancel', cancel);
}
