// The workflow panel in the left tray (viewer$workflow(), adr/0032): the
// workflow view (workflow.ts) with its head, and what it draws steps with:
// their parameters as menus and number boxes, their help, their result tables.
import { createIcons, icons } from 'lucide';
import { state } from '../core/state.js';
import { store, actions } from '../core/store.ts';
import { onMessage, isConnected } from '../core/comms.js';
import {
  numberKey, rangeText, rangeKey, sliderPos, sliderValue, tableRows, paramShown,
} from './analysis-model.ts';
import { initWorkflow, workflowView, closeLibrary, workflowDragging, layoutTools, lastTabLayout } from './workflow.ts';
import { spaceOpen } from './workflow-editor.ts';
import { onEscape } from '../ui/escape.ts';

const mounted = new Set();          // render functions of open panels
const tableState = new Map();       // `${step}/${table}` -> { filter, sort, desc }
const TABLE_ROWS = 500;

const el = (tag, className = '', text = '') =>
  Object.assign(document.createElement(tag), { className, textContent: text });

function refresh() { for (const r of mounted) r(); }

// The small dialog a "?" opens: what changing the parameter does
let helpOpen = null;
function closeHelp() {
  helpOpen?.box.remove();
  helpOpen?.btn.setAttribute('aria-expanded', 'false');
  document.removeEventListener('mousedown', onHelpOutside, true);
  helpOpen?.offEsc();
  helpOpen = null;
}
function onHelpOutside(e) {
  if (helpOpen && !helpOpen.box.contains(e.target) && e.target !== helpOpen.btn &&
      !helpOpen.btn.contains(e.target)) closeHelp();
}
function openHelp(btn, step, p) {
  const same = helpOpen?.btn === btn;
  closeHelp();
  if (same) return;
  const box = el('div', 'an-help');
  box.setAttribute('role', 'dialog');
  box.setAttribute('aria-label', `${p.label}: help`);
  const hd = el('div', 'an-help-hd');
  const x = el('button', 'an-help-x', '×');
  x.title = 'close';
  x.addEventListener('click', closeHelp);
  hd.append(el('span', 'an-help-title', p.label), x);
  box.append(hd, el('div', 'an-help-text', p.help));
  if (p.help_src) box.append(el('div', 'an-help-fun', `Giotto help: ${p.help_src}`));
  document.body.append(box);
  const r = btn.getBoundingClientRect();
  const w = box.offsetWidth || 260, h = box.offsetHeight || 80;
  const left = Math.max(4, Math.min(r.left, window.innerWidth - w - 4));
  const below = r.bottom + 4 + h <= window.innerHeight;
  box.style.left = `${left}px`;
  box.style.top = `${below ? r.bottom + 4 : Math.max(4, r.top - h - 4)}px`;
  btn.setAttribute('aria-expanded', 'true');
  helpOpen = { box, btn, key: btn.dataset.helpKey, offEsc: onEscape(closeHelp, box) };
  document.addEventListener('mousedown', onHelpOutside, true);
}

function helpButton(step, p) {
  const b = el('button', 'an-qmark', '?');
  b.type = 'button';
  b.title = 'what changing this does';
  b.dataset.help = p.id;
  b.dataset.helpKey = `${step.id}/${p.id}`;
  b.setAttribute('aria-expanded', 'false');
  b.addEventListener('click', e => { e.preventDefault(); e.stopPropagation(); openHelp(b, step, p); });
  return b;
}

