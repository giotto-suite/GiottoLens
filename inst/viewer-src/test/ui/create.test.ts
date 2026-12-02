import { describe, it, expect } from 'vitest';
import { auto, blocked, cleanName, detailRows, edit, fill, joinPath, validName } from '../../ui/create-model.ts';
import { PLATFORMS } from '../../ui/platforms.ts';
import { request, type ImportForm } from '../../ui/import-model.ts';

describe('new project form', () => {
  it('cleans names as R does', () => {
    expect(cleanName(' run 1 ')).toBe('run_1');
    expect(cleanName('_x  y_')).toBe('x_y');
    expect(cleanName('HuColonCan-FFPE.v2')).toBe('HuColonCan-FFPE.v2');
    expect(cleanName('***')).toBe('');
  });

  it('takes names of letters, digits, dot, underscore and dash, starting with a letter or digit', () => {
    expect(validName('S0')).toBe(true);
    expect(validName('run_01_region_01')).toBe(true);
    expect(validName('_x')).toBe(false);
    expect(validName('a b')).toBe(false);
    expect(validName('')).toBe(false);
  });

  it('joins the folder and name with the separator the folder uses', () => {
    expect(joinPath('/Users/me/GiottoLens', 'S0')).toBe('/Users/me/GiottoLens/S0');
    expect(joinPath('/Users/me/GiottoLens/', 'S0')).toBe('/Users/me/GiottoLens/S0');
    expect(joinPath('C:\\Users\\me\\GiottoLens', 'S0')).toBe('C:\\Users\\me\\GiottoLens\\S0');
    expect(joinPath('', 'S0')).toBe('S0');
  });

  it("fills a field from R until it is edited", () => {
    let a = fill(auto(), 'run_01');
    expect(a).toEqual({ value: 'run_01', edited: false });
    a = fill(a, 'run_02');
    expect(a.value).toBe('run_02');
    a = edit('mine');
    expect(fill(a, 'run_03')).toEqual({ value: 'mine', edited: true });
    expect(fill(auto(), null).value).toBe('');
  });

  it("shows the run's details with keys in words and times in the locale", () => {
    const rows = detailRows({ run_name: 'Human_Breast_S1_Top', slide_id: '0088486',
      instrument_sn: 'XETG00253', run_start_time: '2024-11-27T22:16:00Z', panel_name: 'not a time' });
    expect(rows.map(r => r[0])).toEqual(['Run name', 'Slide ID', 'Instrument SN', 'Run start time', 'Panel name']);
    expect(rows[0][1]).toBe('Human_Breast_S1_Top');
    expect(rows[3][1]).toMatch(/2024/);
    expect(rows[3][1]).not.toBe('2024-11-27T22:16:00Z');
    expect(detailRows({ run_start_time: 'later' })).toEqual([['Run start time', 'later']]);
    expect(detailRows(null)).toEqual([]);
    expect(detailRows([] as any)).toEqual([]);
  });

  it('says what is missing before a project can be created', () => {
    const s = { platform: 'merscope', dir: '/d/region_R1', name: 'colon_region_R1', parent: '/p' };
    expect(blocked(s)).toBeNull();
    expect(blocked({ ...s, platform: '' })).toBe('choose a technology');
    expect(blocked({ ...s, dir: '' })).toBe('choose the dataset folder');
    expect(blocked({ ...s, name: '' })).toBe('give the project a name');
    expect(blocked({ ...s, name: 'a b' })).toMatch(/^the project name must be/);
    expect(blocked({ ...s, parent: '' })).toBe('choose the folder the project goes in');
  });
});

describe('technologies', () => {
  it('lists the seven technologies, all importable', () => {
    expect(PLATFORMS.map(p => p.id)).toEqual(
      ['xenium', 'atera', 'cosmx', 'merscope', 'visium', 'visiumhd', 'stereoseq']);
    expect(PLATFORMS.every(p => p.importable)).toBe(true);
  });

  it('draws each icon as one SVG on a 48 by 48 grid, hidden from screen readers', () => {
    for (const p of PLATFORMS) {
      expect(p.icon.startsWith('<svg ')).toBe(true);
      expect(p.icon.endsWith('</svg>')).toBe(true);
      expect(p.icon).toContain('viewBox="0 0 48 48"');
      expect(p.icon).toContain('aria-hidden="true"');
      expect(p.icon.match(/<svg/g)).toHaveLength(1);
    }
  });
});

describe('import request', () => {
  const form: ImportForm = {
    platform: 'merscope', label: 'MERSCOPE', dir: '/d/region_R1', info: [], notes: [], fields: [],
    project: '', snapshot: 'imported', code: '',
  };

  it('names an existing project, or a new one by folder and name', () => {
    expect(request(form, {}, '/p/x', 'imported', '', true)).toMatchObject({ project: '/p/x' });
    expect(request(form, {}, '/p/x', 'imported', '')).not.toHaveProperty('new_project');
    const r = request(form, {}, { parent: '/p', name: 'colon_region_R1' }, 'imported', 'slice 2');
    expect(r).toMatchObject({ project: '', new_project: { parent: '/p', name: 'colon_region_R1' },
      snapshot: 'imported', description: 'slice 2', analyze: false });
  });
});
