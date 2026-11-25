// The cards' space (experimental): the chain over the views at full size, to
// pan and zoom, and the room phase 3's value nodes and wires will need.
// Opened by the Cards view's expand button; the Analysis tray then shows the
// glyphs as its outline, and a glyph brings its card into view here. The
// spine is one node, moved by its head. Cards dragged in drop in its gaps, or
// beside them into the nearest gap within SNAP. The camera and the spine's
// place are saved with the config (store `cardsSpace`); R never sees them.
import { createIcons, icons } from 'lucide';
import { store, actions } from '../core/store.ts';
import type { CardsSpace } from '../core/store.ts';
import {
  chainModel, chainHelpers, chainDragging, cardEl, spine, inputsEl, runAllButton, stopButton, libButton,
  gapProblem, dropAt,
} from './chain.ts';
import type { ChainHelpers } from './chain.ts';

const K_MIN = 0.25;
const K_MAX = 2;
const TOP = 56;          // px above the spine when fitted: the bar
const GRID = 20;         // px between the background's dots at zoom 1
const SNAP = 80;         // px on screen: a drop this near a gap goes there

let host: HTMLElement | null = null;
let world: HTMLElement | null = null;
let node: HTMLElement | null = null;      // the spine
let zoomLabel: HTMLElement | null = null;
let cam: CardsSpace = { x: 0, y: 0, k: 1, spine: [0, 0] };
let saveTimer = 0;
let pendingFocus: string | null = null;

const el = (tag: string, className = '', text = '') =>
  Object.assign(document.createElement(tag), { className, textContent: text });
const icon = (name: string) => { const i = el('i'); i.setAttribute('data-lucide', name); return i; };
const clampK = (k: number) => Math.min(K_MAX, Math.max(K_MIN, k));
const typing = (t: Element | null) => !!t?.matches('input:not([type=checkbox]):not([type=range]), textarea');

export const spaceOpen = (): boolean => !!host;

export function openSpace(): void {
  const dock = document.getElementById('dock');
  if (host || !dock) return;
  host = el('div', 'ch-space');
  host.dataset.panel = 'cards-space';   // a hook for tests
  world = el('div', 'ch-space-world');
  host.append(world, el('div', 'ch-space-bar'));
  dock.append(host);
  bindPan(host);
  bindWheel(host);
  bindDrop(host);
  document.addEventListener('keydown', onKey);
  const saved = store.getState().cardsSpace;
  cam = saved ? { ...saved, spine: [...saved.spine] } : { x: 0, y: 0, k: 1, spine: [0, 0] };
  const h = chainHelpers();
  if (h) renderSpace(h);
  if (!saved) fit();
}

export function closeSpace(): void {
  if (!host) return;
  save(true);
  host.remove();
  host = world = node = zoomLabel = null;
  document.removeEventListener('keydown', onKey);
}
const closeAndRefresh = () => { closeSpace(); chainHelpers()?.refresh(); };

// Bring a card into view: centred, its top below the bar (once drawn)
export function focusCard(id: string): void {
  pendingFocus = id;
}

export function renderSpace(h: ChainHelpers): void {
  if (!host || !world) return;
  // Keep the box being typed in
  if (typing(document.activeElement) && host.contains(document.activeElement)) return;
  const ch = chainModel();
  renderBar();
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
  world.replaceChildren(node);
  createIcons({ icons, root: host });
  place();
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
    el('span', 'ch-space-title', 'analysis cards'), runAllButton(true), stopButton(), libButton(true),
    el('span', 'ch-space-fill'),
    btn('minus', 'zoom out', () => zoomBy(1 / 1.25)), zoomLabel, btn('plus', 'zoom in', () => zoomBy(1.25)),
    btn('scan', 'fit the workflow in view', fit, 'ch-space-fit'),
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
  const put = () => actions.setCardsSpace({ ...cam, spine: [...cam.spine] });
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

// The workflow centred, its top below the bar, at most full size
function fit(): void {
  if (!host || !node) return;
  const r = host.getBoundingClientRect();
  const w = node.offsetWidth;
  const h = node.offsetHeight;
  const k = clampK(Math.min(1, (r.width - 80) / w, (r.height - TOP - 24) / h));
  cam.k = k;
  cam.x = (r.width - w * k) / 2 - cam.spine[0] * k;
  cam.y = TOP - cam.spine[1] * k;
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
    if (!target) return;
    e.preventDefault();
    const at = Number(target.dataset.at);
    clear();
    dropAt(at);
  });
}

// Its tray closed, the space goes too
store.subscribe(s => s.drawer, d => { if (!d) closeSpace(); });
