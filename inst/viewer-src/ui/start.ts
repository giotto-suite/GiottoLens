// The start page (adr/0019): open a GiottoDisk project, from the recent ones,
// a path or a folder dialog, and open one of its objects, a row each that
// expands to its overview (adr/0048, ui/objects.ts), where its versions are
// drawn as a tree and deleted (adr/0039); combine objects into one (adr/0047,
// ui/combine.ts), open the saves on an object (adr/0026) or work viewers left
// on it; or create a new project
// from a dataset (adr/0036, ui/create.ts), or add a dataset to a project
// (adr/0035, adr/0038, ui/import.ts). R does all of it (askR()); the page only
// lists and asks. A dialog: opened from the toolbar's project button, and on
// its own when no object is loaded, when it cannot be closed.
import { askR, onConnect } from '../core/comms.js';
import { showImportBatch } from './import-batch.ts';
import { combinable, combineBar, isCombined, objectKey, Picks, tick } from './combine.ts';
import { combinedFrom, factList, lastWorked, latestSave, objectFacts, projectObjects, samplesOf, savesByObject, setThumb, thumbBox, thumbOf, workedOn, type ProjectObject } from './objects.ts';
import { showCreate } from './create.ts';
import { closeRailPopup } from './rail-popup.ts';
import { onEscape } from './escape.ts';
import { layoutTree, otherParents, shownTree, bytesText, agoText, type TreeRow } from './tree.ts';

export interface Snapshot {
  name: string;
  tag: string;
  created: string | null;
  creator: string | null;
  keep: boolean | null;
  description: string | null;
  spat_units: string[];
  feat_types: string[];
  object?: string | null;       // the uid of the object saved: its lineage
  parents: string[];            // tags of the live snapshots it was made from
  samples?: string[];           // a combined object's samples; none for one dataset
  cells?: number | null;
  features?: number | null;
  dataset?: Record<string, string> | null;    // what the import read of the run
  bytes: number | null;         // what it reaches
  own_bytes: number | null;     // what deleting it and pruning would free
}

// The project's disk use (.project_disk())
interface Disk {
  vault: number; snapshots: number;
  prunable: { n: number; bytes: number; newest: string | null };
  graced: { n: number; bytes: number };
}

// A save of the viewer's work, or the work a viewer that ended left in the
// project (`kind` session). `snapshot`: null when it was deleted. `user`,
// `host`: who wrote it, where (`host` for a session only); `mine`: not
// written by another user, a label for browsing, not access control.
export interface Save {
  name: string;
  kind: 'save' | 'session';
  updated: string | null;
  description: string | null;
  labels: string[];
  snapshot: string | null;
  user?: string | null;
  host?: string | null;
  mine?: boolean;
  current: boolean;
}

interface Recent { path: string; opened: string; exists: boolean }
interface Projects { current: string | null; recent: Recent[]; browse: boolean }
interface ProjectSnapshots {
  path: string; current: string | null; snapshots: Snapshot[]; saves?: Save[];
  combined_name?: string;       // a free name for a combined object
  disk?: Disk;
  browse?: boolean;             // R can open a folder dialog
}

// A save the viewer made on its own (a hand-over, adr/0018) and nobody kept
export const isAuto = (s: Snapshot) => s.creator === 'GiottoLens' && s.keep === false;

// The snapshots listed: automatic ones only when asked for, or when shown now
export function listed(snaps: Snapshot[], showAuto: boolean, current: string | null): Snapshot[] {
  return snaps.filter(s => showAuto || !isAuto(s) || s.tag === current);
}

// The saves listed: work other users' viewers left only when asked for
export function listedSaves(saves: Save[], showOthers: boolean): Save[] {
  return saves.filter(s => s.kind === 'save' || showOthers || s.mine !== false);
}

export function when(iso: string | null): string {
  if (!iso) return '';
  const d = new Date(iso);
  return isNaN(d.getTime()) ? iso : d.toLocaleString(undefined,
    { year: 'numeric', month: 'short', day: 'numeric', hour: '2-digit', minute: '2-digit' });
}

// In a column: without the year when it is this one
export function whenShort(iso: string | null, now = new Date()): string {
  const d = new Date(iso ?? '');
  if (isNaN(d.getTime())) return iso ?? '';
  return d.toLocaleString(undefined, { ...(d.getFullYear() === now.getFullYear() ? {} : { year: 'numeric' }),
    month: 'short', day: 'numeric', hour: '2-digit', minute: '2-digit' });
}

const basename = (p: string) => p.replace(/[\\/]+$/, '').split(/[\\/]/).pop() || p;

function el<K extends keyof HTMLElementTagNameMap>(tag: K, cls?: string, text?: string): HTMLElementTagNameMap[K] {
  const e = document.createElement(tag);
  if (cls) e.className = cls;
  if (text != null) e.textContent = text;
  return e;
}

function button(text: string, onClick: () => void, cls = 'start-btn'): HTMLButtonElement {
  const b = el('button', cls, text);
  b.addEventListener('click', onClick);
  return b;
}

