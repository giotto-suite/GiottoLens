// An annotation's shape (adr/0043): GeoJSON MultiPolygon coordinates, parts,
// each an outer ring and its holes. A drawn shape is one part with one ring;
// one imported from a file, or pushed from R, may have holes and
// several parts. Pure functions: what R/annotations.R does on R's side.
import type { Rule } from '../selection/rules.ts';
import type { Annotation } from '../core/store.ts';

export type XY = [number, number];
export type Polys = XY[][][];

// A shape as R holds it: a GeoJSON Feature (or bare geometry), Polygon or
// MultiPolygon
export function polysFromGeojson(geojson: string): Polys {
  const g = JSON.parse(geojson);
  const geom = g.type === 'Feature' ? g.geometry : g;
  if (geom?.type === 'Polygon') return [geom.coordinates];
  if (geom?.type === 'MultiPolygon') return geom.coordinates;
  throw new Error('an annotation must be a Polygon or MultiPolygon');
}

// The Feature R holds: a Polygon for one part, as drawn shapes always were
export function polysToGeojson(polys: Polys): string {
  const geometry = polys.length === 1
    ? { type: 'Polygon', coordinates: polys[0] }
    : { type: 'MultiPolygon', coordinates: polys };
  return JSON.stringify({ type: 'Feature', geometry });
}

// One ring, no holes: what the vertex editor and a lasso handle
export const isSimple = (a: Annotation): boolean => a.polys.length === 1 && a.polys[0].length === 1;
export const outerRing = (a: Annotation): XY[] => a.polys[0][0];

export function polysBounds(polys: Polys) {
  let xmin = Infinity, xmax = -Infinity, ymin = Infinity, ymax = -Infinity;
  for (const part of polys) for (const [x, y] of part[0]) {
    if (x < xmin) xmin = x; if (x > xmax) xmax = x;
    if (y < ymin) ymin = y; if (y > ymax) ymax = y;
  }
  return { xmin, xmax, ymin, ymax };
}

// Where the name goes: the vertex mean of the largest part's outer ring (by
// its box), as a one-ring shape's name always was
export function labelPoint(polys: Polys): XY {
  let best = polys[0][0], area = -1;
  for (const part of polys) {
    const b = polysBounds([part]);
    const a = (b.xmax - b.xmin) * (b.ymax - b.ymin);
    if (a > area) { area = a; best = part[0]; }
  }
  const ring = best.length > 1 && best[0][0] === best[best.length - 1][0] &&
    best[0][1] === best[best.length - 1][1] ? best.slice(0, -1) : best;
  let sx = 0, sy = 0;
  for (const [x, y] of ring) { sx += x; sy += y; }
  return [sx / ring.length, sy / ring.length];
}

// The cells inside: a part is its outer ring less its holes, parts are a
// union. One ring is the lasso's polygon rule. R: .annotation_rule().
export function annotationRule(polys: Polys, source = 'spatial'): Rule {
  const part = (rings: XY[][]): Rule => {
    const outer: Rule = { source, kind: 'polygon', space: 'spatial', params: { rings: [rings[0]] } };
    if (rings.length === 1) return outer;
    const holes: Rule = { source, kind: 'polygon', space: 'spatial', params: { rings: rings.slice(1) }, negate: true };
    return { source, kind: 'intersect', params: { parts: [outer, holes] } };
  };
  const parts = polys.map(part);
  return parts.length === 1 ? parts[0] : { source, kind: 'union', params: { parts } };
}

// An import's annotations added to `list`: those named in `replace` go
// first (overwrite), the new ones keep their names, which R made unique
export function withImported(list: Annotation[], incoming: { name: string; polys: Polys }[],
                             replace: string[], newId: () => string): Annotation[] {
  const gone = new Set(replace);
  return [...list.filter(a => !gone.has(a.name)),
          ...incoming.map(p => ({ id: newId(), name: p.name, polys: p.polys }))];
}
