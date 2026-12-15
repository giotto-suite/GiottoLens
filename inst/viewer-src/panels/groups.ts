// A grouping's editor: input groups, each with its first genes, put into
// named outputs. Used by a groups node in the
// workflow editor and by a step's own grouping (Cell types' "cell types",
// sent to R as "<step>$<parameter>"). Every change goes to R as
// `workflow_groups`; R sends the grouping back.
import { createIcons, icons } from 'lucide';
// @ts-ignore: plain JS module
import { isConnected } from '../core/comms.js';
import { editName } from '../ui/rename.ts';
import { toR } from './workflow.ts';

// `name`: a groups node's, or "<step>$<parameter>" (`step` set)
export interface Grouping {
  name: string; step?: string;
  from?: { step: string; result: string } | null;
  groups?: { group: string; feats: string[] }[];
  outputs?: { name: string; members: string[] }[];
  overlap?: boolean; unassigned?: 'na' | 'keep' | 'other'; dups?: string[];
}

const el = (tag: string, className = '', text = '') =>
  Object.assign(document.createElement(tag), { className, textContent: text });
const icon = (name: string) => { const i = el('i'); i.setAttribute('data-lucide', name); return i; };

// Which step grouping is open, in its popover (a node's opens in place and
// is kept with the editor's layout)
export const groupingsOpen = new Set<string>();

// A grouping closed: how many inputs go to how many outputs, and what is
// wrong (an input in several outputs where that is not allowed)
export function groupsSummary(n: Grouping): HTMLElement {
  const ins = n.groups ?? [];
  const outs = n.outputs ?? [];
  const placed = new Set(outs.flatMap(o => o.members));
  const none = ins.filter(g => !placed.has(g.group)).length;
  const what = { na: 'NA', keep: 'their own names', other: 'other' }[n.unassigned ?? 'na'];
  const line = el('div', 'wf-gsum', !ins.length
    ? (n.step ? 'its groups show once the step making its column has run'
      : n.from ? 'its input groups show once that step has run' : 'drag a result with groups onto its left port')
    : `${ins.length} group${ins.length === 1 ? '' : 's'} → ${outs.length} output${outs.length === 1 ? '' : 's'}` +
      (none ? ` · ${none} unassigned (${what})` : ''));
  if (n.dups?.length) {
    const warn = el('div', 'wf-gwarn', `${n.dups.join(', ')} in more than one output`);
    warn.title = 'a step writing one value per cell takes one output per group: turn overlap off or move them';
    const box = el('div', 'wf-gsumbox');
    box.append(line, warn);
    return box;
  }
  return line;
}

// What is dragged inside a groups node: input groups, from an output or from
// the inputs
let gDrag: { node: string; groups: string[]; from: string | null } | null = null;
const gSelected = new Map<string, Set<string>>();   // by node: the inputs picked
export const gSend = (name: string, op: string, more: Record<string, unknown> = {}) =>
  toR('workflow_groups', { name, op, ...more });
function nextOutput(n: Grouping): string {
  const taken = new Set((n.outputs ?? []).map(o => o.name));
  let i = taken.size + 1;
  while (taken.has(`group_${i}`)) i++;
  return `group_${i}`;
}

