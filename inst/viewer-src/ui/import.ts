// The project page's import form (adr/0035): a dataset added to a project
// without one. A platform and a dataset folder;
// R detects it with Giotto's reader (`import_detect`) and the form shows
// every argument of the import filled in, to edit. Every path is picked in a
// dialog R opens (`browse`); the page shows paths and sends back only those
// R gave it. Import runs as a job
// (`import_run`, answered when it ends); its progress comes as `job`
// messages with the form's `ref`. The page then opens the snapshot.
// @ts-ignore: plain JS module
import { askR } from '../core/comms.js';
import { finishedJobs, onJobs, runningJobs, type Job } from './jobs.ts';
import {
  GROUPS, PATH_COLUMNS, blankRow, changed, initialValues, pathStatus, request, stepRows, togglable,
  type Field, type FieldValue, type ImportForm, type NewProject, type PathInfo, type Pick, type Row,
} from './import-model.ts';
import { PLATFORMS } from './platforms.ts';
import { joinPath } from './create-model.ts';

function el<K extends keyof HTMLElementTagNameMap>(tag: K, cls?: string, text?: string): HTMLElementTagNameMap[K] {
  const e = document.createElement(tag);
  if (cls) e.className = cls;
  if (text != null) e.textContent = text;
  return e;
}

function button(text: string, onClick: () => void, cls = 'start-btn'): HTMLButtonElement {
  const b = el('button', cls, text);
  b.type = 'button';
  b.addEventListener('click', onClick);
  return b;
}

function input(value: string, cls = 'start-input', placeholder = ''): HTMLInputElement {
  const i = el('input', cls);
  i.value = value;
  i.placeholder = placeholder;
  i.spellcheck = false;
  i.autocomplete = 'off';
  return i;
}

const PICK_LABEL: Record<Pick, string> = { file: 'File\u2026', folder: 'Folder\u2026' };

// The page's status line under the start page or dialog
export function statusOf(root: HTMLElement): (text: string, error?: boolean) => void {
  const status = root.querySelector('.start-status') as HTMLElement;
  return (text: string, error = false) => {
    status.textContent = text;
    status.classList.toggle('error', error);
  };
}

// A path picked in a dialog: the path, its status, the dialogs' buttons
// and, with `clear`, a button that empties it. `from`: the folder the
// dialogs start in.
function pathControl(say: (text: string, error?: boolean) => void, value: string,
  info: PathInfo | undefined, needed: () => boolean, picks: Pick[], from: string,
  onPick: (path: string) => void, clear = true) {
  const shown = el('span', 'imp-path');
  const st = el('span', 'imp-status');
  let last = info;
  const draw = () => {
    const s = pathStatus(last, needed());
    st.textContent = s.text;
    st.className = 'imp-status ' + s.cls;
  };
  const show = (p: string) => {
    shown.textContent = p || 'none';
    shown.title = p;
    shown.classList.toggle('empty', !p);
  };
  const set = (p: string, i?: PathInfo) => { show(p); last = i; draw(); onPick(p); };
  const nodes: HTMLElement[] = [shown, st];
  for (const k of picks) nodes.push(button(PICK_LABEL[k], async () => {
    try {
      const r = await askR('browse', { purpose: k, from });
      if (r.path) set(r.path, r.info);
    } catch (e: any) { say(e.message, true); }
  }, 'start-btn imp-choose'));
  if (clear) {
    const x = button('\u00d7', () => set(''), 'annot-row-btn imp-clear');
    x.title = 'none';
    nodes.push(x);
  }
  show(value);
  draw();
  return { nodes, draw };
}

