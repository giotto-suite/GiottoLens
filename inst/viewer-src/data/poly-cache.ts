// Polygon tiles around the view and after it moves. Tiles load in the view
// widened by PREFETCH_MARGIN of its size on each side, nearest the view
// center first. Loaded tiles stay in the cache after they leave the view;
// once their outlines (simplified levels included) pass POLYGON_CACHE_BYTES,
// the tiles out of view longest are dropped first. Tiles in scope stay.
import type { FlatPolygons } from './wkb.ts';

export const PREFETCH_MARGIN = 0.5;
export const POLYGON_CACHE_BYTES = 256 * 1024 * 1024;

interface Bounds { xmin: number; xmax: number; ymin: number; ymax: number }
type Flat = Partial<FlatPolygons> & { indices?: Uint32Array };
type CachedTile = Flat & { lod?: Map<number, Flat> };

const flatBytes = (p: Flat | undefined): number =>
  (p?.positions?.byteLength ?? 0) + (p?.startIndices?.byteLength ?? 0) + (p?.indices?.byteLength ?? 0);

/** Bytes of a cached polygon tile: its outlines and their levels (data/poly-levels.ts) */
export function tileBytes(d: CachedTile): number {
  let n = flatBytes(d);
  if (d.lod) for (const l of d.lod.values()) n += l.positions === d.positions
    ? (l.indices?.byteLength ?? 0) : flatBytes(l);
  return n;
}

/** The view size widened by `margin` of itself on each side */
export const widen = ({ width, height }: { width: number; height: number }, margin = PREFETCH_MARGIN) =>
  ({ width: width * (1 + 2 * margin), height: height * (1 + 2 * margin) });

/** `tiles` sorted by the distance of their centers to `center`, nearest first */
export function nearestFirst<T extends Bounds>(tiles: T[], center: ArrayLike<number>): T[] {
  const cx = center[0], cy = center[1];
  const d = (t: T) => Math.hypot((t.xmin + t.xmax) / 2 - cx, (t.ymin + t.ymax) / 2 - cy);
  return tiles.map(t => [d(t), t] as const).sort((a, b) => a[0] - b[0]).map(([, t]) => t);
}

/** Marks the polygon tiles of `keep` as the most recent in `cache`, then drops
 *  the least recent others while the polygon tiles pass `limit` bytes */
export function trimPolygons(cache: Map<string, unknown>, keep: Set<string>, limit = POLYGON_CACHE_BYTES): void {
  for (const k of keep) {
    if (!k.startsWith('polygons:') || !cache.has(k)) continue;
    const d = cache.get(k);
    cache.delete(k);
    cache.set(k, d);
  }
  let total = 0;
  for (const [k, d] of cache) if (k.startsWith('polygons:')) total += tileBytes(d as CachedTile);
  for (const [k, d] of cache) {
    if (total <= limit) break;
    if (!k.startsWith('polygons:') || keep.has(k)) continue;
    total -= tileBytes(d as CachedTile);
    cache.delete(k);
  }
}