// A grouping opened: its inputs on the left (each with its first genes),
// dragged one or picked several at a time onto its named outputs on the
// right, or onto "new output"; a chip's × takes it out again. `redraw` after
// a pick.
export function groupsBody(n: Grouping, redraw: () => void): HTMLElement {
  const body = el('div', 'wf-gbody');
  const live = isConnected();
  const tools = el('div', 'wf-gtools');
  const all = el('button', 'an-btn', 'assign all') as HTMLButtonElement;
  all.title = 'each input group into an output of its own, named as it is, in place of the outputs';
  all.disabled = !live || !(n.groups ?? []).length;
  all.addEventListener('click', e => { e.stopPropagation(); gSend(n.name, 'assign_all'); });
  const clear = el('button', 'an-btn', 'clear') as HTMLButtonElement;
  clear.title = 'remove every output';
  clear.disabled = !live || !(n.outputs ?? []).length;
  clear.addEventListener('click', e => { e.stopPropagation(); gSend(n.name, 'remove_output'); });
  const ov = el('label', 'wf-gopt');
  const cb = el('input') as HTMLInputElement;
  cb.type = 'checkbox';
  cb.checked = !!n.overlap;
  cb.disabled = !live;
  cb.addEventListener('change', () => gSend(n.name, 'overlap', { on: cb.checked }));
  ov.title = 'let an input group go to several outputs (for steps comparing sets of groups); ' +
    'turned off, each keeps its first';
  ov.append(cb, document.createTextNode('overlap'));
  const un = el('label', 'wf-gopt');
  const sel = el('select', 'an-sel') as HTMLSelectElement;
  for (const [v, t] of [['na', 'NA'], ['keep', 'own name'], ['other', 'other']]) {
    const o = el('option', '', t) as HTMLOptionElement;
    o.value = v;
    sel.append(o);
  }
  sel.value = n.unassigned ?? 'na';
  sel.disabled = !live;
  sel.addEventListener('change', () => gSend(n.name, 'unassigned', { how: sel.value }));
  un.title = 'what an input group in no output becomes';
  un.append(document.createTextNode('unassigned'), sel);
  tools.append(all, clear, ov, un);

  const picked = gSelected.get(n.name) ?? new Set<string>();
  gSelected.set(n.name, picked);
  const outsOf = (g: string) => (n.outputs ?? []).filter(o => o.members.includes(g)).map(o => o.name);
  const dups = new Set(n.dups ?? []);
  const startDrag = (e: DragEvent, groups: string[], from: string | null) => {
    e.stopPropagation();
    gDrag = { node: n.name, groups, from };
    e.dataTransfer?.setData('text/plain', groups.join(','));
    if (e.dataTransfer) e.dataTransfer.effectAllowed = 'move';
  };
  const target = (zone: HTMLElement, drop: (d: NonNullable<typeof gDrag>) => void) => {
    zone.addEventListener('dragover', e => {
      if (gDrag?.node !== n.name) return;
      e.preventDefault();
      e.stopPropagation();
      zone.classList.add('wf-gover');
    });
    zone.addEventListener('dragleave', () => zone.classList.remove('wf-gover'));
    zone.addEventListener('drop', e => {
      zone.classList.remove('wf-gover');
      if (gDrag?.node !== n.name) return;
      e.preventDefault();
      e.stopPropagation();
      const d = gDrag;
      gDrag = null;
      picked.clear();
      drop(d);
    });
  };

  const ins = el('div', 'wf-gins');
  ins.append(el('div', 'wf-ghd', 'inputs'));
  let last: string | null = null;
  const order = (n.groups ?? []).map(g => g.group);
  for (const g of n.groups ?? []) {
    const o = outsOf(g.group);
    const row = el('div', 'wf-gin' + (o.length ? ' wf-gin-placed' : '') + (dups.has(g.group) ? ' wf-gin-dup' : '') +
      (picked.has(g.group) ? ' wf-picked' : ''));
    row.dataset.group = g.group;
    row.draggable = live;
    row.title = (o.length ? `in ${o.join(', ')}` : 'in no output') +
      '; click to pick (Shift: a run), drag onto an output';
    row.append(el('span', 'wf-ggroup', g.group), el('span', 'wf-lfeats', g.feats.join(' ')));
    row.addEventListener('pointerdown', e => e.stopPropagation());
    row.addEventListener('click', e => {
      e.stopPropagation();
      if (e.shiftKey && last) {
        const [a, b] = [order.indexOf(last), order.indexOf(g.group)].sort((x, y) => x - y);
        for (const k of order.slice(a, b + 1)) picked.add(k);
      } else if (picked.has(g.group)) picked.delete(g.group);
      else picked.add(g.group);
      last = g.group;
      redraw();
    });
    row.addEventListener('dragstart', e =>
      startDrag(e, picked.has(g.group) ? order.filter(k => picked.has(k)) : [g.group], null));
    ins.append(row);
  }
  // Dropped back on the inputs: in no output
  target(ins, d => gSend(n.name, d.from ? 'take_out' : 'assign', d.from
    ? { groups: d.groups, output: d.from } : { groups: d.groups, output: null }));

  const outs = el('div', 'wf-gouts');
  outs.append(el('div', 'wf-ghd', 'outputs'));
  for (const o of n.outputs ?? []) {
    const box = el('div', 'wf-gout');
    box.dataset.output = o.name;
    const head = el('div', 'wf-gout-hd');
    const nm = el('span', 'wf-gout-name', o.name);
    nm.title = 'double-click to rename';
    nm.addEventListener('dblclick', e => {
      e.stopPropagation();
      editName(nm, o.name, v => !v.trim() ? 'a name is needed'
        : v !== o.name && (n.outputs ?? []).some(x => x.name === v) ? 'taken' : null,
        to => gSend(n.name, 'rename_output', { output: o.name, to }), () => {});
    });
    const x = el('button', 'an-btn wf-remove') as HTMLButtonElement;
    x.title = 'remove this output; its groups go unassigned';
    x.append(icon('x'));
    x.disabled = !live;
    x.addEventListener('click', e => { e.stopPropagation(); gSend(n.name, 'remove_output', { output: o.name }); });
    head.append(nm, el('span', 'wf-lfeats', String(o.members.length)), x);
    const chips = el('div', 'wf-gchips');
    for (const m of o.members) {
      const chip = el('span', 'wf-gchip' + (dups.has(m) ? ' wf-gin-dup' : ''));
      chip.draggable = live;
      chip.dataset.group = m;
      chip.append(document.createTextNode(m));
      const cx = el('button', 'wf-gchip-x', '×') as HTMLButtonElement;
      cx.title = `take ${m} out of ${o.name}`;
      cx.addEventListener('click', e => {
        e.stopPropagation();
        gSend(n.name, 'take_out', { groups: [m], output: o.name });
      });
      chip.append(cx);
      chip.addEventListener('pointerdown', e => e.stopPropagation());
      chip.addEventListener('dragstart', e => startDrag(e, [m], o.name));
      chips.append(chip);
    }
    if (!o.members.length) chips.append(el('span', 'wf-gempty', 'drop groups here'));
    box.append(head, chips);
    // From another output it moves unless overlap keeps it there too
    target(box, d => {
      if (d.from === o.name) return;
      gSend(n.name, 'assign', { groups: d.groups, output: o.name });
      if (d.from && n.overlap) gSend(n.name, 'take_out', { groups: d.groups, output: d.from });
    });
    outs.append(box);
  }
  const fresh = el('div', 'wf-gout wf-gnew', '+ new output');
  fresh.title = 'drop groups here for a new output, or click for an empty one';
  fresh.addEventListener('click', e => { e.stopPropagation(); if (live) gSend(n.name, 'add_output', { output: nextOutput(n) }); });
  target(fresh, d => {
    gSend(n.name, 'assign', { groups: d.groups, output: nextOutput(n) });
    if (d.from && n.overlap) gSend(n.name, 'take_out', { groups: d.groups, output: d.from });
  });
  outs.append(fresh);
  const cols = el('div', 'wf-gcols');
  cols.append(ins, outs);
  body.append(tools, cols);
  return body;
}