// Asks R to open (`op`, with `args`) `name` of `path`. R refuses to drop Lens
// work not saved on the object shown without `discard`: the page asks first,
// then sends it. On success R reloads the page.
async function open(root: HTMLElement, anchor: HTMLElement, op: 'open' | 'open_save', name: string,
  args: Record<string, unknown>) {
  const status = root.querySelector('.start-status') as HTMLElement;
  const send = async (discard: boolean) => {
    status.textContent = `opening ${name}…`;
    status.classList.remove('error');
    root.classList.add('busy');
    try {
      await askR(op, { ...args, name, discard });
    } catch (e: any) {
      root.classList.remove('busy');
      if (e.code === 'work' && !discard) {
        status.textContent = '';
        confirmBox(anchor, `Opening ${name} drops Lens work: ${e.message}.`, 'Discard and open', () => send(true));
        return;
      }
      status.textContent = e.message;
      status.classList.add('error');
    }
  };
  await send(false);
}

// A confirm box right under `anchor`, scrolled into view: on a long list the
// end of the page is out of sight. One at a time; an `ok` that fails leaves
// its message in the box.
function confirmBox(anchor: HTMLElement, text: string, okText: string, ok: () => unknown) {
  anchor.closest('.start')?.querySelector('.start-confirm')?.remove();
  const box = el('div', 'start-confirm');
  const msg = el('div', 'start-confirm-text', text);
  const row = el('div', 'start-confirm-row');
  const go = button(okText, async () => {
    go.disabled = true;
    try {
      await ok();
      box.remove();
    } catch (e: any) {
      msg.textContent = e.message;
      msg.classList.add('error');
      go.remove();
    }
  }, 'start-btn danger');
  row.append(go, button('Cancel', () => box.remove()));
  box.append(msg, row);
  anchor.after(box);
  box.scrollIntoView?.({ block: 'nearest' });
}

// A spatial unit / feature type picker; none when there is no choice (R picks)
function picker(values: string[], title: string): HTMLSelectElement | null {
  if (values.length < 2) return null;
  const sel = el('select', 'start-select');
  sel.title = title;
  for (const v of values) sel.append(new Option(v, v));
  return sel;
}

// The tree's geometry, in px: a lane's width, the node's height in its row
// (the name's middle) and its radius
const LANE = 14;
const NODE_Y = 13;
const NODE_R = 4;

const SVG = 'http://www.w3.org/2000/svg';
function svg<K extends keyof SVGElementTagNameMap>(tag: K, attrs: Record<string, string | number>): SVGElementTagNameMap[K] {
  const e = document.createElementNS(SVG, tag);
  for (const [k, v] of Object.entries(attrs)) e.setAttribute(k, String(v));
  return e;
}

// A row's part of the tree, as wide as the widest row (`width` lanes). The
// bottom is the row's, whatever its height: lines end at 100%.
function graphCell(r: TreeRow, width: number, current: boolean, auto: boolean): HTMLElement {
  const cell = el('div', 'start-graph');
  cell.style.width = `${width * LANE}px`;
  const g = svg('svg', { 'aria-hidden': 'true' });
  const x = (lane: number) => lane * LANE + LANE / 2;
  const y = (at: 'top' | 'mid' | 'bottom') => at === 'top' ? '-1' : at === 'mid' ? String(NODE_Y) : '100%';
  for (const s of r.segs) {
    g.append(svg('line', { x1: x(s.x1), y1: y(s.y1), x2: x(s.x2), y2: y(s.y2), class: `lane-${s.color}` }));
  }
  g.append(svg('circle', {
    cx: x(r.lane), cy: NODE_Y, r: current ? NODE_R + 1 : NODE_R,
    class: `lane-${r.color} node${auto ? ' auto' : ''}${current ? ' current' : ''}`,
  }));
  cell.append(g);
  return cell;
}

// What deleting snapshot `s` does, for the confirm box. `on`: the saves
// made on it, which stay but cannot be opened without it.
export function deleteSnapshotText(s: Snapshot, on: Save[]): string {
  const frees = s.own_bytes ? `; a prune after that frees ${bytesText(s.own_bytes)}` : '';
  const saves = on.length ? ` ${on.length === 1 ? `The save ${on[0].name} is` : `${on.length} saves are`} on it` +
    ` and cannot be opened once it is gone.` : '';
  return `Delete ${s.name}? Its object goes now. What it holds is kept for a day for anyone still` +
    ` using it${frees}. Objects made from it stay.${saves}`;
}

// A cell of a row's column `name` (index.html), so rows line up
const col = (name: string, text = '') => el('div', `start-col ${name}`, text);

