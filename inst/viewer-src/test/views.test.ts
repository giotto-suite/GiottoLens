import { describe, it, expect } from 'vitest';
import { autoColumns, chartRows, choices, CHANNELS, columnTypes, fitKinds, viewRows, viewSpec, BAR_MAX } from '../panels/views.ts';
import type { ViewTable } from '../panels/views.ts';

const theme = { axis: {}, text: '#999', title: '#eee' };
const size = { width: 300, height: 200 };
// A pair of groups compared: genes with a fold change and its significance
const de: ViewTable = {
  id: 'markers', title: 'markers', feat: 'feat',
  columns: ['group', 'feat', 'logFC', 'neg_log10_FDR', 'direction'],
  data: [['1', '1', '1'], ['g1', 'g2', 'g3'], [2, -1, 0.1], [10, 5, 0.2],
    ['higher in 1', 'higher in rest', 'not significant']],
  roles: { feat: ['feat'], group: ['group'] },
};
const elbow: ViewTable = { id: 'elbow', title: 'elbow', columns: ['PC', 'variance'], data: [[1, 2, 3], [0.5, 0.3, 0.2]] };
const pairs: ViewTable = {
  id: 'enrichment', title: 'enrichment', columns: ['type_a', 'type_b', 'enrichm'],
  data: [['a', 'b', 'a', 'b'], ['a', 'a', 'b', 'b'], [1, -0.5, -0.5, 2]], roles: { group: ['type_a', 'type_b'] },
};

describe('view nodes', () => {
  it('types columns, and offers the kinds whose channels a table can fill', () => {
    expect(columnTypes(de)).toEqual({ group: 'text', feat: 'text', logFC: 'number', neg_log10_FDR: 'number',
      direction: 'text' });
    expect(fitKinds(de)).toEqual(['table', 'bar', 'scatter', 'heatmap']);
    expect(fitKinds(elbow)).toEqual(['table', 'bar', 'scatter']);
    // Two numbers, no two text columns: no heatmap; one number: no scatter
    expect(fitKinds({ ...elbow, columns: ['name', 'v'], data: [['a', 'b'], [1, 2]] })).toEqual(['table', 'bar']);
  });

  it('lists the columns a channel takes, those with a role first', () => {
    const x = CHANNELS.bar[0];
    expect(choices(x, de)).toEqual(['group', 'feat', 'logFC', 'neg_log10_FDR', 'direction']);
    expect(choices(CHANNELS.heatmap[2], pairs)).toEqual(['enrichm']);
  });

  it('fills the channels not set: a bar of labels, a colour of few categories', () => {
    expect(autoColumns('bar', elbow, {})).toEqual({ x: 'PC', y: 'variance' });
    expect(autoColumns('bar', de, {})).toEqual({ x: 'group', y: 'logFC' });
    expect(autoColumns('bar', de, { x: 'feat' })).toEqual({ x: 'feat', y: 'logFC' });
    // The gene column is not a colour
    expect(autoColumns('scatter', de, {})).toEqual({ x: 'logFC', y: 'neg_log10_FDR', colour: 'group' });
    expect(autoColumns('heatmap', pairs, {})).toEqual({ row: 'type_a', column: 'type_b', value: 'enrichm' });
    // A column set that the table no longer has is picked again
    expect(autoColumns('bar', elbow, { y: 'gone' })).toEqual({ x: 'PC', y: 'variance' });
  });

  it('draws a bar of labels as its highest', () => {
    const n = BAR_MAX + 10;
    const t: ViewTable = { id: 't', title: 't', columns: ['feat', 's'],
      data: [Array.from({ length: n }, (_, i) => `g${i}`), Array.from({ length: n }, (_, i) => i)] };
    const rows = chartRows('bar', { x: 'feat', y: 's' }, t);
    expect(rows).toHaveLength(BAR_MAX);
    expect(rows[0]).toEqual({ feat: `g${n - 1}`, s: n - 1 });
    expect(chartRows('scatter', { x: 's', y: 's' }, t)).toHaveLength(n);
    expect(viewRows(elbow)[1]).toEqual({ PC: 2, variance: 0.3 });
  });

  it('makes Vega-Lite specs; a click picks the gene', () => {
    const s = viewSpec('scatter', { x: 'logFC', y: 'neg_log10_FDR', colour: 'direction' }, de, theme, size)!;
    expect(s.mark).toMatchObject({ type: 'circle' });
    expect(s.params).toEqual([{ name: 'pick', select: { type: 'point', fields: ['feat'], on: 'click', clear: 'dblclick' } }]);
    expect((s.encoding as any).color.field).toBe('direction');
    expect(s.data).toEqual({ name: 'rows' });
    // Without a gene column nothing is picked
    expect(viewSpec('bar', { x: 'PC', y: 'variance' }, elbow, theme, size)!.params).toBeUndefined();
    expect((viewSpec('bar', { x: 'PC', y: 'variance' }, elbow, theme, size)!.encoding as any).x.type).toBe('ordinal');
    // Values either side of 0: a diverging scale around it
    const h = viewSpec('heatmap', { row: 'type_a', column: 'type_b', value: 'enrichm' }, pairs, theme, size)!;
    expect((h.encoding as any).color.scale).toEqual({ scheme: 'redblue', domainMid: 0, reverse: true });
    expect(viewSpec('scatter', { x: 'logFC' }, de, theme, size)).toBeNull();
    expect(viewSpec('table', {}, de, theme, size)).toBeNull();
  });
});
