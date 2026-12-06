import { describe, it, expect } from 'vitest';
import { triangulate } from '../../data/triangulate.ts';
import { buildLevel, levelOf } from '../../data/poly-levels.ts';

// polygons from rings of [x, y] pairs, each closed by repeating its first vertex
function polys(rings: number[][][], close = true) {
  const pts: number[] = [], st = [0];
  for (const r of rings) {
    for (const [x, y] of close ? [...r, r[0]] : r) pts.push(x, y);
    st.push(pts.length / 2);
  }
  return { length: rings.length, positions: Float32Array.from(pts), startIndices: Uint32Array.from(st) };
}
const ringArea = (r: number[][]) => Math.abs(r.reduce((a, [x, y], i) => {
  const [u, v] = r[(i + 1) % r.length];
  return a + x * v - u * y;
}, 0)) / 2;
function triArea(p: ReturnType<typeof polys>, idx: Uint32Array): number {
  let a = 0;
  const P = p.positions;
  for (let k = 0; k < idx.length; k += 3) {
    const [i, j, l] = [idx[k], idx[k + 1], idx[k + 2]];
    a += Math.abs((P[2 * j] - P[2 * i]) * (P[2 * l + 1] - P[2 * i + 1]) - (P[2 * j + 1] - P[2 * i + 1]) * (P[2 * l] - P[2 * i])) / 2;
  }
  return a;
}

const square = [[0, 0], [2, 0], [2, 2], [0, 2]];
const ell = [[0, 0], [3, 0], [3, 1], [1, 1], [1, 3], [0, 3]];
const star = [[0, 3], [1, 1], [3, 1], [1.5, -0.5], [2, -3], [0, -1.5], [-2, -3], [-1.5, -0.5], [-3, 1], [-1, 1]];

describe('triangulate', () => {
  it('cuts a square into two triangles', () => {
    const p = polys([square]);
    const idx = triangulate(p);
    expect(idx.length).toBe(6);
    expect(triArea(p, idx)).toBeCloseTo(4);
  });
  it('covers concave rings exactly', () => {
    for (const r of [ell, star]) {
      const p = polys([r]);
      const idx = triangulate(p);
      expect(idx.length).toBe((r.length - 2) * 3);
      expect(triArea(p, idx)).toBeCloseTo(ringArea(r));
    }
  });
  it('takes clockwise and open rings', () => {
    const cw = [...ell].reverse();
    expect(triArea(polys([cw]), triangulate(polys([cw])))).toBeCloseTo(ringArea(ell));
    expect(triArea(polys([ell], false), triangulate(polys([ell], false)))).toBeCloseTo(ringArea(ell));
  });
  it('indexes into the whole tile', () => {
    const p = polys([square, ell]);
    const idx = triangulate(p);
    expect(Math.min(...idx.slice(6))).toBeGreaterThanOrEqual(p.startIndices[1]);
    expect(triArea(p, idx)).toBeCloseTo(4 + ringArea(ell));
  });
  it('takes points on a straight line, and drops rings of two points', () => {
    const p = polys([[[0, 0], [1, 0], [2, 0], [2, 2], [0, 2]], [[0, 0], [1, 1]]]);
    const idx = triangulate(p);
    expect(triArea(p, idx)).toBeCloseTo(4);
    expect(Math.max(...idx)).toBeLessThan(p.startIndices[1]);
  });
});

describe('outline levels', () => {
  it('builds a level with its triangles', () => {
    const p = polys([ell, square]);
    const full = buildLevel(p, 0);
    expect(full.positions).toBe(p.positions);
    expect(full.indices.length).toBe(4 * 3 + 2 * 3);
    const coarse = buildLevel(p, 0.5);
    expect(coarse.length).toBe(2);
    expect(coarse.indices.length % 3).toBe(0);
  });
  it('builds a level at once without workers and keeps it with its tile', () => {
    const t: any = polys([square]);
    const l = levelOf(t, 0);
    expect(l).not.toBeNull();
    expect(levelOf(t, 0)).toBe(l);
    expect(t.lod.get(0)).toBe(l);
  });
});
