import { describe, it, expect } from 'vitest';
import { cleanName, joinPath, projectBlocked, validName } from '../../ui/create-model.ts';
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

  it('checks a new project of several datasets by its name and folder only', () => {
    expect(projectBlocked('', '/p')).toBe('give the project a name');
    expect(projectBlocked('a b', '/p')).toMatch(/letters, digits/);
    expect(projectBlocked('run_1', '')).toBe('choose the folder the project goes in');
    expect(projectBlocked('run_1', '/p')).toBeNull();
  });
});
