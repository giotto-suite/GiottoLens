import { describe, it, expect } from 'vitest';
import {
  blankRow, changed, clean, duration, formatSize, initialValues, pathStatus, request, stepRows,
  type Field, type ImportForm,
} from '../../ui/import-model.ts';

const info = (path: string, exists = true) => ({ path, exists, dir: false, size: exists ? 2048 : null });

const bounds: Field = {
  key: 'bounds_path', label: 'Boundaries', group: 'files', type: 'rows', columns: ['name', 'path'],
  value: [{ name: 'cell', path: '/d/cells.parquet', on: true, path_info: info('/d/cells.parquet') }],
  default: [{ name: 'cell', path: '/d/cells.parquet', on: true, path_info: info('/d/cells.parquet') }],
};
const feat: Field = {
  key: 'feat_type', label: 'Feature types', group: 'loading', type: 'rows', columns: ['feat_type', 'keywords'],
  value: [{ feat_type: 'rna', keywords: '' }, { feat_type: 'NegControlProbe', keywords: 'NegControlProbe' }],
  default: [{ feat_type: 'rna', keywords: '' }, { feat_type: 'NegControlProbe', keywords: 'NegControlProbe' }],
};
const qv: Field = { key: 'qv_threshold', label: 'QV', group: 'loading', type: 'number', value: 20, default: 20 };
const form: ImportForm = {
  platform: 'xenium', label: 'Xenium', dir: '/d', info: [], notes: [], fields: [bounds, feat, qv],
  project: '/p/d', snapshot: 'imported', code: '',
};

describe('import form', () => {
  it('copies the values, so editing leaves the form as R sent it', () => {
    const v = initialValues(form);
    (v.bounds_path as any)[0].path = '/other';
    expect((bounds.value as any)[0].path).toBe('/d/cells.parquet');
  });

  it('marks a field changed only when it differs from the reader default', () => {
    const v = initialValues(form);
    expect(changed(bounds, v.bounds_path)).toBe(false);
    (v.bounds_path as any)[0].on = false;
    expect(changed(bounds, v.bounds_path)).toBe(true);
    expect(changed(qv, 20)).toBe(false);
    expect(changed(qv, 30)).toBe(true);
    // feature type rows have no switch: only their text counts
    expect(changed(feat, [{ feat_type: 'rna', keywords: ' ' }, { feat_type: 'NegControlProbe', keywords: 'NegControlProbe', on: false }])).toBe(false);
    expect(changed(feat, [{ feat_type: 'rna', keywords: '' }])).toBe(true);
  });

  it('sends every field without the path info R added, and the project imported into', () => {
    const r = request(form, initialValues(form), '/p/x', 'snap', '');
    expect(r).toMatchObject({ platform: 'xenium', dir: '/d', project: '/p/x', snapshot: 'snap' });
    expect(Object.keys(r.values)).toEqual(['bounds_path', 'feat_type', 'qv_threshold']);
    expect((r.values.bounds_path as any)[0]).toEqual({ name: 'cell', path: '/d/cells.parquet', on: true });
    expect(clean(5)).toBe(5);
  });

  it('sends the options the form was detected with', () => {
    expect(request(form, initialValues(form), '/p/x', 'snap', '').options).toEqual({});
    const cell = { ...form, platform: 'stereoseq', options: { type: 'cell' } };
    expect(request(cell, initialValues(cell), '/p/x', 'snap', '').options).toEqual({ type: 'cell' });
  });

  it('compares an optional number by value, empty as none', () => {
    const score: Field = { key: 'score_threshold', label: 'Score', group: 'loading', type: 'number',
      value: null, default: null, optional: true };
    expect(changed(score, null)).toBe(false);
    expect(changed(score, 0)).toBe(true);
    expect(changed({ ...score, default: 2 }, 2)).toBe(false);
  });

  it('compares a choice by the value picked', () => {
    const bin: Field = { key: 'bin', label: 'Bin size', group: 'loading', type: 'choice', value: 8, default: 8,
      choices: [{ value: 2, label: '2 \u00b5m' }, { value: 8, label: '8 \u00b5m' }, { value: 16, label: '16 \u00b5m' }] };
    expect(changed(bin, 8)).toBe(false);
    expect(changed(bin, 16)).toBe(true);
  });

  it('shows each step with its mark, time and, while it counts, a bar', () => {
    const now = 1000 * 1000;
    const rows = stepRows([
      { label: 'Create the project', state: 'done', started: 990, ended: 991 },
      { label: 'Transcripts', state: 'running', started: 995, done: 3, total: 12 },
      { label: 'Polygons: cell', state: 'pending' },
      { label: 'Image: dapi', state: 'error', started: 900, ended: 1030 },
    ], now);
    expect(rows.map(r => r.mark)).toEqual(['\u2713', '\u25d4', '\u25cb', '\u2717']);
    expect(rows.map(r => r.time)).toEqual(['1s', '5s', '', '2m 10s']);
    expect(rows[1]).toMatchObject({ pct: 25, count: '3/12' });
    expect(rows[0].pct).toBeNull();
    expect(duration(3725 * 1000)).toBe('1h 02m');
  });

  it('adds blank rows with a switch only where rows have one', () => {
    expect(blankRow(bounds)).toEqual({ name: '', path: '', on: true });
    expect(blankRow(feat)).toEqual({ feat_type: '', keywords: '' });
  });

  it('shows sizes and file status', () => {
    expect(formatSize(512)).toBe('512 B');
    expect(formatSize(1536)).toBe('1.5 KB');
    expect(formatSize(3 * 1024 ** 3)).toBe('3.0 GB');
    expect(formatSize(null)).toBe('');
    expect(pathStatus(info('/a'), true).cls).toBe('ok');
    expect(pathStatus(info('/a', false), true)).toEqual({ text: 'not found', cls: 'missing' });
    expect(pathStatus(undefined, true).cls).toBe('missing');
    expect(pathStatus(undefined, false).text).toBe('');
    expect(pathStatus({ path: '/d', exists: true, dir: true, size: null }, true).text).toBe('\u2713 folder');
  });

});
