// Selection: tools emit rules into the store; this module turns rules into the
// combined mask and reports the selection to R.
import { store, actions } from '../core/store.ts';
import { state } from '../core/state.js';
// @ts-ignore: plain JS module
import { sendToR } from '../core/comms.js';
import { combine, evaluate, primeMask, markSegment, encodeMask, resetMaskCache, ruleColumns, type Rule, type Ctx, type CompareOp } from './rules.ts';
import { needColumns, pinColumns } from '../data/meta.ts';
import type { Pt, Ring } from './geometry.ts';
import { samples } from '../render/samples.ts';

export function ctx(): Ctx | null {
  return state.cells ? { cells: state.cells, meta: state.meta } : null;
}

// Columns the rules read that exist but are not loaded yet
function missingColumns(rules: Record<string, Rule | null | undefined>): string[] {
  const cols = new Set<string>();
  for (const r of Object.values(rules)) if (r) ruleColumns(r, cols);
  return [...cols].filter(c => state.metaInfo?.has(c) && !state.meta?.has(c));
}

// R numbers the rule changes it sends (set_rule `seq`). A selection reports
// the latest one it reflects (`r_seq`), so R can drop one made before its
// rules arrived instead of letting it undo them.
let seqPending = 0, seqApplied = 0;
export function noteRuleSeq(seq: number): void { seqPending = seq; }
// R's count with no rules to apply (a tab connecting): the selection already
// reflects R's rules as far as they go
export function syncRuleSeq(seq: number): void { seqPending = seqApplied = seq; }

// `loaded`: called again once the rules' columns were asked for (a column
// that failed to load then fails the selection instead of retrying)
export function recompute({ reset = false, loaded = false } = {}): void {
  if (reset) resetMaskCache();
  const c = ctx();
  const s = store.getState();
  if (!c) { seqApplied = seqPending; actions.setSelection(null, 0); return; }
  // The selection stays as it is until the rules' columns have loaded
  const missing = loaded ? [] : missingColumns(s.rules);
  if (missing.length) { needColumns(missing).then(() => recompute({ loaded: true })); return; }
  seqApplied = seqPending;   // only now does the selection reflect R's rules up to here
  let res: { mask: Uint8Array | null; count: number };
  try {
    res = combine(s.rules, c, s.combine);
  } catch (e) {
    console.warn('GiottoLens: selection', e);
    res = { mask: null, count: 0 };
  }
  state.selPositions = selectedPositions(res.mask);
  actions.setSelection(res.mask, res.count);
}

// Mask of everything except one source (what a crossfilter panel shows)
export function maskExcept(source: string): Uint8Array | null {
  const c = ctx();
  if (!c) return null;
  const s = store.getState();
  if (missingColumns(s.rules).length) return null;   // recompute() loads them
  return combine(s.rules, c, s.combine, source).mask;
}

export function selectedPositions(mask: Uint8Array | null): Float32Array | null {
  if (!mask || !state.cells) return null;
  const { x, y, n } = state.cells;
  let k = 0;
  for (let i = 0; i < n; i++) k += mask[i];
  const out = new Float32Array(k * 2);
  for (let i = 0, j = 0; i < n; i++) if (mask[i]) { out[j++] = x[i]; out[j++] = y[i]; }
  splitBySample(out, mask);
  return out;
}

// Each sample's part of a positions array, for a view showing one sample
// (adr/0046): cells keep the table's order and a sample is a contiguous range
// of it, so its selected cells are a contiguous slice
const _bySample = new WeakMap<Float32Array, Float32Array[]>();
function splitBySample(out: Float32Array, mask: Uint8Array): void {
  const ss = samples();
  if (!ss.length) return;
  let k = 0, prev = 0;
  _bySample.set(out, ss.map(sm => {
    for (let i = prev; i < sm.offset; i++) k += mask[i];
    const from = k;
    for (let i = sm.offset; i < sm.offset + sm.n; i++) k += mask[i];
    prev = sm.offset + sm.n;
    return out.subarray(from * 2, k * 2);
  }));
}
export function samplePositions(positions: Float32Array | null, sample: number | null): Float32Array | null {
  if (!positions || sample == null) return positions;
  return _bySample.get(positions)?.[sample] ?? positions;
}

// ── Reporting to R ───────────────────────────────────────────────────────────
let _sendTimer: ReturnType<typeof setTimeout> | undefined;
function scheduleSend(): void {
  if (state.brushDown) return;   // sent on mouse-up
  clearTimeout(_sendTimer);
  _sendTimer = setTimeout(sendSelection, 30);
}
export function sendSelection(): void {
  if (!state.cells) return;
  const s = store.getState();
  sendToR('cell_selection', {
    n: state.cells.n,
    count: s.selection.count,
    mask: encodeMask(s.selection.mask, state.cells.n),
    combine: s.combine,
    rules: Object.values(s.rules),
    r_seq: seqApplied,
  });
}

export function initSelection(): void {
  // The rules' columns stay loaded: every selection reads them
  pinColumns(() => {
    const cols = new Set<string>();
    for (const r of Object.values(store.getState().rules)) if (r) ruleColumns(r, cols);
    return cols;
  });
  store.subscribe(s => s.rules, () => recompute());
  store.subscribe(s => s.combine, () => recompute());
  store.subscribe(s => s.selection.version, scheduleSend);
}

// ── Tools ────────────────────────────────────────────────────────────────────
// Every tool, in both combine modes: a plain stroke replaces its view's rule,
// Shift adds to it and Alt (Option) or Ctrl/Cmd subtracts from it. The view's
// rule becomes the stroke, union(rule, stroke) or intersect(rule, not stroke).
// The × on a rule chip drops one view's rule.

