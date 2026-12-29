import { describe, it, expect } from 'vitest';
import { combinable, isCombined, nameProblem, Picks, type Version } from '../../ui/combine.ts';

const v = (name: string, object: string | null, samples: string[] = []): Version =>
  ({ name, tag: `${name}.x`, object, samples });
// Newest first, as R lists them: TMA filtered since it was imported
const both = v('both', 'g3', ['TMA', 'lung']);
const tma2 = v('TMA_filtered', 'g1');
const lung = v('lung', 'g2');
const tma = v('TMA', 'g1');
const old = v('legacy', null);
const all = [both, tma2, lung, tma, old];

describe('objects to combine', () => {
  it('are single datasets with their versions, never one combined already', () => {
    expect(isCombined(both)).toBe(true);
    expect([...combinable(all)].map(([k, s]) => [k, s.map(x => x.name)]))
      .toEqual([['g1', ['TMA_filtered', 'TMA']], ['g2', ['lung']], ['legacy.x', ['legacy']]]);
  });

  it('take one version each: ticking another replaces it', () => {
    const p = new Picks();
    p.set(tma2, true);
    p.set(lung, true);
    p.set(tma, true);
    expect(p.has(tma2)).toBe(false);
    expect(p.of(all).map(s => s.name)).toEqual(['TMA', 'lung']);
    // unticking the version replaced leaves the one ticked
    p.set(tma2, false);
    expect(p.has(tma)).toBe(true);
    p.clearObject('g1');
    expect(p.of(all)).toEqual([lung]);
  });

  it('select all takes the newest version of what is not ticked, and keeps what is', () => {
    const p = new Picks();
    p.set(tma, true);
    p.setAll(all, true);
    expect(p.of(all).map(s => s.name)).toEqual(['legacy', 'TMA', 'lung']);
    p.setAll(all, false);
    p.setAll(all, true);
    expect(p.of(all).map(s => s.name)).toEqual(['legacy', 'TMA_filtered', 'lung']);
  });

  it('are named as R takes names, apart from the objects there', () => {
    expect(nameProblem('combined', ['TMA'])).toBeNull();
    expect(nameProblem('', [])).toBe('name the combined object');
    expect(nameProblem('two words', [])).toMatch(/letters/);
    expect(nameProblem('TMA', ['TMA'])).toBe('an object has this name');
  });
});