// A step's parameters: the basic ones, then the advanced ones under a toggle
// that shows how many differ from their defaults
const advancedOpen = new Set();     // steps with Advanced open
function paramsBlock(step, send, key, rerender = refresh) {
  const box = el('div', 'an-params');
  const shown = step.params.filter(p => paramShown(step, p));
  for (const p of shown) if (!p.advanced) box.append(paramRow(step, p, send));
  const adv = shown.filter(p => p.advanced);
  if (!adv.length) return box;
  const changed = adv.filter(p => p.default != null && p.default !== '' && p.value !== p.default).length;
  const open = advancedOpen.has(key);
  const tog = el('button', 'an-advtoggle' + (open ? ' an-open' : ''));
  tog.type = 'button';
  tog.dataset.advanced = step.id;
  tog.setAttribute('aria-expanded', String(open));
  const chev = el('i'); chev.setAttribute('data-lucide', 'chevron-right'); chev.className = 'an-chev';
  tog.append(chev, document.createTextNode(`advanced settings (${adv.length})`));
  if (changed) tog.append(el('span', 'an-advchanged', `${changed} changed`));
  tog.title = open ? 'hide advanced settings' : 'show advanced settings';
  tog.addEventListener('click', e => {
    e.preventDefault();
    if (advancedOpen.has(key)) advancedOpen.delete(key); else advancedOpen.add(key);
    rerender();
  });
  box.append(tog);
  if (open) {
    const sec = el('div', 'an-advanced');
    for (const p of adv) sec.append(paramRow(step, p, send));
    box.append(sec);
  }
  return box;
}

// One parameter: a menu, or a slider with a number box
function paramRow(step, p, send) {
  const row = el('label', 'an-row');
  const lab = el('span', 'an-plabel', p.label);
  if (p.help) lab.append(helpButton(step, p));
  row.append(lab);
  if (p.type === 'number' || p.type === 'range') {
    row.append(p.type === 'range' ? rangeBox(step, p, send) : numberBox(step, p, send));
    return row;
  }
  // A grouping (workflow.ts fills it in: its summary, opened under the row)
  if (p.type === 'labels') {
    const box = el('span', 'an-summary wf-grouping');
    box.dataset.param = p.id;
    row.append(box);
    return row;
  }
  if (p.type === 'text') {
    const box = el('input', 'an-sel an-text');
    box.type = 'text'; box.spellcheck = false; box.value = p.value ?? '';
    box.placeholder = p.placeholder ?? '';
    box.dataset.param = p.id;
    box.addEventListener('change', () => send(step.id, p.id, box.value));
    box.addEventListener('keydown', e => { if (e.key === 'Enter') box.blur(); });
    row.append(box);
    return row;
  }
  const sel = el('select', 'an-sel');
  if (!p.choices.length) {
    sel.append(Object.assign(el('option', '', 'none available'), { value: '' }));
    sel.disabled = true;
  }
  for (const c of p.choices) {
    const o = el('option', '', c.label);
    o.value = c.value;
    sel.append(o);
  }
  sel.value = p.value;
  sel.dataset.param = p.id;
  sel.addEventListener('change', () => send(step.id, p.id, sel.value));
  row.append(sel);
  return row;
}

// A result table: filter, sort by a header click, a click on a gene row
// calls `onFeat(gene)`
function tableBlock(stepId, t, onFeat = null) {
  const key = `${stepId}/${t.id}`;
  if (!tableState.has(key)) tableState.set(key, { filter: '', sort: null, desc: true });
  const ts = tableState.get(key);
  const box = el('div', 'an-table');
  box.dataset.table = t.id;
  const hd = el('div', 'an-thd');
  hd.append(el('span', 'an-ttitle', t.title));
  const filter = el('input', 'an-sel an-tfilter');
  filter.type = 'text'; filter.placeholder = 'filter'; filter.spellcheck = false; filter.value = ts.filter;
  hd.append(filter);
  box.append(hd);
  if (t.note) box.append(el('div', 'an-note', t.note));
  const featIdx = t.feat && onFeat ? t.columns.indexOf(t.feat) : -1;
  const wrap = el('div', 'an-twrap');
  const count = el('div', 'an-note');
  const fill = () => {
    const rows = tableRows(t, ts.filter, ts.sort, ts.desc);
    const tbl = el('table', 'an-tbl');
    const tr = el('tr');
    t.columns.forEach((c, i) => {
      const th = el('th', '', c + (ts.sort === i ? (ts.desc ? ' ▾' : ' ▴') : ''));
      th.addEventListener('click', () => {
        if (ts.sort === i) ts.desc = !ts.desc; else { ts.sort = i; ts.desc = true; }
        fill();
      });
      tr.append(th);
    });
    tbl.append(tr);
    for (const r of rows.slice(0, TABLE_ROWS)) {
      const row = el('tr');
      for (const v of r) row.append(el('td', '', v == null ? '' : String(v)));
      if (featIdx >= 0 && r[featIdx] != null) {
        row.classList.add('an-trow');
        row.title = `color cells by ${r[featIdx]}`;
        row.addEventListener('click', () => onFeat(String(r[featIdx])));
      }
      tbl.append(row);
    }
    wrap.replaceChildren(tbl);
    const of = t.n > t.shown ? ` (R sent ${t.shown.toLocaleString()} of ${t.n.toLocaleString()})` : '';
    count.textContent = `${Math.min(rows.length, TABLE_ROWS).toLocaleString()} of ` +
      `${rows.length.toLocaleString()} rows shown${of}`;
  };
  filter.addEventListener('input', () => { ts.filter = filter.value; fill(); });
  filter.addEventListener('keydown', e => { if (e.key === 'Enter') filter.blur(); });
  fill();
  box.append(wrap, count);
  return box;
}