export type StrokeOp = 'replace' | 'add' | 'subtract';
export function strokeOp(e: { shiftKey?: boolean; altKey?: boolean; ctrlKey?: boolean; metaKey?: boolean }): StrokeOp {
  if (e.altKey || e.ctrlKey || e.metaKey) return 'subtract';
  return e.shiftKey ? 'add' : 'replace';
}

// The view's rule after a stroke. Subtracting from a view with no rule leaves
// it without one. Unions and intersections are extended, not nested.
export function strokeRule(prev: Rule | undefined, part: Rule, op: StrokeOp, source: string): Rule | null {
  if (op === 'replace') return part;
  if (!prev) return op === 'add' ? part : null;
  if (op === 'add') {
    const parts = prev.kind === 'union' && !prev.negate ? [...prev.params.parts, part] : [prev, part];
    return { source, kind: 'union', params: { parts } };
  }
  const parts = prev.kind === 'intersect' && !prev.negate ? [...prev.params.parts, part] : [prev, part];
  return { source, kind: 'intersect', params: { parts } };
}

// Subtracted strokes are negated parts of an intersection
const asPart = (part: Rule, op: StrokeOp): Rule => op === 'subtract' ? { ...part, negate: !part.negate } : part;

// `source`: the spatial view's ('spatial', or 'spatial:<id>' for another
// view, adr/0046); a stroke replaces or adds to that view's rule only
export function lassoSpatial(ring: Ring, op: StrokeOp = 'replace', source = 'spatial'): void {
  const part: Rule = { source, kind: 'polygon', space: 'spatial', params: { rings: [ring] } };
  actions.setRule(source, strokeRule(store.getState().rules[source], asPart(part, op), op, source));
}

export function lassoScatter(ring: Ring, x: string, y: string, op: StrokeOp = 'replace', source = 'scatter'): void {
  const part: Rule = { source, kind: 'polygon', space: { x, y }, params: { rings: [ring] } };
  actions.setRule(source, strokeRule(store.getState().rules[source], asPart(part, op), op, source));
}

// Brush: the stroke's mask is built incrementally while dragging and handed
// to the rule cache, so moves cost only the cells near the new segment (and,
// when subtracting, one pass to invert it).
let _brush: { mask: Uint8Array; path: Pt[]; radius: number; base: Rule | undefined; op: StrokeOp;
  source: string } | null = null;
export function brushStart(p: Pt, radius: number, op: StrokeOp = 'replace', source = 'spatial'): void {
  if (!state.cells) return;
  _brush = { mask: new Uint8Array(state.cells.n), path: [p], radius, base: store.getState().rules[source], op,
    source };
  markSegment(_brush.mask, state.cells, p, p, radius);
  commitBrush();
}
export function brushMove(p: Pt): void {
  if (!_brush || !state.cells) return;
  const last = _brush.path[_brush.path.length - 1];
  if (Math.hypot(p[0] - last[0], p[1] - last[1]) < _brush.radius / 4) return;
  _brush.path.push(p);
  markSegment(_brush.mask, state.cells, last, p, _brush.radius);
  commitBrush();
}
export function brushEnd(): void {
  if (!_brush) return;
  _brush = null;
  sendSelection();
}
function commitBrush(): void {
  if (!_brush) return;
  const { mask, op, source } = _brush;
  const stroke = asPart({ source, kind: 'stroke', space: 'spatial',
    params: { path: _brush.path.slice(), radius: _brush.radius } }, op);
  if (op === 'subtract') {
    const inv = new Uint8Array(mask.length);
    for (let i = 0; i < mask.length; i++) inv[i] = mask[i] ^ 1;
    primeMask(stroke, inv);
  } else {
    primeMask(stroke, mask);
  }
  actions.setRule(source, strokeRule(_brush.base, stroke, op, source));
}

export function invertSelection(): void {
  const c = ctx();
  const { rules, selection } = store.getState();
  const entries = Object.entries(rules);
  if (!c || !entries.length) return;
  if (entries.length === 1) {
    const [src, r] = entries[0];
    actions.setRule(src, { ...r, negate: !r.negate });
    return;
  }
  // Several sources: freeze the inverse of the combined result
  const inv = new Uint8Array(c.cells.n);
  const m = selection.mask;
  for (let i = 0; i < inv.length; i++) inv[i] = m && m[i] ? 0 : 1;
  const rule: Rule = { source: 'spatial', kind: 'ids', params: { mask: encodeMask(inv, inv.length) } };
  primeMask(rule, inv);
  actions.setRules({ spatial: rule });
}

// The metadata filter (the table's filter button): one rule, source `meta`,
// apart from the table's picked rows. `replace` sets it to this condition;
// `add` intersects it with the conditions it has. A rule like any other: in OR
// mode it adds to the selection rather than narrowing it.
export function filterMeta(column: string, op: CompareOp, value: string, mode: 'replace' | 'add' = 'replace'): void {
  const cond: Rule = { source: 'meta', kind: 'compare', space: column, params: { op, value } };
  const old = store.getState().rules.meta;
  if (mode === 'replace' || !old) { actions.setRule('meta', cond); return; }
  const parts = old.kind === 'intersect' && !old.negate ? old.params.parts : [old];
  actions.setRule('meta', { source: 'meta', kind: 'intersect', params: { parts: [...parts, cond] } });
}

export function setRangeRule(source: string, column: string, range: [number, number] | null): void {
  actions.setRule(source, range ? { source, kind: 'range', space: column, params: { min: range[0], max: range[1] } } : null);
}
export function setCategoryRule(source: string, column: string, values: string[] | null): void {
  actions.setRule(source, values?.length ? { source, kind: 'categories', space: column, params: { values } } : null);
}

export { evaluate };
