// The tooltip of a cell drawn as a dot or mark (render/marks.ts), found on the
// CPU once the pointer rests. deck.gl's own hover picking draws every pickable
// instance and reads the pixel back on each frame the mouse moves, which
// stalls panning with millions of dots, so the mark layers
// are not pickable. Polygon fills keep deck.gl's picking: their count is held
// to polygons_max_cells.
import { state } from '../core/state.js';
import type { SpatialView } from '../spatial/current.ts';
// @ts-ignore: plain JS module
import { clientToWorld } from './dom.js';
// @ts-ignore: plain JS module
import { showCellTooltip, hideCellTooltip } from './tooltip.js';

// The pointer rests this long before the cell under it is looked up
export const HOVER_REST_MS = 100;

/** A run of the cell table, with the box its cells lie in (none: anywhere) */
export interface CellRun {
  offset: number;
  n: number;
  xmin?: number; xmax?: number; ymin?: number; ymax?: number;
}

/** The cells drawn as marks in the last frame (render/render.js), with the
 *  radius a mark covers in data units; thinned (render/marks.ts dotShare()),
 *  only those whose rank is at most `share` */
export interface HoverTargets { runs: CellRun[]; radius: number; ranks?: ArrayLike<number> | null; share?: number }

// Per spatial view: each draws its own cells (adr/0046)
const targets = new WeakMap<object, HoverTargets>();
export function setHoverTargets(view: object, t: HoverTargets | null): void {
  if (t) targets.set(view, t); else targets.delete(view);
}

/** Index of the cell nearest (x, y) within `radius` among `runs` of
 *  `positions` (x, y pairs), or -1. A run whose box is farther than
 *  `radius` is skipped; on a tie the later cell wins, as it draws on top.
 *  With `ranks`, cells ranked over `share` are not drawn and not found. */
export function nearestCell(positions: ArrayLike<number>, runs: CellRun[],
    x: number, y: number, radius: number, ranks: ArrayLike<number> | null = null, share = 1): number {
  let best = -1, bestD = radius * radius;
  for (const r of runs) {
    if (r.xmin != null && (x < r.xmin! - radius || x > r.xmax! + radius ||
        y < r.ymin! - radius || y > r.ymax! + radius)) continue;
    const end = (r.offset + r.n) * 2;
    for (let k = r.offset * 2; k < end; k += 2) {
      const dx = positions[k] - x, dy = positions[k + 1] - y;
      const d = dx * dx + dy * dy;
      if (d <= bestD && !(ranks && ranks[k / 2] > share)) { bestD = d; best = k / 2; }
    }
  }
  return best;
}

/** Shows the tooltip of the mark under a resting pointer; a move hides it */
export function attachCellHover(view: SpatialView): void {
  const { canvas, signal } = view;
  let timer = 0, ours = false;
  const drop = () => {
    clearTimeout(timer);
    if (ours) { ours = false; hideCellTooltip(); }
  };
  const look = (clientX: number, clientY: number) => {
    const vs = view.viewState, t = targets.get(view);
    if (!t || !vs || !state.cellPositions) return;
    const [x, y] = clientToWorld(clientX, clientY, canvas, vs);
    const idx = nearestCell(state.cellPositions, t.runs, x, y, t.radius, t.ranks, t.share);
    if (idx < 0) return;
    const r = canvas.getBoundingClientRect();
    showCellTooltip(idx, clientX - r.left, clientY - r.top, view);
    ours = true;
  };
  canvas.addEventListener('mousemove', e => {
    drop();
    if (e.buttons) return;
    const { clientX, clientY } = e;
    timer = window.setTimeout(() => look(clientX, clientY), HOVER_REST_MS);
  }, { signal });
  canvas.addEventListener('mouseleave', drop, { signal });
  canvas.addEventListener('mousedown', drop, { signal });
  canvas.addEventListener('wheel', drop, { signal, passive: true });
  signal.addEventListener('abort', () => clearTimeout(timer));
}