// Where a form imports to: an existing project (`project`) or a new one
// (`new_project`); the snapshot's name and description, else the form shows
// its own inputs; why Import cannot run now (`blocked`); the Import button's
// text; `done` opens what was imported, asking under `anchor`.
export interface ImportTarget {
  project: () => string | NewProject;
  snapshot?: () => { name: string; description: string };
  blocked?: () => string | null;
  label?: string;
  done: (path: string, name: string, anchor: HTMLElement) => void;
  // Part of a list of datasets (ui/import-batch.ts): the form's fields only,
  // no Import button or snapshot of its own; the list runs the import with
  // the form's `request()`. `analyze`: whether Preprocessing starts.
  // `onChange`: a value was edited; `onDetected`: R detected the folder again.
  embedded?: boolean;
  analyze?: () => boolean;
  onChange?: (values: Record<string, FieldValue>) => void;
  onDetected?: (form: ImportForm, values: Record<string, FieldValue>) => void;   // detected again
}

// What drawImportForm() returns: `refresh()` redraws whether Import can
// run; `request()` and `values()` what an embedded form imports, following
// the form drawn anew when R detects it again
export interface DrawnForm {
  refresh: () => void;
  request: () => ReturnType<typeof request>;
  values: () => Record<string, FieldValue>;
}

// Opens the import form for `project` in `body`. `back` returns to the
// project's page; `openSnapshot` opens what was imported.
export function showImport(root: HTMLElement, body: HTMLElement, project: string, back: () => void,
  openSnapshot: (path: string, name: string) => void) {
  const say = statusOf(root);
  say('');

  const head = el('div', 'start-head');
  head.append(button('\u2190 Project', back, 'start-link'));
  const where = el('div', 'start-path');
  where.append(el('b', '', project.split(/[\\/]/).pop() ?? project), el('span', 'start-sub', ' ' + project));
  head.append(where);
  const platform = el('select', 'start-select');
  for (const p of PLATFORMS) if (p.importable) platform.append(new Option(p.label, p.id));
  const dir = el('span', 'imp-path empty', 'no dataset folder');
  let dirPath = '';
  const pick = el('div', 'start-open');
  pick.append(platform, dir);
  const formHost = el('div', 'imp-form');
  body.replaceChildren(head, el('div', 'start-label', 'Add a dataset'), pick, formHost);
  pick.append(button('Choose dataset folder\u2026', async () => {
    try {
      const r = await askR('browse', { purpose: 'dataset' });
      if (!r.path) return;
      dirPath = r.path;
      dir.textContent = r.path;
      dir.title = r.path;
      dir.classList.remove('empty');
      detect();
    } catch (e: any) { say(e.message, true); }
  }, 'start-btn primary'));
  platform.addEventListener('change', () => { if (dirPath) detect(); });

  async function detect() {
    const d = dirPath;
    if (!d) return;
    say('detecting\u2026');
    root.classList.add('busy');
    try {
      const form: ImportForm = await askR('import_detect', { platform: platform.value, dir: d, project });
      say('');
      drawImportForm(root, formHost, form, { project: () => project, done: openSnapshot });
    } catch (e: any) {
      formHost.replaceChildren();
      say(e.message, true);
    } finally {
      root.classList.remove('busy');
    }
  }
}

