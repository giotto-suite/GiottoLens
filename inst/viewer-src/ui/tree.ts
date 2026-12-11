// The start page's snapshot tree (adr/0039): each snapshot a row, newest
// first, with lines to the snapshots it was made from, as git draws its log.
// Lanes are laid out here; ui/start.ts draws them beside the rows.

export interface TreeNode { tag: string; parents: string[] }

// A line in a row's graph cell, from lane x1 to lane x2. `top` and `bottom`
// are the row's edges, `mid` its node. `color`: a lane colour's index.
export interface Seg {
  x1: number; y1: 'top' | 'mid';
  x2: number; y2: 'mid' | 'bottom';
  color: number;
}
export interface TreeRow { lane: number; color: number; segs: Seg[] }

export const LANE_COLORS = 5;

// Lanes for `nodes`, newest first. A lane waits for the snapshot it leads to;
// a node takes the first lane waiting for it (the others join it there), or
// a free one, and hands its lane to its first parent. Other parents get a
// lane of their own, or join one already waiting for them. Lanes never move
// sideways, so a line that passes a row is straight. Parents not in `nodes`
// get no line.
export function layoutTree(nodes: TreeNode[]): { rows: TreeRow[]; width: number } {
  const listed = new Set(nodes.map(n => n.tag));
  const lanes: (string | null)[] = [];
  const colors: number[] = [];
  let next = 0;
  let width = 1;
  const free = () => {
    const i = lanes.indexOf(null);
    return i < 0 ? lanes.length : i;
  };
  const rows = nodes.map(n => {
    const segs: Seg[] = [];
    const into = lanes.flatMap((t, i) => (t === n.tag ? [i] : []));
    const lane = into.length ? into[0] : free();
    const color = into.length ? colors[lane] : next++ % LANE_COLORS;
    lanes.forEach((t, i) => {
      if (t !== null) segs.push({ x1: i, y1: 'top', x2: t === n.tag ? lane : i, y2: 'mid', color: colors[i] });
    });
    for (const i of into) lanes[i] = null;
    const before = lanes.map(t => t !== null);
    const ps = n.parents.filter(p => listed.has(p));
    if (ps.length) {
      lanes[lane] = ps[0];
      colors[lane] = color;
      segs.push({ x1: lane, y1: 'mid', x2: lane, y2: 'bottom', color });
    } else {
      lanes[lane] = null;
    }
    for (const p of ps.slice(1)) {
      let j = lanes.indexOf(p);
      if (j < 0) {
        j = free();
        lanes[j] = p;
        colors[j] = next++ % LANE_COLORS;
      }
      segs.push({ x1: lane, y1: 'mid', x2: j, y2: 'bottom', color: colors[j] });
    }
    lanes.forEach((t, i) => {
      if (t !== null && before[i]) segs.push({ x1: i, y1: 'mid', x2: i, y2: 'bottom', color: colors[i] });
    });
    width = Math.max(width, lanes.length, lane + 1);
    while (lanes.length && lanes[lanes.length - 1] === null) lanes.pop();
    return { lane, color, segs };
  });
  return { rows, width };
}

// The tree of the snapshots `shown` lets through: a hidden snapshot's line
// goes on to the shown ones it was made from, as R does through deleted ones
// (.live_parents()).
export function shownTree<T extends TreeNode>(all: T[], shown: (s: T) => boolean): T[] {
  const by = new Map(all.map(s => [s.tag, s]));
  const through = (s: T): string[] => {
    const out: string[] = [];
    const seen = new Set([s.tag]);
    const walk = (t: T) => {
      for (const p of t.parents) {
        if (seen.has(p)) continue;
        seen.add(p);
        const q = by.get(p);
        if (!q) continue;
        if (shown(q)) out.push(p); else walk(q);
      }
    };
    walk(s);
    return out;
  };
  return all.filter(shown).map(s => ({ ...s, parents: through(s) }));
}

// A lineage: the snapshots of one object (adr/0039), which share its uid.
// `key`: the uid, '' for snapshots saved before it was recorded; `name`: its
// first snapshot's; `last`: when it last changed. Rows newest first.
export interface Lineage<T> { key: string; name: string; last: string | null; rows: T[] }

interface LineageNode extends TreeNode { name: string; created: string | null; object?: string | null }

// `snaps` (newest first) by lineage, the one changed last first, and those
// with no uid last. Each keeps its rows' order.
export function lineages<T extends LineageNode>(snaps: T[]): Lineage<T>[] {
  const by = new Map<string, T[]>();
  for (const s of snaps) {
    const k = s.object ?? '';
    if (!by.has(k)) by.set(k, []);
    by.get(k)!.push(s);
  }
  const out = [...by].map(([key, rows]) => ({
    key, rows, name: rows[rows.length - 1].name, last: rows[0].created,
  }));
  return out.sort((a, b) => (a.key === '' ? 1 : 0) - (b.key === '' ? 1 : 0) ||
    (b.last ?? '').localeCompare(a.last ?? ''));
}

// The parents of `s` outside its lineage (a join's other objects): drawn as
// links to their rows, not lines across other lineages
export function otherParents<T extends TreeNode>(s: T, rows: T[]): string[] {
  const own = new Set(rows.map(r => r.tag));
  return s.parents.filter(p => !own.has(p));
}

export function bytesText(n: number | null | undefined): string {
  if (n == null || !isFinite(n)) return '';
  const units = ['B', 'KB', 'MB', 'GB', 'TB'];
  let i = 0;
  let v = n;
  while (v >= 1000 && i < units.length - 1) { v /= 1000; i++; }
  return `${i === 0 ? v : v < 10 ? v.toFixed(1) : Math.round(v)} ${units[i]}`;
}

// How long ago `iso` was, in words, from `now` (ms)
export function agoText(iso: string, now = Date.now()): string {
  const s = Math.max(0, (now - new Date(iso).getTime()) / 1000);
  if (s < 90) return 'just now';
  if (s < 5400) return `${Math.round(s / 60)} minutes ago`;
  if (s < 129600) return `${Math.round(s / 3600)} hours ago`;
  return `${Math.round(s / 86400)} days ago`;
}