// `from`: parents in other lineages (a join's or a combined object's), as
// links to their rows. `check`: its tick box, to combine it. `as`: the
// spatial unit and feature type picked, for those it has. `alone`: its
// object's only version, whose cells the object's row gives.
function snapshotRow(root: HTMLElement, path: string, s: Snapshot, current: string | null,
  graph: { row: TreeRow; width: number } | null, saves: Save[], done: () => void,
  from: { name: string; go: () => void }[] = [], check: HTMLElement | null = null,
  as: () => { spat_unit?: string; feat_type?: string } = () => ({}), alone = false): HTMLElement {
  const shown = s.tag === current;
  const row = el('div', 'start-row line' + (shown ? ' current' : '') + (graph ? ' tree' : ''));
  row.dataset.tag = s.tag;
  row.dataset.name = s.name;
  if (check) row.append(check);
  if (graph) row.append(graphCell(graph.row, graph.width, shown, isAuto(s)));
  const main = el('div', 'start-main');
  const title = el('div', 'start-name', s.name);
  if (isAuto(s)) title.append(el('span', 'start-badge auto', 'automatic'));
  main.append(title);
  if (s.description) main.append(el('div', 'start-desc', s.description));
  if (from.length) {
    const links = el('div', 'start-from', 'from ');
    from.forEach((f, i) => {
      if (i) links.append(', ');
      links.append(button(`${f.name} \u2197`, f.go, 'start-link'));
    });
    main.append(links);
  }
  row.append(main);

  const size = col('size', s.bytes != null ? bytesText(s.bytes) : '');
  if (size.textContent) size.title = `${bytesText(s.bytes)} reached, ${bytesText(s.own_bytes)} its own:` +
    ' what deleting it and pruning would free';
  const made = col('date', whenShort(s.created));
  made.title = [when(s.created), s.creator].filter(Boolean).join(' \u00b7 ');
  if (!alone) row.append(col('cells', s.cells?.toLocaleString('en-US')));
  row.append(size, made);
  const act = el('div', 'start-actions');
  act.append(button('Open', () => {
    const { spat_unit, feat_type } = as();
    open(root, row, 'open', s.name, { path,
      ...(spat_unit && s.spat_units.includes(spat_unit) ? { spat_unit } : {}),
      ...(feat_type && s.feat_types.includes(feat_type) ? { feat_type } : {}) });
  }));
  // The box goes in the row, under its name, so the tree's lines run past it
  const del = button('Delete', () => confirmBox(main.lastElementChild as HTMLElement,
    deleteSnapshotText(s, saves.filter(v => v.kind === 'save' && v.snapshot === s.name)), 'Delete', async () => {
      await askR('delete_snapshot', { path, name: s.name });
      done();
    }), 'start-btn danger');
  if (shown) {
    del.disabled = true;
    del.title = 'open now: open another object to delete it';
  }
  act.append(del);
  row.append(act);
  return row;
}

// What pruning removes, for the confirm box. Recent work no snapshot holds
// may be another session's, still running: say how recent.
export function pruneText(d: Disk, now = Date.now()): string {
  const p = d.prunable;
  let text = `Remove ${p.n} artifact${p.n === 1 ? '' : 's'} no object holds (${bytesText(p.bytes)})?` +
    ' It cannot be undone.';
  if (p.newest && now - new Date(p.newest).getTime() < 24 * 3600e3)
    text += ` The newest was written ${agoText(p.newest, now)}: work in another session not saved yet` +
      ' would be lost.';
  return text;
}

// The project's disk use under the tree, and the prune button
function diskBar(path: string, d: Disk, done: () => void): HTMLElement {
  const bar = el('div', 'start-disk');
  const text = el('div', 'start-sub');
  const parts = [`${bytesText(d.vault + d.snapshots)} on disk`];
  parts.push(d.prunable.n ? `${bytesText(d.prunable.bytes)} held by no object` : 'nothing to prune');
  if (d.graced.n) parts.push(`${bytesText(d.graced.bytes)} kept a day for deleted objects`);
  text.textContent = parts.join(' · ');
  bar.append(text);
  if (d.prunable.n) bar.append(button('Prune…', () => confirmBox(bar, pruneText(d), 'Prune', async () => {
    await askR('prune', { path });
    done();
  }), 'start-btn danger'));
  return bar;
}

// What deleting `saves` does, for the confirm box
export function deleteText(saves: Save[]): string {
  const n = saves.filter(s => s.kind === 'save').length;
  const m = saves.length - n;
  if (saves.length === 1) {
    const s = saves[0];
    return m ? `Discard the work ${s.mine === false && s.user ? s.user + "'s" : 'a'} viewer left here${s.updated ? ' (' + when(s.updated) + ')' : ''}? It cannot be recovered.`
      : `Delete the save ${s.name}? It cannot be recovered; its snapshot stays.`;
  }
  const parts = [n && `delete ${n} save${n > 1 ? 's' : ''}`, m && `discard ${m} work not saved`].filter(Boolean);
  const text = parts.join(' and ');
  return `${text[0].toUpperCase()}${text.slice(1)}? They cannot be recovered${n ? '; snapshots stay' : ''}.`;
}

