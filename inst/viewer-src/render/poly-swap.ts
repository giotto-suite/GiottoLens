// Which outline level each polygon tile draws this frame. A tile keeps the
// level it shows until the level wanted is built (data/poly-levels.ts); then
// at most `budget` tiles a frame change level, nearest the view center first,
// since deck.gl rebuilds a tile's buffers on the main thread when its level
// changes. A tile showing no level yet is drawn as dots. With `hold` (a fast
// zoom), tiles keep the level they show while it is within `holdPx` screen
// pixels at `scale` (pixels per data unit); a coarser one changes, as does a
// tile showing none.

export interface SwapItem<L> { shown: L | null; shownTol: number | null; want: number; ready: L | null }
export interface SwapResult<L> { use: (L | null)[]; tols: (number | null)[]; swaps: number; deferred: boolean }

/** `items` nearest the center first */
export function pickLevels<L>(items: SwapItem<L>[], budget = 1, hold = false, scale = 1, holdPx = Infinity):
    SwapResult<L> {
  const use: (L | null)[] = [], tols: (number | null)[] = [];
  let swaps = 0, deferred = false;
  for (const it of items) {
    if (it.ready && it.shownTol !== it.want) {
      const keep = hold && it.shown != null && (it.shownTol ?? 0) * scale <= holdPx;
      if (swaps < budget && !keep) { use.push(it.ready); tols.push(it.want); swaps++; continue; }
      deferred = true;
    }
    use.push(it.shown);
    tols.push(it.shownTol);
  }
  return { use, tols, swaps, deferred };
}

/** The largest outline error on screen, in pixels, of the levels drawn */
export function levelErrorPx(tols: (number | null)[], scale: number): number {
  let m = 0;
  for (const t of tols) if (t != null && t * scale > m) m = t * scale;
  return m;
}
