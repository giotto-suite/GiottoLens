import { describe, it, expect, afterEach } from 'vitest';
import { cellMarkLayer, drawnMark, polygonsOn, drawsPolygons, cellsInView, outlineScale, showsShape, DOT_PX,
  TRUE_MIN_PX, dotShare, cellRank, cellRanks,
  type Mark } from '../../render/marks.ts';
import { applyPrefs, BUILTIN } from '../../core/prefs.ts';
import { scaleBarMicrons } from '../../ui/scalebar.ts';
import { POLYGON_ZOOM_THRESHOLD } from '../../core/constants.js';

const square: Mark = { shape: 'square', size: 2, angle: 10 };
const layer = (mark: Mark | undefined, zoom: number) =>
  cellMarkLayer({ mark, zoom, data: { length: 0, attributes: {} }, opacity: 1, onHover: () => {} });

describe('cell marks', () => {
  it('draws dots without a mark', () => {
    expect(showsShape(undefined, 10)).toBe(false);
    expect(layer(undefined, 10).id).toBe('cell-centroids');
  });
  it('draws circles at every zoom, sized in data units with a pixel minimum', () => {
    const l: any = layer({ shape: 'circle', size: 6, angle: 0 }, -5);
    expect(l.id).toBe('cell-circles');
    expect(l.props.getRadius).toBe(3);
    expect(l.props.radiusUnits).toBe('common');
    expect(l.props.radiusMinPixels).toBe(DOT_PX);
  });
  it('switches squares from dots to shapes once they are as wide as a dot', () => {
    // 2 units across: 4 px at zoom 1, the width of a dot
    expect(layer(square, 0.9).id).toBe('cell-centroids');
    const l: any = layer(square, 1);
    expect(l.id).toBe('cell-squares');
    expect(l.props.radius).toBe(1);
    expect(l.props.angle).toBe(10);
    expect(l.props.vertices).toHaveLength(4);
  });
  it('draws hexagons that are `size` across their flats', () => {
    const l: any = layer({ shape: 'hex', size: 2, angle: 0 }, 3);
    expect(l.id).toBe('cell-hexagons');
    const xs = l.props.vertices.map((v: number[]) => v[0]);
    expect(Math.max(...xs) - Math.min(...xs)).toBeCloseTo(2);
  });
});

describe('drawnMark', () => {
  const segmented = { mark: { shape: 'circle' as const, size: 10, angle: 0 } };
  it('is the launch mark, and dots without one', () => {
    expect(drawnMark({ mark: square }, {})).toEqual(square);
    expect(drawnMark(segmented, {})).toEqual(segmented.mark);
    expect(drawnMark(undefined, { shape: 'circle' })).toBeUndefined();
  });
  it('takes the setting over the launch mark, field by field', () => {
    expect(drawnMark({ mark: square }, { shape: 'circle', size: 3 })).toEqual({ shape: 'circle', size: 3, angle: 10 });
    expect(drawnMark(segmented, { shape: 'dot', polygons: false })).toEqual({ ...segmented.mark, shape: 'dot' });
  });
  it('draws dots for the dot shape', () => {
    expect(showsShape({ shape: 'dot', size: 10, angle: 0 }, 10)).toBe(false);
    expect(layer({ shape: 'dot', size: 10, angle: 0 }, 10).id).toBe('cell-centroids');
  });
});

