import { describe, it, expect, beforeEach, afterEach, vi } from 'vitest';
import { state } from '../../core/state.js';
import { sampleLayers, sampleAt, attachSampleHover } from '../../spatial/sample-boxes.ts';
import type { Sample } from '../../render/samples.ts';

// Boxes 100 wide, 5 apart; names of 8 characters are 63 px wide
const row = (n: number, name = (i: number) => `sample_${i}`): Sample[] => Array.from({ length: n }, (_, i) =>
  ({ name: name(i), offset: i, n: 1, extent: { xmin: i * 105, xmax: i * 105 + 100, ymin: 0, ymax: 100 } }));
const show = (samples: Sample[]) => { (state as any).manifest = { layers: { cells: { samples } } }; };
let bg = 'rgb(13, 17, 23)';
const makeView = (over = {}) => {
  const on: Record<string, (e: any) => void> = {};
  return { sample: null, viewState: { target: [0, 0], zoom: 0 }, on,
    root: { clientWidth: 400, clientHeight: 300, classList: { contains: () => false } },
    canvas: { addEventListener: (type: string, f: any) => { on[type] = f; },
      getBoundingClientRect: () => ({ left: 0, top: 0, width: 400, height: 300 }) }, ...over } as any;
};
const at = (v: any, zoom: number, target = [0, 0]) => { v.viewState = { target, zoom }; return v; };
// The names a filterRange leaves, as deck.gl's DataFilterExtension does
const named = (v: any): string[] => {
  const p = sampleLayers(v)[1].props;
  return p.data.filter((d: any) => p.getFilterValue(d).every((x: number, k: number) =>
    x >= p.filterRange[k][0] && x <= p.filterRange[k][1])).map((d: any) => d.name);
};
const hovered = (v: any) => sampleLayers(v).find(l => l.id === 'sample-name-hover')?.props;
// The pointer at a data position
const point = (v: any, x: number, y: number) => {
  const { target: [cx, cy], zoom } = v.viewState, k = 2 ** zoom;
  v.on.mousemove({ clientX: (x - cx) * k + 200, clientY: (cy - y) * k + 150 });
};

describe('the samples\' boxes and names', () => {
  beforeEach(() => { bg = 'rgb(13, 17, 23)'; vi.stubGlobal('getComputedStyle', () => ({ backgroundColor: bg })); });
  afterEach(() => vi.unstubAllGlobals());

  it('keep their data and extension while the camera and ink change', () => {
    show(row(3));
    const v = makeView(), a = sampleLayers(v);
    bg = 'rgb(255, 255, 255)';
    const b = sampleLayers(at(v, 1.7, [50, 9]));
    a.forEach((l, i) => expect(b[i].props.data).toBe(l.props.data));
    expect(b[1].props.extensions[0]).toBe(a[1].props.extensions[0]);
    expect([a[0].props.getColor[0], b[0].props.getColor[0]]).toEqual([255, 0]);
  });

  it('are a view\'s sample only, none for one sample, and follow another object', () => {
    show(row(3));
    expect(sampleLayers(makeView({ sample: 1 }))[0].props.data.map((d: any) => d.name)).toEqual(['sample_1']);
    expect(sampleLayers(makeView())[0].props.data).toHaveLength(3);
    show(row(2));
    expect(sampleLayers(makeView())[0].props.data).toHaveLength(2);
    show(row(1));
    expect(sampleLayers(makeView())).toEqual([]);
  });

  it('are named while the name fits its box and the box the view', () => {
    show(row(3, i => ['a', 'sample_1', 'a_much_longer_name'][i]));
    const v = makeView();
    expect(named(v)).toEqual(['a', 'sample_1']);
    expect(named(at(v, -1))).toEqual(['a']);
    expect(named(at(v, 1))).toEqual(['a', 'sample_1', 'a_much_longer_name']);
    expect(named(at(v, 2.1))).toEqual([]);
  });

  it('show a name that does not fit under the pointer', () => {
    show(row(3));
    const v = at(makeView(), -1), render = vi.fn();
    attachSampleHover(v, render);
    point(v, 150, 50);
    expect(hovered(v).data[0].name).toBe('sample_1');
    point(v, 160, 50);
    expect(render).toHaveBeenCalledTimes(1);
    const { data } = hovered(v);
    expect(hovered(v).data).toBe(data);
    // Zoomed in until it fits, the name above the box is the only one
    expect(hovered(at(v, 0))).toBeUndefined();
    at(v, -1).on.mouseleave();
    expect(hovered(v)).toBeUndefined();
    expect(render).toHaveBeenCalledTimes(2);
  });

  it('keep a hovered name inside the view, and drop it with its object', () => {
    show(row(3));
    const v = at(makeView(), -2, [-400, 0]);
    attachSampleHover(v, () => {});
    point(v, 150, 50);
    expect(hovered(v).getTextAnchor).toBe('start');
    expect(hovered(at(v, -2, [-600, 0])).getTextAnchor).toBe('end');
    show(row(3));
    expect(hovered(v)).toBeUndefined();
  });

  it('are found under the pointer, or just beside it', () => {
    show(row(2));
    const drawn = sampleLayers(makeView())[0].props.data;
    expect(sampleAt(drawn, 50, 50, 0)?.name).toBe('sample_0');
    expect(sampleAt(drawn, 104, 50, 6)?.name).toBe('sample_1');
    expect(sampleAt(drawn, 50, 107, 6)).toBeNull();
  });
});