// Asks R to delete `saves` of `path` together, once confirmed in a box under
// `anchor`. R deletes none if it refuses one (the work of a viewer still
// running). `done` lists the project again.
function remove(anchor: HTMLElement, path: string, saves: Save[], done: () => void) {
  const left = saves.every(s => s.kind === 'session');
  confirmBox(anchor, deleteText(saves), left ? 'Discard' : 'Delete', async () => {
    await askR('delete_save', { path, name: saves.map(s => s.name) });
    done();
  });
}

// `where`: say which version it is on
function saveRow(root: HTMLElement, path: string, s: Save, done: () => void,
  ticked: Set<string>, onTick: () => void, where: boolean): HTMLElement {
  const row = el('div', 'start-row line' + (s.current ? ' current' : ''));
  const left = s.kind === 'session';
  const tick = el('input', 'start-check');
  tick.type = 'checkbox';
  tick.checked = ticked.has(s.name);
  tick.title = 'select, to delete several together';
  tick.setAttribute('aria-label', `select ${left ? 'work not saved' : s.name}`);
  tick.addEventListener('change', () => {
    if (tick.checked) ticked.add(s.name); else ticked.delete(s.name);
    onTick();
  });
  const main = el('div', 'start-main');
  const title = el('div', 'start-name', left ? 'Work not saved' : s.name);
  if (left) title.append(el('span', 'start-badge auto', s.mine === false
    ? `left by ${s.user}${s.host ? ' on ' + s.host : ''}` : 'left by a viewer that ended'));
  for (const l of s.labels) title.append(el('span', 'start-badge auto', l));
  main.append(title);
  if (s.description) main.append(el('div', 'start-desc', s.description));
  row.append(tick, main);
  if (where) row.append(col('on', s.snapshot ? `on ${s.snapshot}` : 'its snapshot was deleted'));
  const made = col('date', whenShort(s.updated));
  made.title = when(s.updated);
  row.append(made);
  const act = el('div', 'start-actions');
  if (s.snapshot) act.append(button('Open', () => open(root, row, 'open_save', s.name, { path })));
  act.append(button(left ? 'Discard' : 'Delete', () => remove(row, path, [s], done), 'start-btn danger'));
  row.append(act);
  return row;
}

// The objects expanded on each tab, in the project `path` they were expanded
// in. On Objects, at first, the one worked on last (`latest`).
let expanded: { path: string; latest: string | null; keys: Record<Tab, Set<string>> } | null = null;

let showAuto = false;
let showOthers = false;

// The project page's tabs: the objects worked on, with their saves, and every
// dataset, where they are combined (adr/0048)
export type Tab = 'objects' | 'datasets';
// The tab picked while the page is open; until then, Objects
let picked: Tab | null = null;
// `work`: the project has objects worked on, or saves
export const firstTab = (pick: Tab | null, work: boolean): Tab => work ? pick ?? 'objects' : 'datasets';

// The saves of an object shown before the rest are asked for
const SAVES_SHOWN = 10;

function toggle(text: string, on: boolean, change: (on: boolean) => void): HTMLLabelElement {
  const lab = el('label', 'start-toggle');
  const cb = el('input');
  cb.type = 'checkbox';
  cb.checked = on;
  cb.addEventListener('change', () => change(cb.checked));
  lab.append(cb, ' ' + text);
  return lab;
}

// A list of saves and work left, the first SAVES_SHOWN until the rest are
// asked for, with a bar to delete ticked ones together
function saveList(root: HTMLElement, path: string, saves: Save[], done: () => void,
  label = 'Saves', where = false): HTMLElement {
  let whole = saves.length <= SAVES_SHOWN;
  const shown = () => whole ? saves : saves.slice(0, SAVES_SHOWN);
  const wrap = el('div', 'start-part');
  // Ticked for deleting together; only the rows listed count
  const ticked = new Set<string>();
  const bar = el('div', 'start-part-head');
  const tickAll = el('input', 'start-check');
  tickAll.type = 'checkbox';
  tickAll.setAttribute('aria-label', 'select all');
  const delSel = button('Delete selected', () => {
    const sel = shown().filter(s => ticked.has(s.name));
    if (sel.length) remove(bar, path, sel, done);
  }, 'start-btn danger');
  bar.append(tickAll, el('span', 'start-label', label), delSel);
  const list = el('div', 'start-list');
  const more = button('Show all', () => { whole = true; draw(); }, 'start-link');
  const updateBar = () => {
    const rows = shown();
    const n = rows.filter(s => ticked.has(s.name)).length;
    delSel.hidden = !n;
    delSel.textContent = `Delete selected (${n})`;
    tickAll.checked = n > 0 && n === rows.length;
    tickAll.indeterminate = n > 0 && n < rows.length;
  };
  const draw = () => {
    list.replaceChildren(...shown().map(s => saveRow(root, path, s, done, ticked, updateBar, where)));
    more.hidden = whole;
    updateBar();
  };
  tickAll.addEventListener('change', () => {
    for (const s of shown()) if (tickAll.checked) ticked.add(s.name); else ticked.delete(s.name);
    draw();
  });
  wrap.append(bar, list, more);
  draw();
  return wrap;
}

