import { describe, it, expect } from 'vitest';
import {
  numberKey, rangeKey, sliderPos, sliderValue, tableRows, paramShown,
  type ResultTable, type Step, type Param,
} from '../../panels/analysis-model.ts';

describe('parameters', () => {
  describe('number parameters', () => {
    const res: Param = { id: 'resolution', label: 'resolution', value: '1', type: 'number',
      min: 0.001, max: null, integer: false, auto: false, choices: [{ value: '1', label: '1' }] };
    const pcs: Param = { id: 'k', label: 'k', value: '10', type: 'number',
      min: 2, integer: true, choices: [] };
    const nn: Param = { id: 'n_neighbors', label: 'neighbors', value: 'auto', type: 'number',
      min: 2, integer: true, auto: true, choices: [] };
    it('takes any value in range, not only the suggestions', () => {
      expect(numberKey(res, '0.37')).toBe('0.37');
      expect(numberKey(res, ' 2 ')).toBe('2');
      expect(numberKey(pcs, '17')).toBe('17');
    });
    it('rejects text, out-of-range and fractional values', () => {
      expect(numberKey(res, 'abc')).toBeNull();
      expect(numberKey(res, '0')).toBeNull();
      expect(numberKey(pcs, '1')).toBeNull();
      expect(numberKey(pcs, '12.5')).toBeNull();
      expect(numberKey(res, '')).toBeNull();
    });
    it('maps an empty box to auto where allowed', () => {
      expect(numberKey(nn, '')).toBe('auto');
      expect(numberKey(nn, '25')).toBe('25');
    });
  });

  describe('PC ranges', () => {
    const r: Param = { id: 'dimensions_to_use', label: 'PCs', value: '1:10', type: 'range',
      min: 1, max: 38, integer: true, choices: [] };
    it('takes from:to with from < to within the PCs', () => {
      expect(rangeKey(r, '2:15')).toBe('2:15');
      expect(rangeKey(r, ' 3 : 30 ')).toBe('3:30');
      expect(rangeKey(r, '0:10')).toBeNull();
      expect(rangeKey(r, '10:10')).toBeNull();
      expect(rangeKey(r, '5:39')).toBeNull();
      expect(rangeKey(r, '10')).toBeNull();
    });
  });

  describe('parameters that apply to one option', () => {
    const step: Step = { params: [
      { id: 'method', label: 'method', value: 'kNN', choices: [{ value: 'kNN', label: 'kNN' }, { value: 'Delaunay', label: 'Delaunay' }] },
      { id: 'k', label: 'k', value: '20', choices: [], type: 'number', show_if: { method: ['kNN'] } },
      { id: 'other', label: 'o', value: '1', choices: [], type: 'number' }] };
    it('hides a parameter when its option is not chosen', () => {
      expect(paramShown(step, step.params[1])).toBe(true);
      step.params[0].value = 'Delaunay';
      expect(paramShown(step, step.params[1])).toBe(false);
      expect(paramShown(step, step.params[2])).toBe(true);
    });
  });
});

describe('slider mapping', () => {
  it('rounds linear sliders to their step and maps log sliders', () => {
    expect(sliderValue({ min: 0, max: 5, step: 0.1 }, 1.2300001)).toBe(1.2);
    expect(sliderValue({ min: 0, max: 300, step: 1 }, 42.4, true)).toBe(42);
    const lg = { min: 0.01, max: 5, log: true };
    expect(sliderPos(lg, 1)).toBe(0);
    expect(sliderValue(lg, Math.log10(0.37))).toBe(0.37);
    expect(sliderValue(lg, sliderPos(lg, 6000))).toBe(6000);
  });
});

describe('result tables', () => {
  const t: ResultTable = {
    id: 'genes', title: 'genes', columns: ['feats', 'score'], feat: 'feats', n: 3, shown: 3,
    data: [['MYC', 'SOX9', 'CDX2'], [0.36, null, 0.5]],
  };
  it('sorts with empty values last', () => {
    expect(tableRows(t, '', 1, true).map(r => r[0])).toEqual(['CDX2', 'MYC', 'SOX9']);
    expect(tableRows(t, '', 1, false).map(r => r[0])).toEqual(['MYC', 'CDX2', 'SOX9']);
  });
  it('filters on any cell', () => {
    expect(tableRows(t, 'so').map(r => r[0])).toEqual(['SOX9']);
    expect(tableRows(t, '0.5')).toHaveLength(1);
  });
});
