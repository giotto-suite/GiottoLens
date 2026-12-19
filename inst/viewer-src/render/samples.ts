// A giottoMulti's samples as the manifest lists them (`layers.cells.samples`,
// R/multi.R): each a contiguous range of the cell table, its placed extent,
// and the tiles and images that carry its index. A view showing one sample
// draws that range and those tiles only (adr/0046).
import { state } from '../core/state.js';
import type { SpatialView } from '../spatial/current.ts';

export interface Sample {
  name: string;
  offset: number;                 // its first cell in the cell table
  n: number;                      // its cells
  extent: { xmin: number; xmax: number; ymin: number; ymax: number };
}

export const samples = (): Sample[] => state.manifest?.layers?.cells?.samples ?? [];
export const sampleIndex = (name: string | null | undefined): number | null => {
  if (name == null) return null;
  const i = samples().findIndex(s => s.name === name);
  return i < 0 ? null : i;
};
const shown = (view: SpatialView | null | undefined): Sample | null =>
  view?.sample == null ? null : samples()[view.sample] ?? null;

// The cells a view draws: [from, to) in the cell table
export function viewCellRange(view: SpatialView | null | undefined): [number, number] {
  const s = shown(view);
  return s ? [s.offset, s.offset + s.n] : [0, state.cells?.n ?? 0];
}
export const viewCellCount = (view: SpatialView | null | undefined): number => {
  const [a, b] = viewCellRange(view);
  return b - a;
};
// What zoom to fit frames: the view's sample, else everything
export const viewExtent = (view: SpatialView | null | undefined) =>
  shown(view)?.extent ?? state.manifest.extent;
// Whether an image belongs in a view: an image of a sample carries its index
export const imageInView = (view: SpatialView, entry: { sample?: number }): boolean =>
  view.sample == null || entry.sample == null || entry.sample === view.sample;

// The sample of a transcript tile by index (its cache key's number), from the
// manifest; undefined outside a giottoMulti
const _txSample = new WeakMap<object, Map<number, number>>();
export function txTileSample(index: number): number | undefined {
  const tiles = state.manifest?.layers?.transcripts?.tiles;
  if (!tiles?.length || tiles[0].sample == null) return undefined;
  let m = _txSample.get(tiles);
  if (!m) _txSample.set(tiles, m = new Map(tiles.map((t: any) => [t.index, t.sample])));
  return m.get(index);
}
