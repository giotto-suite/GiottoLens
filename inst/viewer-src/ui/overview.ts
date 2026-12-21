// The spatial view's overview: a small map of what the view shows (the data's
// whole extent, or with a giottoMulti its sample's) at the bottom right, the cells' density as its backdrop and a box for the part in
// view. A press or drag on it centres the camera there at the same zoom.
// Preference `overview` ("off") hides it; so does a pane too small to hold it
// and registration's split view.
//
// updateOverview() runs after each render (render/schedule.js), so camera
// moves, resizes and the cells' arrival all reach it. It moves one box per
// frame; the backdrop is drawn again only when the cells, the overview's size
// or the theme change.
import { state } from '../core/state.js';
import { prefs } from '../core/prefs.ts';
// @ts-ignore: plain JS module
import { viewportSize } from './dom.js';
import type { SpatialView } from '../spatial/current.ts';
import { viewCellRange, viewExtent } from '../render/samples.ts';

export interface Extent { xmin: number; xmax: number; ymin: number; ymax: number }
/** The overview's size in CSS pixels and its CSS pixels per data unit */
export interface OverviewLayout { width: number; height: number; scale: number }
export interface Rect { left: number; top: number; width: number; height: number }

const MAX_W = 160, MAX_H = 120;   // CSS px
const PANE_SHARE = 0.3;           // at most this share of the pane each way
const MIN_SIDE = 40;              // smaller than this on both sides: not shown

/** The overview's size for extent `ext` in a pane `pane` big, or null when it does not fit */
export function overviewLayout(ext: Extent, pane: { width: number; height: number }): OverviewLayout | null {
  const w = ext.xmax - ext.xmin, h = ext.ymax - ext.ymin;
  if (!(w > 0) || !(h > 0)) return null;
  const maxW = Math.min(MAX_W, pane.width * PANE_SHARE);
  const maxH = Math.min(MAX_H, pane.height * PANE_SHARE);
  const scale = Math.min(maxW / w, maxH / h);
  const width = Math.max(1, Math.round(w * scale)), height = Math.max(1, Math.round(h * scale));
  if (Math.max(width, height) < MIN_SIDE) return null;
  return { width, height, scale };
}

/** The data point at overview pixel (px, py); y is up in the data, down on screen */
export function overviewToWorld(ext: Extent, lay: OverviewLayout, px: number, py: number): [number, number] {
  return [ext.xmin + px / lay.scale, ext.ymax - py / lay.scale];
}

/**
 * The part of the data a `vp` sized view at `viewState` shows, in overview
 * pixels, cut to the overview; null when none of it is in the extent
 */
export function viewRect(ext: Extent, lay: OverviewLayout, viewState: any,
                         vp: { width: number; height: number }): Rect | null {
  const k = Math.pow(2, viewState.zoom);
  const [cx, cy] = viewState.target;
  const hw = vp.width / 2 / k, hh = vp.height / 2 / k;
  const left = Math.max(0, (cx - hw - ext.xmin) * lay.scale);
  const right = Math.min(lay.width, (cx + hw - ext.xmin) * lay.scale);
  const top = Math.max(0, (ext.ymax - (cy + hh)) * lay.scale);
  const bottom = Math.min(lay.height, (ext.ymax - (cy - hh)) * lay.scale);
  if (right <= left || bottom <= top) return null;
  return { left, top, width: right - left, height: bottom - top };
}

/**
 * Opacity 0-255 per pixel of a `w` x `h` raster of the cells' density over
 * `ext` (rows top down), on a log scale so sparse tissue still shows
 */
export function densityAlpha(x: ArrayLike<number>, y: ArrayLike<number>, n: number,
                             ext: Extent, w: number, h: number): Uint8ClampedArray {
  const counts = new Uint32Array(w * h);
  const sx = w / (ext.xmax - ext.xmin), sy = h / (ext.ymax - ext.ymin);
  let max = 0;
  for (let i = 0; i < n; i++) {
    const c = Math.floor((x[i] - ext.xmin) * sx), r = Math.floor((ext.ymax - y[i]) * sy);
    if (c < 0 || c >= w || r < 0 || r >= h) continue;
    const v = ++counts[r * w + c];
    if (v > max) max = v;
  }
  const out = new Uint8ClampedArray(w * h);
  if (!max) return out;
  const norm = 1 / Math.log1p(max);
  // At least a third opaque where there is a cell, so lone cells show
  for (let p = 0; p < out.length; p++)
    if (counts[p]) out[p] = 85 + 170 * Math.log1p(counts[p]) * norm;
  return out;
}

interface Parts { root: HTMLElement; canvas: HTMLCanvasElement; box: HTMLElement }
interface Drawn { cells: unknown; sample: number | null; width: number; height: number; dpr: number; theme: string }

const parts = new WeakMap<SpatialView, Parts>();
const drawn = new WeakMap<SpatialView, Drawn>();
const layouts = new WeakMap<SpatialView, OverviewLayout>();

