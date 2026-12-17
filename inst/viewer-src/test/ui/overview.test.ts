import { describe, it, expect } from 'vitest';
import { overviewLayout, overviewToWorld, viewRect, densityAlpha } from '../../ui/overview.ts';

const ext = { xmin: 0, xmax: 2000, ymin: 0, ymax: 1000 };
const pane = { width: 1200, height: 800 };

describe('overviewLayout', () => {
  it('fits the extent in 160 x 120 keeping its shape', () => {
    expect(overviewLayout(ext, pane)).toEqual({ width: 160, height: 80, scale: 0.08 });
    const tall = overviewLayout({ xmin: 0, xmax: 500, ymin: 0, ymax: 1000 }, pane)!;
    expect([tall.width, tall.height]).toEqual([60, 120]);
  });
  it('takes at most 30% of a small pane, and none of one too small', () => {
    expect(overviewLayout(ext, { width: 400, height: 800 })!.width).toBe(120);
    expect(overviewLayout(ext, { width: 100, height: 100 })).toBeNull();
  });
  it('has nothing to show for an empty extent', () => {
    expect(overviewLayout({ xmin: 5, xmax: 5, ymin: 0, ymax: 1 }, pane)).toBeNull();
  });
});

describe('overview coordinates', () => {
  const lay = overviewLayout(ext, pane)!;
  it('puts the data\'s top left (y up) at the overview\'s top left', () => {
    expect(overviewToWorld(ext, lay, 0, 0)).toEqual([0, 1000]);
    expect(overviewToWorld(ext, lay, 80, 40)).toEqual([1000, 500]);
  });
  it('boxes the part in view', () => {
    // zoom 0: 1 px per unit, so a 400 x 200 view centred at (500, 750)
    const r = viewRect(ext, lay, { target: [500, 750], zoom: 0 }, { width: 400, height: 200 })!;
    expect(r.left).toBeCloseTo(24); expect(r.width).toBeCloseTo(32);
    expect(r.top).toBeCloseTo(12); expect(r.height).toBeCloseTo(16);
  });
  it('cuts the box to the overview, and has none outside it', () => {
    const all = viewRect(ext, lay, { target: [1000, 500], zoom: -3 }, pane)!;
    expect(all).toEqual({ left: 0, top: 0, width: 160, height: 80 });
    expect(viewRect(ext, lay, { target: [9000, 500], zoom: 0 }, pane)).toBeNull();
  });
});

describe('densityAlpha', () => {
  it('bins cells with rows top down, on a log scale', () => {
    const x = [0.5, 1.5, 1.5, 1.5, 9];
    const y = [1.5, 0.5, 0.5, 0.5, 0.5];        // x 9 is outside: skipped
    const a = densityAlpha(x, y, 5, { xmin: 0, xmax: 2, ymin: 0, ymax: 2 }, 2, 2);
    expect(a[0]).toBeGreaterThan(84);            // top left: one cell
    expect(a[0]).toBeLessThan(255);
    expect(a[3]).toBe(255);                      // bottom right: the densest
    expect(a[1]).toBe(0);
    expect(a[2]).toBe(0);
  });
  it('is empty without cells', () => {
    expect(Array.from(densityAlpha([], [], 0, ext, 2, 1))).toEqual([0, 0]);
  });
});
