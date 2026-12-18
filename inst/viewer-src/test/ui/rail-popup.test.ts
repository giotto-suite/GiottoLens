import { describe, it, expect, beforeEach } from 'vitest';
import { claimRail, releaseRail, closeRailPopup, railHolder } from '../../ui/rail-popup.ts';

describe('rail popups: one at a time', () => {
  beforeEach(() => closeRailPopup());

  it('claiming the spot closes the popup holding it', () => {
    const closed: string[] = [];
    const a = () => { closed.push('a'); releaseRail(a); };
    const b = () => { closed.push('b'); releaseRail(b); };
    claimRail(a);
    claimRail(b);
    expect(closed).toEqual(['a']);
    expect(railHolder()).toBe(b);
  });

  it('claiming it again by the holder closes nothing', () => {
    const closed: string[] = [];
    const a = () => { closed.push('a'); releaseRail(a); };
    claimRail(a);
    claimRail(a);
    expect(closed).toEqual([]);
  });

  it('a popup closing gives the spot back, and only its own', () => {
    const a = () => releaseRail(a);
    const b = () => releaseRail(b);
    claimRail(a);
    releaseRail(b);
    expect(railHolder()).toBe(a);
    a();
    expect(railHolder()).toBeNull();
  });

  it('closeRailPopup closes whichever is open', () => {
    let closed = 0;
    const a = () => { closed++; releaseRail(a); };
    claimRail(a);
    closeRailPopup();
    expect(closed).toBe(1);
    expect(railHolder()).toBeNull();
    closeRailPopup();
    expect(closed).toBe(1);
  });
});