function say(root: HTMLElement, text: string, error = false) {
  const status = root.querySelector('.start-status') as HTMLElement;
  status.textContent = text;
  status.classList.toggle('error', error);
}

async function showProject(root: HTMLElement, body: HTMLElement, path: string, back: () => void) {
  body.replaceChildren(el('div', 'start-sub', 'reading the project…'));
  let res: ProjectSnapshots;
  try {
    res = await askR('snapshots', { path });
  } catch (e: any) {
    body.replaceChildren(el('div', 'start-status error', e.message));
    body.append(button('← Projects', back, 'start-link'));
    return;
  }
  const head = el('div', 'start-head');
  head.append(button('← Projects', () => { if (!busy) back(); }, 'start-link'));
  const where = el('div', 'start-path');
  where.append(el('b', '', basename(res.path)), el('span', 'start-sub', ' ' + res.path));
  head.append(where);

  const again = () => showProject(root, body, path, back);
  const all = res.saves ?? [];
  const objects = () => listed(res.snapshots, showAuto, res.current);
  const nOthers = all.length - listedSaves(all, false).length;
  const everything = projectObjects(res.snapshots);
  // Those of a combined object, whichever of its versions are listed
  const joint = new Set(everything.filter(o => o.combined).map(o => o.key));
  // The saves listed, by object
  const savesOf = () => savesByObject(res.snapshots, listedSaves(all, showOthers));
  const latest = workedOn(everything, everything, savesOf())[0]?.key ?? null;
  if (expanded?.path !== res.path || expanded.latest !== latest)
    expanded = { path: res.path, latest, keys: { objects: new Set(latest ? [latest] : []),
      datasets: expanded?.path === res.path ? expanded.keys.datasets : new Set() } };
  const keys = expanded.keys;

  const tabs = el('div', 'start-tabs');
  tabs.setAttribute('role', 'tablist');
  const pane = el('div', 'start-pane');
  // Objects ticked to combine, and the combined one's name
  const picks = new Picks();
  const combinedName = { value: res.combined_name ?? 'combined' };
  let busy = false;
  let tab = firstTab(picked, latest != null || all.length > 0);
  const show = (t: Tab) => { tab = picked = t; drawTab(); };

  // The thumbnails, by tag: asked for once the page is up, and again for the
  // objects never shown, whose thumbnails R then draws
  let thumbs: Record<string, string> = {};
  const thumb = (s: Snapshot, name = s.name, go: (() => void) | null = null) =>
    thumbBox(thumbOf(s, res.snapshots, thumbs), s.tag, name, go);
  const loadThumbs = async (draw = false) => {
    let got: { thumbnails: Record<string, string>; missing: boolean };
    try { got = await askR('thumbnails', { path: res.path, draw }); } catch { return; }
    if (!pane.isConnected) return;
    thumbs = got.thumbnails;
    for (const box of pane.querySelectorAll<HTMLElement>('.start-thumb')) {
      const s = res.snapshots.find(x => x.tag === box.dataset.thumb);
      if (s) setThumb(box, thumbOf(s, res.snapshots, thumbs));
    }
    if (got.missing && !draw) loadThumbs(true);
  };

  const drawTabs = (worked: number, datasets: number) => {
    const make = (t: Tab, label: string, n: number) => {
      const b = el('button', 'start-tab');
      b.type = 'button';
      b.dataset.tab = t;
      b.setAttribute('role', 'tab');
      b.classList.toggle('active', t === tab);
      b.setAttribute('aria-selected', String(t === tab));
      b.append(el('span', 'start-tab-name', label), el('span', 'start-tab-n', String(n)));
      b.addEventListener('click', () => show(t));
      return b;
    };
    // Redrawn on a click: the tab clicked keeps the focus
    const focused = tabs.contains(document.activeElement);
    tabs.replaceChildren(make('objects', 'Objects', worked), make('datasets', 'Datasets', datasets));
    if (focused) (tabs.querySelector('.active') as HTMLElement | null)?.focus();
  };

  // To an object's row, expanded, or to one of its versions there
  const reveal = (o: ProjectObject<Snapshot>, tag: string | null = null) => {
    const to = o.combined ? 'objects' : 'datasets';
    keys[to].add(o.key);
    show(to);
    const box = pane.querySelector(`.start-obj[data-key="${CSS.escape(o.key)}"]`);
    const at = tag ? box?.querySelector(`.start-row[data-tag="${CSS.escape(tag)}"]`) : box?.querySelector('.start-obj-row');
    at?.scrollIntoView?.({ block: 'center' });
    at?.classList.add('flash');
    setTimeout(() => at?.classList.remove('flash'), 1500);
  };

  // What an object's row expands to: on the left its thumbnail and what it
  // is, on the right the Lens work saved or left on it, and its versions.
  // `ticks`: a version can be ticked, to combine it.
  const overview = (o: ProjectObject<Snapshot>, objs: ProjectObject<Snapshot>[], ticks: boolean): HTMLElement[] => {
    const about = el('div', 'start-object');
    about.append(thumb(o.versions[0]), factList(objectFacts(o, tab === 'objects', when)));
    const samples = samplesOf(o, objs);
    if (samples.length) {
      const list = el('div', 'start-samples');
      list.append(el('span', 'start-as', 'Samples'), ...samples.map(({ name, from, version }) =>
        from ? button(`${name} \u2197`, () => reveal(from, version!.tag), 'start-link') : el('span', '', name)));
      about.append(list);
    }
    // Made from, but under no sample's name
    const named = new Set(samples.map(x => x.version?.tag));
    // What its versions open as; the first: as R picks
    const choose = (label: string, values: string[]) => {
      const pick = picker([...new Set(values)], label.toLowerCase());
      if (!pick) return null;
      pick.prepend(new Option('auto', '', true, true));
      const lab = el('label', 'start-as', label);
      lab.append(pick);
      about.append(lab);
      return pick;
    };
    const into = combinedFrom(o, objs);
    if (into.length) {
      const links = el('div', 'start-from', 'combined in ');
      into.forEach((c, i) => {
        if (i) links.append(', ');
        links.append(button(`${c.name} \u2197`, () => reveal(c), 'start-link'));
      });
      about.append(links);
    }
    const unit = choose('Spatial unit', o.versions.flatMap(v => v.spat_units));
    const feat = choose('Feature type', o.versions.flatMap(v => v.feat_types));
    const as = () => ({ spat_unit: unit?.value, feat_type: feat?.value });
    const tree = layoutTree(o.versions);
    // A tree with no lines (snapshots saved before parents were recorded) is
    // a list
    const lined = tree.rows.some(r => r.segs.length);
    const list = el('div', 'start-list');
    const several = o.versions.length > 1;
    o.versions.forEach((s, j) => list.append(snapshotRow(root, res.path, s, res.current,
      lined ? { row: tree.rows[j], width: tree.width } : null, all, again,
      otherParents(s, o.versions).filter(p => !named.has(p)).flatMap(p => {
        const from = objs.find(x => x.versions.some(v => v.tag === p));
        return from ? [{ name: from.versions.find(v => v.tag === p)!.name, go: () => reveal(from, p) }] : [];
      }),
      ticks && several ? tick(picks.has(s), `select version ${s.name}`, on => { picks.set(s, on); drawTab(); }) : null,
      as, !several)));
    const work = el('div', 'start-parts');
    const on = savesOf().get(o.key);
    if (on) work.append(saveList(root, res.path, on, again, 'Saves', several));
    const head = el('div', 'start-part-head');
    head.append(el('span', 'start-label', 'Versions'));
    const part = el('div', 'start-part');
    part.append(head, list);
    work.append(part);
    return [about, work];
  };

  // The object rows' columns, named
  const columns = (ticks: boolean, technology: boolean): HTMLElement => {
    const row = el('div', 'start-obj-row start-cols');
    if (ticks) row.append(col('tick'));
    row.append(col('fold'), col('pic'), el('div', 'start-main', 'Name'),
      ...(technology ? [col('tech', 'Technology')] : []), col('cells', 'Cells'),
      col('count', 'Versions'), col('count', 'Saves'), col('date', 'Last worked on'), col('go'));
    return row;
  };

  // An object's row, which opens it as it was last left, and a button that
  // expands it in place, so the rest of the page stays as it is
  const objectRow = (o: ProjectObject<Snapshot>, objs: ProjectObject<Snapshot>[], ticks: boolean): HTMLElement => {
    const now = o.versions[0];
    const n = o.versions.length;
    const on = savesOf().get(o.key) ?? [];
    const last = lastWorked(o, on);
    const unfolded = keys[tab];
    const box = el('div', 'start-obj');
    box.dataset.key = o.key;
    box.dataset.name = o.name;
    const row = el('div', 'start-obj-row' + (o.versions.some(v => v.tag === res.current) ? ' current' : ''));
    const panel = el('div', 'start-obj-panel');
    const draw = () => {
      const on = unfolded.has(o.key);
      box.classList.toggle('open', on);
      expand.textContent = on ? '\u25be' : '\u25b8';
      expand.setAttribute('aria-expanded', String(on));
      panel.hidden = !on;
      panel.replaceChildren(...(on ? overview(o, objs, ticks) : []));
    };
    const flip = () => { if (!unfolded.delete(o.key)) unfolded.add(o.key); draw(); };
    const expand = button('', flip, 'start-expand');
    expand.setAttribute('aria-label', `overview of ${o.name}`);
    const title = el('div', 'start-name', o.name);
    if (row.classList.contains('current')) title.append(el('span', 'start-badge', 'open now'));
    if (o.versions.every(isAuto)) title.append(el('span', 'start-badge auto', 'automatic'));
    if (o.combined) title.append(el('span', 'start-badge auto folded', `${o.versions.find(isCombined)!.samples!.length} samples`));
    // The version ticked, when it is not the one the row ticks
    const chosen = ticks ? o.versions.find(v => picks.has(v)) : null;
    if (chosen && chosen !== now) title.append(el('span', 'start-badge', chosen.name));
    // What Open opens: the save last made, or the newest version
    const save = latestSave(now, on);
    const what = save ? (save.kind === 'session' ? 'work not saved' : save.name) : now.name !== o.name ? now.name : '';
    if (what) title.append(el('span', 'start-latest', what));
    const main = el('div', 'start-main');
    main.append(title);
    const act = el('div', 'start-actions');
    act.append(button('Open', () => save ? open(root, row, 'open_save', save.name, { path: res.path })
      : open(root, row, 'open', now.name, { path: res.path })));
    if (ticks) row.append(tick(picks.hasObject(o.key), `select ${o.name}`, on => {
      if (on) picks.set(now, true); else picks.clearObject(o.key);
      drawTab();
    }));
    row.append(expand, thumb(now, `overview of ${o.name}`, flip), main,
      ...(tab === 'datasets' ? [col('tech', o.versions.find(v => v.dataset)?.dataset?.platform ?? '')] : []), col('cells', now.cells?.toLocaleString('en-US')),
      col('count', String(n)), col('count', on.length ? String(on.length) : ''),
      col('date', last ? whenShort(new Date(last).toISOString()) : ''), act);
    box.append(row, panel);
    draw();
    return box;
  };

  const drawTab = () => {
    const rows = shownTree(res.snapshots, s => objects().includes(s));
    const objs = projectObjects(rows);
    const by = savesOf();
    const worked = workedOn(objs, everything, by);
    const datasets = objs.filter(o => !o.combined);
    drawTabs(worked.length, datasets.length);
    const work = tab === 'objects';
    const here = work ? worked : datasets;
    // Tick boxes, once there are two objects to combine
    const ticks = !work && combinable(rows).size > 1;
    const list = el('div', 'start-list');
    if (here.length) list.append(columns(ticks, !work), ...here.map(o => objectRow(o, objs, ticks)));
    const nAuto = res.snapshots.filter(s => isAuto(s) && (work || !joint.has(objectKey(s)))).length;
    // On no object listed: its snapshot was deleted, or is automatic
    const listedKeys = new Set(objs.map(o => o.key));
    const loose = work ? [...by].flatMap(([k, l]) => listedKeys.has(k) ? [] : l) : [];
    if (!here.length && !loose.length) list.append(el('div', 'start-sub',
      work ? 'No objects worked on.' : nAuto ? 'Only automatic objects: show them below.' : 'No datasets in this project.'));
    pane.replaceChildren(...(list.childElementCount ? [list] : []));
    if (loose.length) pane.append(saveList(root, res.path, loose, again, 'Saves on no object listed', true));
    if (ticks) pane.prepend(combineBar({
      path: res.path, snaps: () => rows, taken: res.snapshots.map(s => s.name), picks,
      name: combinedName, redraw: drawTab, say: (text, error) => say(root, text, error),
      // The dialog stays, on this page, while it runs
      running: on => {
        busy = on;
        root.classList.toggle('importing', on);
        root.classList.toggle('combining', on);
      },
      done: async name => {
        picked = 'objects';
        await again();
        const s = body.querySelector(`.start-obj[data-name="${CSS.escape(name)}"] .start-obj-row`) as HTMLElement | null;
        open(root, s ?? body, 'open', name, { path: res.path });
      },
    }));
    if (res.disk) pane.append(diskBar(res.path, res.disk, again));
    if (nAuto) pane.append(toggle(`show automatic objects (${nAuto})`, showAuto,
      on => { showAuto = on; drawTab(); }));
    if (work && nOthers) pane.append(toggle(`show work left by others (${nOthers})`, showOthers,
      on => { showOthers = on; drawTab(); }));
  };
  drawTab();
  body.replaceChildren(head, tabs, pane);
  loadThumbs();
  if (res.browse) {
    const add = el('div', 'start-open');
    add.append(button('Add datasets\u2026', () => showImportBatch(root, body, res.path,
      () => showProject(root, body, path, back),
      (p, name, anchor) => open(root, anchor, 'open', name, { path: p })), 'start-btn primary'));
    body.append(add);
  }
}

