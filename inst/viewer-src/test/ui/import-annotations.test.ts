import { describe, it, expect } from 'vitest';
import { kept, takenNames, importButton, takenNote, spaceLabel, previewBox, toCanvas,
  type Inspect } from '../../ui/import-annotations-model.ts';

const ring: [number, number][] = [[0, 0], [10, 0], [10, 10], [0, 10], [0, 0]];
const info: Inspect = {
  path: '/x.geojson', n: 3, dropped: 0, max: 5000, coords: 'data', suggested: 'flip_y',
  features: [
    { name: 'tissue', polys: [[ring]], background: true },
    { name: 'tumor', polys: [[ring]], background: false },
    { name: 'stroma', polys: [[ring]], background: false },
  ],
};
const off = { removeBackground: false, overwrite: false };

describe('annotation import window (adr/0043)', () => {
  it('background removal leaves out the flagged features', () => {
    expect(kept(info, off)).toHaveLength(3);
    expect(kept(info, { ...off, removeBackground: true }).map(f => f.name)).toEqual(['tumor', 'stroma']);
  });

  it('imports when no name is taken', () => {
    expect(importButton(info, off, ['other'])).toEqual({ label: 'Import 3', disabled: false, why: null });
  });

  it('asks for the tick before replacing taken names', () => {
    expect(takenNames(info, off, ['tumor', 'x'])).toEqual(['tumor']);
    const b = importButton(info, off, ['tumor']);
    expect(b.label).toBe('Overwrite 1');
    expect(b.disabled).toBe(true);
    expect(importButton(info, { ...off, overwrite: true }, ['tumor']).disabled).toBe(false);
    // a taken name background removal leaves out is not replaced
    expect(takenNames(info, { ...off, removeBackground: true }, ['tissue'])).toEqual([]);
  });

  it('refuses no file, a file R found a problem with, or an empty import', () => {
    expect(importButton(null, off, [])).toEqual({ label: 'Import', disabled: true, why: 'choose a file first' });
    expect(importButton({ ...info, problem: 'the file has no polygons' }, off, []).disabled).toBe(true);
    const all = { ...info, features: [info.features![0]] };
    expect(importButton(all, { ...off, removeBackground: true }, []).disabled).toBe(true);
  });

  it('says which names are taken, five at most', () => {
    expect(takenNote([])).toBe('');
    expect(takenNote(['a'])).toBe('1 name is taken: a');
    expect(takenNote(['a', 'b', 'c', 'd', 'e', 'f', 'g'])).toBe('7 names are taken: a, b, c, d, e, … (2 more)');
  });

  it('labels a space with how much of the shapes lies on the data', () => {
    expect(spaceLabel({ id: 'flip_y', label: 'Data coordinates, y flipped', fit: 0.97 }))
      .toBe('Data coordinates, y flipped — 97% on the data');
    expect(spaceLabel({ id: 'he', label: 'Pixels of image he', fit: 0.001 })).toBe('Pixels of image he — <1% on the data');
    expect(spaceLabel({ id: 'data', label: 'Data coordinates', fit: 0 })).toBe('Data coordinates — 0% on the data');
    expect(spaceLabel({ id: 'data', label: 'Data coordinates', fit: null })).toBe('Data coordinates');
  });

  it('previews with y up, as the view draws', () => {
    const box = previewBox(info.features!, { xmin: 0, xmax: 10, ymin: 0, ymax: 10 })!;
    const at = toCanvas(box, 100, 100);
    expect(at([0, 10])[1]).toBeLessThan(at([0, 0])[1]);
  });
});
