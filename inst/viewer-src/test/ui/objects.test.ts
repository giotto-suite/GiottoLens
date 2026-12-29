import { describe, it, expect } from 'vitest';
import { combinedFrom, objectFacts, latestSave, projectObjects, samplesOf, savesByObject, workedOn, type ObjectVersion } from '../../ui/objects.ts';

const v = (name: string, object: string | null, more: Partial<ObjectVersion> = {}): ObjectVersion =>
  ({ name, tag: `${name}.x`, object, parents: [], ...more });

// Newest first, as R lists them
const snaps = [
  v('a_filtered', 'A', { parents: ['a.x'], cells: 900, features: 380 }),
  v('joint', null, { samples: ['a', 'b'], parents: ['a.x', 'b.x'], cells: 3000 }),
  v('b', 'B', { cells: 2000 }),
  v('a', 'A', { cells: 1000, dataset: { platform: 'xenium', region_name: 'TMA', other: 'x' } }),
];

describe('a project\'s objects', () => {
  const objs = projectObjects(snaps);

  it('are in the order made, whichever got a version last, and named by their first', () => {
    expect(objs.map(o => o.name)).toEqual(['a', 'b', 'joint']);
    expect(objs[0].versions.map(s => s.name)).toEqual(['a_filtered', 'a']);
    expect(objs.map(o => o.combined)).toEqual([false, false, true]);
  });

  it('know what they were combined in', () => {
    expect(combinedFrom(objs[0], objs).map(o => o.name)).toEqual(['joint']);
    expect(combinedFrom(objs[2], objs)).toEqual([]);
  });

  it('take features from the newest version and the dataset from the one that has it, and leave out what the row says', () => {
    expect(objectFacts(objs[0], true)).toEqual([['Features', '380'], ['Technology', 'xenium'], ['Region', 'TMA']]);
    expect(objectFacts(objs[0], false)).toEqual([['Features', '380'], ['Region', 'TMA']]);
    expect(objectFacts(objs[2], true)).toEqual([]);
  });

  it('link a combined object\'s samples to the versions they came from, by name', () => {
    expect(samplesOf(objs[2], objs).map(s => [s.name, s.version?.tag])).toEqual([['a', 'a.x'], ['b', 'b.x']]);
    const later = projectObjects([v('j2', null, { samples: ['a', 'renamed'], parents: ['a_filtered.x', 'b.x'] }), ...snaps]);
    expect(samplesOf(later.find(o => o.name === 'j2')!, later).map(s => s.version?.tag ?? null)).toEqual(['a_filtered.x', null]);
    expect(samplesOf(objs[0], objs)).toEqual([]);
  });
});

describe('the objects worked on', () => {
  const at = (h: number) => `2026-12-29T${String(h).padStart(2, '0')}:00:00Z`;
  const w = (name: string, object: string, h: number, more: Partial<ObjectVersion> = {}) => ({ ...v(name, object, more), created: at(h) });
  const all = [w('c_auto', 'C', 6), w('joint', 'J', 5, { samples: ['a', 'b'] }), w('d', 'D', 4), w('c', 'C', 3), w('b', 'B', 2), w('a', 'A', 1)];
  const objs = projectObjects(all);
  const save = (snapshot: string | null, h: number) => ({ snapshot, updated: at(h) });
  const by = savesByObject(all, [save('a', 7), save('a', 9), save('gone', 8), save(null, 1)]);
  const names = (o: { name: string }[]) => o.map(x => x.name);

  it('are the combined ones and datasets with a version or a save more, the last worked on first', () => {
    expect(names(workedOn(objs, objs, by))).toEqual(['a', 'c', 'joint']);
    expect(workedOn(projectObjects(all.slice(2)), projectObjects(all.slice(2)), new Map())).toEqual([]);
  });

  it('count a version that is not listed', () => {
    const listed = projectObjects(all.filter(s => s.name !== 'c_auto'));
    expect(names(workedOn(listed, objs, by))).toEqual(['a', 'c', 'joint']);
  });

  it('open as last left: the newest save, or a version made since', () => {
    const on = [{ ...save('a', 9), mine: false }, { ...save('a', 7), mine: true }];
    expect(latestSave({ created: at(1) }, on)).toBe(on[1]);
    expect(latestSave({ created: at(8) }, on)).toBeNull();
    expect(latestSave({ created: null }, [save(null, 3)])).toBeNull();
  });

  it('have their saves newest first, those on no snapshot apart', () => {
    expect(by.get('A')!.map(s => s.updated)).toEqual([at(9), at(7)]);
    expect(by.get('')!).toHaveLength(2);
  });
});