async function showProjects(root: HTMLElement, body: HTMLElement, pick: (path: string) => void) {
  body.replaceChildren(el('div', 'start-sub', 'asking R…'));
  let res: Projects;
  try {
    res = await askR('projects');
  } catch (e: any) {
    body.replaceChildren(el('div', 'start-status error', e.message));
    return;
  }
  const form = el('form', 'start-open');
  const input = el('input', 'start-input');
  input.placeholder = 'project directory…';
  input.spellcheck = false;
  input.autocomplete = 'off';
  form.append(input, el('button', 'start-btn', 'Open'));
  form.addEventListener('submit', ev => {
    ev.preventDefault();
    if (input.value.trim()) pick(input.value.trim());
  });
  if (res.browse) form.append(button('Browse…', async () => {
    try {
      const { path } = await askR('browse');
      if (path) pick(path);
    } catch (e: any) {
      const status = root.querySelector('.start-status') as HTMLElement;
      status.textContent = e.message;
      status.classList.add('error');
    }
  }));

  // Opening a project: collapsed while a new one is made
  const openSec = el('details', 'start-section');
  openSec.open = true;
  openSec.append(el('summary', 'start-section-title', 'Open a project'), form);
  if (res.recent.length) {
    openSec.append(el('div', 'start-label', 'Recent'));
    const list = el('div', 'start-list');
    for (const r of res.recent) {
      const row = el('div', 'start-row recent' + (r.exists ? '' : ' missing'));
      const main = el('div', 'start-main');
      main.append(el('div', 'start-name', basename(r.path)),
        el('div', 'start-sub', r.path + (r.exists ? '' : ' (not found)')));
      row.append(main);
      if (r.exists) row.addEventListener('click', () => pick(r.path));
      list.append(row);
    }
    openSec.append(list);
  }
  openSec.append(el('div', 'start-hint', 'Or in R: viewer$set_object(g)'));
  body.replaceChildren(openSec);
  if (res.browse) {
    const start = el('div', 'start-open');
    const create = el('div', 'start-create');
    const close = () => {
      create.replaceChildren();
      start.hidden = false;
      openSec.open = true;
      say(root, '');
    };
    start.append(button('Create new project\u2026', () => {
      openSec.open = false;
      start.hidden = true;
      showCreate(root, create, close, (p, name, anchor) => open(root, anchor, 'open', name, { path: p }),
        p => pick(p));
    }, 'start-btn primary'));
    body.append(start, create);
  }
}