/** Builds `view`'s overview; `move(viewState)` moves its camera */
export function attachOverview(view: SpatialView, move: (viewState: any) => void): void {
  const root = document.createElement('div');
  root.className = 'overview';
  root.dataset.el = 'overview';
  root.title = 'overview: click or drag to move the view';
  root.style.display = 'none';
  const canvas = document.createElement('canvas');
  const box = document.createElement('div');
  box.className = 'overview-box';
  root.append(canvas, box);
  view.root.append(root);
  view.el.overview = root;
  parts.set(view, { root, canvas, box });

  // Centres the camera on the point under the pointer, keeping the zoom
  const centre = (e: PointerEvent) => {
    const lay = layouts.get(view), ext = state.manifest && viewExtent(view);
    if (!lay || !ext || !view.viewState) return;
    const r = root.getBoundingClientRect();
    const px = Math.min(Math.max(e.clientX - r.left, 0), lay.width);
    const py = Math.min(Math.max(e.clientY - r.top, 0), lay.height);
    const [x, y] = overviewToWorld(ext, lay, px, py);
    move({ ...view.viewState, target: [x, y, 0] });
  };
  let dragging = false;
  const opts = { signal: view.signal };
  root.addEventListener('pointerdown', e => {
    if (e.button !== 0) return;
    e.stopPropagation();
    e.preventDefault();
    dragging = true;
    try { root.setPointerCapture(e.pointerId); } catch { /* a pointer gone already: no drag */ }
    root.classList.add('dragging');
    centre(e);
  }, opts);
  root.addEventListener('pointermove', e => { if (dragging) centre(e); }, opts);
  const end = (e: PointerEvent) => {
    if (!dragging) return;
    dragging = false;
    root.classList.remove('dragging');
    if (root.hasPointerCapture(e.pointerId)) root.releasePointerCapture(e.pointerId);
  };
  root.addEventListener('pointerup', end, opts);
  root.addEventListener('pointercancel', end, opts);
  // Tools listen on window for mouse buttons: the overview's are its own
  for (const t of ['mousedown', 'mouseup', 'click', 'dblclick'] as const)
    root.addEventListener(t, e => e.stopPropagation(), opts);
  root.addEventListener('wheel', e => e.preventDefault(), { ...opts, passive: false });
}

// The map's height, which places what sits above it (the transcript lasso's
// panel): a change is announced on the view, as 'overview-height'
function setOverviewHeight(view: SpatialView, h: string | null): void {
  if (view.root.style.getPropertyValue('--overview-h') === (h ?? '')) return;
  if (h) view.root.style.setProperty('--overview-h', h);
  else view.root.style.removeProperty('--overview-h');
  view.root.dispatchEvent(new Event('overview-height'));
}

/** Shows `view`'s overview as its camera and the preference have it */
export function updateOverview(view: SpatialView): void {
  const p = parts.get(view);
  if (!p) return;
  const ext: Extent | undefined = state.manifest ? viewExtent(view) : undefined;
  const vp = viewportSize(view);
  const lay = prefs().overview === 'off' || !ext || !view.viewState || !vp.width ? null
    : overviewLayout(ext, vp);
  if (!lay) {
    if (p.root.style.display !== 'none') {
      p.root.style.display = 'none';
      setOverviewHeight(view, null);
    }
    layouts.delete(view);
    return;
  }
  layouts.set(view, lay);
  p.root.style.display = '';
  setOverviewHeight(view, `${lay.height}px`);
  drawBackdrop(view, p, ext!, lay);
  const r = viewRect(ext!, lay, view.viewState, vp);
  if (!r) { p.box.style.display = 'none'; return; }
  const s = p.box.style;
  s.display = '';
  s.transform = `translate(${r.left}px, ${r.top}px)`;
  s.width = `${r.width}px`;
  s.height = `${r.height}px`;
}

// The cells' density in the theme's text colour, at the screen's resolution
function drawBackdrop(view: SpatialView, p: Parts, ext: Extent, lay: OverviewLayout): void {
  const dpr = window.devicePixelRatio || 1;
  const theme = `${document.documentElement.dataset.theme ?? ''}/${document.documentElement.dataset.tone ?? ''}`;
  const last = drawn.get(view);
  if (last && last.cells === state.cells && last.sample === view.sample && last.width === lay.width && last.height === lay.height
      && last.dpr === dpr && last.theme === theme) return;
  drawn.set(view, { cells: state.cells, sample: view.sample, width: lay.width, height: lay.height, dpr, theme });

  const c = p.canvas;
  p.root.style.width = `${lay.width}px`;
  p.root.style.height = `${lay.height}px`;
  c.width = Math.round(lay.width * dpr);
  c.height = Math.round(lay.height * dpr);
  const ctx = c.getContext('2d');
  if (!ctx) return;
  ctx.clearRect(0, 0, c.width, c.height);
  const cells = state.cells;
  if (!cells?.n) return;
  const [from, to] = viewCellRange(view);
  const alpha = densityAlpha(cells.x.subarray(from, to), cells.y.subarray(from, to), to - from,
    ext, c.width, c.height);
  const img = ctx.createImageData(c.width, c.height);
  for (let i = 0; i < alpha.length; i++) {
    const o = i * 4;
    img.data[o] = img.data[o + 1] = img.data[o + 2] = 255;
    img.data[o + 3] = alpha[i];
  }
  ctx.putImageData(img, 0, 0);
  // Tinted with the overview's text colour, which follows the theme
  ctx.globalCompositeOperation = 'source-in';
  ctx.fillStyle = getComputedStyle(p.root).color || '#adbac7';
  ctx.fillRect(0, 0, c.width, c.height);
  ctx.globalCompositeOperation = 'source-over';
}
