import { describe, it, expect } from 'vitest';
import { agoText, bytesText, layoutTree, lineages, otherParents, shownTree, type TreeNode } from '../../ui/tree.ts';

const n = (tag: string, ...parents: string[]): TreeNode => ({ tag, parents });
// Each row as "lane: segments", a segment "x1y1-x2y2" with t/m/b for top, mid, bottom
const draw = (nodes: TreeNode[]) => layoutTree(nodes).rows.map(r =>
  `${r.lane}: ` + r.segs.map(s => `${s.x1}${s.y1[0]}-${s.x2}${s.y2[0]}`).sort().join(' '));

describe('snapshot tree layout', () => {
  it('keeps a line of saves in one lane', () => {
    const t = layoutTree([n('c', 'b'), n('b', 'a'), n('a')]);
    expect(t.width).toBe(1);
    expect(draw([n('c', 'b'), n('b', 'a'), n('a')])).toEqual(['0: 0m-0b', '0: 0m-0b 0t-0m', '0: 0t-0m']);
  });

  it('branches: two snapshots made from one meet at it', () => {
    // b and c both made from a, newest first: c, b, a
    expect(draw([n('c', 'a'), n('b', 'a'), n('a')])).toEqual([
      '0: 0m-0b',
      '1: 0m-0b 0t-0m 1m-1b',
      '0: 0t-0m 1t-0m',
    ]);
    expect(layoutTree([n('c', 'a'), n('b', 'a'), n('a')]).width).toBe(2);
  });

  it('merges: a snapshot of combined objects draws a line to each', () => {
    expect(draw([n('m', 'a', 'b'), n('b'), n('a')])).toEqual([
      '0: 0m-0b 0m-1b',
      '1: 0m-0b 0t-0m 1t-1m',
      '0: 0t-0m',
    ]);
  });

  it('a merge parent already waited for joins that lane', () => {
    // m made from x and y; y also made from x: x waits in two lanes, which meet at it
    const rows = draw([n('m', 'y', 'x'), n('y', 'x'), n('x')]);
    expect(rows[0]).toBe('0: 0m-0b 0m-1b');
    expect(rows[2]).toBe('0: 0t-0m 1t-0m');
  });

  it('reuses a lane once its line ends, and ignores parents not listed', () => {
    const t = layoutTree([n('b', 'gone'), n('a'), n('z')]);
    expect(t.rows.map(r => r.lane)).toEqual([0, 0, 0]);
    expect(t.rows.every(r => r.segs.length === 0)).toBe(true);
  });

  it('colours a lane the same along its line, a new branch another colour', () => {
    const t = layoutTree([n('c', 'a'), n('b', 'a'), n('a')]);
    expect(t.rows[2].color).toBe(t.rows[0].color);
    expect(t.rows[1].color).not.toBe(t.rows[0].color);
  });
});

describe('hidden snapshots in the tree', () => {
  it('draws the line on through hidden snapshots to shown ones', () => {
    const all = [n('d', 'auto2'), n('auto2', 'auto1'), n('auto1', 'b'), n('b', 'a'), n('a')];
    const shown = shownTree(all, s => !s.tag.startsWith('auto'));
    expect(shown.map(s => `${s.tag}<${s.parents.join(',')}`)).toEqual(['d<b', 'b<a', 'a<']);
  });

  it('keeps both sides of a merge through a hidden one, once each', () => {
    const all = [n('m', 'h1', 'h2'), n('h1', 'a'), n('h2', 'a', 'b'), n('b'), n('a')];
    const shown = shownTree(all, s => !s.tag.startsWith('h'));
    expect(shown[0].parents).toEqual(['a', 'b']);
  });
});

describe('tree text', () => {
  it('writes sizes in decimal units', () => {
    expect(bytesText(0)).toBe('0 B');
    expect(bytesText(999)).toBe('999 B');
    expect(bytesText(1500)).toBe('1.5 KB');
    expect(bytesText(28296280214)).toBe('28 GB');
    expect(bytesText(null)).toBe('');
  });

  it('says how long ago', () => {
    const now = Date.parse('2026-12-11T12:00:00Z');
    expect(agoText('2026-12-11T11:59:30Z', now)).toBe('just now');
    expect(agoText('2026-12-11T11:00:00Z', now)).toBe('60 minutes ago');
    expect(agoText('2026-12-11T06:00:00Z', now)).toBe('6 hours ago');
    expect(agoText('2026-12-08T12:00:00Z', now)).toBe('3 days ago');
  });
});

describe('lineages', () => {
  const s = (tag: string, object: string | null, created: string, ...parents: string[]) =>
    ({ tag, name: tag, object, created, parents });
  // newest first, as R sends them
  const snaps = [
    s('niches', 'J', '2026-12-11T16:00:00Z', 'joined'),
    s('joined', 'J', '2026-12-11T15:00:00Z', 'annotated', 'b_qc'),
    s('b_qc', 'B', '2026-12-11T14:00:00Z', 'b'),
    s('annotated', 'A', '2026-12-11T13:00:00Z', 'a'),
    s('legacy', null, '2026-12-11T12:30:00Z'),
    s('b', 'B', '2026-12-11T12:00:00Z'),
    s('a', 'A', '2026-12-11T11:00:00Z'),
  ];

  it('groups by object, changed last first, those without a uid last', () => {
    const g = lineages(snaps);
    expect(g.map(l => l.key)).toEqual(['J', 'B', 'A', '']);
    expect(g.map(l => l.name)).toEqual(['joined', 'b', 'a', 'legacy']);
    expect(g[1].rows.map(r => r.tag)).toEqual(['b_qc', 'b']);
    expect(g[0].last).toBe('2026-12-11T16:00:00Z');
  });

  it('links a join to its parents in other lineages, not its own', () => {
    const g = lineages(snaps);
    expect(otherParents(snaps[1], g[0].rows)).toEqual(['annotated', 'b_qc']);
    expect(otherParents(snaps[0], g[0].rows)).toEqual([]);
  });
});
