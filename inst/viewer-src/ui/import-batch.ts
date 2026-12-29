// The import form for several datasets (ui/import-batch-model.ts), on a
// project's page (showImportBatch()) and in the new project form
// (ui/create.ts): datasets added one folder at a time or found in a folder R
// scans (`import_scan`), every one it finds added and detected
// (`import_detect`). Each is a bar that folds: shut, its name, technology and
// what it holds (cells, images, what loads), its files and what stops it;
// open (Details), its snapshot's name and the whole import form (ui/import.ts, embedded). Import runs the datasets one
// after another, each as its own job and snapshot (`import_run`); into a new
// project, the first makes it and the rest go into it.
// @ts-ignore: plain JS module
import { askR } from '../core/comms.js';
import { finishedJobs, onJobs, runningJobs, type Job } from './jobs.ts';
import { drawImportForm, statusOf, type DrawnForm } from './import.ts';
import { stepRows, type ImportForm, type NewProject, type Row } from './import-model.ts';
import { joinPath } from './create-model.ts';
import {
  contents, defaultName, duplicateNames, fileCheck, newEntry, overview, overviewText, problem,
  sameDir, toImport, uniqueName, type Entry, type ScanHit, type ScanResult,
} from './import-batch-model.ts';
import { PLATFORMS } from './platforms.ts';

function el<K extends keyof HTMLElementTagNameMap>(tag: K, cls?: string, text?: string): HTMLElementTagNameMap[K] {
  const e = document.createElement(tag);
  if (cls) e.className = cls;
  if (text != null) e.textContent = text;
  return e;
}

function button(text: string, onClick: () => void, cls = 'start-btn'): HTMLButtonElement {
  const b = el('button', cls, text);
  b.type = 'button';
  b.addEventListener('click', ev => { ev.stopPropagation(); onClick(); });
  return b;
}

const platformOf = (id: string) => PLATFORMS.find(p => p.id === id);

const STATE_TEXT: Partial<Record<Entry['state'], string>> = {
  detecting: 'detecting…', queued: 'queued', importing: 'importing', done: '✓ imported',
  failed: '✗ failed', cancelled: 'cancelled', error: 'not read',
};

// A card's parts, kept to redraw it
interface Card {
  el: HTMLElement;
  head: HTMLElement;
  main: HTMLElement;
  badges: HTMLElement;
  why: HTMLElement;
  bar: HTMLElement;
  body: HTMLElement;
  nameIn: HTMLInputElement;
  nameHint: HTMLElement;
  desc: HTMLInputElement;
  formHost: HTMLElement;
  steps: HTMLElement;
  open: boolean;
  drawn?: DrawnForm;
}

// Opens the form for `project` in `body`. `back` returns to the project's
// page; `openSnapshot` opens one imported.
export function showImportBatch(root: HTMLElement, body: HTMLElement, project: string, back: () => void,
  openSnapshot: (path: string, name: string, anchor: HTMLElement) => void) {
  statusOf(root)('');
  const head = el('div', 'start-head');
  let busy = false;
  head.append(button('← Project', () => { if (!busy) back(); }, 'start-link'));
  const where = el('div', 'start-path');
  where.append(el('b', '', project.split(/[\\/]/).pop() ?? project), el('span', 'start-sub', ' ' + project));
  head.append(where);
  const host = el('div', 'ib-host');
  body.replaceChildren(head, el('div', 'start-label', 'Add datasets'), host);
  drawImportBatch(root, host, {
    project: () => project,
    done: openSnapshot,
    back,
    running: on => { busy = on; },
  });
}

// Where the datasets go and what the form says: `project`, an existing
// project or a new one (made by the first import); why Import cannot run for
// the project (`blocked`); the Import button's text for `n` datasets;
// `added`, each dataset added (the new project form reads its name from the
// first); `done` opens a snapshot imported; `back`, once some are imported,
// to the project's page; `running`, while Import runs; `created`, the new
// project made.
export interface BatchTarget {
  project: () => string | NewProject;
  blocked?: () => string | null;
  label?: (n: number) => string;
  added?: (hit: ScanHit, first: boolean) => void;
  done: (path: string, name: string, anchor: HTMLElement) => void;
  back?: () => void;
  backLabel?: string;
  running?: (on: boolean) => void;
  created?: (path: string) => void;
}