// Draws the import form R detected (`form`) in `formHost`, importing to
// `target`. `refresh()` redraws whether Import can run. While the import
// runs the page shows only its steps (`.start.importing`); a failed or
// cancelled import puts the form back.
export function drawImportForm(root: HTMLElement, formHost: HTMLElement, form: ImportForm,
  target: ImportTarget): DrawnForm {
  const say = statusOf(root);
  const values = initialValues(form);
  const marks = new Map<string, HTMLElement>();
  let built = false;
  const mark = (f: Field) => {
    marks.get(f.key)?.classList.toggle('edited', changed(f, values[f.key]));
    if (built) target.onChange?.(values);
  };
  const set = (f: Field, v: FieldValue) => { values[f.key] = v; mark(f); };
  // A path field is needed while its load switch is on
  const LOADS: Record<string, string> = {
    transcript_path: 'load_transcripts', expression_path: 'load_expression',
    cell_metadata_path: 'load_cellmeta', metadata_path: 'load_cellmeta',
  };
  const needed = (k: string) => () => (LOADS[k] ? values[LOADS[k]] === true : false);
  const redraws: (() => void)[] = [];

  const parts: HTMLElement[] = [];
  parts.push(el('div', 'imp-dir', form.dir));
  if (form.info.length) {
    const info = el('div', 'imp-info');
    for (const i of form.info) {
      const b = el('span', 'imp-chip');
      b.append(el('span', 'imp-chip-k', i.label), ' ' + i.value);
      info.append(b);
    }
    parts.push(info);
  }
  if (form.problem) parts.push(el('div', 'imp-problem', form.problem));

  for (const g of GROUPS) {
    const fields = form.fields.filter(f => f.group === g.id);
    if (!fields.length) continue;
    parts.push(el('div', 'start-label', g.title));
    const grid = el('div', 'imp-grid');
    for (const f of fields) {
      const lab = el('label', 'imp-label', f.label);
      if (f.help) lab.title = f.help;
      marks.set(f.key, lab);
      grid.append(lab, fieldControl(f));
      mark(f);
    }
    parts.push(grid);
  }

  function fieldControl(f: Field): HTMLElement {
    const cell = el('div', 'imp-cell');
    if (f.type === 'path') {
      const pc = pathControl(say, String(values[f.key] ?? ''), f.info, needed(f.key), f.pick ?? ['file'],
        form.dir, p => set(f, p));
      redraws.push(pc.draw);
      cell.append(...pc.nodes);
    } else if (f.type === 'text') {
      const i = input(String(values[f.key] ?? ''));
      cell.append(i);
      i.addEventListener('input', () => set(f, i.value));
    } else if (f.type === 'number') {
      const v = values[f.key];
      const i = input(v == null ? '' : String(v), 'start-input imp-num', f.optional ? 'none' : '');
      i.type = 'number';
      if (f.min != null) i.min = String(f.min);
      i.addEventListener('input', () => set(f, i.value === '' ? (f.optional ? null : NaN) : Number(i.value)));
      cell.append(i);
    } else if (f.type === 'bool') {
      const c = el('input');
      c.type = 'checkbox';
      c.checked = values[f.key] === true;
      c.addEventListener('change', () => { set(f, c.checked); redraws.forEach(fn => fn()); });
      cell.append(c);
    } else if (f.type === 'choice') {
      const g = el('div', 'imp-seg');
      g.setAttribute('role', 'radiogroup');
      g.setAttribute('aria-label', f.label);
      const btns = (f.choices ?? []).map(c => {
        const b = el('button', 'imp-seg-btn', c.label);
        b.type = 'button';
        b.setAttribute('role', 'radio');
        b.addEventListener('click', () => {
          if (!f.redetect) { set(f, c.value); draw(); }
          else if (values[f.key] !== c.value) redetect(f, c.value);
        });
        return b;
      });
      const draw = () => (f.choices ?? []).forEach((c, i) => {
        const on = values[f.key] === c.value;
        btns[i].classList.toggle('active', on);
        btns[i].setAttribute('aria-checked', String(on));
      });
      draw();
      g.append(...btns);
      cell.append(g);
    } else if (f.type === 'rows') {
      cell.classList.add('rows');
      drawRows(f, cell);
    }
    return cell;
  }

  function drawRows(f: Field, cell: HTMLElement) {
    const rows = values[f.key] as Row[];
    const cols = f.columns ?? [];
    const redraw = () => { cell.replaceChildren(); drawRows(f, cell); mark(f); };
    for (const [i, r] of rows.entries()) {
      const line = el('div', 'imp-row' + (r.on === false ? ' off' : ''));
      if (togglable(f)) {
        const c = el('input');
        c.type = 'checkbox';
        c.checked = r.on !== false;
        c.title = 'load';
        c.addEventListener('change', () => { r.on = c.checked; line.classList.toggle('off', !c.checked); mark(f); });
        line.append(c);
      }
      for (const col of cols) {
        if (PATH_COLUMNS.has(col)) {
          const pc = pathControl(say, String(r[col] ?? ''), r[col + '_info'] as PathInfo | undefined,
            () => r.on !== false, ['file'], form.dir, p => { r[col] = p; delete r[col + '_info']; mark(f); }, false);
          const box = el('span', 'imp-col imp-col-' + col);
          box.append(...pc.nodes);
          line.append(box);
        } else {
          const v = input(String(r[col] ?? ''), 'start-input imp-col imp-col-' + col, col);
          line.append(v);
          v.addEventListener('input', () => { r[col] = v.value; mark(f); });
        }
      }
      line.append(button('\u00d7', () => { rows.splice(i, 1); redraw(); }, 'annot-row-btn imp-del'));
      cell.append(line);
    }
    cell.append(button('+ add', () => { rows.push(blankRow(f)); redraw(); }, 'start-link imp-add'));
  }

  // The snapshot the import saves in the project, unless the target names it
  const analyze = el('input');
  analyze.type = 'checkbox';
  analyze.checked = true;
  const analyzeCell = el('div', 'imp-cell');
  analyzeCell.append(analyze);
  const analyzeLab = el('label', 'imp-label', 'Run Preprocessing');
  analyzeLab.title = 'start the Analysis panel\'s Preprocessing when the imported snapshot opens';
  let snap = target.snapshot;
  if (target.embedded) {
    snap = snap ?? (() => ({ name: form.snapshot, description: '' }));
  } else if (!snap) {
    parts.push(el('div', 'start-label', 'Snapshot'));
    const pgrid = el('div', 'imp-grid imp-project');
    const snapshot = input(form.snapshot);
    const desc = input('', 'start-input', 'optional');
    pgrid.append(el('label', 'imp-label', 'Name'), snapshot,
      el('label', 'imp-label', 'Description'), desc,
      analyzeLab, analyzeCell);
    parts.push(pgrid);
    snap = () => ({ name: snapshot.value.trim(), description: desc.value.trim() });
  } else {
    const pgrid = el('div', 'imp-grid imp-project');
    pgrid.append(analyzeLab, analyzeCell);
    parts.push(pgrid);
  }
  const named = snap;

  // The reader's messages and the R code
  if (form.notes.length) {
    const d = el('details', 'imp-details');
    d.append(el('summary', '', `Reader messages (${form.notes.length})`));
    const ul = el('ul', 'imp-notes');
    for (const n of form.notes) ul.append(el('li', '', n));
    d.append(ul);
    parts.push(d);
  }
  const code = el('details', 'imp-details imp-rcode');
  const pre = el('pre', 'imp-code', form.code);
  code.append(el('summary', '', 'R code'), pre);
  const req = () => {
    const n = named();
    return request(form, values, target.project(), n.name, n.description,
      target.analyze ? target.analyze() : analyze.checked);
  };
  code.addEventListener('toggle', async () => {
    if (!code.open) return;
    try { pre.textContent = (await askR('import_code', req())).code; pre.classList.remove('error'); }
    catch (e: any) { pre.textContent = e.message; pre.classList.add('error'); }
  });
  parts.push(code);

  // Import, with the job's progress
  const act = el('div', 'start-actions imp-actions');
  const go = button(target.label ?? 'Import', run, 'start-btn primary');
  const ready = () => {
    const why = running ? null : target.blocked?.() ?? null;
    go.disabled = running || why != null;
    go.title = why ?? '';
  };
  const cancel = button('Cancel', () => {
    const j = runningJobs().find(x => x.ref === ref);
    if (j) askR('cancel_job', { id: j.id }).catch(() => {});
  });
  cancel.hidden = true;
  const progress = el('span', 'start-sub imp-progress');
  act.append(go, cancel, progress);
  if (!target.embedded) parts.push(act);

  // The import's checklist: each step with its mark, time and, where it
  // counts its work, a bar; the reader's messages below
  const steps = el('div', 'imp-steps');
  const stepList = el('div', 'imp-step-list');
  const logBox = el('details', 'imp-details imp-log');
  const logText = el('pre', 'imp-code');
  logBox.append(el('summary', '', 'Messages'), logText);
  steps.append(stepList, logBox);
  steps.hidden = true;
  if (!target.embedded) parts.push(steps);
  formHost.replaceChildren(...parts);
  built = true;

  const job = (): Job | undefined => [...runningJobs(), ...finishedJobs()].find(x => x.ref === ref);
  function drawSteps() {
    const j = job();
    if (!j) return;
    if (j.steps?.length) {
      steps.hidden = false;
      progress.textContent = '';
      const rows = stepRows(j.steps, Date.now() + (j.skew ?? 0));
      stepList.replaceChildren(...rows.map(r => {
        const row = el('div', `imp-step ${r.state}`);
        row.append(el('span', 'imp-step-mark', r.mark), el('span', 'imp-step-label', r.label),
          el('span', 'imp-step-time', r.time));
        if (r.pct != null) {
          const bar = el('div', 'imp-step-bar');
          const fill = el('span');
          fill.style.width = `${r.pct}%`;
          bar.append(fill);
          row.append(bar, el('span', 'imp-step-count', r.count));
        }
        return row;
      }));
    } else if (j.progress?.what) progress.textContent = j.progress.what;
    if (j.log?.length) {
      logBox.hidden = false;
      logText.textContent = j.log.slice(-30).join('\n');
    } else logBox.hidden = true;
  }

  // The page's content set aside while the import runs, for the steps
  const page = root.querySelector('.start-body') as HTMLElement | null;
  const view = el('div', 'imp-running');
  let setAside: Element[] | null = null;
  function showSteps(on: boolean) {
    if (on && page && !setAside) {
      const p = target.project();
      const into = typeof p === 'string' ? p : joinPath(p.parent, p.name);
      setAside = [...page.children];
      view.replaceChildren(el('div', 'start-label', 'Importing'),
        el('div', 'imp-dir', form.dir), el('div', 'imp-dir', '\u2192 ' + into), steps, act);
      page.replaceChildren(view);
    } else if (!on && page && setAside) {
      formHost.append(act, steps);
      page.replaceChildren(...setAside);
      setAside = null;
    }
  }

  let ref = '';
  let running = false;
  let off: (() => void) | null = null;
  ready();
  async function run() {
    if (go.disabled) return;
    ref = `import-${Date.now()}`;
    running = true;
    go.disabled = true;
    go.hidden = true;
    cancel.hidden = false;
    formHost.classList.add('running');
    root.classList.add('importing');
    showSteps(true);
    say('importing\u2026');
    off = onJobs(drawSteps);
    const ticker = setInterval(drawSteps, 1000);
    let ok = false;
    try {
      const r = await askR('import_run', { ...req(), ref });
      ok = true;
      say(`imported into ${r.path}`);
      target.done(r.path, r.name, view);
    } catch (e: any) {
      say(e.code === 'cancelled' ? 'import cancelled' : e.message, e.code !== 'cancelled');
    } finally {
      clearInterval(ticker);
      drawSteps();
      off?.();
      running = false;
      go.hidden = false;
      ready();
      cancel.hidden = true;
      progress.textContent = '';
      formHost.classList.remove('running');
      root.classList.remove('importing');
      if (!ok) showSteps(false);
    }
  }
  // A redetect field's value: R detects the folder again with it and the form
  // is drawn anew, without the edits made here
  let next: DrawnForm | null = null;
  async function redetect(f: Field, v: FieldValue) {
    say('detecting\u2026');
    root.classList.add('busy');
    try {
      const into = target.project();
      const nf: ImportForm = await askR('import_detect',
        { platform: form.platform, dir: form.dir, options: { ...(form.options ?? {}), [f.key]: v },
          project: typeof into === 'string' ? into : undefined });
      say('');
      next = drawImportForm(root, formHost, nf, target);
      target.onDetected?.(nf, next.values());
    } catch (e: any) {
      say(e.message, true);
    } finally {
      root.classList.remove('busy');
    }
  }

  return {
    refresh: () => (next ? next.refresh() : ready()),
    request: () => (next ? next.request() : req()),
    values: () => (next ? next.values() : values),
  };
}