describe('cells with polygons', () => {
  const segmented = { mark: { shape: 'circle' as const, size: 8, angle: 0 } };
  afterEach(() => applyPrefs({ defaults: BUILTIN, set: {} }));

  it('draw them by preference draw_polygons, unless the viewer says otherwise', () => {
    expect(polygonsOn({})).toBe(true);
    expect(polygonsOn({ polygons: false })).toBe(false);
    applyPrefs({ defaults: BUILTIN, set: { draw_polygons: 'off' } });
    expect(polygonsOn({})).toBe(false);
    expect(polygonsOn({ polygons: true })).toBe(true);
  });
  it('turned off, draw the mark at every zoom', () => {
    expect(drawsPolygons(10, 10, false)).toBe(false);
  });
  it('draw their polygons at every zoom when the layer is within polygons_max_cells', () => {
    applyPrefs({ defaults: BUILTIN, set: { polygons_max_cells: 1000 } });
    expect(drawsPolygons(-10, 1000, true, 1000)).toBe(true);
    // a larger layer: by the cells in view, and with the distance limit on, the zoom too
    expect(drawsPolygons(-10, 1001, true, 10)).toBe(true);
    applyPrefs({ defaults: BUILTIN, set: { polygons_max_cells: 1000, polygon_render_distance: 500 } });
    expect(drawsPolygons(-10, 1001, true, 10)).toBe(false);
    // 0: no limit
    applyPrefs({ defaults: BUILTIN, set: { polygons_max_cells: 0 } });
    expect(drawsPolygons(-10, 1e9, true, 1e9)).toBe(true);
  });
  it('in a larger layer, wherever the cells in view are within the limit, with no render distance (0)', () => {
    applyPrefs({ defaults: BUILTIN, set: { polygons_max_cells: 10 } });
    expect(drawsPolygons(-8, 100, true, 5)).toBe(true);
    expect(drawsPolygons(-8, 100, true, 11)).toBe(false);
  });
  it('in a larger layer, with a render distance, once the scale bar shows it or less', () => {
    applyPrefs({ defaults: BUILTIN, set: { polygons_max_cells: 10, polygon_render_distance: 500 } });
    // the bar shows 500 um from 80 px / 500 um: zoom log2(0.16) = -2.64
    expect(scaleBarMicrons(-2.64)).toBe(500);
    expect(scaleBarMicrons(-2.65)).toBe(1000);
    expect(drawsPolygons(-2.64, 100, true, 5)).toBe(true);
    expect(drawsPolygons(-2.65, 100, true, 5)).toBe(false);
    applyPrefs({ defaults: BUILTIN, set: { polygons_max_cells: 10, polygon_render_distance: 50 } });
    expect(drawsPolygons(-2.64, 100, true, 5)).toBe(false);
  });
  it('draw the mark with more than polygons_max_cells in view, at any zoom', () => {
    applyPrefs({ defaults: BUILTIN, set: { polygons_max_cells: 500 } });
    expect(drawsPolygons(10, 1e6, true, 500)).toBe(true);
    expect(drawsPolygons(10, 1e6, true, 501)).toBe(false);
  });
  it('count the cells of the tiles in view', () => {
    expect(cellsInView([{ n: 3 }, { n: 4 }, {}])).toBe(7);
    expect(cellsInView([])).toBe(0);
  });
  it('draw their mark at true size, hard-edged while small, down to TRUE_MIN_PX', () => {
    const at = (zoom: number): any => cellMarkLayer({ mark: segmented.mark, zoom, trueSize: true,
      data: { length: 0, attributes: {} }, opacity: 1, onHover: () => {} });
    expect(at(-5).props.getRadius).toBe(4);
    expect(at(-5).props.radiusMinPixels).toBe(TRUE_MIN_PX);
    expect(at(-5).props.antialiasing).toBe(false);
    // 8 units: 4 px at zoom -1, smoothed from there
    expect(at(-1).props.antialiasing).toBe(true);
  });
});

describe('outlineScale', () => {
  const cells = { mark: { shape: 'circle' as const, size: 8, angle: 0 } };
  it('fades outlines in as a cell grows from 4 to 8 px on screen', () => {
    // 8 units across: 4 px at zoom -1, 6 px at log2(0.75), 8 px at zoom 0
    expect(outlineScale(cells, -1.5)).toBe(0);
    expect(outlineScale(cells, -1)).toBe(0);
    expect(outlineScale(cells, Math.log2(0.75))).toBeCloseTo(0.5);
    expect(outlineScale(cells, 0)).toBe(1);
    expect(outlineScale(cells, 3)).toBe(1);
  });
  it('without a mark, over the zoom level above outline zoom', () => {
    expect(outlineScale({}, POLYGON_ZOOM_THRESHOLD)).toBe(0);
    expect(outlineScale({}, POLYGON_ZOOM_THRESHOLD + 0.5)).toBeCloseTo(0.5);
    expect(outlineScale(undefined, POLYGON_ZOOM_THRESHOLD + 2)).toBe(1);
  });
});

describe('dot thinning', () => {
  it('draws every cell when they fit the density, or with density 0', () => {
    // 1000 x 1000 units at zoom 0 is 1e6 px^2; 1 dot per px^2 fits 1e6 cells
    expect(dotShare(1e6, 1e6, 0, 1)).toBe(1);
    expect(dotShare(5e6, 1e6, -5, 0)).toBe(1);
  });
  it('draws a share that grows fourfold per zoom level', () => {
    const a = dotShare(5e6, 1e6, -2, 1), b = dotShare(5e6, 1e6, -1, 1);
    expect(a).toBeCloseTo(1e6 / 16 / 5e6);
    expect(b / a).toBeCloseTo(4);
  });
  it('ranks cells evenly in [0, 1), the same each time', () => {
    const r = cellRanks(100000);
    expect(r[123]).toBe(Math.fround(cellRank(123)));
    let lo = 0;
    for (const v of r) { expect(v).toBeGreaterThanOrEqual(0); expect(v).toBeLessThanOrEqual(1); if (v < 0.1) lo++; }
    expect(lo / r.length).toBeGreaterThan(0.095);
    expect(lo / r.length).toBeLessThan(0.105);
  });
  it('filters on the rank only with a share and rank data', () => {
    const data = { length: 0, attributes: { getFilterValue: { value: new Float32Array(0), size: 1 } } };
    const l: any = cellMarkLayer({ mark: undefined, zoom: 0, data, opacity: 1, onHover: () => {}, share: 0.25 });
    expect(l.props.filterRange).toEqual([0, 0.25]);
    expect(l.props.extensions).toHaveLength(1);
    expect((layer(undefined, 0) as any).props.extensions).toHaveLength(0);
  });
});
