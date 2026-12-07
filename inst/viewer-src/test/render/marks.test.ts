import { describe, it, expect, afterEach } from 'vitest';
import { cellMarkLayer, drawnMark, shapeMark, drawsPolygons, outlineScale, showsShape, DOT_PX,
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
  const bins = { mark: square, marks: true };
  const segmented = { mark: { shape: 'circle' as const, size: 10, angle: 0 }, marks: false };
  it('is the launch mark where it is drawn by default, and dots elsewhere', () => {
    expect(drawnMark(bins, {})).toEqual(square);
    expect(drawnMark(segmented, {})).toBeUndefined();
    expect(drawnMark(undefined, { show: true })).toBeUndefined();
  });
  it('takes the setting over the launch mark, field by field', () => {
    expect(drawnMark(bins, { shape: 'circle', size: 3 })).toEqual({ shape: 'circle', size: 3, angle: 10 });
    expect(drawnMark(bins, { show: false, size: 3 })).toBeUndefined();
    expect(drawnMark(segmented, { show: true })).toEqual(segmented.mark);
  });
});

describe('cells with polygons', () => {
  const segmented = { mark: { shape: 'circle' as const, size: 8, angle: 0 }, marks: false };
  afterEach(() => applyPrefs({ defaults: BUILTIN, set: {} }));

  it('draw their polygons at every zoom up to polygons_every_zoom cells', () => {
    applyPrefs({ defaults: BUILTIN, set: { polygons_every_zoom: 1000 } });
    expect(drawsPolygons(segmented, -10, 1000, false)).toBe(true);
    expect(drawsPolygons(segmented, -10, 1001, false)).toBe(false);
  });
  it('with a mark turned on, draw the mark below 2 px whatever the count', () => {
    applyPrefs({ defaults: BUILTIN, set: { polygons_every_zoom: 1000 } });
    expect(drawsPolygons(segmented, -2.1, 10, true)).toBe(false);
    expect(drawsPolygons(segmented, -2, 10, true)).toBe(true);
  });
  it('above it, once a cell is 2 px across', () => {
    applyPrefs({ defaults: BUILTIN, set: { polygons_every_zoom: 0 } });
    // 8 units across: 2 px at zoom -2
    expect(drawsPolygons(segmented, -2, 10, false)).toBe(true);
    expect(drawsPolygons(segmented, -2.1, 10, false)).toBe(false);
    // without a mark, from outline zoom
    expect(drawsPolygons({}, POLYGON_ZOOM_THRESHOLD, 10, false)).toBe(true);
    expect(drawsPolygons({}, POLYGON_ZOOM_THRESHOLD - 0.1, 10, false)).toBe(false);
  });
  it('draw their launch mark in place of polygons, unless marks are turned off', () => {
    expect(shapeMark(segmented, {})).toEqual(segmented.mark);
    expect(shapeMark(segmented, { size: 12 })).toEqual({ ...segmented.mark, size: 12 });
    expect(shapeMark(segmented, { show: false })).toBeUndefined();
    expect(shapeMark(undefined, {})).toBeUndefined();
  });
  it('draw it at true size, hard-edged, down to TRUE_MIN_PX', () => {
    const l: any = cellMarkLayer({ mark: segmented.mark, zoom: -5, trueSize: true,
      data: { length: 0, attributes: {} }, opacity: 1, onHover: () => {} });
    expect(l.props.getRadius).toBe(4);
    expect(l.props.radiusMinPixels).toBe(TRUE_MIN_PX);
    expect(l.props.antialiasing).toBe(false);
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
