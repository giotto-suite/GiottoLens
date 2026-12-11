// Timings the performance monitor (perf/monitor.ts) collects while it is on:
// the time spent building the spatial view's layers, and deck.gl's metrics
let on = false;
let renderMs = 0;
let deckMetrics: Record<string, number> | null = null;

export const perfOn = (): boolean => on;
export function setPerfOn(v: boolean): void { on = v; renderMs = 0; }

/** Adds `ms` to the layer build time of the current frame */
export function noteRender(ms: number): void { if (on) renderMs += ms; }
/** The layer build time since the last call */
export function takeRenderMs(): number { const v = renderMs; renderMs = 0; return v; }

let swaps = 0;
/** Adds `n` polygon tiles that changed outline level (render/poly-swap.ts) */
export function noteSwaps(n: number): void { if (on) swaps += n; }
/** The tiles that changed level since the last call */
export function takeSwaps(): number { const v = swaps; swaps = 0; return v; }

let lodTol = 0;
/** The outline level wanted this frame, in µm; 0 for outlines in full */
export function noteLod(tol: number): void { lodTol = tol; }
export const lastLod = (): number => lodTol;

let lodPx = 0;
/** The largest outline error on screen this frame, in pixels (render/poly-swap.ts) */
export function noteLodPx(px: number): void { if (on) lodPx = Math.max(lodPx, px); }
/** That error since the last call */
export function takeLodPx(): number { const v = lodPx; lodPx = 0; return v; }

/** deck.gl's metrics, sent once a second (Deck `_onMetrics`) */
export function noteDeckMetrics(m: Record<string, number>): void { if (on) deckMetrics = { ...m }; }
export const lastDeckMetrics = (): Record<string, number> | null => deckMetrics;

// How cells with polygons are drawn, for comparing the methods in one session:
// 'simplified', outlines at every zoom, simplified by zoom level; 'outlines',
// outlines at every zoom in full.
// `tileCache` off: only the tiles in view load, and they are dropped when
// they leave it. Kept for the page only: a reload draws the usual way again.
export type DrawMode = 'simplified' | 'outlines';
export const DRAW_MODES: DrawMode[] = ['simplified', 'outlines'];
let mode: DrawMode = 'simplified';
let cacheOn = true;

export const drawMode = (): DrawMode => mode;
export const tileCache = (): boolean => cacheOn;
export function setDrawMode(m: DrawMode, cache: boolean = cacheOn): void {
  mode = m;
  cacheOn = cache;
}

// Whether deck.gl picks the cell marks (render/marks.ts cellMarkLayer()) on
// every frame the mouse moves, as before ui/cell-hover.ts; for measuring what
// that costs (benchmark `pick`). Kept for the page only.
let cellPick = false;
export const cellPicking = (): boolean => cellPick;
export function setCellPicking(on: boolean): void { cellPick = on; }

// deck.gl drew a frame (spatial/view.ts onAfterRender): the pan leg's input
// delay is measured to it (perf/pan.ts)
let onDraw: ((now: number) => void) | null = null;
export function onDeckDraw(fn: ((now: number) => void) | null): void { onDraw = fn; }
export function noteDeckDraw(): void { onDraw?.(performance.now()); }

// The cell tooltip's lookups of the cell under the pointer (ui/cell-hover.ts), ms
let lookups: number[] = [];
export function noteLookup(ms: number): void { if (on) lookups.push(ms); }
export function takeLookups(): number[] { const v = lookups; lookups = []; return v; }
