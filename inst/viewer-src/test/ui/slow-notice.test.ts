import { describe, it, expect } from 'vitest';
import { FrameWindow, WINDOW_MS, SLOW_FPS } from '../../ui/slow-notice.ts';

const fill = (w: FrameWindow, dt: number, ms: number) => { for (let t = 0; t < ms; t += dt) w.add(dt); };

describe('slow drawing window', () => {
  it('has no rate until a full window of moving', () => {
    const w = new FrameWindow();
    fill(w, 1000 / 60, WINDOW_MS / 2);
    expect(w.fps()).toBeNull();
  });
  it('measures the frame rate over the last window only', () => {
    const w = new FrameWindow();
    fill(w, 1000 / 20, WINDOW_MS);      // slow at first
    expect(w.fps()!).toBeLessThan(SLOW_FPS);
    fill(w, 1000 / 60, WINDOW_MS * 2);  // then smooth: the slow frames leave
    expect(w.fps()!).toBeCloseTo(60, 0);
  });
  it('starts over when cleared', () => {
    const w = new FrameWindow();
    fill(w, 50, WINDOW_MS);
    w.clear();
    expect(w.fps()).toBeNull();
  });
});
