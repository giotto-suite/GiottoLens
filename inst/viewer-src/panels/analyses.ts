// Analysis modules (PLAN_workflow.md, "Sessions, analysis modules and keeping
// results"; adr/0045): the analyses drawer and an analysis module's results.
//
// The drawer (panels/drawer.ts, swapped with the workflow's from the tools
// rail) is the session's, as the workflow is the lineage's: a rail of the
// analyses offered, each with its count of runs, and beside it the run shown
// of the analysis picked: a switcher over its runs, its steps' values, run.
// Picking an analysis enters its module (panels/modules.ts `analyses`): the
// spatial view and the results pane side by side, the run's group column
// coloured once it has run.
//
// Runs are R's (R/analyses.R, viewer$analyses()): the page shows the state R
// sends (`analyses_state`) and asks R to change it (`analyses_*`); it keeps
// only which analysis and run it shows (store `analysis`, `analysisRuns`).
import { createIcons, icons } from 'lucide';
import { state } from '../core/state.js';
import { store, actions } from '../core/store.ts';
// @ts-ignore: plain JS module
import { onMessage, sendToR, isConnected } from '../core/comms.js';
// @ts-ignore: plain JS module
import { paramsBlock, tableBlock } from './analysis.js';
import { activeModule, setModule } from './modules.ts';
import { viewSpec, autoColumns, chartRows, fits, type Kind, type ViewTable } from './views.ts';
import { chartAxis, token } from '../ui/theme.ts';
import type { PanelCtx, PanelHandle } from './dock.ts';
import type { DrawerCtx, DrawerHandle } from './drawer.ts';

interface Analysis { id: string; label: string; kind: string; icon: string; brief: string }
interface Output { id: string; label: string; view: string; columns: Record<string, string> }
interface StepState {
  id: string; label: string; kind: string; status: string; message: string;
  params: unknown[]; columns: string[]; offer: boolean;
  outputs?: Output[]; tables: (ViewTable & { id: string })[];
}
interface Run {
  id: string; analysis: string; label: string; name: string; status: string; busy: boolean;
  kept?: string | null;    // the snapshot it was kept as in the lineage
  ready: boolean; steps: StepState[];
}
interface AnalysesState { catalog: Analysis[]; runs: Run[] }

let st: AnalysesState | null = null;
const redraws = new Set<() => void>();
const loadEmbed = () => import('vega-embed').then(m => m.default);

const el = (tag: string, className = '', text = '') =>
  Object.assign(document.createElement(tag), { className, textContent: text });
const icon = (name: string) => { const i = el('i'); i.setAttribute('data-lucide', name); return i; };
const runsOf = (analysis: string) => (st?.runs ?? []).filter(r => r.analysis === analysis);

// The run shown of `analysis`: the one picked, else its latest
export function shownRun(analysis: string | null = store.getState().analysis): Run | null {
  if (!analysis) return null;
  const rs = runsOf(analysis);
  const id = store.getState().analysisRuns[analysis];
  return rs.find(r => r.id === id) ?? rs[rs.length - 1] ?? null;
}

export function initAnalyses(): void {
  onMessage('analyses_state', (s: AnalysesState) => {
    st = s;
    colourShown();
    for (const f of redraws) f();
  });
  store.subscribe(s => s.analysis, () => { colourShown(); for (const f of redraws) f(); });
  store.subscribe(s => s.analysisRuns, () => { colourShown(); for (const f of redraws) f(); });
  store.subscribe(s => s.module, () => { colourShown(); for (const f of redraws) f(); });
}

// The run shown coloured by its first group column, once per run and result
// while its module is on: a run's columns are `<run name>_<column>`
let coloured = '';
function colourShown(): void {
  if (activeModule() !== 'analyses') return;
  const r = shownRun();
  const step = r?.steps.find(s => s.offer && s.status === 'done' && s.columns.length);
  if (!r || !step) return;
  const column = `${r.name}_${step.columns[0]}`;
  const key = `${r.id}/${step.message}`;
  if (key === coloured || !state.metaInfo?.has(column)) return;
  coloured = key;
  actions.setColorBy(column);
}

// Picking an analysis: its module entered, a first run made for it
function pick(a: Analysis): void {
  actions.setAnalysis(a.id);
  if (!runsOf(a.id).length) sendToR('analyses_add', { analysis: a.id });
  try { setModule('analyses'); } catch { /* not available: the drawer says why */ }
}

// ── The drawer ───────────────────────────────────────────────────────────────

