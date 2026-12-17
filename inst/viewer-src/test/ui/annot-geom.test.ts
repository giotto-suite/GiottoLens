import { describe, it, expect } from 'vitest';
import { evaluate, countMask } from '../../selection/rules.ts';
import { polysFromGeojson, polysToGeojson, annotationRule, labelPoint, polysBounds, withImported,
  isSimple, type Polys } from '../../ui/annot-geom.ts';
import { grid, gridMeta } from '../helpers.ts';

const sq = (x0: number, y0: number, x1: number, y1: number): [number, number][] =>
  [[x0, y0], [x1, y0], [x1, y1], [x0, y1], [x0, y0]];

describe('annotation shapes (adr/0043)', () => {
  const cells = grid();   // 100 cells at x, y = 0.5 ... 9.5
  const ctx = { cells, meta: gridMeta(cells) };
  const n = (p: Polys) => countMask(evaluate(annotationRule(p), ctx));

  it('selects inside the outer ring and leaves a hole out', () => {
    expect(n([[sq(0, 0, 10, 10)]])).toBe(100);
    expect(n([[sq(0, 0, 10, 10), sq(2, 2, 5, 5)]])).toBe(91);
    expect(n([[sq(0, 0, 10, 10), sq(2, 2, 5, 5), sq(6, 6, 8, 8)]])).toBe(87);
  });
  it('selects the union of the parts, and nothing between them', () => {
    expect(n([[sq(0, 0, 2, 2)], [sq(7, 7, 9, 9)]])).toBe(8);
  });
  it('a one-ring shape is the lasso\'s polygon rule', () => {
    const r = annotationRule([[sq(0, 0, 2, 2)]]);
    expect(r.kind).toBe('polygon');
    expect(r.negate).toBeUndefined();
  });

  it('reads and writes the GeoJSON R holds: Polygon for one part', () => {
    const one: Polys = [[sq(0, 0, 1, 1), sq(0.2, 0.2, 0.4, 0.4)]];
    expect(JSON.parse(polysToGeojson(one)).geometry.type).toBe('Polygon');
    expect(polysFromGeojson(polysToGeojson(one))).toEqual(one);
    const two: Polys = [[sq(0, 0, 1, 1)], [sq(2, 2, 3, 3)]];
    expect(JSON.parse(polysToGeojson(two)).geometry.type).toBe('MultiPolygon');
    expect(polysFromGeojson(polysToGeojson(two))).toEqual(two);
    expect(() => polysFromGeojson(JSON.stringify({ type: 'Point', coordinates: [0, 0] }))).toThrow();
  });

  it('names go at the largest part, bounds span every part', () => {
    expect(labelPoint([[sq(0, 0, 1, 1)], [sq(10, 10, 20, 20)]])).toEqual([15, 15]);
    expect(polysBounds([[sq(0, 0, 1, 1)], [sq(10, 10, 20, 20)]])).toEqual({ xmin: 0, xmax: 20, ymin: 0, ymax: 20 });
  });

  it('an import replaces the annotations it names, and adds the rest', () => {
    let k = 0;
    const id = () => `id${++k}`;
    const list = [{ id: 'a', name: 'tumor', polys: [[sq(0, 0, 1, 1)]] },
                  { id: 'b', name: 'drawn', polys: [[sq(0, 0, 1, 1)]] }];
    const got = withImported(list, [{ name: 'tumor', polys: [[sq(5, 5, 6, 6)]] }, { name: 'stroma', polys: [[sq(1, 1, 2, 2)]] }],
      ['tumor'], id);
    expect(got.map(a => a.name)).toEqual(['drawn', 'tumor', 'stroma']);
    expect(got[1].polys).toEqual([[sq(5, 5, 6, 6)]]);
    expect(isSimple(got[0])).toBe(true);
    expect(isSimple({ id: 'c', name: 'c', polys: [[sq(0, 0, 1, 1), sq(0.2, 0.2, 0.4, 0.4)]] })).toBe(false);
  });
});
