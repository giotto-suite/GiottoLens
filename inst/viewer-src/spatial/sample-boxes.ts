// A giottoMulti's samples on a spatial view: a faint box round each sample's
// placed extent, with its name above it while the name is no wider than the
// box and the box is narrower than the view (zoomed in on one sample, the
// name would be off screen anyway). A sample too small for its name shows it
// under the pointer instead. A view showing one sample (view.sample) draws
// only that sample's box. They are white on a dark map and black on a light
// one (the background preference can make it light), read from the view's own
// background.
//
// What is drawn is built once per sample list and sample shown: panning and
// zooming change uniforms only, and which names show is a GPU filter.
import { PathLayer, TextLayer } from 'deck.gl';
import { DataFilterExtension } from '@deck.gl/extensions';
import { samples, type Sample } from '../render/samples.ts';
// @ts-ignore: plain JS module
import { viewportSize, clientToWorld } from '../ui/dom.js';
import type { SpatialView } from './current.ts';

const SIZE = 13, CHAR_W = 0.61 * SIZE;   // px; a monospace character's width
const REACH = 6;                         // px round a box the pointer still finds it

export interface Drawn {
  name: string;
  extent: Sample['extent'];
  ring: [number, number][];
  width: number;                  // of the box, data units
  text: number;                   // of the name, px
}

// By sample list, then by the view's sample (null: all)
const _drawn = new WeakMap<Sample[], Map<number | null, Drawn[]>>();
function drawnSamples(list: Sample[], sample: number | null): Drawn[] {
  let m = _drawn.get(list);
  if (!m) _drawn.set(list, m = new Map());
  let d = m.get(sample);
  if (!d) m.set(sample, d = (sample == null ? list : list.slice(sample, sample + 1)).map(({ name, extent: e }) => ({
    name, extent: e, width: e.xmax - e.xmin, text: Array.from(name).length * CHAR_W,
    ring: [[e.xmin, e.ymin], [e.xmax, e.ymin], [e.xmax, e.ymax], [e.xmin, e.ymax], [e.xmin, e.ymin]],
  })));
  return d;
}

// One instance, as in render/marks.ts
const NAME_FILTER = new DataFilterExtension({ filterSize: 2 });

// 0 (black) on a light background, 255 (white) on a dark one
const inks = new Map<string, number>();
function ink(view: SpatialView): number {
  const bg = getComputedStyle(view.root).backgroundColor;
  let v = inks.get(bg);
  if (v == null) {
    const [r, g, b] = (bg.match(/[\d.]+/g) ?? ['0', '0', '0']).map(Number);
    v = 0.2126 * r + 0.7152 * g + 0.0722 * b > 140 ? 0 : 255;
    inks.set(bg, v);
  }
  return v;
}

/** The sample at (x, y), or the nearest within `reach` (data units) */
export function sampleAt(drawn: Drawn[], x: number, y: number, reach: number): Drawn | null {
  let best: Drawn | null = null, bestD = reach;
  for (const d of drawn) {
    const e = d.extent;
    const dist = Math.hypot(Math.max(e.xmin - x, 0, x - e.xmax), Math.max(e.ymin - y, 0, y - e.ymax));
    if (dist < bestD || (dist === bestD && !best)) { best = d; bestD = dist; }
  }
  return best;
}

// The sample under the pointer, as the data of its name's layer
const _hovered = new WeakMap<object, Drawn[]>();

/** Tracks the sample under the pointer; `render` when it changes */
export function attachSampleHover(view: SpatialView, render: () => void): void {
  const { canvas, signal } = view;
  const set = (d: Drawn | null) => {
    if ((_hovered.get(view)?.[0] ?? null) === d) return;
    if (d) _hovered.set(view, [d]); else _hovered.delete(view);
    render();
  };
  canvas.addEventListener('mousemove', (e: MouseEvent) => {
    const list = samples();
    if (list.length < 2 || !view.viewState) { set(null); return; }
    const [x, y] = clientToWorld(e.clientX, e.clientY, canvas, view.viewState);
    set(sampleAt(drawnSamples(list, view.sample), x, y, REACH / Math.pow(2, view.viewState.zoom)));
  }, { signal });
  canvas.addEventListener('mouseleave', () => set(null), { signal });
}

export function sampleLayers(view: SpatialView): any[] {
  const list = samples();
  if (list.length < 2 || !view.viewState) return [];
  const data = drawnSamples(list, view.sample);
  const c = ink(view);
  const scale = Math.pow(2, view.viewState.zoom), { width } = viewportSize(view);
  const names = {
    getText: (d: Drawn) => d.name,
    getColor: [c, c, c, c ? 200 : 190],
    getSize: SIZE, sizeUnits: 'pixels', fontFamily: 'monospace', characterSet: 'auto',
    getAlignmentBaseline: 'bottom', getPixelOffset: [0, -5],
  };
  const layers: any[] = [
    new PathLayer<Drawn>({
      id: 'sample-boxes', data, getPath: d => d.ring,
      getColor: [c, c, c, c ? 40 : 55], getWidth: 1, widthUnits: 'pixels',
    }),
    new TextLayer({
      ...names, id: 'sample-names', data,
      getPosition: (d: Drawn) => [d.extent.xmin, d.extent.ymax], getTextAnchor: 'start',
      // the names no wider than their box, whose box is narrower than the view
      extensions: [NAME_FILTER],
      getFilterValue: (d: Drawn) => [d.text / d.width, d.width],
      filterRange: [[0, scale], [0, width / scale]],
    } as any),
  ];
  const over = _hovered.get(view);
  if (over && data.includes(over[0]) && over[0].text > over[0].width * scale) {
    const { extent: e, text } = over[0];
    // From the box's right edge back where it would run out of the view
    const end = (e.xmin - view.viewState.target[0]) * scale + text > width / 2;
    layers.push(new TextLayer({
      ...names, id: 'sample-name-hover', data: over,
      getColor: [c, c, c, 255],
      getPosition: (d: Drawn) => [end ? d.extent.xmax : d.extent.xmin, d.extent.ymax],
      getTextAnchor: end ? 'end' : 'start',
      updateTriggers: { getPosition: end, getTextAnchor: end },
      background: true, getBackgroundColor: [255 - c, 255 - c, 255 - c, 190], backgroundPadding: [4, 2],
    } as any));
  }
  return layers;
}
