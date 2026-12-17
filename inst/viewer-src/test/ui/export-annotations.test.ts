import { describe, it, expect } from 'vitest';
import { EXPORT_FORMATS, exportNames, saveLabel, savedNote } from '../../ui/export-annotations-model.ts';

describe('annotation export window', () => {
  const list = [{ id: 'a', name: 'tumor' }, { id: 'b', name: 'stroma' }];

  it('writes all, or the selected one', () => {
    expect(exportNames(list, 'all', 'b')).toEqual(['tumor', 'stroma']);
    expect(exportNames(list, 'selected', 'b')).toEqual(['stroma']);
    expect(exportNames(list, 'selected', null)).toEqual(['tumor', 'stroma']);   // none selected
  });
  it('asks to replace a file R found there', () => {
    expect(saveLabel(2, false)).toBe('Save 2…');
    expect(saveLabel(2, true)).toBe('Replace');
    expect(savedNote(1, '/x/a.geojson')).toBe('Saved 1 annotation to /x/a.geojson');
  });
  it('offers the formats R writes', () => {
    expect(EXPORT_FORMATS.map(f => f.ext)).toEqual(['geojson', 'gpkg', 'shp', 'kml', 'gml', 'wkt']);
  });
});
