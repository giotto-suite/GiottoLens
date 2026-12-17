// The start page (adr/0019): open a GiottoDisk project, from the recent ones,
// a path or a folder dialog, and open one of its snapshots (the Objects tab,
// drawn as a tree, where they are also deleted and pruned: adr/0039),
// saves (adr/0026) or work viewers left (Recovered); or create a new project
// from a dataset (adr/0036, ui/create.ts), or add a dataset to a project
// (adr/0035, adr/0038, ui/import.ts). R does all of it (askR()); the page only
// lists and asks. A dialog: opened from the toolbar's project button, and on
// its own when no object is loaded, when it cannot be closed.
import { askR, onConnect } from '../core/comms.js';
import { showImport } from './import.ts';
import { showCreate } from './create.ts';
import { closeRailPopup } from './rail-popup.ts';
import { layoutTree, lineages, otherParents, shownTree, bytesText, agoText, type Lineage,
  type TreeRow } from './tree.ts';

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
const NODE_Y = 16;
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

// `from`: parents in other lineages (a join's other objects), as links to
// their rows
function snapshotRow(root: HTMLElement, path: string, s: Snapshot, current: string | null,
  graph: { row: TreeRow; width: number } | null, saves: Save[], done: () => void,
  from: { name: string; go: () => void }[] = []): HTMLElement {
  const shown = s.tag === current;
  const row = el('div', 'start-row' + (shown ? ' current' : '') + (graph ? ' tree' : ''));
  row.dataset.tag = s.tag;
  if (graph) row.append(graphCell(graph.row, graph.width, shown, isAuto(s)));
  const main = el('div', 'start-main');
  const title = el('div', 'start-name', s.name);
  if (shown) title.append(el('span', 'start-badge', 'shown'));
  if (isAuto(s)) title.append(el('span', 'start-badge auto', 'automatic'));
  main.append(title);
  const size = s.bytes != null ? bytesText(s.bytes) : '';
  const meta = [when(s.created), s.creator, size].filter(Boolean).join(' · ');
  if (meta) {
    const sub = el('div', 'start-sub', meta);
    if (size) sub.title = `${bytesText(s.bytes)} reached, ${bytesText(s.own_bytes)} its own:` +
      ' what deleting it and pruning would free';
    main.append(sub);
  }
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

  const unit = picker(s.spat_units, 'spatial unit');
  const feat = picker(s.feat_types, 'feature type');
  const act = el('div', 'start-actions');
  if (unit) act.append(unit);
  if (feat) act.append(feat);
  act.append(button('Open', () => open(root, row, 'open', s.name, {
    path, ...(unit ? { spat_unit: unit.value } : {}), ...(feat ? { feat_type: feat.value } : {}),
  })));
  // The box goes in the row, under its name, so the tree's lines run past it
  const del = button('Delete', () => confirmBox(main.lastElementChild as HTMLElement,
    deleteSnapshotText(s, saves.filter(v => v.kind === 'save' && v.snapshot === s.name)), 'Delete', async () => {
      await askR('delete_snapshot', { path, name: s.name });
      done();
    }), 'start-btn danger');
  if (shown) {
    del.disabled = true;
    del.title = 'shown now: open another object to delete it';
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

function saveRow(root: HTMLElement, path: string, s: Save, done: () => void,
  ticked: Set<string>, onTick: () => void): HTMLElement {
  const row = el('div', 'start-row' + (s.current ? ' current' : ''));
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
  if (s.current) title.append(el('span', 'start-badge', 'shown'));
  if (left) title.append(el('span', 'start-badge auto', s.mine === false
    ? `left by ${s.user}${s.host ? ' on ' + s.host : ''}` : 'left by a viewer that ended'));
  for (const l of s.labels) title.append(el('span', 'start-badge auto', l));
  main.append(title);
  const on = s.snapshot ? `on ${s.snapshot}` : 'its snapshot was deleted';
  main.append(el('div', 'start-sub', [when(s.updated), on].filter(Boolean).join(' · ')));
  if (s.description) main.append(el('div', 'start-desc', s.description));
  row.append(tick, main);
  const act = el('div', 'start-actions');
  if (s.snapshot) act.append(button('Open', () => open(root, row, 'open_save', s.name, { path })));
  act.append(button(left ? 'Discard' : 'Delete', () => remove(row, path, [s], done), 'start-btn danger'));
  row.append(act);
  return row;
}

// A lineage's header, when the project has more than one: its name, size and
// last change; a click folds it
function lineageHead(g: Lineage<Snapshot>, folded: boolean, current: string | null,
  toggle: () => void): HTMLElement {
  const head = el('button', 'start-lineage' + (folded ? ' folded' : ''));
  head.type = 'button';
  head.setAttribute('aria-expanded', String(!folded));
  head.append(el('span', 'start-caret', folded ? '\u25b8' : '\u25be'),
    el('span', 'start-name', g.key ? g.name : 'Objects saved without a lineage'));
  if (g.rows.some(r => r.tag === current)) head.append(el('span', 'start-badge', 'shown'));
  const n = g.rows.length;
  head.append(el('span', 'start-sub', ` ${n} object${n === 1 ? '' : 's'}` +
    (g.last ? ` \u00b7 changed ${when(g.last)}` : '')));
  head.addEventListener('click', toggle);
  return head;
}

// The lineages folded on the Objects tab, for the project `path` they were
// folded in. With more than LINEAGES_OPEN, a project opens with all but the
// lineage changed last and the one shown folded.
const LINEAGES_OPEN = 3;
let folded: { path: string; keys: Set<string> } | null = null;
export function firstFolded(groups: Lineage<Snapshot>[], current: string | null): Set<string> {
  if (groups.length <= LINEAGES_OPEN) return new Set();
  return new Set(groups.slice(1).filter(g => !g.rows.some(r => r.tag === current)).map(g => g.key));
}

let showAuto = false;
let showOthers = false;

// The project page's three tabs: the object's snapshots, the saves of Lens
// work, and work viewers that ended left (adr/0026)
export type Tab = 'objects' | 'saves' | 'recovered';
const TABS: [Tab, string][] = [['objects', 'Objects'], ['saves', 'Saves'], ['recovered', 'Recovered']];
// The tab picked while the page is open; until then, Saves when there are any
let picked: Tab | null = null;
export const firstTab = (saves: Save[], pick: Tab | null): Tab =>
  pick ?? (saves.some(s => s.kind === 'save') ? 'saves' : 'objects');

function toggle(text: string, on: boolean, change: (on: boolean) => void): HTMLLabelElement {
  const lab = el('label', 'start-toggle');
  const cb = el('input');
  cb.type = 'checkbox';
  cb.checked = on;
  cb.addEventListener('change', () => change(cb.checked));
  lab.append(cb, ' ' + text);
  return lab;
}

// A list of saves (or work left) with a bar to delete ticked ones together.
// `shown()`: the rows listed now; `empty`: the note when there are none.
function saveList(root: HTMLElement, path: string, shown: () => Save[], verb: string,
  empty: string, done: () => void): { el: HTMLElement; draw: () => void } {
  const wrap = el('div', 'start-pane');
  // Ticked for deleting together; only the rows listed count
  const ticked = new Set<string>();
  const bar = el('div', 'start-bulk');
  const tickAll = el('input', 'start-check');
  tickAll.type = 'checkbox';
  tickAll.setAttribute('aria-label', 'select all');
  const delSel = button(`${verb} selected`, () => {
    const sel = shown().filter(s => ticked.has(s.name));
    if (sel.length) remove(bar, path, sel, done);
  }, 'start-btn danger');
  const tickAllLab = el('label', 'start-toggle');
  tickAllLab.append(tickAll, ' select all');
  bar.append(tickAllLab, delSel);
  const list = el('div', 'start-list');
  const updateBar = () => {
    const rows = shown();
    const n = rows.filter(s => ticked.has(s.name)).length;
    delSel.disabled = !n;
    delSel.textContent = n ? `${verb} selected (${n})` : `${verb} selected`;
    tickAll.checked = n > 0 && n === rows.length;
    tickAll.indeterminate = n > 0 && n < rows.length;
  };
  const draw = () => {
    const rows = shown();
    list.replaceChildren(...rows.map(s => saveRow(root, path, s, done, ticked, updateBar)));
    if (!rows.length) list.append(el('div', 'start-sub', empty));
    bar.style.display = rows.length > 1 ? '' : 'none';
    updateBar();
  };
  tickAll.addEventListener('change', () => {
    for (const s of shown()) if (tickAll.checked) ticked.add(s.name); else ticked.delete(s.name);
    draw();
  });
  wrap.append(bar, list);
  return { el: wrap, draw };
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
  head.append(button('← Projects', back, 'start-link'));
  const where = el('div', 'start-path');
  where.append(el('b', '', basename(res.path)), el('span', 'start-sub', ' ' + res.path));
  head.append(where);

  const again = () => showProject(root, body, path, back);
  const all = res.saves ?? [];
  const saves = all.filter(s => s.kind === 'save');
  const left = all.filter(s => s.kind === 'session');
  const objects = () => listed(res.snapshots, showAuto, res.current);
  const recovered = () => listedSaves(left, showOthers);
  const nAuto = res.snapshots.filter(isAuto).length;
  const nOthers = left.length - listedSaves(left, false).length;

  const tabs = el('div', 'start-tabs');
  tabs.setAttribute('role', 'tablist');
  const pane = el('div', 'start-pane');
  const count = (t: Tab) => t === 'objects' ? objects().length : t === 'saves' ? saves.length : recovered().length;
  let tab = firstTab(all, picked);

  const drawTab = () => {
    for (const b of tabs.children as HTMLCollectionOf<HTMLElement>) {
      const t = b.dataset.tab as Tab;
      b.classList.toggle('active', t === tab);
      b.setAttribute('aria-selected', String(t === tab));
      (b.querySelector('.start-tab-n') as HTMLElement).textContent = String(count(t));
    }
    if (tab === 'objects') {
      const list = el('div', 'start-list');
      const rows = shownTree(res.snapshots, s => objects().includes(s));
      // A tree per lineage, so a line never runs past another object's rows;
      // the graph cells as wide as the widest, so names line up
      const groups = lineages(rows);
      const trees = groups.map(g => layoutTree(g.rows));
      const width = Math.max(1, ...trees.map(t => t.width));
      // A tree with no lines (snapshots saved before parents were recorded)
      // is a list
      const lined = trees.some(t => t.rows.some(r => r.segs.length));
      const headed = groups.length > 1;
      if (folded?.path !== res.path) folded = { path: res.path, keys: firstFolded(groups, res.current) };
      const keys = folded.keys;
      const names = new Map(rows.map(s => [s.tag, s.name]));
      const lineageOf = new Map(groups.flatMap(g => g.rows.map(r => [r.tag, g.key] as const)));
      // To a row in another lineage: unfolds it, then shows the row
      const jump = (tag: string) => {
        keys.delete(lineageOf.get(tag) ?? '');
        drawTab();
        const r = pane.querySelector(`.start-row[data-tag="${CSS.escape(tag)}"]`);
        r?.scrollIntoView?.({ block: 'center' });
        r?.classList.add('flash');
        setTimeout(() => r?.classList.remove('flash'), 1500);
      };
      groups.forEach((g, i) => {
        if (headed) list.append(lineageHead(g, keys.has(g.key), res.current, () => {
          if (!keys.delete(g.key)) keys.add(g.key);
          drawTab();
        }));
        if (headed && keys.has(g.key)) return;
        g.rows.forEach((s, j) => list.append(snapshotRow(root, res.path, s, res.current,
          lined ? { row: trees[i].rows[j], width } : null, all, again,
          otherParents(s, g.rows).filter(p => names.has(p))
            .map(p => ({ name: names.get(p)!, go: () => jump(p) })))));
      });
      if (!rows.length) list.append(el('div', 'start-sub', res.snapshots.length
        ? 'Only automatic objects: show them below.' : 'No objects in this project.'));
      pane.replaceChildren(list);
      if (res.disk) pane.append(diskBar(res.path, res.disk, again));
      if (nAuto) pane.append(toggle(`show automatic objects (${nAuto})`, showAuto,
        on => { showAuto = on; drawTab(); }));
    } else if (tab === 'saves') {
      const l = saveList(root, res.path, () => saves, 'Delete',
        'No saves yet: save from the tools bar, or viewer$save(name) in R.', again);
      l.draw();
      pane.replaceChildren(l.el);
    } else {
      const l = saveList(root, res.path, recovered, 'Discard', nOthers
        ? 'Only work left by others: show it below.' : 'Nothing to recover: no viewer left work not saved.', again);
      l.draw();
      pane.replaceChildren(l.el);
      if (nOthers) pane.append(toggle(`show work left by others (${nOthers})`, showOthers,
        on => { showOthers = on; drawTab(); }));
    }
  };
  for (const [t, label] of TABS) {
    const b = el('button', 'start-tab');
    b.type = 'button';
    b.dataset.tab = t;
    b.setAttribute('role', 'tab');
    b.append(label, el('span', 'start-tab-n'));
    b.addEventListener('click', () => { tab = picked = t; drawTab(); });
    tabs.append(b);
  }
  drawTab();
  body.replaceChildren(head, tabs, pane);
  if (res.browse) {
    const add = el('div', 'start-open');
    add.append(button('Add dataset\u2026', () => showImport(root, body, res.path,
      () => showProject(root, body, path, back),
      (p, name) => open(root, (body.lastElementChild as HTMLElement | null) ?? body, 'open', name,
        { path: p })), 'start-btn primary'));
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
      showCreate(root, create, close, (p, name, anchor) => open(root, anchor, 'open', name, { path: p }));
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
let overlayKeys: AbortController | null = null;
let overlayClosable = true;

// Whether the dialog may close: closable, and no import running
export const mayClose = (closable: boolean, importing: boolean): boolean => closable && !importing;

export function closeProjectDialog() {
  overlay?.remove();
  overlay = null;
  overlayKeys?.abort();
  overlayKeys = null;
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
  overlayKeys = new AbortController();
  window.addEventListener('keydown', ev => { if (ev.key === 'Escape') closeAsked(); },
    { signal: overlayKeys.signal });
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
