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
import { scaleBarMicrons } from '../ui/scalebar.ts';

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

// Whether cells with polygons draw them at `zoom`, where polygonsOn() (`on`)
// (adr/0037, adr/0040), with `cells` in the layer and `inView` in the tiles
// in view (cellsInView()):
// - never with more than `polygons_max_cells` (preference, "Max cell
//   polygons"; 0: no limit) in view;
// - else at every zoom when the whole layer is within it;
// - for a larger layer, once the scale bar shows `polygon_render_distance`
//   microns or less ("Polygon render distance"). Polygon tiles load only then,
//   so what loads is bounded by the limit, not the dataset's size.
// R's .polygons_drawn() follows the same rules.
export function drawsPolygons(zoom: number, cells: number, on: boolean, inView = 0): boolean {
  if (!on) return false;
  const p = prefs();
  const max = p.polygons_max_cells > 0 ? p.polygons_max_cells : Infinity;
  if (inView > max) return false;
  if (cells <= max) return true;
  return scaleBarMicrons(zoom) <= p.polygon_render_distance;
}

// The cells of `tiles` (the cell layer's tiles in view, data/tiles.js
// visibleTiles()): the count polygons_max_cells is held to. A tile counts
// whole when any of it is in view.
export function cellsInView(tiles: { n?: number }[]): number {
  let n = 0;
  for (const t of tiles) n += t.n ?? 0;
  return n;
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
                         // while it is under HARD_EDGE_PX across
}

// A true-size circle is hard-edged below this width on screen, in pixels
export const HARD_EDGE_PX = 4;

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
      antialiasing: !trueSize || m.size * Math.pow(2, zoom) >= HARD_EDGE_PX });
  }
  const vertices = m.shape === 'square' ? SQUARE : HEX;
  return new ColumnLayer({ id: (m.shape === 'square' ? 'cell-squares' : 'cell-hexagons') + id, ...common,
    vertices, diskResolution: vertices.length,
    radius: m.size / 2, radiusUnits: 'common', angle: m.angle,
    extruded: false, filled: true, stroked: false, material: false });
}