export function createAnalysesPanel(body: HTMLElement, ctx: DrawerCtx): DrawerHandle {
  const root = el('div', 'as-root');
  const rail = el('div', 'as-rail');
  const main = el('div', 'as-main');
  root.append(rail, main);
  body.append(root);
  if (!st && isConnected()) sendToR('analyses_open', {});
  const draw = () => {
    if (!ctx.visible()) return;
    drawRail(rail);
    drawMain(main);
    createIcons({ icons, root });
  };
  redraws.add(draw);
  draw();
  return {
    destroy() { redraws.delete(draw); },
    show: draw,
  };
}

function drawRail(rail: HTMLElement): void {
  rail.replaceChildren();
  const on = store.getState().analysis;
  for (const a of st?.catalog ?? []) {
    const b = el('button', 'as-icon' + (a.id === on && activeModule() === 'analyses' ? ' active' : '')) as HTMLButtonElement;
    b.type = 'button';
    b.dataset.analysis = a.id;
    b.title = `${a.label}: ${a.brief}`;
    b.append(icon(a.icon));
    const n = runsOf(a.id).length;
    if (n) b.append(el('span', 'as-count', String(n)));
    b.addEventListener('click', () => pick(a));
    rail.append(b);
  }
  if (!st) rail.append(el('div', 'panel-note', isConnected() ? 'waiting for R…' : 'R is not connected'));
}

function drawMain(main: HTMLElement): void {
  main.replaceChildren();
  const id = store.getState().analysis;
  const a = st?.catalog.find(x => x.id === id);
  if (!a) {
    main.append(el('div', 'panel-note', 'Pick an analysis on the left: it runs on the snapshot shown, ' +
      'and its runs stay with this session.'));
    return;
  }
  const r = shownRun(a.id);
  main.append(switcher(a, r));
  if (!r) { main.append(el('div', 'panel-note', 'making a run…')); return; }
  const send = (step: string, param: string, value: unknown) =>
    sendToR('analyses_set', { run: r.id, step, param, value });
  for (const s of r.steps) {
    const box = el('div', `as-step an-${s.status}`);
    box.dataset.step = s.id;
    const hd = el('div', 'as-step-hd');
    hd.append(el('span', 'as-step-label', s.label), el('span', 'an-badge', s.status));
    box.append(hd);
    if (s.message) box.append(el('div', s.status === 'error' ? 'an-error' : 'an-summary', s.message));
    box.append(paramsBlock({ id: s.id, params: s.params }, send, `as/${r.id}/${s.id}`, () => drawMain(main)));
    main.append(box);
  }
  const run = el('button', 'an-btn an-run as-run', r.busy ? 'running…' : 'Run') as HTMLButtonElement;
  run.type = 'button';
  run.disabled = !isConnected() || r.busy || r.status === 'done';
  run.addEventListener('click', () => sendToR('analyses_run', { run: r.id }));
  main.append(run, keepBlock(r));
}

// Keeping a run in the lineage: a child snapshot of the one shown (offered
// to open, not opened), or its steps as a workflow of the lineage
function keepBlock(r: Run): HTMLElement {
  const box = el('div', 'as-keep');
  const done = r.status === 'done' && isConnected();
  const keep = el('button', 'an-btn as-keep-btn', 'Keep as a snapshot') as HTMLButtonElement;
  keep.type = 'button';
  keep.title = 'save the object this run made as a kept child of the snapshot shown';
  keep.disabled = !done || r.busy;
  keep.addEventListener('click', () => sendToR('analyses_keep', { run: r.id }));
  const wf = el('button', 'an-btn as-to-wf', 'To the workflow') as HTMLButtonElement;
  wf.type = 'button';
  wf.title = 'its steps as a new workflow tab, continuing from the snapshot shown, ending with a Save step';
  wf.disabled = !isConnected();
  wf.addEventListener('click', () => sendToR('analyses_to_workflow', { run: r.id }));
  box.append(keep, wf);
  if (r.kept) {
    const line = el('div', 'as-kept');
    line.append(el('span', '', `kept as ${r.kept}`));
    const open = el('button', 'an-btn as-open-kept', 'open') as HTMLButtonElement;
    open.type = 'button';
    open.title = "show that snapshot: this one's work is kept with it";
    open.disabled = !isConnected();
    open.addEventListener('click', () => sendToR('analyses_open_kept', { run: r.id }));
    line.append(open);
    box.append(line);
  }
  return box;
}

