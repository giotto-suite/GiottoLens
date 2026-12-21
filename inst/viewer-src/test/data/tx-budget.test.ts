import { describe, it, expect, beforeEach } from 'vitest';
import { state } from '../../core/state.js';
import { store } from '../../core/store.ts';
import { txCount, txShare, shareStride, budgeted, MAX_BUDGET_STRIDE } from '../../data/tx-budget.ts';

const view = (sample: number | null) => ({ sample } as any);

describe('the transcript budget', () => {
  beforeEach(() => {
    (state as any).manifest = {
      extent: { xmin: 0, xmax: 100, ymin: 0, ymax: 100 },
      layers: {
        cells: { samples: [
          { name: 'a', offset: 0, n: 1, extent: { xmin: 0, xmax: 50, ymin: 0, ymax: 100 } },
          { name: 'b', offset: 1, n: 1, extent: { xmin: 50, xmax: 100, ymin: 0, ymax: 100 } },
        ] },
        transcripts: { tiles: [{ index: 1, n: 600000, sample: 0 }, { index: 2, n: 400000, sample: 1 },
          { index: 3, sample: 1 }] },
      },
    };
  });

  it('counts a view\'s transcripts from its tiles', () => {
    expect(txCount(view(null))).toBe(1e6);
    expect(txCount(view(1))).toBe(4e5);
  });

  it('thins to the density per square pixel, filling in as the view zooms in', () => {
    // 1e6 points over 100 x 100 at 1 px a unit: 100 a pixel; at density 0.5, 1/200
    expect(txShare(view(null), 0)).toBeCloseTo(0.5 / 100);
    expect(txShare(view(null), 1)).toBeCloseTo(4 * 0.5 / 100);
    expect(txShare(view(null), 10)).toBe(1);
    // a sample over half the extent with 0.4 of the points
    expect(txShare(view(1), 0)).toBeCloseTo(0.5 * 5000 / 4e5);
  });

  it('decodes at the largest power of 4 that keeps the share', () => {
    expect(shareStride(1)).toBe(1);
    expect(shareStride(0.3)).toBe(1);
    expect(shareStride(0.25)).toBe(4);
    expect(shareStride(0.2)).toBe(4);
    expect(shareStride(1 / 16)).toBe(16);
    expect(shareStride(1e-9)).toBe(MAX_BUDGET_STRIDE);
  });

  it('applies with every transcript shown, not with genes picked', () => {
    store.setState({ genes: [] } as any);
    expect(budgeted()).toBe(true);
    store.setState({ genes: ['Actb'] } as any);
    expect(budgeted()).toBe(false);
    store.setState({ genes: [] } as any);
  });
});

describe('scrambled transcript tiles', async () => {
  const { scrambleStep } = await import('../../data/tiles.js');
  const { drawCount } = await import('../../data/tx-budget.ts');

  it('walks every row once, any prefix spread evenly over the rows', () => {
    for (const n of [1, 2, 3, 10, 64, 1000, 4096, 99991]) {
      const step = scrambleStep(n), seen = new Uint8Array(n);
      for (let j = 0, r = 0; j < n; j++, r = (r + step) % n) seen[r]++;
      expect(seen.every(v => v === 1)).toBe(true);
    }
    // the first tenth of 10000 rows fall about evenly in ten bands
    const n = 10000, step = scrambleStep(n), bands = new Array(10).fill(0);
    for (let j = 0, r = 0; j < n / 10; j++, r = (r + step) % n) bands[Math.floor(r / 1000)]++;
    expect(Math.min(...bands)).toBeGreaterThan(80);
    expect(Math.max(...bands)).toBeLessThan(120);
  });

  it('draws the share of a tile\'s rows from the points it holds', () => {
    expect(drawCount(0.1, { length: 1000, stride: 1 })).toBe(100);
    expect(drawCount(0.1, { length: 250, stride: 4 })).toBe(100);
    expect(drawCount(1, { length: 250, stride: 4 })).toBe(250);
  });
});