// Builds the start page into `host`. `project`: the project to list first
// (the manifest's, on a viewer with a project and no object); else R's
// current project, else the projects list.
export function initStart(host: HTMLElement, project: string | null = null) {
  const root = el('div', 'start');
  const body = el('div', 'start-body');
  root.append(el('div', 'start-title', 'GiottoLens'), body, el('div', 'start-status'));
  host.append(root);

  const projects = () => showProjects(root, body, path => showProject(root, body, path, projects));
  const first = async () => {
    let path = project;
    if (!path) {
      try { path = (await askR('projects') as Projects).current; } catch { path = null; }
    }
    if (path) showProject(root, body, path, projects);
    else projects();
  };
  return { root, first };
}

// The dialog over the page, one at a time. `project`: the project to list
// first, as initStart() takes it. `closable`: closed by its button, Escape
// or a click outside it; never while an import runs (adr/0036).
let overlay: HTMLElement | null = null;
let offEsc = () => {};
let overlayClosable = true;

// Whether the dialog may close: closable, and no import running
export const mayClose = (closable: boolean, importing: boolean): boolean => closable && !importing;

export function closeProjectDialog() {
  overlay?.remove();
  overlay = null;
  offEsc();
}

// The dialog closed by the person, when it may close
function closeAsked() {
  if (overlay && mayClose(overlayClosable, !!overlay.querySelector('.start.importing'))) closeProjectDialog();
}

