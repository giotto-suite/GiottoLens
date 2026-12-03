import { describe, it, expect } from 'vitest';
import { pickLevels, levelErrorPx } from '../../render/poly-swap.ts';

describe('pickLevels', () => {
  it('changes at most the budget of tiles a frame, in order', () => {
    const r = pickLevels([
      { shown: 'a1', shownTol: 1, want: 2, ready: 'a2' },
      { shown: 'b1', shownTol: 1, want: 2, ready: 'b2' },
    ], 1);
    expect(r).toEqual({ use: ['a2', 'b1'], tols: [2, 1], swaps: 1, deferred: true });
  });
  it('keeps the level shown until the one wanted is built', () => {
    const r = pickLevels([{ shown: 'a1', shownTol: 1, want: 2, ready: null }], 1);
    expect(r).toEqual({ use: ['a1'], tols: [1], swaps: 0, deferred: false });
  });
  it('shows nothing for a tile with no level built', () => {
    expect(pickLevels([{ shown: null, shownTol: null, want: 2, ready: null }]).use).toEqual([null]);
  });
  it('holds the levels shown during a fast zoom, but gives tiles with none a level', () => {
    const r = pickLevels([
      { shown: 'a1', shownTol: 1, want: 2, ready: 'a2' },
      { shown: null, shownTol: null, want: 2, ready: 'b2' },
    ], 1, true);
    expect(r).toEqual({ use: ['a1', 'b2'], tols: [1, 2], swaps: 1, deferred: true });
  });
  it('changes a held level once it is coarser than the limit on screen', () => {
    const item = { shown: 'a4', shownTol: 4, want: 0.5, ready: 'a05' };
    expect(pickLevels([item], 1, true, 0.25, 2).use).toEqual(['a4']);
    expect(pickLevels([item], 1, true, 1, 2).use).toEqual(['a05']);
  });
  it('gives the largest error on screen', () => {
    expect(levelErrorPx([4, null, 0.5], 0.5)).toBe(2);
    expect(levelErrorPx([null], 1)).toBe(0);
  });
  it('does not count a tile already at its level', () => {
    const r = pickLevels([{ shown: 'a2', shownTol: 2, want: 2, ready: 'a2' }, { shown: null, shownTol: null, want: 2, ready: 'b2' }]);
    expect(r).toEqual({ use: ['a2', 'b2'], tols: [2, 2], swaps: 1, deferred: false });
  });
});