// A slider with an editable number, as for cell outlines. The box takes any
// valid value, also beyond the slider's range; R reruns on release or Enter.
function numberBox(step, p, send) {
  const wrap = el('span', 'an-numwrap');
  const s = p.slider ?? { min: p.min ?? 0, max: (p.min ?? 0) + 100 };
  const slider = el('input', 'an-slider');
  slider.type = 'range';
  slider.min = String(sliderPos(s, s.min));
  slider.max = String(sliderPos(s, s.max));
  slider.step = s.log ? '0.01' : String(s.step ?? 'any');
  const box = el('input', 'an-sel an-num');
  box.type = 'text'; box.inputMode = 'decimal'; box.spellcheck = false;
  box.title = rangeText(p);
  box.dataset.param = p.id;
  let auto = null;
  const sync = () => {
    const isAuto = p.value === 'auto';
    box.value = isAuto ? '' : p.value;
    box.disabled = isAuto;
    slider.disabled = isAuto;
    if (!isAuto) slider.value = String(sliderPos(s, Number(p.value)));
    if (auto) auto.checked = isAuto;
  };
  const commit = raw => {
    const key = numberKey(p, raw);
    box.classList.toggle('an-invalid', key == null);
    if (key != null) send(step.id, p.id, key);
  };
  slider.addEventListener('input', () => {
    box.value = String(sliderValue(s, Number(slider.value), p.integer));
    box.classList.remove('an-invalid');
  });
  slider.addEventListener('change', () => commit(box.value));
  box.addEventListener('input', () => box.classList.toggle('an-invalid', numberKey(p, box.value) == null));
  box.addEventListener('change', () => commit(box.value));
  box.addEventListener('keydown', e => { if (e.key === 'Enter') box.blur(); });
  wrap.append(slider, box);
  if (p.auto) {
    const lab = el('label', 'an-auto');
    auto = el('input');
    auto.type = 'checkbox';
    auto.title = 'let Giotto choose';
    auto.addEventListener('change', () => {
      if (auto.checked) send(step.id, p.id, 'auto');
      else commit(String(sliderValue(s, Number(slider.value), p.integer)));
    });
    lab.append(auto, document.createTextNode('auto'));
    wrap.append(lab);
  }
  sync();
  return wrap;
}

