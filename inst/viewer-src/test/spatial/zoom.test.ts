import { describe, it, expect } from 'vitest';
import { zoomedBy } from '../../spatial/zoom.ts';

describe('zoom buttons', () => {
  const vs = { target: [10, 20, 0], zoom: 2, minZoom: 0, maxZoom: 5 };

  it('steps one doubling at a time and keeps the centre', () => {
    expect(zoomedBy(vs, 1)).toEqual({ ...vs, zoom: 3 });
    expect(zoomedBy(vs, -1)).toEqual({ ...vs, zoom: 1 });
    expect(zoomedBy(vs, 1).target).toBe(vs.target);
  });

  it('stops at the view\'s min and max zoom', () => {
    expect(zoomedBy({ ...vs, zoom: 4.5 }, 1).zoom).toBe(5);
    expect(zoomedBy({ ...vs, zoom: 0.4 }, -1).zoom).toBe(0);
    expect(zoomedBy({ ...vs, zoom: 5 }, 1).zoom).toBe(5);
  });

  it('is unbounded without limits', () => {
    expect(zoomedBy({ zoom: 0 }, -3).zoom).toBe(-3);
  });
});