// The analysis's runs: the one shown, a new one, its name, removal
function switcher(a: Analysis, r: Run | null): HTMLElement {
  const bar = el('div', 'as-switch');
  bar.append(el('span', 'as-title', a.label));
  const sel = el('select', 'as-runs') as HTMLSelectElement;
  for (const x of runsOf(a.id)) {
    const o = el('option', '', `${x.label} · ${x.status}${x.kept ? ' · kept' : ''}`) as HTMLOptionElement;
    o.value = x.id;
    o.selected = x.id === r?.id;
    sel.append(o);
  }
  sel.addEventListener('change', () => actions.setAnalysisRun(a.id, sel.value));
  const add = el('button', 'an-btn as-new', '+ run') as HTMLButtonElement;
  add.type = 'button';
  add.title = 'a new run of this analysis, its own values and columns';
  add.addEventListener('click', () => sendToR('analyses_add', { analysis: a.id }));
  bar.append(sel, add);
  if (r) {
    const name = el('input', 'as-name') as HTMLInputElement;
    name.value = r.label;
    name.title = `its columns are named ${r.name}_…; Enter renames it`;
    name.addEventListener('keydown', e => {
      e.stopPropagation();
      if (e.key === 'Enter' && name.value.trim() && name.value.trim() !== r.label)
        sendToR('analyses_rename', { run: r.id, label: name.value.trim() });
    });
    const rm = el('button', 'an-btn as-remove') as HTMLButtonElement;
    rm.type = 'button';
    rm.title = 'remove this run and its columns';
    rm.append(icon('trash-2'));
    rm.addEventListener('click', () => {
      actions.setAnalysisRun(a.id, null);
      sendToR('analyses_remove', { run: r.id });
    });
    bar.append(name, rm);
  }
  return bar;
}

// ── The results pane ─────────────────────────────────────────────────────────

export function createResultsPanel(body: HTMLElement, ctx: PanelCtx): PanelHandle {
  const root = el('div', 'as-results');
  body.append(root);
  const charts: { finalize(): void }[] = [];
  let drawn = '';
  const draw = () => {
    if (!ctx.visible()) return;
    const r = shownRun();
    const key = JSON.stringify([r?.id, r?.steps.map(s => [s.status, s.message, s.tables.map(t => t.n)])]);
    if (key === drawn) return;
    drawn = key;
    for (const c of charts.splice(0)) c.finalize();
    root.replaceChildren();
    if (!r) { root.append(el('div', 'panel-note', 'Pick an analysis in the analyses drawer.')); return; }
    root.append(el('div', 'as-results-title', r.label));
    let any = false;
    for (const s of r.steps) for (const t of s.tables) {
      any = true;
      const out = s.outputs?.find(o => o.id === t.id);
      root.append(resultEl(t, out, charts, s.id, Math.max(200, root.clientWidth - 110)));
    }
    if (!any) root.append(el('div', 'panel-note', r.status === 'done' ? 'This run gives no tables.'
      : 'Its results show here once it has run.'));
  };
  redraws.add(draw);
  draw();
  return {
    destroy() { redraws.delete(draw); for (const c of charts) c.finalize(); },
    show: draw,
  };
}

// A result in its preset view (a chart), else as a table
function resultEl(t: ViewTable & { id: string }, out: Output | undefined,
  charts: { finalize(): void }[], step: string, width: number): HTMLElement {
  const box = el('div', 'as-result');
  box.dataset.result = t.id;
  box.append(el('div', 'as-result-title', out?.label ?? t.title ?? t.id));
  const kind = (out?.view ?? 'table') as Kind;
  if (kind === 'table' || !fits(kind, t)) {
    box.append(tableBlock(`as/${step}`, t));
    return box;
  }
  const cols = autoColumns(kind, t, out?.columns ?? {});
  // A heatmap's row labels get room on its left, which the pane would
  // otherwise clip: taken off the plot's width
  const rowsOf = kind === 'heatmap' ? (t.data[t.columns.indexOf(cols.row)] ?? []) : [];
  const longest = Math.max(0, ...rowsOf.map(v => String(v ?? '').length));
  const left = longest ? 12 + 6 * longest : 0;
  const w = Math.max(120, width - left);
  const fit = viewSpec(kind, cols, t, { axis: chartAxis(), text: token('fg-2'), title: token('fg-1') },
    { width: w, height: Math.round(w * 0.6) });
  const area = el('div', 'as-chart');
  box.append(area);
  if (!fit) return box;
  // Its axes' labels around the plot rather than squeezed into it
  const spec = { ...fit, autosize: { type: 'pad' }, ...(left ? { padding: { left } } : {}) };
  const rows = chartRows(kind, cols, t);
  void loadEmbed().then(embed => embed(area, spec as never, { actions: false, renderer: 'svg' })).then(res => {
    charts.push(res.view);
    res.view.data('rows', rows);
    return res.view.runAsync();
  }).catch(e => { area.replaceChildren(el('div', 'an-error', `could not draw it: ${e?.message ?? e}`)); });
  return box;
}
