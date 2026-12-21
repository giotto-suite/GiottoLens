// The transcript budget. With every transcript shown (no genes picked), points
// are thinned the way cells drawn as dots are (render/marks.ts dotShare()): at
// most `tx_density` per square pixel of the data on screen, an even sample
// that fills in as the view zooms in. Tiles are decoded at a stride of a power
// of 4 at or under the share, so one decode serves a range of zooms, and their
// points are held scrambled (data/tiles.js buildTileDraw()): a view draws the
// first drawCount() of each, so a zoom changes a count, not a buffer, and the
// GPU never visits the rest. With genes picked, the zoom tiers apply instead
// (TX_STRIDES): those points are drawn in full from tier 2 (adr/0047).
import { state } from '../core/state.js';
import { store } from '../core/store.ts';
import { prefs } from '../core/prefs.ts';
import { dotShare } from '../render/marks.ts';
import { viewExtent } from '../render/samples.ts';
import type { SpatialView } from '../spatial/current.ts';

// Decode strides from the zoom tier when genes are picked
export const TX_STRIDES = [16, 4, 1, 1];
// The coarsest decode stride of the budget
export const MAX_BUDGET_STRIDE = 256;

export const budgeted = (): boolean => store.getState().genes.length === 0;

// The transcripts a view shows: every tile's, or its sample's. A split tile's
// files carry its count shared by size (R/export.R .store_tiles()).
const _counts = new WeakMap<object, Map<number | null, number>>();
export function txCount(view: SpatialView): number {
  const tiles = state.manifest?.layers?.transcripts?.tiles;
  if (!tiles?.length) return 0;
  let m = _counts.get(tiles);
  if (!m) _counts.set(tiles, m = new Map());
  let n = m.get(view.sample);
  if (n == null) {
    n = 0;
    for (const t of tiles) if (view.sample == null || t.sample === view.sample) n += t.n ?? 0;
    m.set(view.sample, n);
  }
  return n;
}

/** The share of a view's transcripts drawn at `zoom`; 1 draws them all */
export function txShare(view: SpatialView, zoom: number): number {
  const e = viewExtent(view);
  return dotShare(txCount(view), (e.xmax - e.xmin) * (e.ymax - e.ymin), zoom, prefs().tx_density);
}

/** How many of a scrambled tile's points (every `stride`-th of its rows) make `share` of its rows */
export function drawCount(share: number, tile: { length: number; stride: number }): number {
  return Math.min(tile.length, Math.ceil(share * tile.length * tile.stride));
}

/** The decode stride for a share: the largest power of 4 that keeps at least that share */
export function shareStride(share: number): number {
  let s = 1;
  while (s * 4 <= MAX_BUDGET_STRIDE && share * s * 4 <= 1) s *= 4;
  return s;
}
