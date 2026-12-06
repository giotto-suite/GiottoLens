import { describe, it, expect } from 'vitest';
import { tileBytes, widen, nearestFirst, trimPolygons } from '../../data/poly-cache.ts';

// a polygon tile whose outlines take `kb` kilobytes
const tile = (kb: number) => ({ length: 1, positions: new Float32Array(kb * 256), startIndices: new Uint32Array(0) });

describe('poly-cache', () => {
  it('counts a tile with its simplified levels', () => {
    const t: any = tile(4);
    expect(tileBytes(t)).toBe(4096);
    t.lod = new Map([[1, tile(1)]]);
    expect(tileBytes(t)).toBe(5120);
  });
  it('widens the view by the margin on each side', () => {
    expect(widen({ width: 100, height: 50 }, 0.5)).toEqual({ width: 200, height: 100 });
  });
  it('orders tiles nearest the center first', () => {
    const row = [0, 1, 2, 3].map(i => ({ index: i, xmin: i, xmax: i + 1, ymin: 0, ymax: 1 }));
    expect(nearestFirst(row, [2.2, 0.5]).map(t => t.index)).toEqual([2, 1, 3, 0]);
  });
  it('keeps polygon tiles out of view while under the limit', () => {
    const c = new Map<string, unknown>([['polygons:1', tile(1)], ['polygons:2', tile(1)]]);
    trimPolygons(c, new Set(['polygons:2']), 4096);
    expect([...c.keys()]).toEqual(['polygons:1', 'polygons:2']);
  });
  it('drops the tiles out of view longest first, never those in scope', () => {
    const c = new Map<string, unknown>([['polygons:1', tile(2)], ['polygons:2', tile(2)], ['polygons:3', tile(2)],
      ['transcripts:1', tile(50)]]);
    trimPolygons(c, new Set(['polygons:1']), 4096);
    expect([...c.keys()].sort()).toEqual(['polygons:1', 'polygons:3', 'transcripts:1']);
    trimPolygons(c, new Set(['polygons:1', 'polygons:3']), 1024);
    expect([...c.keys()].sort()).toEqual(['polygons:1', 'polygons:3', 'transcripts:1']);
  });
});
