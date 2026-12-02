// What view nodes draw (workflow-editor.ts): a step's result table as a table,
// bar, scatter or heatmap, each a chart type plus the result's columns by
// channel (R keeps the kind and the columns set; those not set are picked
// here from the table). A kind fits a table that has columns of the types its
// channels take. What a click does follows the columns' roles: a click on a
// gene (the `feat` column) picks it. Charts are Vega-Lite specs over the rows
// (data named `rows`); views do not transform, but a bar of text labels shows
// the BAR_MAX highest.

export type Kind = 'table' | 'bar' | 'scatter' | 'heatmap';
export interface ViewTable {
  id: string; title: string; columns: string[]; data: unknown[][]; n?: number; shown?: number;
  feat?: string | null; roles?: Partial<Record<'cell' | 'feat' | 'group', string[]>>;
}
type Takes = 'any' | 'number' | 'text';
interface Channel { id: string; label: string; takes: Takes; optional?: boolean }

export const KINDS: Kind[] = ['table', 'bar', 'scatter', 'heatmap'];
export const KIND_LABEL: Record<Kind, string> = { table: 'table', bar: 'bar', scatter: 'scatter', heatmap: 'heatmap' };
export const KIND_ICON: Record<Kind, string> = {
  table: 'table', bar: 'chart-column', scatter: 'chart-scatter', heatmap: 'grid-3x3',
};
export const CHANNELS: Record<Kind, Channel[]> = {
  table: [],
  bar: [{ id: 'x', label: 'x', takes: 'any' }, { id: 'y', label: 'y', takes: 'number' }],
  scatter: [{ id: 'x', label: 'x', takes: 'number' }, { id: 'y', label: 'y', takes: 'number' },
    { id: 'colour', label: 'colour', takes: 'any', optional: true }],
  heatmap: [{ id: 'row', label: 'rows', takes: 'text' }, { id: 'column', label: 'columns', takes: 'text' },
    { id: 'value', label: 'value', takes: 'number' }],
};
export const BAR_MAX = 50;

// Each column's type: number when every value given is a number
export function columnTypes(t: ViewTable): Record<string, 'number' | 'text'> {
  const out: Record<string, 'number' | 'text'> = {};
  t.columns.forEach((c, i) => {
    const vals = (t.data[i] ?? []).filter(v => v != null);
    out[c] = vals.length && vals.every(v => typeof v === 'number') ? 'number' : 'text';
  });
  return out;
}

// The columns channel `ch` can take, those with a role first
export function choices(ch: Channel, t: ViewTable): string[] {
  const ty = columnTypes(t);
  const ok = t.columns.filter(c => ch.takes === 'any' || ty[c] === ch.takes);
  const roled = new Set([...(t.roles?.feat ?? []), ...(t.roles?.group ?? [])]);
  return [...ok.filter(c => roled.has(c)), ...ok.filter(c => !roled.has(c))];
}

// Whether every channel `kind` needs can have a column of its own
export function fits(kind: Kind, t: ViewTable): boolean {
  const need = CHANNELS[kind].filter(c => !c.optional);
  const used = new Set<string>();
  for (const ch of need) {
    const c = choices(ch, t).find(x => !used.has(x));
    if (!c) return false;
    used.add(c);
  }
  return true;
}
export const fitKinds = (t: ViewTable): Kind[] => KINDS.filter(k => fits(k, t));

// `set` (columns by channel) with the channels not set filled: each its first
// choice not used by another; a colour only from a few categories
export function autoColumns(kind: Kind, t: ViewTable, set: Record<string, string>): Record<string, string> {
  const ty = columnTypes(t);
  const out: Record<string, string> = {};
  for (const ch of CHANNELS[kind]) if (set[ch.id] && t.columns.includes(set[ch.id])) out[ch.id] = set[ch.id];
  const used = new Set(Object.values(out));
  const feat = t.roles?.feat ?? [];
  for (const ch of CHANNELS[kind]) {
    if (out[ch.id]) continue;
    let opts = choices(ch, t).filter(c => !used.has(c));
    if (ch.optional) opts = opts.filter(c => ty[c] === 'text' && !feat.includes(c) && levels(t, c) <= 12);
    // A bar's x: a label (a gene, a group) before a number
    if (kind === 'bar' && ch.id === 'x') opts = [...opts.filter(c => ty[c] === 'text'), ...opts.filter(c => ty[c] !== 'text')];
    if (opts.length) { out[ch.id] = opts[0]; used.add(opts[0]); }
  }
  return out;
}
function levels(t: ViewTable, c: string): number {
  return new Set(t.data[t.columns.indexOf(c)] ?? []).size;
}

