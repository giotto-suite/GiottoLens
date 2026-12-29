// The thumbnail of the object shown (adr/0048): the main spatial view as it
// is, scaled down, sent to R a moment after the last render and when the page
// is hidden, so a project's page shows each object as it was last left. The
// overlays (toolbar, scale bar, map) are not in it: they are not on the canvas.
import { askR, isConnected } from '../core/comms.js';
import { mainView } from '../spatial/current.ts';
import { registering } from './registration.ts';
import { viewExtent } from '../render/samples.ts';
// @ts-ignore: plain JS module
import { viewportSize } from './dom.js';

export const THUMB_W = 400, THUMB_H = 200;    // .thumb_size in R/thumbnails.R
const SETTLE = 1500;                          // ms without a render

interface Size { width: number; height: number }
interface Box extends Size { x: number; y: number }
interface Extent { xmin: number; xmax: number; ymin: number; ymax: number }

/**
 * The part of a `vp` sized view to show, in its pixels: the data with a little
 * room, when all of it is in view; zoomed in, or away from it, the middle of
 * the view in the thumbnail's shape
 */
export function thumbSource(vp: Size, viewState: { zoom: number; target: number[] }, ext: Extent): Box {
  const k = Math.pow(2, viewState.zoom);
  const [cx, cy] = viewState.target;
  const left = vp.width / 2 + (ext.xmin - cx) * k, right = vp.width / 2 + (ext.xmax - cx) * k;
  const top = vp.height / 2 - (ext.ymax - cy) * k, bottom = vp.height / 2 - (ext.ymin - cy) * k;
  if (left >= -1 && top >= -1 && right <= vp.width + 1 && bottom <= vp.height + 1) {
    const pad = 0.03 * Math.max(right - left, bottom - top);
    const x = Math.max(0, left - pad), y = Math.max(0, top - pad);
    return { x, y, width: Math.min(vp.width, right + pad) - x, height: Math.min(vp.height, bottom + pad) - y };
  }
  const width = Math.min(vp.width, vp.height * THUMB_W / THUMB_H);
  const height = width * THUMB_H / THUMB_W;
  return { x: (vp.width - width) / 2, y: (vp.height - height) / 2, width, height };
}

/** Where a `w` x `h` part goes in the thumbnail: whole, centred */
export function fitThumb(w: number, h: number): Box {
  const k = Math.min(THUMB_W / w, THUMB_H / h);
  const width = Math.max(1, Math.round(w * k)), height = Math.max(1, Math.round(h * k));
  return { x: Math.round((THUMB_W - width) / 2), y: Math.round((THUMB_H - height) / 2), width, height };
}

let timer: ReturnType<typeof setTimeout> | undefined;
let due = false;
let last = '';

function capture(): string | null {
  const view = mainView();
  if (!view?.deck || !view.viewState || !view.root.clientWidth || registering()) return null;
  view.deck.redraw('thumbnail');
  const { canvas } = view;
  if (!canvas.width || !canvas.height) return null;
  const out = document.createElement('canvas');
  out.width = THUMB_W;
  out.height = THUMB_H;
  const g = out.getContext('2d');
  if (!g) return null;
  g.fillStyle = getComputedStyle(view.root).getPropertyValue('--bg-0').trim() || '#000';
  g.fillRect(0, 0, THUMB_W, THUMB_H);
  g.imageSmoothingQuality = 'high';
  const vp = viewportSize(view);
  const from = thumbSource(vp, view.viewState, viewExtent(view));
  const at = fitThumb(from.width, from.height);
  const dx = canvas.width / vp.width, dy = canvas.height / vp.height;
  g.drawImage(canvas, from.x * dx, from.y * dy, from.width * dx, from.height * dy,
    at.x, at.y, at.width, at.height);
  return out.toDataURL('image/png');
}

function send() {
  clearTimeout(timer);
  if (!due || !isConnected()) return;
  due = false;
  try {
    const png = capture();
    if (!png || png === last) return;
    last = png;
    // Not worth a message: a project that cannot be written to keeps none
    askR('thumbnail', { png }).catch(() => { last = ''; });
  } catch { /* a lost WebGL context: the next render tries again */ }
}

/** After each render (render/schedule.js) */
export function noteThumbnail(): void {
  due = true;
  clearTimeout(timer);
  timer = setTimeout(send, SETTLE);
}

if (typeof document !== 'undefined')
  document.addEventListener('visibilitychange', () => { if (document.visibilityState === 'hidden') send(); });