// A step's grouping opened: a popover by its row's control, solid over the
// workflow, rebuilt as R sends the grouping back (not while a name is typed
// in it). `close` when its × closes it. A press elsewhere or Escape only
// hides it: that press may be starting a drag a redraw would drop.
let pop: HTMLElement | null = null;
let popFor: string | null = null;
function dismiss(): void {
  if (popFor) groupingsOpen.delete(popFor);
  for (const b of document.querySelectorAll('.wf-gopen.wf-open')) b.classList.remove('wf-open');
  hideGroupingPopover();
}
export function showGroupingPopover(g: Grouping, title: string, redraw: () => void, close: () => void): void {
  if (!pop) {
    pop = el('div', 'wf-gpop');
    pop.addEventListener('pointerdown', e => e.stopPropagation());
    document.addEventListener('pointerdown', e => {
      const t = e.target as HTMLElement;
      if (!pop?.isConnected || pop.contains(t) || t.closest?.(`.wf-gopen`)) return;
      dismiss();
    }, true);
    document.addEventListener('keydown', e => { if (e.key === 'Escape' && pop?.isConnected) dismiss(); });
  }
  const typing = pop.contains(document.activeElement) && document.activeElement?.matches('input:not([type=checkbox])');
  if (!(typing && popFor === g.name)) {
    const head = el('div', 'wf-gpop-hd');
    const x = el('button', 'an-btn wf-remove') as HTMLButtonElement;
    x.title = 'close';
    x.append(icon('x'));
    x.addEventListener('click', e => { e.stopPropagation(); close(); });
    head.append(el('span', 'wf-gpop-title', title), x);
    pop.replaceChildren(head, groupsSummary(g), groupsBody(g, redraw));
    createIcons({ icons, root: pop });
  }
  popFor = g.name;
  if (!pop.isConnected) document.body.append(pop);
  // Beside its control once the step is drawn; gone with it
  requestAnimationFrame(() => {
    const anchor = [...document.querySelectorAll<HTMLElement>('.wf-gopen')]
      .find(a => a.dataset.grouping === g.name && a.getClientRects().length);
    if (!pop || popFor !== g.name) return;
    if (!anchor) { hideGroupingPopover(); return; }
    const r = anchor.getBoundingClientRect();
    const w = pop.offsetWidth;
    const h = pop.offsetHeight;
    const left = r.right + 8 + w <= innerWidth ? r.right + 8 : Math.max(8, r.left - 8 - w);
    const top = Math.max(8, Math.min(r.top - 40, innerHeight - h - 8));
    Object.assign(pop.style, { left: `${left}px`, top: `${top}px` });
  });
}
export function hideGroupingPopover(): void {
  pop?.remove();
  popFor = null;
}
export const groupingPopoverFor = () => (pop?.isConnected ? popFor : null);
