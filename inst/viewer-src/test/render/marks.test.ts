import { describe, it, expect, afterEach } from 'vitest';
import { cellMarkLayer, drawnMark, polygonsOn, drawsPolygons, outlineScale, showsShape, DOT_PX,
  TRUE_MIN_PX,
  type Mark } from '../../render/marks.ts';
import { applyPrefs, BUILTIN } from '../../core/prefs.ts';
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
    expect(drawsPolygons(segmented, 10, 10, false)).toBe(false);
  });
  it('draw their polygons at every zoom up to polygons_every_zoom cells', () => {
    applyPrefs({ defaults: BUILTIN, set: { polygons_every_zoom: 1000 } });
    expect(drawsPolygons(segmented, -10, 1000, true)).toBe(true);
    expect(drawsPolygons(segmented, -10, 1001, true)).toBe(false);
  });
  it('above it, once a cell is 2 px across', () => {
    applyPrefs({ defaults: BUILTIN, set: { polygons_every_zoom: 0 } });
    // 8 units across: 2 px at zoom -2
    expect(drawsPolygons(segmented, -2, 10, true)).toBe(true);
    expect(drawsPolygons(segmented, -2.1, 10, true)).toBe(false);
    // without a mark, from outline zoom
    expect(drawsPolygons({}, POLYGON_ZOOM_THRESHOLD, 10, true)).toBe(true);
    expect(drawsPolygons({}, POLYGON_ZOOM_THRESHOLD - 0.1, 10, true)).toBe(false);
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
