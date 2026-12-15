import { describe, it, expect } from 'vitest';
import { deleteSnapshotText, deleteText, firstFolded, firstTab, isAuto, listed, listedSaves, mayClose, pruneText, when,
  type Save, type Snapshot } from '../../ui/start.ts';

const snap = (name: string, creator: string | null, keep: boolean | null): Snapshot => ({
  name, tag: `${name}.x`, created: '2026-11-12T19:55:13Z', creator, keep, description: null,
  spat_units: [], feat_types: [], parents: [], bytes: null, own_bytes: null,
});

describe('start page snapshot list', () => {
  const user = snap('clustered', 'user', true);
  const auto = snap('lens_20261112_145513', 'GiottoLens', false);
  const kept = snap('lens_20261112_150000', 'GiottoLens', true);
  const old  = snap('legacy', null, null);

  it('counts only unkept viewer saves as automatic', () => {
    expect([user, auto, kept, old].map(isAuto)).toEqual([false, true, false, false]);
  });

  it('hides automatic saves unless asked, but never the one shown', () => {
    const all = [user, auto, kept, old];
    expect(listed(all, false, null).map(s => s.name)).toEqual(['clustered', kept.name, 'legacy']);
    expect(listed(all, true, null)).toHaveLength(4);
    expect(listed(all, false, auto.tag).map(s => s.name)).toContain(auto.name);
  });

  it('formats times, and passes through what it cannot read', () => {
    expect(when(null)).toBe('');
    expect(when('not a time')).toBe('not a time');
    expect(when('2026-11-12T19:55:13Z')).toMatch(/2026/);
  });
});

describe('start page save list', () => {
  const save = (name: string, kind: Save['kind'], mine?: boolean): Save => ({
    name, kind, updated: null, description: null, labels: [], snapshot: 's', mine, current: false,
  });
  const all = [save('mine', 'save', false), save('session-a', 'session', true),
    save('session-b', 'session', false), save('session-c', 'session')];

  it('hides work other users left unless asked, never saves or work of unknown owner', () => {
    expect(listedSaves(all, false).map(s => s.name)).toEqual(['mine', 'session-a', 'session-c']);
    expect(listedSaves(all, true)).toHaveLength(4);
  });

  it('opens on Saves when there are saves, else Objects, unless a tab was picked', () => {
    expect(firstTab(all, null)).toBe('saves');
    expect(firstTab(all.slice(1), null)).toBe('objects');
    expect(firstTab(all, 'recovered')).toBe('recovered');
  });

  it('says what deleting does, for one save, one left work or several', () => {
    expect(deleteText([all[0]])).toBe('Delete the save mine? It cannot be recovered; its snapshot stays.');
    expect(deleteText([all[1]])).toMatch(/^Discard the work a viewer left here\?/);
    expect(deleteText(all)).toBe('Delete 1 save and discard 3 work not saved? They cannot be recovered; snapshots stay.');
    expect(deleteText(all.slice(1))).toBe('Discard 3 work not saved? They cannot be recovered.');
  });
});

describe('project dialog', () => {
  it('closes only when closable and no import runs', () => {
    expect(mayClose(true, false)).toBe(true);
    expect(mayClose(true, true)).toBe(false);
    expect(mayClose(false, false)).toBe(false);
    expect(mayClose(false, true)).toBe(false);
  });
});

describe('start page snapshot tree', () => {
  const save = (name: string, snapshot: string): Save => ({
    name, kind: 'save', updated: null, description: null, labels: [], snapshot, current: false,
  });

  it('says what deleting a snapshot frees, and names the saves on it', () => {
    const s = { ...snap('clustered', 'user', true), own_bytes: 2.5e9 };
    expect(deleteSnapshotText(s, [])).toMatch(/^Delete clustered\? .*frees 2\.5 GB\. Objects made from it stay\.$/);
    expect(deleteSnapshotText({ ...s, own_bytes: 0 }, [])).not.toMatch(/frees/);
    expect(deleteSnapshotText(s, [save('qc', 'clustered')])).toMatch(/The save qc is on it/);
    expect(deleteSnapshotText(s, [save('a', 'clustered'), save('b', 'clustered')])).toMatch(/2 saves are on it/);
    // Sessions go with it (adr/0044)
    const work: Save = { ...save('session-ab12cd34', 'clustered'), kind: 'session' };
    const t = deleteSnapshotText(s, [save('qc', 'clustered'), work]);
    expect(t).toMatch(/The save qc is on it/);
    expect(t).toMatch(/Work not saved on it \(one session\) is deleted with it\.$/);
  });

  it('warns that recent work no object holds may be in use', () => {
    const now = Date.parse('2026-12-11T12:00:00Z');
    const disk = (newest: string | null) => ({
      vault: 0, snapshots: 0, graced: { n: 0, bytes: 0 }, prunable: { n: 3, bytes: 1.2e6, newest },
    });
    expect(pruneText(disk('2026-12-11T11:50:00Z'), now)).toMatch(/3 artifacts .*1\.2 MB.*10 minutes ago/);
    expect(pruneText(disk('2026-12-01T00:00:00Z'), now)).not.toMatch(/ago/);
    expect(pruneText(disk(null), now)).not.toMatch(/ago/);
  });
});

describe('start page lineages', () => {
  const group = (key: string, ...tags: string[]) =>
    ({ key, name: key, last: null, rows: tags.map(t => ({ ...snap(t, 'user', true), tag: t })) });

  it('opens every lineage when there are a few, else the last changed and the one shown', () => {
    const three = [group('a', 'a1'), group('b', 'b1'), group('c', 'c1')];
    expect([...firstFolded(three, null)]).toEqual([]);
    const five = [...three, group('d', 'd1'), group('e', 'e1')];
    expect([...firstFolded(five, null)]).toEqual(['b', 'c', 'd', 'e']);
    expect([...firstFolded(five, 'd1')]).toEqual(['b', 'c', 'e']);
  });
});
