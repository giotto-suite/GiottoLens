import { describe, it, expect } from 'vitest';
import { transferPoints, histogramPath } from '../../panels/images.ts';

describe('contrast histogram drawing', () => {
  it('draws the transfer line: black up to min, a ramp, full colour from max', () => {
    // domain 0..100 over 10 bins; min 20, max 60
    expect(transferPoints(20, 60, 0, 100, 10)).toBe('0,1 2,1 6,0 10,0');
  });

  it('cuts the line at the track ends when the limits lie past them (set from R)', () => {
    expect(transferPoints(-50, 50, 0, 100, 10)).toBe('0,0.5 5,0 10,0');
    expect(transferPoints(50, 150, 0, 100, 10)).toBe('0,1 5,1 10,0.5');
  });

  it('draws the histogram as an area under the bins', () => {
    expect(histogramPath([1, 0.5])).toBe('M0 1 L0 0 L1 0 L1 0.5 L2 0.5 L2 1 Z');
  });
});
