import { describe, it, expect } from 'vitest';
import { store, actions, getConfig, initialConfig, mergeConfig, migrateConfig } from '../../core/store.ts';
import { state } from '../../core/state.js';

describe('rules and actions', () => {
  it('changes only through actions and notifies subscribers once per change', () => {
    const seen: string[][] = [];
    const off = store.subscribe(s => s.rules, r => seen.push(Object.keys(r)));
    actions.setRule('spatial', { source: 'spatial', kind: 'ids', params: { mask: '' } });
    actions.setRule('hist:x', { source: 'hist:x', kind: 'range', space: 'x', params: { min: 0, max: 1 } });
    actions.setRule('spatial', null);
    off();
    expect(seen).toEqual([['spatial'], ['spatial', 'hist:x'], ['hist:x']]);
    actions.clearSelection();
    expect(store.getState().rules).toEqual({});
  });

  it('keeps layer patches, genes and brush radius consistent', () => {
    actions.setLayer('tx', { alpha: 0.2 });
    expect(store.getState().layers.tx).toEqual({ show: false, alpha: 0.2 });
    actions.toggleGene('Cd3e'); actions.toggleGene('Actb'); actions.toggleGene('Cd3e');
    expect(store.getState().genes).toEqual(['Actb']);
    actions.addGenes(['Epcam', 'Actb']);
    expect(store.getState().genes).toEqual(['Actb', 'Epcam']);
    actions.clearGenes();
    actions.setBrushRadius(1000);
    expect(store.getState().brushRadius).toBe(300);
  });
});

describe('styles', () => {
  it('patches and resets the outline style', () => {
    actions.setOutline({ width: 2.5 });
    expect(store.getState().outline).toEqual({ color: [0, 0, 0], width: 2.5, alpha: 0.8 });
    actions.setOutline({ color: [10, 20, 30], alpha: 0.5 });
    expect(store.getState().outline).toEqual({ color: [10, 20, 30], width: 2.5, alpha: 0.5 });
    expect(getConfig().outline).toEqual({ color: [10, 20, 30], width: 2.5, alpha: 0.5 });
    actions.resetOutline();
    expect(store.getState().outline).toEqual({ color: [0, 0, 0], width: 1, alpha: 0.8 });
  });

  it('sets and resets the selection color', () => {
    actions.setSelectionColor([0, 229, 255]);
    expect(getConfig().selectionColor).toEqual([0, 229, 255]);
    actions.setSelectionColor(null);
    expect(store.getState().selectionColor).toEqual([255, 220, 50]);
  });

  it('patches and resets category styles per column', () => {
    actions.setCategoryStyles('ct', { A: { color: [1, 2, 3] }, B: { show: false } });
    actions.setCategoryStyles('ct', { A: { alpha: 0.5 } });
    actions.setCategoryStyles('other', { X: { alpha: 1 } });
    expect(store.getState().categoryStyles.ct).toEqual({ A: { color: [1, 2, 3], alpha: 0.5 }, B: { show: false } });
    actions.resetCategoryStyles('ct');
    expect(store.getState().categoryStyles).toEqual({ other: { X: { alpha: 1 } } });
    actions.resetCategoryStyles('other');
  });

  it('patches and resets color scales per column', () => {
    actions.setColorScale('v', { preset: 'magma' });
    actions.setColorScale('v', { reverse: true });
    expect(store.getState().colorScales.v).toEqual({ preset: 'magma', reverse: true });
    actions.resetColorScale('v');
    expect(store.getState().colorScales).toEqual({});
  });

  it('merges cell mark fields, or resets all', () => {
    actions.setCellMark(null);
    actions.setCellMark({ shape: 'hex', size: 4 });
    actions.setCellMark({ angle: 30 });
    expect(store.getState().cellMark).toEqual({ shape: 'hex', size: 4, angle: 30 });
    actions.setCellMark(null);
    expect(store.getState().cellMark).toEqual({});
  });
});

describe('config', () => {
  it('restores genes this object has, by name, and each view\'s camera', () => {
    state.geneIndex = new Map([['Actb', 0], ['Cd3e', 1]]);
    const saved = { ...getConfig(), genes: ['Cd3e', 'Gone'], views: { spatial: { target: [5, -5], zoom: 3 } } };
    const s = mergeConfig(saved, store.getState());
    expect(s.genes).toEqual(['Cd3e']);
    expect(s.views).toEqual({ spatial: { target: [5, -5], zoom: 3 } });
    actions.setView('spatial', { target: [1, 2], zoom: 4 });
    actions.setView('spatial-2', { target: [3, 4], zoom: 5, sample: 'b' });
    expect(getConfig().views).toEqual({ spatial: { target: [1, 2], zoom: 4 },
      'spatial-2': { target: [3, 4], zoom: 5, sample: 'b' } });
    actions.setView('spatial-2', null);
    expect(Object.keys(getConfig().views)).toEqual(['spatial']);
    actions.setView('spatial', null);
  });

  it('getConfig returns only the savable part as JSON', () => {
    actions.setSelection(new Uint8Array(3), 0);
    const cfg = getConfig();
    expect(Object.keys(cfg).sort()).toEqual(Object.keys(initialConfig()).sort());
    expect(() => JSON.stringify(cfg)).not.toThrow();
  });

  describe('migrateConfig', () => {
    it('drops the gene indices of a config from before genes were names', () => {
      expect(migrateConfig({ genes: [0, 1], txPalette: 2 }, 1)).toEqual({ genes: [], txPalette: 2 });
    });

    it('keeps scales saved before styles as they looked', () => {
      const m = migrateConfig({ colorBy: 'x', colorScales: { x: { preset: 'viridis' }, y: { reverse: true },
        z: { preset: 'blue-white-red' } } }, 2);
      expect(m.colorScales).toEqual({ x: { style: 'sequential', preset: 'viridis' },
        y: { reverse: true, style: 'sequential', preset: 'blue-red' }, z: { style: 'sequential', preset: 'RdBu' } });
      expect(migrateConfig({ colorScales: { x: {} } }, 3).colorScales).toEqual({ x: {} });
    });

    it('drops controls closed in the dock, which left it for the tray', () => {
      expect(migrateConfig({ closedPanels: ['layers', 'spatial', 'cells'] }, 3).closedPanels).toEqual(['spatial']);
      expect(migrateConfig({ closedPanels: ['layers'] }, 4).closedPanels).toEqual(['layers']);
    });

    it('gives the one camera saved before several views to the first view', () => {
      expect(migrateConfig({ view: { target: [1, 2], zoom: 3 } }, 7)).toEqual(
        { views: { spatial: { target: [1, 2], zoom: 3 } } });
      expect(migrateConfig({ view: null }, 7)).toEqual({ views: {} });
    });
  });
});
