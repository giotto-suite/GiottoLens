// The values of a step's parameters as typed in the workflow panel
// (analysis.js), and the rows its result tables show.

export interface Choice { value: string; label: string }
export interface Slider { min: number; max: number; step?: number | null; log?: boolean }
export interface Param {
  id: string; label: string; value: string; choices: Choice[];
  type?: 'choice' | 'number' | 'range' | 'text'; min?: number | null; max?: number | null;
  integer?: boolean; auto?: boolean; slider?: Slider | null; placeholder?: string | null;
  help?: string; show_if?: Record<string, string[]> | null;
  advanced?: boolean; default?: string | null; help_src?: string | null;
}
export interface Step { params: Param[] }
// A result table of a step; `data` holds one array per column
export interface ResultTable {
  id: string; title: string; columns: string[]; data: (string | number | boolean | null)[][];
  feat?: string | null; n: number; shown: number; note?: string | null;
}

// A typed number as the key R takes ('auto' for an empty box where allowed),
// or null when it is not a valid value for the parameter
export function numberKey(p: Param, raw: string): string | null {
  const t = raw.trim();
  if (t === '' || t === 'auto') return p.auto ? 'auto' : null;
  if (!/^[-+]?(\d+\.?\d*|\.\d+)([eE][-+]?\d+)?$/.test(t)) return null;
  const x = Number(t);
  if (!Number.isFinite(x)) return null;
  if (p.integer && !Number.isInteger(x)) return null;
  if (p.min != null && x < p.min) return null;
  if (p.max != null && x > p.max) return null;
  return String(x);
}

// PCs as 'from:to' (whole numbers, from < to, to within the last PC), or null
export function rangeKey(p: Param, raw: string): string | null {
  const m = /^\s*(\d+)\s*:\s*(\d+)\s*$/.exec(raw);
  if (!m) return null;
  const from = Number(m[1]), to = Number(m[2]);
  if (from < (p.min ?? 1) || to <= from) return null;
  if (p.max != null && to > p.max) return null;
  return `${from}:${to}`;
}

// Slider position <-> value; log sliders run over log10 of the value
export function sliderPos(s: Slider, x: number): number {
  return s.log ? Math.log10(Math.max(x, Number.MIN_VALUE)) : x;
}
export function sliderValue(s: Slider, pos: number, integer = false): number {
  let x = s.log ? Number((10 ** pos).toPrecision(3)) : pos;
  if (!s.log && s.step) x = Number((Math.round(x / s.step) * s.step).toFixed(6));
  return integer ? Math.round(x) : x;
}

// The range a number box accepts, for its tooltip
export function rangeText(p: Param): string {
  const kind = p.integer ? 'whole number' : 'number';
  const lo = p.min != null ? `≥ ${p.min}` : '';
  const hi = p.max != null ? `≤ ${p.max}` : '';
  return [kind, lo, hi].filter(Boolean).join(' ') + (p.auto ? '; empty for auto' : '');
}

// Table rows, filtered by a text (any cell containing it, case-insensitive)
// and sorted by a column; each row is the column values in order
export function tableRows(t: ResultTable, filter = '', sortCol: number | null = null, desc = true) {
  const n = t.data[0]?.length ?? 0;
  let idx = Array.from({ length: n }, (_, i) => i);
  const q = filter.trim().toLowerCase();
  if (q) idx = idx.filter(i => t.data.some(col => String(col[i] ?? '').toLowerCase().includes(q)));
  if (sortCol != null && t.data[sortCol]) {
    const col = t.data[sortCol];
    idx.sort((a, b) => {
      const x = col[a], y = col[b];
      if (x == null && y == null) return 0;
      if (x == null) return 1;
      if (y == null) return -1;
      const c = typeof x === 'number' && typeof y === 'number' ? x - y : String(x).localeCompare(String(y));
      return desc ? -c : c;
    });
  }
  return idx.map(i => t.data.map(col => col[i]));
}

// Whether a parameter applies: each parameter named in its `show_if` has one
// of the listed values
export function paramShown(step: Step, p: Param): boolean {
  for (const [ctrl, vals] of Object.entries(p.show_if ?? {})) {
    const c = step.params.find(q => q.id === ctrl);
    if (c && !vals.includes(c.value)) return false;
  }
  return true;
}
