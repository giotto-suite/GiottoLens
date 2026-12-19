import { describe, it, expect, beforeEach } from 'vitest';
import { state } from '../../core/state.js';
import { viewCellRange, viewCellCount, viewExtent, sampleIndex, imageInView, txTileSample }
  from '../../render/samples.ts';
import { viewTiles, viewSource } from '../../spatial/current.ts';

const view = (sample: number | null) => ({ sample } as any);

describe('a giottoMulti view showing one sample', () => {
  beforeEach(() => {
    (state as any).cells = { n: 10 };
    (state as any).manifest = {
      extent: { xmin: 0, xmax: 30, ymin: 0, ymax: 10 },
      layers: {
        cells: { samples: [
          { name: 'a', offset: 0, n: 4, extent: { xmin: 0, xmax: 10, ymin: 0, ymax: 10 } },
          { name: 'b', offset: 4, n: 6, extent: { xmin: 20, xmax: 30, ymin: 0, ymax: 10 } },
        ] },
        transcripts: { tiles: [{ index: 0, sample: 0 }, { index: 7, sample: 1 }] },
      },
    };
  });

  it('draws its sample\'s range of the cell table, fitted to its extent', () => {
    expect(viewCellRange(view(null))).toEqual([0, 10]);
    expect(viewCellRange(view(1))).toEqual([4, 10]);
    expect(viewCellCount(view(0))).toBe(4);
    expect(viewExtent(view(1)).xmin).toBe(20);
    expect(viewExtent(view(null)).xmax).toBe(30);
  });

  it('plans and draws its sample\'s tiles and images only', () => {
    const tiles = [{ index: 1, sample: 0 }, { index: 2, sample: 1 }];
    expect(viewTiles(view(null), tiles)).toHaveLength(2);
    expect(viewTiles(view(1), tiles).map(t => t.index)).toEqual([2]);
    expect(txTileSample(7)).toBe(1);
    expect(imageInView(view(0), { sample: 1 })).toBe(false);
    expect(imageInView(view(0), {})).toBe(true);
  });

  it('names samples and view sources', () => {
    expect(sampleIndex('b')).toBe(1);
    expect(sampleIndex('zz')).toBeNull();
    expect(sampleIndex(null)).toBeNull();
    expect(viewSource('spatial')).toBe('spatial');
    expect(viewSource('spatial-2')).toBe('spatial:spatial-2');
  });
});