// PCs from:to: a two-handled slider and two boxes
function rangeBox(step, p, send) {
  const wrap = el('span', 'an-numwrap an-rangewrap');
  const [lo0, hi0] = p.value.split(':').map(Number);
  const top = Math.max(p.max ?? p.slider?.max ?? 30, hi0);
  const dual = el('span', 'an-dual');
  const mk = v => {
    const r = el('input', 'an-slider');
    r.type = 'range'; r.min = String(p.min ?? 1); r.max = String(top); r.step = '1';
    r.value = String(v);
    return r;
  };
  const a = mk(lo0), b = mk(hi0);
  dual.append(a, b);
  const box = v => {
    const x = el('input', 'an-sel an-num an-pc');
    x.type = 'text'; x.inputMode = 'numeric'; x.spellcheck = false; x.value = String(v);
    return x;
  };
  const from = box(lo0), to = box(hi0);
  from.dataset.param = `${p.id}:from`;
  to.dataset.param = `${p.id}:to`;
  wrap.dataset.param = p.id;
  wrap.title = `PCs from:to, at most PC ${p.max ?? '?'}`;
  const key = () => rangeKey(p, `${from.value}:${to.value}`);
  const mark = () => {
    const bad = key() == null;
    from.classList.toggle('an-invalid', bad);
    to.classList.toggle('an-invalid', bad);
  };
  const commit = () => { const k = key(); mark(); if (k) send(step.id, p.id, k); };
  a.addEventListener('input', () => {
    if (Number(a.value) >= Number(b.value)) a.value = String(Number(b.value) - 1);
    from.value = a.value; mark();
  });
  b.addEventListener('input', () => {
    if (Number(b.value) <= Number(a.value)) b.value = String(Number(a.value) + 1);
    to.value = b.value; mark();
  });
  for (const r of [a, b]) r.addEventListener('change', commit);
  for (const x of [from, to]) {
    x.addEventListener('input', mark);
    x.addEventListener('change', () => {
      if (key()) { a.value = from.value; b.value = to.value; }
      commit();
    });
    x.addEventListener('keydown', e => { if (e.key === 'Enter') x.blur(); });
  }
  wrap.append(dual, from, el('span', 'an-dash', '–'), to);
  return wrap;
}

// Fill `body` with the panel; it follows the workflow until destroyed
export function createAnalysisPanel(body, ctx) {
  const root = el('div', 'an-root');
  body.append(root);
  const render = () => {
    // A redraw during a drag would drop the step being dragged; workflow.ts
    // redraws when it ends
    if (workflowDragging()) return;
    // The steps as glyphs fill a narrow tray: no head. So they do while the
    // workflow editor is shown, as its outline
    const narrow = store.getState().workflowLayout === 'symbols' || spaceOpen();
    ctx?.setNarrow?.(narrow);
    if (narrow) {
      root.replaceChildren(workflowView({ paramsBlock, tableBlock, refresh }));
      createIcons({ icons, root });
      return;
    }
    // Keep the focused box while typing
    const focused = document.activeElement;
    if (['an-num', 'an-tfilter', 'an-text'].some(c => focused?.classList?.contains(c)) &&
        root.contains(focused)) return;
    const top = root.scrollTop;
    const helpWas = helpOpen && root.contains(helpOpen.btn) ? helpOpen.key : null;
    root.replaceChildren();
    if (!isConnected()) root.append(el('div', 'an-error an-offline',
      'R is not connected: changes are not run. If the viewer was closed or relaunched, ' +
      'open the URL R printed last.'));
    root.append(workflowView({ paramsBlock, tableBlock, refresh }));
    createIcons({ icons, root });
    root.scrollTop = top;
    if (helpWas) {
      const b = [...root.querySelectorAll('.an-qmark')].find(x => x.dataset.helpKey === helpWas);
      if (b) { helpOpen.btn = b; b.setAttribute('aria-expanded', 'true'); } else closeHelp();
    }
    // The tray's head: the workflow's layouts and editor, in place of its close button
    ctx?.setTools?.([layoutTools()]);
  };
  mounted.add(render);
  render();
  return {
    destroy() { mounted.delete(render); closeLibrary(); root.remove(); },
    show: render,
    // The drawer's edge dragged past its narrowest, or a strip dragged out
    narrow(on) {
      if (spaceOpen()) return false;
      actions.setWorkflowLayout(on ? 'symbols' : lastTabLayout());
      return true;
    },
  };
}

// Applied once the column has arrived with the metadata
let colorWanted = null;
function applyColor() {
  if (!colorWanted || !state.metaInfo?.has(colorWanted)) return;
  actions.setColorBy(colorWanted);
  colorWanted = null;
  refresh();
}

// `place()` opens the panel in the left tray (panels/drawer.ts); called when R
// asks to show the workflow (viewer$workflow())
export function initAnalysis({ place }) {
  initWorkflow({ refresh, place, helpers: { paramsBlock, tableBlock, refresh } });
  let online = null;
  setInterval(() => {
    const now = isConnected();
    if (now !== online) { online = now; refresh(); }
  }, 1000);
  onMessage('analysis_color', ({ column }) => { colorWanted = column; applyColor(); });
  onMessage('load_metadata', () => { applyColor(); refresh(); });
}
