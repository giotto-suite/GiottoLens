// Triangles of cell outlines for the fill (SolidPolygonLayer with
// `_normalize: false` and `indices`), so deck.gl does not triangulate on the
// main thread. Each polygon is one ring (data/wkb.ts), closed or not; it is
// cut by ear clipping, and fanned from its first vertex when no ear is found
// (a ring that crosses itself).
import type { FlatPolygons } from './wkb.ts';

const cross = (ax: number, ay: number, bx: number, by: number, cx: number, cy: number): number =>
  (bx - ax) * (cy - ay) - (by - ay) * (cx - ax);

/** Vertex indices (into `positions`) of the triangles of every polygon, three per triangle */
export function triangulate(p: FlatPolygons): Uint32Array {
  const { positions: pos, startIndices: st, length } = p;
  let cap = 0;
  for (let i = 0; i < length; i++) cap += Math.max(0, st[i + 1] - st[i] - 2) * 3;
  const out = new Uint32Array(cap);
  let n = 0;
  const ring: number[] = [];
  for (let g = 0; g < length; g++) {
    const s = st[g];
    let e = st[g + 1];
    // the closing vertex, when the ring repeats its first
    if (e - s > 2 && pos[2 * s] === pos[2 * (e - 1)] && pos[2 * s + 1] === pos[2 * (e - 1) + 1]) e--;
    if (e - s < 3) continue;
    let area = 0;
    for (let i = s, j = e - 1; i < e; j = i++) area += pos[2 * j] * pos[2 * i + 1] - pos[2 * i] * pos[2 * j + 1];
    ring.length = 0;
    if (area >= 0) for (let i = s; i < e; i++) ring.push(i);
    else for (let i = e - 1; i >= s; i--) ring.push(i);
    n = clip(pos, ring, out, n);
  }
  return n === cap ? out : out.slice(0, n);
}

// Ear clipping of a counterclockwise ring of vertex indices
function clip(pos: Float32Array, ring: number[], out: Uint32Array, n: number): number {
  let m = ring.length, i = 0, stall = 0;
  while (m > 3) {
    const a = ring[(i + m - 1) % m], b = ring[i % m], c = ring[(i + 1) % m];
    const ax = pos[2 * a], ay = pos[2 * a + 1], bx = pos[2 * b], by = pos[2 * b + 1], cx = pos[2 * c], cy = pos[2 * c + 1];
    const turn = cross(ax, ay, bx, by, cx, cy);
    let ear = turn > 0;
    if (ear) {
      for (let k = 0; k < m; k++) {
        const v = ring[k];
        if (v === a || v === b || v === c) continue;
        const px = pos[2 * v], py = pos[2 * v + 1];
        if (cross(ax, ay, bx, by, px, py) >= 0 && cross(bx, by, cx, cy, px, py) >= 0 &&
            cross(cx, cy, ax, ay, px, py) >= 0) { ear = false; break; }
      }
    }
    if (ear || turn === 0) {
      // an ear, or a vertex on a straight line (no triangle)
      if (ear) { out[n++] = a; out[n++] = b; out[n++] = c; }
      ring.splice(i % m, 1);
      m--;
      stall = 0;
      i = i % m;
      continue;
    }
    i = (i + 1) % m;
    if (++stall > m) {
      // no ear left: fan the rest from its first vertex
      for (let k = 1; k < m - 1; k++) { out[n++] = ring[0]; out[n++] = ring[k]; out[n++] = ring[k + 1]; }
      return n;
    }
  }
  if (m === 3) { out[n++] = ring[0]; out[n++] = ring[1]; out[n++] = ring[2]; }
  return n;
}
