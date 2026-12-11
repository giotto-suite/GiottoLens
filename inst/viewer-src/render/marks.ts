// Cells drawn as marks where no polygon is drawn (adr/0010, adr/0037): dots,
// or circles, squares or hexagons in data units. A circle has a pixel minimum,
// so it is a dot zoomed out and grows to its true size zoomed in. deck.gl's
// ColumnLayer, which draws the squares and hexagons, has no pixel minimum, so
// dots stand in for them until they are as wide as a dot.
import { ScatterplotLayer, ColumnLayer } from 'deck.gl';
import { DataFilterExtension } from '@deck.gl/extensions';
import type { CellMark } from '../core/store.ts';
import { prefs } from '../core/prefs.ts';
// @ts-ignore: plain JS module
import { POLYGON_ZOOM_THRESHOLD } from '../core/constants.js';
import { scaleBarMicrons } from '../ui/scalebar.ts';
import { cellPicking } from '../perf/hooks.ts';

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
// - for a larger layer, wherever the cells in view are within the limit; and
//   with `polygon_render_distance` set ("Polygon render distance"; 0, the
//   default, is off), once the scale bar shows that many microns or less. Polygon tiles load only where they draw, so
//   what loads is bounded by the limit, not the dataset's size.
// R's .polygons_drawn() follows the same rules.
export function drawsPolygons(zoom: number, cells: number, on: boolean, inView = 0): boolean {
  if (!on) return false;
  const p = prefs();
  const max = p.polygons_max_cells > 0 ? p.polygons_max_cells : Infinity;
  if (inView > max) return false;
  if (cells <= max) return true;
  return !(p.polygon_render_distance > 0) || scaleBarMicrons(zoom) <= p.polygon_render_distance;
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

// Zoomed out, cells drawn as marks are thinned so the screen holds at most
// `dot_density` of them per square pixel of the data's extent (preference
// "Dot density"; 0 draws every cell). Each cell has a fixed rank in [0, 1)
// (cellRanks()) and draws while its rank is under the share dotShare() gives:
// a uniform sample that grows as the view zooms in and does not change as it
// pans. The rank is a GPU filter value, so a zoom changes a uniform, not a
// buffer.
export function dotShare(n: number, extentArea: number, zoom: number, density: number): number {
  if (!(density > 0) || !(n > 0) || !(extentArea > 0)) return 1;
  return Math.min(1, density * extentArea * Math.pow(4, zoom) / n);
}

// A rank in [0, 1) for cell i: an integer hash, so the sample is the same on
// every load and in every view
export function cellRank(i: number): number {
  let x = Math.imul(i ^ 0x9e3779b9, 0x85ebca6b);
  x ^= x >>> 13;
  x = Math.imul(x, 0xc2b2ae35);
  x ^= x >>> 16;
  return (x >>> 0) / 4294967296;
}

let _ranks: Float32Array | null = null;
/** The ranks of cells 0 to n - 1, made once */
export function cellRanks(n: number): Float32Array {
  if (_ranks?.length !== n) {
    _ranks = new Float32Array(n);
    for (let i = 0; i < n; i++) _ranks[i] = cellRank(i);
  }
  return _ranks;
}

// One instance: deck.gl compares extensions, and a new one each frame would
// rebuild the layer's shaders
const RANK_FILTER = new DataFilterExtension({ filterSize: 1 });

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
  share?: number;        // draws the cells whose rank (data attribute
                         // getFilterValue, cellRanks()) is under it; see dotShare()
}

// A true-size circle is hard-edged below this width on screen, in pixels
export const HARD_EDGE_PX = 4;

// How far from its center a mark reaches at `zoom`, in data units, for
// finding the cell under the pointer (ui/cell-hover.ts): a dot's radius, a
// circle's with its pixel minimum, half a square's or hexagon's width; and a
// pixel more, so a dot under a pixel wide can still be found
export function markRadius(mark: Mark | undefined, zoom: number, trueSize = false): number {
  const px = 1 / Math.pow(2, zoom);
  if (!showsShape(mark, zoom)) return (DOT_PX + 1) * px;
  const m = mark as Mark;
  const min = m.shape === 'circle' ? (trueSize ? TRUE_MIN_PX : DOT_PX) * px : 0;
  return Math.max(m.size / 2, min) + px;
}

// Not picked by deck.gl unless the benchmark asks (perf/hooks.ts cellPicking()):
// the tooltip finds the cell under a resting pointer itself (ui/cell-hover.ts)
export function cellMarkLayer({ mark, zoom, data, opacity, onHover, id = '', trueSize = false, share }: CellLayerOptions) {
  const thin = share != null && !!(data as any)?.attributes?.getFilterValue;
  const common = { data: data as any, opacity, pickable: cellPicking(), onHover,
    ...(thin && { extensions: [RANK_FILTER], filterRange: [0, share] }) };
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
