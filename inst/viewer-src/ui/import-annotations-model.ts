// The annotations' import window (ui/import-annotations.ts), its pure part:
// what R's inspect_annotations() returned, the choices made, and what the
// window shows and sends. R reads the file and maps it (R/annotations.R).
import type { Polys, XY } from './annot-geom.ts';
import { polysBounds } from './annot-geom.ts';

export interface Feature { name: string; polys: Polys; background: boolean }
export interface Space { id: string; label: string; fit: number | null }
export interface Prop { name: string; type: string; values: string[]; filled: number }
export interface Inspect {
  path: string; n: number; dropped: number; max: number; problem?: string;
  properties?: Prop[]; name_col?: string | null; spaces?: Space[]; suggested?: string; warning?: string | null;
  coords?: string; features?: Feature[];
}
export interface Choices { removeBackground: boolean; overwrite: boolean }

// The files R reads (R/annotations.R .annotation_formats), for the window's hint
export const FORMATS = 'GeoJSON, GeoPackage, Shapefile, KML, GML, WKT';

// The features imported with these choices
export const kept = (info: Inspect, c: Choices): Feature[] =>
  (info.features ?? []).filter(f => !(c.removeBackground && f.background));

// Names the import would replace: kept features' names already in use
export function takenNames(info: Inspect, c: Choices, inUse: string[]): string[] {
  const used = new Set(inUse);
  return kept(info, c).map(f => f.name).filter(n => used.has(n));
}

// The import button: its label, whether it can be pressed, and why not
// (`info` null: no file chosen yet)
export function importButton(info: Inspect | null, c: Choices, inUse: string[]) {
  if (!info) return { label: 'Import', disabled: true, why: 'choose a file first' };
  if (info.problem) return { label: 'Import', disabled: true, why: info.problem };
  const n = kept(info, c).length;
  if (!n) return { label: 'Import', disabled: true, why: 'background removal leaves no polygons' };
  const taken = takenNames(info, c, inUse);
  if (taken.length) return { label: `Overwrite ${taken.length}`, disabled: !c.overwrite,
    why: c.overwrite ? null : 'tick to replace the annotations of the same names' };
  return { label: `Import ${n}`, disabled: false, why: null };
}

// "3 names are taken: a, b, c" (at most 5 named)
export function takenNote(taken: string[]): string {
  if (!taken.length) return '';
  const shown = taken.slice(0, 5).join(', ') + (taken.length > 5 ? `, … (${taken.length - 5} more)` : '');
  return `${taken.length} name${taken.length > 1 ? 's are' : ' is'} taken: ${shown}`;
}

// A space's option text, with how much of the shapes' area lies on the data
// (the space with the most is chosen first, unmarked: the preview shows
// whether it is right). Under 1% but not none reads "<1%", so a 0% is always
// the one warned about.
export function spaceLabel(s: Space): string {
  if (s.fit == null) return s.label;
  const pct = s.fit > 0 && s.fit < 0.005 ? '<1' : String(Math.round(s.fit * 100));
  return `${s.label} — ${pct}% on the data`;
}

// A property's option text: its name and a few of its values
export function propLabel(p: Prop): string {
  const vals = p.values.length ? `: ${p.values.join(', ')}` : '';
  return `${p.name}${vals}`;
}

// What the preview spans: the features and the data's extent, padded
export function previewBox(features: Feature[], extent?: { xmin: number; xmax: number; ymin: number; ymax: number } | null) {
  const boxes = features.map(f => polysBounds(f.polys));
  if (extent) boxes.push(extent);
  if (!boxes.length) return null;
  let xmin = Math.min(...boxes.map(b => b.xmin)), xmax = Math.max(...boxes.map(b => b.xmax));
  let ymin = Math.min(...boxes.map(b => b.ymin)), ymax = Math.max(...boxes.map(b => b.ymax));
  const pad = Math.max(xmax - xmin, ymax - ymin, 1) * 0.04;
  xmin -= pad; xmax += pad; ymin -= pad; ymax += pad;
  return { xmin, xmax, ymin, ymax };
}

// Data to canvas pixels for `box` in a w x h canvas, y up as in the view
export function toCanvas(box: { xmin: number; xmax: number; ymin: number; ymax: number }, w: number, h: number) {
  const s = Math.min(w / (box.xmax - box.xmin), h / (box.ymax - box.ymin));
  const ox = (w - (box.xmax - box.xmin) * s) / 2, oy = (h - (box.ymax - box.ymin) * s) / 2;
  return ([x, y]: XY): XY => [ox + (x - box.xmin) * s, oy + (box.ymax - y) * s];
}