export function openProjectDialog(project: string | null = null, closable = true) {
  if (overlay) return;
  closeRailPopup();
  overlayClosable = closable;
  overlay = el('div', 'start-overlay');
  overlay.addEventListener('mousedown', ev => { if (ev.target === overlay) closeAsked(); });
  const { root, first } = initStart(overlay, project);
  if (closable) root.prepend(button('\u00d7', closeAsked, 'start-close'));
  document.body.append(overlay);
  // Escape asks to close; refused (no closing yet), it still takes the key
  offEsc = onEscape(closeAsked, overlay);
  first();
}

// The start page on a viewer without an object: the project dialog, opened
// once R is connected, that stays open until a snapshot opens
export function showStartPage(_host: HTMLElement, project: string | null) {
  let shown = false;
  onConnect(() => { if (!shown) { shown = true; openProjectDialog(project, false); } });
}

// The tools bar's project button: the dialog, or closes it.
// `signal` closes the dialog when the bar goes.
export function initProjectButton(btn: HTMLElement, signal?: AbortSignal) {
  btn.addEventListener('click', () => { if (overlay) closeAsked(); else openProjectDialog(); });
  // Lit while the dialog is up, however it opened (this button, R, the start page)
  const light = () => btn.classList.toggle('active', !!overlay?.isConnected);
  const watch = new MutationObserver(light);
  watch.observe(document.body, { childList: true });
  light();
  signal?.addEventListener('abort', () => { watch.disconnect(); closeProjectDialog(); });
}
