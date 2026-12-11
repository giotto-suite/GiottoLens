// Cells drawn as marks where no polygon is drawn (adr/0010, adr/0037): dots,
// or circles, squares or hexagons in data units. A circle has a pixel minimum,
// so it is a dot zoomed out and grows to its true size zoomed in. deck.gl's
// ColumnLayer, which draws the squares and hexagons, has no pixel minimum, so
// dots stand in for them until they are as wide as a dot.
import { ScatterplotLayer, ColumnLayer } from 'deck.gl';
import type { CellMark } from '../core/store.ts';
import { prefs } from '../core/prefs.ts';
// @ts-ignore: plain JS module
import { POLYGON_ZOOM_THRESHOLD } from '../core/constants.js';

export interface Mark {
  shape: 'circle' | 'square' | 'hex' | 'dot';
  size: number;     // across, in data units (a hexagon across its flats)
  angle: number;    // degrees
}

// The mark drawn for a cell layer: its launch mark (manifest `mark`) with the
// viewer's shape, size and angle (`cellMark`, from set_mark()) on top;
// undefined, for dots, without a launch mark. R's .drawn_mark() is the same.
export function drawnMark(layer: { mark?: Mark } | undefined, setting: CellMark): Mark | undefined {
  if (!layer?.mark) return undefined;
  const { shape, size, angle } = setting;
  return { ...layer.mark, ...(shape != null && { shape }), ...(size != null && { size }),
    ...(angle != null && { angle }) };
}

// Whether cells with polygons draw them at all: the viewer's setting
// (`set_mark(polygons =)`), else preference `draw_polygons`. Off, they draw
// their mark at every zoom. R's .polygons_on() is the same.
export function polygonsOn(setting: CellMark): boolean {
  return setting.polygons ?? prefs().draw_polygons === 'on';
}

// Cells narrower than this on screen draw as their mark, not their polygons.
// Polygon tiles then load only where a cell is this wide, so the cells loaded
// are bounded by the screen's area, not the dataset's size.
export const SHAPE_PX = 2;

// Whether cells with polygons draw them at `zoom`, where polygonsOn() (`on`):
// at every zoom for a layer of at most `polygons_every_zoom` cells
// (preference); for more, once a cell (the launch mark's size) is SHAPE_PX
// wide on screen, or without a mark, from outline zoom (adr/0037)
export function drawsPolygons(layer: { mark?: Mark } | undefined, zoom: number, cells: number,
                              on: boolean): boolean {
  if (!on) return false;
  if (cells <= prefs().polygons_every_zoom) return true;
  if (!layer?.mark) return zoom >= POLYGON_ZOOM_THRESHOLD;
  return layer.mark.size * Math.pow(2, zoom) >= SHAPE_PX;
}

// Cell outlines fade in between these cell widths on screen, in pixels. On
// smaller cells every outline piles onto its neighbours, which hides the fills
// and slows deck.gl down; selected cells keep their dots (render.js).
export const OUTLINE_FROM_PX = 4;
export const OUTLINE_FULL_PX = 8;

// The share of their width cell outlines draw with at `zoom` (PathLayer
// `widthScale`, so a zoom changes no buffer): 0 while a cell (the launch
// mark's size) is under OUTLINE_FROM_PX on screen, 1 from OUTLINE_FULL_PX;
// without a mark, over the zoom level above outline zoom
export function outlineScale(layer: { mark?: Mark } | undefined, zoom: number): number {
  const t = layer?.mark
    ? (layer.mark.size * Math.pow(2, zoom) - OUTLINE_FROM_PX) / (OUTLINE_FULL_PX - OUTLINE_FROM_PX)
    : zoom - POLYGON_ZOOM_THRESHOLD;
  return Math.min(1, Math.max(0, t));
}

// Radius of a cell dot in pixels
export const DOT_PX = 2;
// Smallest radius, in pixels, of a cell drawn at true size in place of its
// polygon: small enough that dense tissue reads as an area, not stacked dots
export const TRUE_MIN_PX = 0.5;

// Outlines with radius 1 for ColumnLayer `vertices`, scaled by `radius`
// (half the mark's size): a square of side 2, and a hexagon 2 across its flats
const SQUARE: [number, number][] = [[-1, -1], [1, -1], [1, 1], [-1, 1]];
const HEX: [number, number][] = Array.from({ length: 6 }, (_, k) => {
  const a = Math.PI / 6 + k * Math.PI / 3;
  const r = 2 / Math.sqrt(3);
  return [r * Math.cos(a), r * Math.sin(a)];
});

// Whether the mark is drawn as its shape at this zoom rather than as a dot
export function showsShape(mark: Mark | undefined, zoom: number): boolean {
  if (!mark || mark.shape === 'dot') return false;
  return mark.shape === 'circle' || mark.size * Math.pow(2, zoom) >= 2 * DOT_PX;
}

interface CellLayerOptions {
  mark?: Mark;
  zoom: number;
  data: unknown;         // binary data: getPosition and getFillColor attributes
  opacity: number;
  onHover: (info: any) => void;
  id?: string;           // appended to the layer id
  trueSize?: boolean;    // a circle stands in for a polygon: its true size down to
                         // TRUE_MIN_PX, hard-edged like the polygon it replaces
                         // while it is under 2 SHAPE_PX across
}

export function cellMarkLayer({ mark, zoom, data, opacity, onHover, id = '', trueSize = false }: CellLayerOptions) {
  const common = { data: data as any, opacity, pickable: true, onHover };
  if (!showsShape(mark, zoom)) {
    return new ScatterplotLayer({ id: 'cell-centroids' + id, ...common,
      getRadius: DOT_PX, radiusUnits: 'pixels', radiusMinPixels: 1 });
  }
  const m = mark as Mark;
  if (m.shape === 'circle') {
    return new ScatterplotLayer({ id: 'cell-circles' + id, ...common,
      getRadius: m.size / 2, radiusUnits: 'common',
      radiusMinPixels: trueSize ? TRUE_MIN_PX : DOT_PX,
      antialiasing: !trueSize || m.size * Math.pow(2, zoom) >= 2 * SHAPE_PX });
  }
  const vertices = m.shape === 'square' ? SQUARE : HEX;
  return new ColumnLayer({ id: (m.shape === 'square' ? 'cell-squares' : 'cell-hexagons') + id, ...common,
    vertices, diskResolution: vertices.length,
    radius: m.size / 2, radiusUnits: 'common', angle: m.angle,
    extruded: false, filled: true, stroked: false, material: false });
}
