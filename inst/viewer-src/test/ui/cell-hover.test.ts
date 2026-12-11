import { describe, it, expect } from 'vitest';
import { nearestCell } from '../../ui/cell-hover.ts';
import { markRadius, DOT_PX } from '../../render/marks.ts';

// Cells 0-2 in one tile, 3-4 in another
const pos = new Float32Array([0, 0, 1, 0, 5, 5, 100, 100, 101, 100]);
const tiles = [
  { offset: 0, n: 3, xmin: 0, xmax: 5, ymin: 0, ymax: 5 },
  { offset: 3, n: 2, xmin: 100, xmax: 101, ymin: 100, ymax: 100 },
];

describe('cell under the pointer', () => {
  it('finds the nearest cell within the radius', () => {
    expect(nearestCell(pos, tiles, 0.8, 0.1, 1)).toBe(1);
    expect(nearestCell(pos, tiles, 100.2, 100, 1)).toBe(3);
  });
  it('finds nothing farther than the radius', () => {
    expect(nearestCell(pos, tiles, 50, 50, 1)).toBe(-1);
  });
  it('skips tiles whose box is out of reach', () => {
    // Cell 3 would be nearest, but its tile box says it is not there
    const lying = [{ offset: 3, n: 2, xmin: 0, xmax: 1, ymin: 0, ymax: 1 }];
    expect(nearestCell(pos, lying, 150, 150, 100)).toBe(-1);
    expect(nearestCell(pos, [tiles[1]], 150, 150, 100)).toBe(4);
  });
  it('scans a run with no box', () => {
    expect(nearestCell(pos, [{ offset: 0, n: 5 }], 5, 4.5, 1)).toBe(2);
  });
  it('skips cells thinned out', () => {
    const ranks = [0.1, 0.9, 0.2, 0.3, 0.4];
    expect(nearestCell(pos, tiles, 0.8, 0.1, 1, ranks, 0.5)).toBe(0);
    expect(nearestCell(pos, tiles, 0.8, 0.1, 1, ranks, 1)).toBe(1);
  });
  it('takes the later cell on a tie, as it draws on top', () => {
    expect(nearestCell(pos, tiles, 0.5, 0, 1)).toBe(1);
  });
});

describe('mark radius', () => {
  it('is a dot and a pixel, in data units', () => {
    expect(markRadius(undefined, 0)).toBe(DOT_PX + 1);
    expect(markRadius(undefined, 1)).toBe((DOT_PX + 1) / 2);
  });
  it('is a circle at its size, or its pixel minimum', () => {
    const c = { shape: 'circle' as const, size: 10, angle: 0 };
    expect(markRadius(c, 0)).toBe(6);
    expect(markRadius(c, -5)).toBeCloseTo((DOT_PX + 1) * 32);
  });
});
