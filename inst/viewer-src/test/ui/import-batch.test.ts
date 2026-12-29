import { describe, it, expect } from 'vitest';
import {
  contents, defaultName, duplicateNames, fileCheck, imageCount, newEntry, overview, overviewText, problem,
  sameDir, toImport, uniqueName, type Entry,
} from '../../ui/import-batch-model.ts';
import type { ImportForm } from '../../ui/import-model.ts';
// Forms as R's import_detect answers them, with made-up runs and paths
import xenium from '../fixtures/import_form_xenium.json';
import cosmx from '../fixtures/import_form_cosmx.json';

const X = () => structuredClone(xenium) as unknown as ImportForm;
const C = () => structuredClone(cosmx) as unknown as ImportForm;

function ready(form: ImportForm, name: string): Entry {
  const e = newEntry(form.dir, form.platform);
  return { ...e, state: 'ready', form, name };
}

describe('import of several datasets', () => {
  it('names a dataset from its sample, else its folder, as R takes names', () => {
    expect(defaultName(X(), '/data/x')).toBe('S1_Top');
    expect(defaultName(undefined, '/data/run 1/region_R1/')).toBe('region_R1');
    expect(defaultName({ ...X(), name: 'HuColon FFPE (v2)' }, '/d')).toBe('HuColon_FFPE_v2');
  });

  it('gives a dataset a name no other has', () => {
    expect(uniqueName('S1_Top', [])).toBe('S1_Top');
    expect(uniqueName('S1_Top', ['S1_Top'])).toBe('S1_Top_2');
    expect(uniqueName('S1_Top', ['S1_Top', 'S1_Top_2'])).toBe('S1_Top_3');
  });

  it('compares folders without a trailing separator', () => {
    expect(sameDir('/data/a/', '/data/a')).toBe(true);
    expect(sameDir('/data/a', '/data/ab')).toBe(false);
  });

  it("counts a dataset's files and images", () => {
    const f = X();
    expect(fileCheck(f)).toEqual({ found: 9, missing: [] });   // cell metadata is off
    expect(imageCount(f)).toEqual({ on: 4, total: 4 });
    const rows = structuredClone(f.fields.find(x => x.key === 'load_images')!.value) as any[];
    rows[1].on = false;
    expect(imageCount(f, { load_images: rows })).toEqual({ on: 3, total: 4 });
  });

  it('needs a missing file only while its load switch is on', () => {
    const f = C();
    f.fields.find(x => x.key === 'metadata_path')!.info!.exists = false;
    expect(fileCheck(f).missing).toEqual(['Cell metadata']);
    expect(fileCheck(f, { load_cellmeta: false }).missing).toEqual([]);
    const e = ready(f, 'S0');
    expect(problem(e, new Set())).toBe('missing: Cell metadata');
    expect(problem({ ...e, values: { load_cellmeta: false } }, new Set())).toBeNull();
  });

  it('stops Import while two datasets share a name or a name R does not take', () => {
    const a = ready(X(), 'S1_Top');
    const b = ready(X(), 'S1_Top');
    const dups = duplicateNames([a, b]);
    expect(dups).toEqual(new Set(['S1_Top']));
    expect(problem(a, dups)).toMatch(/also named S1_Top/);
    expect(toImport([a, b]).blocked).toBe('2 datasets need attention');
    b.name = 'S1_Top_rerun';
    expect(toImport([a, b]).blocked).toBeNull();
    b.name = 'bad name';
    expect(problem(b, new Set())).toMatch(/letters, digits/);
  });

  it('imports only datasets not imported yet', () => {
    const a = { ...ready(X(), 'A'), state: 'done' as const };
    const b = ready(X(), 'B');
    expect(toImport([a, b]).entries).toEqual([b]);
    expect(toImport([a]).blocked).toBe('every dataset is imported');
    expect(toImport([]).blocked).toBe('add a dataset');
  });

  it('sums the list up', () => {
    const f = C();
    f.fields.find(x => x.key === 'metadata_path')!.info!.exists = false;
    const list = [ready(X(), 'A'), ready(f, 'B'), newEntry('/d', 'xenium'), { ...ready(X(), 'C'), state: 'done' as const }];
    const o = overview(list);
    expect(o).toEqual({ total: 4, ready: 1, attention: 1, detecting: 1, done: 1 });
    expect(overviewText(o)).toBe('4 datasets · 1 imported · 1 ready · 1 needs attention · 1 detecting');
    expect(overviewText(overview([]))).toBe('no datasets yet');
  });

  it('sums up what a dataset holds and what is loaded, for its bar', () => {
    expect(contents(X())).toEqual(['120,000 cells', '4 images', 'transcripts', 'expression matrix',
      'boundaries (cell, nucleus)', 'panel Example panel']);
    expect(contents(X(), { load_transcripts: false, load_cellmeta: true })).toContain('cell metadata');
    expect(contents(X(), { load_transcripts: false })).not.toContain('transcripts');
    expect(contents(C())[0]).toBe('1 FOV');
  });
});
