// A giottoMulti's samples on a spatial view: a faint box round each sample's
// placed extent, with its name above it while the box is narrower than the
// view (zoomed in on one sample, the name would be off screen anyway). A view
// showing one sample (view.sample) draws only that sample's box. They are
// white on a dark map and black on a light one (the background preference
// can make it light), read from the view's own background.
import { PathLayer, TextLayer } from 'deck.gl';
import { samples, type Sample } from '../render/samples.ts';
// @ts-ignore: plain JS module
import { viewportSize } from '../ui/dom.js';
import type { SpatialView } from './current.ts';

type Drawn = { s: Sample; i: number };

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

export function sampleLayers(view: SpatialView): any[] {
  const list = samples();
  if (list.length < 2 || !view.viewState) return [];
  const drawn: Drawn[] = list.map((s, i) => ({ s, i })).filter(d => view.sample == null || d.i === view.sample);
  const ring = ({ s: { extent: e } }: Drawn): [number, number][] =>
    [[e.xmin, e.ymin], [e.xmax, e.ymin], [e.xmax, e.ymax], [e.xmin, e.ymax], [e.xmin, e.ymin]];
  const { width } = viewportSize(view);
  const scale = Math.pow(2, view.viewState.zoom);
  const c = ink(view);
  const named = drawn.filter(({ s: { extent: e } }) => (e.xmax - e.xmin) * scale < width);
  return [
    new PathLayer({
      id: 'sample-boxes', data: drawn, getPath: ring,
      getColor: [c, c, c, c ? 40 : 55], getWidth: 1, widthUnits: 'pixels',
      updateTriggers: { getColor: [c] },
    }),
    new TextLayer({
      id: 'sample-names', data: named,
      getPosition: (d: Drawn) => [d.s.extent.xmin, d.s.extent.ymax],
      getText: (d: Drawn) => d.s.name,
      getColor: [c, c, c, c ? 200 : 190],
      updateTriggers: { getColor: [c] },
      getSize: 13, sizeUnits: 'pixels', fontFamily: 'monospace', characterSet: 'auto',
      getTextAnchor: 'start', getAlignmentBaseline: 'bottom', getPixelOffset: [0, -5],
    }),
  ];
}