// Draws the form in `host`. `refresh()` redraws whether Import can run.
export function drawImportBatch(root: HTMLElement, host: HTMLElement, t: BatchTarget): { refresh: () => void } {
  const say = statusOf(root);
  const entries: Entry[] = [];
  const cards = new Map<number, Card>();
  let running = false;
  let stopAsked = false;
  let current: { entry: Entry; ref: string } | null = null;
  // The project imported into: a new one's folder once the first import made it
  let made: string | null = null;
  const into = (): string | NewProject => made ?? t.project();
  const intoPath = (): string | undefined => { const p = into(); return typeof p === 'string' ? p : undefined; };

  // Adding datasets: a dataset's folder, or a folder holding several. R
  // tells the technology of each (`import_scan`); a folder that is one
  // dataset is added as it is, one with several adds each it holds, a bar each.
  const addOne = button('Import dataset…', () => scan('dataset'), 'start-btn primary');
  const scanBtn = button('Import multiple datasets…', () => scan('folder'), 'start-btn');
  const adder = el('div', 'start-open ib-add');
  adder.append(addOne, scanBtn);

  // The list at a glance
  const ov = el('div', 'ib-overview');
  const ovText = el('span', 'ib-ov-text');
  const expandAll = button('Expand all', () => setAll(true), 'start-link');
  const collapseAll = button('Collapse all', () => setAll(false), 'start-link');
  ov.append(ovText, expandAll, collapseAll);
  const list = el('div', 'ib-list');

  // Import
  const go = button('Import', runAll, 'start-btn primary');
  const stop = button('Stop', stopAll);
  stop.hidden = true;
  stop.title = 'cancel the dataset importing now and those queued after it';
  const doneBtn = button(t.backLabel ?? 'Back to project', () => t.back?.(), 'start-btn');
  doneBtn.hidden = true;
  const act = el('div', 'start-actions imp-actions ib-actions');
  act.append(el('span', 'ib-grow'), doneBtn, stop, go);

  host.replaceChildren(adder, ov, list, act);
  drawAll();

  // Datasets added: each a bar, detected by R on its own
  function add(hits: ScanHit[]) {
    let skipped = 0;
    for (const h of hits) {
      if (entries.some(e => sameDir(e.dir, h.dir))) { skipped++; continue; }
      const e = newEntry(h.dir, h.platform, h.name ?? '');
      entries.push(e);
      t.added?.(h, entries.length === 1);
      const c = card(e);
      cards.set(e.id, c);
      list.append(c.el);
      detect(e);
    }
    if (skipped) say(`${skipped} folder${skipped === 1 ? ' is' : 's are'} in the list already`);
    // One dataset alone opens; more start shut, to see them all
    if (entries.length === 1) setOpen(entries[0], true);
    drawAll();
  }

  async function detect(e: Entry) {
    e.state = 'detecting';
    drawCard(e);
    try {
      const form: ImportForm = await askR('import_detect', { platform: e.platform, dir: e.dir, project: intoPath() });
      if (!entries.includes(e)) return;
      e.form = form;
      e.state = 'ready';
      if (!e.nameEdited) {
        const taken = entries.filter(x => x !== e && x.form).map(x => x.name);
        e.name = uniqueName(defaultName(form, e.dir), taken);
      }
      if (!e.description) e.description = form.description ?? '';
      drawForm(e);
    } catch (err: any) {
      if (!entries.includes(e)) return;
      e.state = 'error';
      e.error = err.message;
    }
    drawAll();
  }

  async function scan(purpose: 'dataset' | 'folder') {
    let dir = '';
    try {
      dir = (await askR('browse', { purpose })).path ?? '';
    } catch (e: any) { say(e.message, true); return; }
    if (!dir) return;
    say(purpose === 'dataset' ? 'reading the folder…' : 'scanning…');
    root.classList.add('busy');
    let res: ScanResult;
    try {
      res = await askR('import_scan', { dir });
      say('');
    } catch (e: any) {
      say(e.message, true);
      return;
    } finally {
      root.classList.remove('busy');
    }
    // Every dataset found, each a bar
    if (!res.datasets.length) { say(`no dataset found in ${dir}`, true); return; }
    add(res.datasets);
  }

  function card(e: Entry): Card {
    const c = el('div', 'ib-card');
    const head = el('div', 'ib-head');
    head.tabIndex = 0;
    head.setAttribute('role', 'button');
    const icon = el('span', 'ib-icon');
    icon.innerHTML = platformOf(e.platform)?.icon ?? '';
    const main = el('div', 'ib-main');
    const badges = el('div', 'ib-badges');
    const more = el('span', 'ib-more', 'Details');
    const remove = button('×', () => removeEntry(e), 'annot-row-btn ib-remove');
    remove.title = 'leave this dataset out';
    head.append(icon, main, badges, more, remove);
    const why = el('div', 'ib-why');
    const bar = el('div', 'ib-bar');
    bar.append(el('span'));

    // Open: the snapshot's name and description, the form
    const bodyEl = el('div', 'ib-body');
    const grid = el('div', 'imp-grid imp-project');
    const nameIn = el('input', 'start-input');
    nameIn.spellcheck = false;
    nameIn.autocomplete = 'off';
    const nameHint = el('div', 'start-sub create-hint');
    const nameCell = el('div', 'create-field');
    nameCell.append(nameIn, nameHint);
    nameIn.addEventListener('input', () => {
      e.name = nameIn.value.trim();
      e.nameEdited = true;
      drawAll();
    });
    const desc = el('input', 'start-input');
    desc.placeholder = 'optional';
    desc.addEventListener('input', () => { e.description = desc.value; });
    grid.append(el('label', 'imp-label', 'Snapshot'), nameCell, el('label', 'imp-label', 'Description'), desc);
    // The whole form, as for a dataset imported alone
    const formHost = el('div', 'imp-form');
    const steps = el('div', 'imp-step-list ib-steps');
    steps.hidden = true;
    bodyEl.append(grid, formHost, steps);
    bodyEl.hidden = true;

    c.append(head, why, bar, bodyEl);
    const toggle = () => setOpen(e, !cards.get(e.id)!.open);
    head.addEventListener('click', toggle);
    head.addEventListener('keydown', ev => {
      if (ev.target === head && (ev.key === 'Enter' || ev.key === ' ')) { ev.preventDefault(); toggle(); }
    });
    return { el: c, head, main, badges, why, bar, body: bodyEl, nameIn, nameHint, desc, formHost, steps,
      open: false };
  }

  function setOpen(e: Entry, open: boolean) {
    const c = cards.get(e.id);
    if (!c) return;
    c.open = open;
    c.el.classList.toggle('open', open);
    c.body.hidden = !open;
    c.head.setAttribute('aria-expanded', String(open));
  }

  function setAll(open: boolean) { for (const e of entries) setOpen(e, open); }

  function removeEntry(e: Entry) {
    if (running) return;
    const i = entries.indexOf(e);
    if (i < 0) return;
    entries.splice(i, 1);
    cards.get(e.id)?.el.remove();
    cards.delete(e.id);
    drawAll();
  }

  // The import form, embedded: its edits redraw the card's head
  function drawForm(e: Entry) {
    const c = cards.get(e.id)!;
    if (!e.form) return;
    c.drawn = drawImportForm(root, c.formHost, e.form, {
      project: into,
      snapshot: () => ({ name: e.name, description: e.description.trim() }),
      analyze: () => false,   // no Preprocessing started on opening
      embedded: true,
      done: () => {},
      onChange: v => { e.values = v; drawAll(); },
      onDetected: (f, v) => { e.form = f; e.values = v; drawAll(); },
    });
    e.values = c.drawn.values();
    c.desc.value = e.description;
  }

  function drawCard(e: Entry, dups = duplicateNames(entries)) {
    const c = cards.get(e.id);
    if (!c) return;
    const p = platformOf(e.platform);
    const why = e.state === 'failed' ? e.error ?? 'failed' : problem(e, dups);
    const attention = !!why && why !== 'detecting' && e.state !== 'done';
    const state = e.state === 'ready' ? (attention ? 'attention' : 'ready') : e.state;
    c.el.className = `ib-card state-${state}` + (c.open ? ' open' : '');
    const title = el('div', 'ib-title');
    title.append(el('span', 'ib-name', e.name || (e.state === 'detecting' ? '…' : 'unnamed')),
      el('span', 'ib-plat', p?.label ?? e.platform));
    title.append(el('span', 'ib-dir', e.dir));
    // What it holds, in brief
    const what = el('div', 'ib-contents');
    if (e.form) {
      const items = contents(e.form, e.values);
      what.append(...items.map(t => el('span', 'ib-item', t)));
      what.title = items.join(' · ');
    } else what.textContent = e.state === 'detecting' ? 'reading the dataset…' : '';
    c.main.replaceChildren(title, what);

    // Whether it can import
    const chips: HTMLElement[] = [];
    if (e.form) {
      const files = fileCheck(e.form, e.values);
      chips.push(files.missing.length
        ? chip(`${files.missing.length} missing`, 'bad', files.missing.join('\n'))
        : chip(`✓ ${files.found} files`, 'good'));
    }
    const st = state === 'ready' ? 'ready' : state === 'attention' ? 'needs attention' : STATE_TEXT[e.state] ?? '';
    const badge = el('span', `ib-state ${state}`, st);
    if (e.state === 'importing') {
      const j = jobOf(e);
      const s = j?.steps?.find(x => x.state === 'running');
      if (s) badge.textContent = s.label;
    }
    c.badges.replaceChildren(...chips, badge);
    if (e.state === 'done' && e.path) {
      c.badges.append(button('Open', () => t.done(e.path!, e.name, c.el), 'start-btn ib-open'));
    }
    (c.head.querySelector('.ib-remove') as HTMLElement).hidden = running || e.state === 'done';
    c.why.textContent = attention || e.state === 'error' || e.state === 'failed' ? why ?? '' : '';
    c.why.hidden = !c.why.textContent;
    c.bar.hidden = e.state !== 'importing';

    // The name: as typed, with why R will not take it
    if (document.activeElement !== c.nameIn) c.nameIn.value = e.name;
    const nameWhy = !e.name ? '' : dups.has(e.name) ? 'another dataset has this name'
      : !/^[A-Za-z0-9][A-Za-z0-9._-]*$/.test(e.name) ? "letters, digits, '.', '_' or '-'"
      : e.nameEdited ? 'edited'
      : e.form && e.name !== defaultName(e.form, e.dir) ? `${defaultName(e.form, e.dir)} is another dataset's name`
      : e.form?.name ? `from ${e.form.name_source ?? 'the dataset'}` : '';
    c.nameHint.textContent = nameWhy;
    c.nameHint.classList.toggle('error', !!e.name && (dups.has(e.name) || !/^[A-Za-z0-9][A-Za-z0-9._-]*$/.test(e.name)));
    const locked = running || e.state === 'done';
    c.body.classList.toggle('locked', locked);
    c.nameIn.disabled = locked;
    if (e.state === 'error' && !c.formHost.childElementCount) {
      // R could not read it as the technology it told: another, to try
      const tech = el('select', 'start-select');
      for (const q of PLATFORMS) if (q.importable) tech.append(new Option(q.label, q.id));
      tech.value = e.platform;
      tech.addEventListener('change', () => { e.platform = tech.value; });
      const again = el('div', 'start-open');
      again.append(tech, button('Detect again', () => {
        c.formHost.replaceChildren();
        const icon = c.head.querySelector('.ib-icon') as HTMLElement;
        icon.innerHTML = platformOf(e.platform)?.icon ?? '';
        detect(e);
      }, 'start-btn'));
      c.formHost.replaceChildren(el('div', 'imp-problem', e.error ?? ''), again);
    }
  }

  function chip(text: string, cls = '', title = ''): HTMLElement {
    const s = el('span', 'imp-chip ib-chip ' + cls, text);
    if (title) s.title = title;
    return s;
  }

  function drawAll() {
    const dups = duplicateNames(entries);
    for (const e of entries) drawCard(e, dups);
    const o = overview(entries);
    ovText.textContent = overviewText(o);
    ov.hidden = entries.length < 2;
    list.hidden = !entries.length;
    act.hidden = !entries.length;
    adder.classList.toggle('locked', running);
    const todo = toImport(entries);
    const n = todo.entries.length;
    // The project's own checks (a new one's name and folder) until it is made
    const why = todo.blocked ?? (made ? null : t.blocked?.() ?? null);
    // A new project's own label until the project is made; then the rest
    // (failed or added after) import into it
    go.textContent = t.label && !made ? t.label(n) : n > 1 ? `Import ${n} datasets` : 'Import';
    go.disabled = running || why != null;
    go.title = running ? '' : why ?? '';
    go.hidden = running || (!n && o.done > 0);
    stop.hidden = !running;
    doneBtn.hidden = running || !o.done || !t.back;
  }

  // Import: one dataset after another, each its own job; a failed one does
  // not stop the rest, Stop does
  const jobOf = (e: Entry): Job | undefined =>
    current?.entry === e ? [...runningJobs(), ...finishedJobs()].find(j => j.ref === current!.ref) : undefined;

  function drawProgress() {
    if (!current) return;
    const e = current.entry;
    const c = cards.get(e.id);
    const j = jobOf(e);
    if (!c || !j) return;
    drawCard(e);
    if (j.steps?.length) {
      const rows = stepRows(j.steps, Date.now() + (j.skew ?? 0));
      const done = j.steps.filter(s => s.state === 'done').length;
      const run = rows.find(r => r.state === 'running');
      const pct = (100 * (done + (run?.pct ?? 0) / 100)) / j.steps.length;
      (c.bar.firstElementChild as HTMLElement).style.width = `${pct}%`;
      c.steps.hidden = false;
      c.steps.replaceChildren(...rows.map(r => {
        const row = el('div', `imp-step ${r.state}`);
        row.append(el('span', 'imp-step-mark', r.mark), el('span', 'imp-step-label', r.label),
          el('span', 'imp-step-time', r.time));
        if (r.pct != null) {
          const b = el('div', 'imp-step-bar');
          const fill = el('span');
          fill.style.width = `${r.pct}%`;
          b.append(fill);
          row.append(b, el('span', 'imp-step-count', r.count));
        }
        return row;
      }));
    }
  }

  async function runAll() {
    const todo = toImport(entries);
    if (go.disabled || running) return;
    running = true;
    t.running?.(true);
    stopAsked = false;
    root.classList.add('importing');
    for (const e of todo.entries) e.state = 'queued';
    drawAll();
    const off = onJobs(drawProgress);
    const ticker = setInterval(drawProgress, 1000);
    let ok = 0;
    let failed = 0;
    for (const [i, e] of todo.entries.entries()) {
      if (stopAsked) { e.state = 'cancelled'; continue; }
      const c = cards.get(e.id)!;
      current = { entry: e, ref: `import-${Date.now()}-${e.id}` };
      e.state = 'importing';
      say(`importing ${i + 1} of ${todo.entries.length}: ${e.name}`);
      drawAll();
      try {
        const r = await askR('import_run', { ...c.drawn!.request(), ref: current.ref });
        e.state = 'done';
        e.path = r.path;
        ok++;
        // A new project: made by this import; the rest go into it
        const p = into();
        if (typeof p !== 'string') {
          made = joinPath(p.parent, p.name);
          t.created?.(made);
        }
      } catch (err: any) {
        e.state = err.code === 'cancelled' ? 'cancelled' : 'failed';
        e.error = err.message;
        if (e.state === 'failed') failed++;
      }
      drawProgress();
      current = null;
      c.steps.hidden = e.state === 'done';
      drawAll();
    }
    clearInterval(ticker);
    off();
    running = false;
    t.running?.(false);
    root.classList.remove('importing');
    // Left to import again: those stopped and failed
    for (const e of entries) if (e.state === 'cancelled') e.state = 'ready';
    drawAll();
    say(`imported ${ok} of ${todo.entries.length}` + (failed ? `; ${failed} failed` : '')
      + (stopAsked ? '; stopped' : ''), failed > 0);
    // One dataset imported alone opens, as the form for one did
    const only = todo.entries[0];
    if (todo.entries.length === 1 && only.state === 'done' && only.path) {
      t.done(only.path, only.name, cards.get(only.id)!.el);
    }
  }

  function stopAll() {
    stopAsked = true;
    const j = current && runningJobs().find(x => x.ref === current!.ref);
    if (j) askR('cancel_job', { id: j.id }).catch(() => {});
  }

  return { refresh: drawAll };
}
