// Cell outlines simplified by zoom: each ring is reduced with Douglas–Peucker
// at a tolerance in data units, chosen from the zoom so that it stays under
// LOD_PX screen pixels. Levels are made per polygon tile when first drawn
// and kept with the tile. A level drawn stays while the zoom is within
// LOD_HYSTERESIS zoom levels of where it applies.
import type { FlatPolygons } from './wkb.ts';

// Tolerances of the levels, coarsest first
export const LOD_TOLERANCES = [4, 2, 1, 0.5, 0.25];
export const LOD_PX = 1;
export const LOD_HYSTERESIS = 0.25;
// Vertices a ring keeps at least (its closing vertex not counted)
const MIN_RING = 4;

const STORAGE_KEY = 'giottolens.polygon_lod';

/** Whether outlines are simplified by zoom: localStorage 'giottolens.polygon_lod' set to 'off' turns it off */
export function lodEnabled(): boolean {
  try { return globalThis.localStorage?.getItem(STORAGE_KEY) !== 'off'; } catch { return true; }
}

/** The tolerance outlines are drawn with at `zoom`: the coarsest level at most
 *  LOD_PX pixels on screen, or 0 (full outlines) when every level is wider */
export function lodTolerance(zoom: number): number {
  const scale = Math.pow(2, zoom);
  for (const t of LOD_TOLERANCES) if (t * scale <= LOD_PX) return t;
  return 0;
}

/** The tolerance at `zoom` when `prev` was drawn last: `prev` while it is the
 *  level of a zoom within LOD_HYSTERESIS of `zoom`, else lodTolerance(zoom) */
export function lodLevel(zoom: number, prev: number | null = null): number {
  if (prev == null) return lodTolerance(zoom);
  const finest = lodTolerance(zoom + LOD_HYSTERESIS), coarsest = lodTolerance(zoom - LOD_HYSTERESIS);
  return prev >= finest && prev <= coarsest && (prev === 0 || LOD_TOLERANCES.includes(prev))
    ? prev : lodTolerance(zoom);
}

// Squared distance from (px, py) to the segment (ax, ay)–(bx, by)
function segDist2(px: number, py: number, ax: number, ay: number, bx: number, by: number): number {
  const dx = bx - ax, dy = by - ay;
  const len2 = dx * dx + dy * dy;
  let t = len2 > 0 ? ((px - ax) * dx + (py - ay) * dy) / len2 : 0;
  t = t < 0 ? 0 : t > 1 ? 1 : t;
  const ex = ax + t * dx - px, ey = ay + t * dy - py;
  return ex * ex + ey * ey;
}

// Marks in `keep` the vertices of pos[i0..i1] (vertex indices) that
// Douglas–Peucker keeps at squared tolerance `tol2`; with `force`, the
// farthest vertex is kept whatever its distance.
function douglasPeucker(pos: ArrayLike<number>, i0: number, i1: number, tol2: number,
                        keep: Uint8Array, base: number, force: boolean): void {
  const stack: number[] = [i0, i1, force ? 1 : 0];
  while (stack.length) {
    const f = stack.pop()!, b = stack.pop()!, a = stack.pop()!;
    if (b - a < 2) continue;
    const ax = pos[a * 2], ay = pos[a * 2 + 1], bx = pos[b * 2], by = pos[b * 2 + 1];
    let best = -1, bestD = -1;
    for (let i = a + 1; i < b; i++) {
      const d = segDist2(pos[i * 2], pos[i * 2 + 1], ax, ay, bx, by);
      if (d > bestD) { bestD = d; best = i; }
    }
    if (best < 0 || (!f && bestD <= tol2)) continue;
    keep[best - base] = 1;
    stack.push(a, best, 0, best, b, 0);
  }
}

/** One ring, vertices `start` to `end` (exclusive) of `pos`, simplified at
 *  tolerance `tol` into `out` from vertex `at`; returns the vertices written.
 *  Rings of MIN_RING + 1 vertices or fewer are copied. */
export function simplifyRing(pos: ArrayLike<number>, start: number, end: number, tol: number,
                             out: Float32Array, at: number): number {
  const n = end - start;
  if (n <= MIN_RING + 1 || tol <= 0) {
    for (let i = 0; i < n * 2; i++) out[at * 2 + i] = pos[start * 2 + i];
    return n;
  }
  // split at the vertex farthest from the first, so a closed ring has two halves
  const x0 = pos[start * 2], y0 = pos[start * 2 + 1];
  let far = start + 1, farD = -1;
  for (let i = start + 1; i < end - 1; i++) {
    const dx = pos[i * 2] - x0, dy = pos[i * 2 + 1] - y0;
    const d = dx * dx + dy * dy;
    if (d > farD) { farD = d; far = i; }
  }
  const keep = new Uint8Array(n);
  keep[0] = 1; keep[far - start] = 1; keep[n - 1] = 1;
  douglasPeucker(pos, start, far, tol * tol, keep, start, true);
  douglasPeucker(pos, far, end - 1, tol * tol, keep, start, true);
  let k = 0;
  for (let i = 0; i < n; i++) {
    if (!keep[i]) continue;
    out[(at + k) * 2] = pos[(start + i) * 2];
    out[(at + k) * 2 + 1] = pos[(start + i) * 2 + 1];
    k++;
  }
  return k;
}

/** All rings of `p` simplified at tolerance `tol`, in the same order */
export function simplifyPolygons(p: FlatPolygons, tol: number): FlatPolygons {
  const out = new Float32Array(p.positions.length);
  const starts = new Uint32Array(p.length + 1);
  let v = 0;
  for (let i = 0; i < p.length; i++) {
    starts[i] = v;
    v += simplifyRing(p.positions, p.startIndices[i], p.startIndices[i + 1], tol, out, v);
  }
  starts[p.length] = v;
  return { length: p.length, positions: out.slice(0, v * 2), startIndices: starts };
}

type LodTile = FlatPolygons & { lod?: Map<number, FlatPolygons> };

/** The outlines of a polygon tile at tolerance `tol` (0: the tile itself),
 *  made once and kept with the tile */
export function polygonsAt<T extends LodTile>(tile: T, tol: number): FlatPolygons {
  if (tol <= 0) return tile;
  tile.lod ??= new Map();
  let level = tile.lod.get(tol);
  if (!level) { level = simplifyPolygons(tile, tol); tile.lod.set(tol, level); }
  return level;
}
