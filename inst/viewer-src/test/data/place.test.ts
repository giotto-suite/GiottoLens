import { describe, it, expect } from 'vitest';
import { placePositions } from '../../data/place.ts';

describe('placePositions', () => {
  it('moves x, y pairs through [a, b, c, d, e, f]', () => {
    const pos = new Float32Array([1, 2, 3, 4]);
    placePositions(pos, [1, 0, 10, 0, 1, -5]);
    expect(Array.from(pos)).toEqual([11, -3, 13, -1]);
    placePositions(pos, [0, -1, 0, 1, 0, 0]);   // quarter turn
    expect(Array.from(pos)).toEqual([3, 11, 1, 13]);
  });
  it('leaves positions alone without a placement', () => {
    const pos = new Float32Array([1, 2]);
    placePositions(pos, undefined);
    expect(Array.from(pos)).toEqual([1, 2]);
  });
});
