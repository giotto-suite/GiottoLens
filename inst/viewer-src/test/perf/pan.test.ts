import { describe, it, expect } from 'vitest';
import { panAt, panDuration, PAN_STROKES, DRAG_MS, BACK_MS } from '../../perf/pan.ts';

describe('pan leg', () => {
  it('drags, moves back with no button, then rests, stroke by stroke', () => {
    expect(panAt(0, 500).phase).toBe('drag');
    expect(panAt(DRAG_MS + 1, 500).phase).toBe('back');
    expect(panAt(DRAG_MS + BACK_MS + 1, 500).phase).toBe('rest');
    expect(panAt(panDuration(), 500).phase).toBe('done');
  });
  it('drags the full stroke, eased, and returns to the anchor', () => {
    const end = panAt(DRAG_MS - 0.001, 500);
    expect(end.x).toBeCloseTo(PAN_STROKES[0].dx * 500, 0);
    expect(panAt(DRAG_MS / 2, 500).x).toBeCloseTo(PAN_STROKES[0].dx * 250, 5);
    const rest = panAt(DRAG_MS + BACK_MS + 10, 500);
    expect([rest.x, rest.y]).toEqual([0, 0]);
  });
  it('strokes that add up to nothing, so the view ends where it began', () => {
    const sx = PAN_STROKES.reduce((a, s) => a + s.dx, 0), sy = PAN_STROKES.reduce((a, s) => a + s.dy, 0);
    expect(Math.abs(sx)).toBeLessThan(1e-9);
    expect(Math.abs(sy)).toBeLessThan(1e-9);
  });
});
