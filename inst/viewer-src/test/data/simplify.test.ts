import { describe, it, expect } from 'vitest';
import { simplifyPolygons, simplifyRing, lodTolerance, lodLevel, polygonsAt, LOD_TOLERANCES } from '../../data/simplify.ts';

// A closed ring from [x, y] pairs
const ring = (pts: number[][]) => Float32Array.from([...pts, pts[0]].flat());
const flat = (rings: Float32Array[]) => {
  const starts = new Uint32Array(rings.length + 1);
  let v = 0;
  rings.forEach((r, i) => { starts[i] = v; v += r.length / 2; });
  starts[rings.length] = v;
  const positions = new Float32Array(v * 2);
  rings.forEach((r, i) => positions.set(r, starts[i] * 2));
  return { length: rings.length, positions, startIndices: starts };
};
// A circle of radius r with n vertices
const circle = (r: number, n: number, cx = 0, cy = 0) =>
  ring(Array.from({ length: n }, (_, k) => [cx + r * Math.cos(2 * Math.PI * k / n), cy + r * Math.sin(2 * Math.PI * k / n)]));

describe('lodTolerance', () => {
  it('takes the coarsest level within one pixel', () => {
    expect(lodTolerance(-1)).toBe(2);
    expect(lodTolerance(0)).toBe(1);
    expect(lodTolerance(1)).toBe(0.5);
    expect(lodTolerance(2)).toBe(0.25);
    expect(lodTolerance(-3)).toBe(LOD_TOLERANCES[0]);
  });
  it('gives full outlines past the finest level', () => {
    expect(lodTolerance(2.5)).toBe(0);
    expect(lodTolerance(6)).toBe(0);
  });
});

describe('lodLevel', () => {
  it('starts from the level of the zoom', () => {
    expect(lodLevel(0)).toBe(1);
    expect(lodLevel(0, null)).toBe(1);
  });
  it('keeps the level drawn within a quarter zoom level of its range', () => {
    expect(lodLevel(0.1, 1)).toBe(1);
    expect(lodLevel(0.2, 1)).toBe(1);
    expect(lodLevel(-0.2, 0.5)).toBe(0.5);
    expect(lodLevel(2.2, 0.25)).toBe(0.25);
  });
  it('changes level past a quarter zoom level', () => {
    expect(lodLevel(0.3, 1)).toBe(0.5);
    expect(lodLevel(-0.3, 0.5)).toBe(1);
    expect(lodLevel(2.3, 0.25)).toBe(0);
    expect(lodLevel(1.7, 0)).toBe(0.25);
  });
  it('drops a tolerance that is not a level', () => {
    expect(lodLevel(0, 3)).toBe(1);
  });
});

describe('simplifyRing', () => {
  it('drops collinear vertices of a square', () => {
    const sq = ring([[0, 0], [1, 0], [2, 0], [2, 1], [2, 2], [1, 2], [0, 2], [0, 1]]);
    const out = new Float32Array(sq.length);
    const n = simplifyRing(sq, 0, sq.length / 2, 0.1, out, 0);
    expect(n).toBe(5);
    expect(Array.from(out.slice(0, n * 2))).toEqual([0, 0, 2, 0, 2, 2, 0, 2, 0, 0]);
  });
  it('keeps at least four vertices and the closing one at a large tolerance', () => {
    const c = circle(3.5, 25);
    const out = new Float32Array(c.length);
    const n = simplifyRing(c, 0, c.length / 2, 100, out, 0);
    expect(n).toBeGreaterThanOrEqual(4);
    expect([out[0], out[1]]).toEqual([out[(n - 1) * 2], out[(n - 1) * 2 + 1]]);
  });
  it('copies short rings and tolerance 0', () => {
    const tri = ring([[0, 0], [1, 0], [0, 1]]);
    const out = new Float32Array(tri.length);
    expect(simplifyRing(tri, 0, tri.length / 2, 5, out, 0)).toBe(4);
    const c = circle(3.5, 25);
    const out2 = new Float32Array(c.length);
    expect(simplifyRing(c, 0, c.length / 2, 0, out2, 0)).toBe(26);
  });
  it('stays within the tolerance of the ring', () => {
    const c = circle(10, 200);
    const out = new Float32Array(c.length);
    const n = simplifyRing(c, 0, c.length / 2, 0.5, out, 0);
    expect(n).toBeLessThan(40);
    // the sagitta between kept neighbors stays under the tolerance
    for (let i = 0; i + 1 < n; i++) {
      const a = Math.atan2(out[i * 2 + 1], out[i * 2]), b = Math.atan2(out[i * 2 + 3], out[i * 2 + 2]);
      let d = Math.abs(b - a); if (d > Math.PI) d = 2 * Math.PI - d;
      expect(10 * (1 - Math.cos(d / 2))).toBeLessThanOrEqual(0.5 + 1e-4);
    }
  });
});

describe('simplifyPolygons', () => {
  it('keeps the polygon count and order with consistent start indices', () => {
    const p = flat([circle(3.5, 25, 0, 0), ring([[0, 0], [1, 0], [0, 1]]), circle(5, 60, 20, 20)]);
    const s = simplifyPolygons(p, 1);
    expect(s.length).toBe(3);
    expect(s.startIndices[0]).toBe(0);
    expect(s.startIndices[3] * 2).toBe(s.positions.length);
    expect(s.startIndices[2] - s.startIndices[1]).toBe(4);
    expect(s.positions.length).toBeLessThan(p.positions.length);
    expect(s.positions[s.startIndices[2] * 2]).toBeCloseTo(25);
  });
  it('makes each level once per tile', () => {
    const p = flat([circle(3.5, 25)]);
    expect(polygonsAt(p, 0)).toBe(p);
    const a = polygonsAt(p, 2);
    expect(polygonsAt(p, 2)).toBe(a);
    expect(polygonsAt(p, 1)).not.toBe(a);
  });
});