// The table's rows as objects
export function viewRows(t: ViewTable): Record<string, unknown>[] {
  const n = t.data[0]?.length ?? 0;
  const rows = new Array(n);
  for (let i = 0; i < n; i++) {
    const r: Record<string, unknown> = {};
    t.columns.forEach((c, j) => { r[c] = t.data[j][i]; });
    rows[i] = r;
  }
  return rows;
}

// The rows a chart draws: a bar of text labels the BAR_MAX highest
export function chartRows(kind: Kind, cols: Record<string, string>, t: ViewTable): Record<string, unknown>[] {
  const rows = viewRows(t);
  if (kind !== 'bar' || columnTypes(t)[cols.x] !== 'text' || rows.length <= BAR_MAX) return rows;
  return rows.slice().sort((a, b) => Number(b[cols.y] ?? -Infinity) - Number(a[cols.y] ?? -Infinity))
    .slice(0, BAR_MAX);
}

export interface Theme { axis: Record<string, string>; text: string; title: string }

// The Vega-Lite spec of a chart; null when a channel it needs has no column.
// A click on a mark picks its gene when the table has a `feat` column (param
// `pick`, fields [feat])
export function viewSpec(kind: Kind, cols: Record<string, string>, t: ViewTable, theme: Theme,
  size: { width: number; height: number }): Record<string, unknown> | null {
  if (kind === 'table') return null;
  for (const ch of CHANNELS[kind]) if (!ch.optional && !cols[ch.id]) return null;
  const ty = columnTypes(t);
  const q = (c: string) => ty[c] === 'number' ? 'quantitative' : 'nominal';
  const feat = t.feat && t.columns.includes(t.feat) ? t.feat : null;
  const pick = feat ? [{ name: 'pick', select: { type: 'point', fields: [feat], on: 'click', clear: 'dblclick' } }] : [];
  const tooltip = true;
  let spec: Record<string, unknown>;
  if (kind === 'bar') {
    const text = ty[cols.x] === 'text';
    spec = {
      mark: { type: 'bar', tooltip, cursor: feat ? 'pointer' : 'default' },
      encoding: {
        x: { field: cols.x, type: text ? 'nominal' : 'ordinal', sort: text ? '-y' : 'ascending',
          axis: { labelAngle: -45, labelLimit: 80 } },
        y: { field: cols.y, type: 'quantitative' },
      },
    };
  } else if (kind === 'scatter') {
    const colour = cols.colour ? { color: { field: cols.colour, type: q(cols.colour),
      legend: { orient: 'bottom', title: null } } } : {};
    spec = {
      mark: { type: 'circle', size: 22, tooltip, cursor: feat ? 'pointer' : 'default' },
      encoding: {
        x: { field: cols.x, type: 'quantitative', scale: { zero: false } },
        y: { field: cols.y, type: 'quantitative', scale: { zero: false } },
        ...colour,
      },
    };
  } else {
    const vals = (t.data[t.columns.indexOf(cols.value)] ?? []).filter((v): v is number => typeof v === 'number');
    const diverging = vals.some(v => v < 0) && vals.some(v => v > 0);
    spec = {
      mark: { type: 'rect', tooltip },
      encoding: {
        x: { field: cols.column, type: 'nominal', axis: { labelAngle: -45, labelLimit: 80 } },
        y: { field: cols.row, type: 'nominal' },
        color: { field: cols.value, type: 'quantitative', legend: { orient: 'bottom', title: null },
          scale: diverging ? { scheme: 'redblue', domainMid: 0, reverse: true } : { scheme: 'viridis' } },
      },
    };
  }
  return {
    ...spec,
    ...(pick.length && kind !== 'heatmap' ? { params: pick } : {}),
    data: { name: 'rows' },
    width: size.width, height: size.height,
    autosize: { type: 'fit', contains: 'padding' },
    background: 'transparent',
    config: {
      view: { stroke: null },
      axis: { ...theme.axis, titleColor: theme.text, labelFontSize: 9, titleFontSize: 10 },
      legend: { labelColor: theme.text, titleColor: theme.text, labelFontSize: 9 },
      title: { color: theme.title },
    },
  };
}
