// Outline levels of polygon tiles, built in workers (data/poly-worker.ts):
// each the outlines at one tolerance (0: in full) with their triangles. A level
// asked for and not ready yet is queued, the latest asked first; when it is
// built it is kept with its tile (`tile.lod`) and `onReady` runs. Without
// workers levels are built at once.
import type { FlatPolygons } from './wkb.ts';
import { simplifyPolygons } from './simplify.ts';
import { triangulate } from './triangulate.ts';

export type Level = FlatPolygons & { indices: Uint32Array };
export type LevelTile = FlatPolygons & { lod?: Map<number, Level> };

interface Job { tile: LevelTile; tol: number }

let workers: (Worker & { busy?: boolean })[] | null = null;
let seq = 0;
const queue: Job[] = [];
const running = new Map<number, Job>();
const asked = new WeakMap<LevelTile, Set<number>>();
let onReady: () => void = () => {};

/** Levels queued or being built */
export const levelsPending = (): number => queue.length + running.size;

/** Runs `fn` when a level is built */
export function onLevelReady(fn: () => void): void { onReady = fn; }

function pool(): typeof workers {
  if (workers || typeof Worker === 'undefined') return workers;
  const n = Math.max(1, Math.min(3, Math.floor((navigator.hardwareConcurrency || 4) / 4)));
  workers = Array.from({ length: n }, () => {
    const w: Worker & { busy?: boolean } = new Worker(new URL('./poly-worker.ts', import.meta.url), { type: 'module' });
    w.onmessage = ({ data }) => {
      const job = running.get(data.id);
      running.delete(data.id);
      w.busy = false;
      if (job) {
        asked.get(job.tile)?.delete(job.tol);
        if (!data.error) {
          const t = job.tile;
          store(t, job.tol, job.tol > 0
            ? { length: data.length, positions: data.positions, startIndices: data.startIndices, indices: data.indices }
            : { length: t.length, positions: t.positions, startIndices: t.startIndices, indices: data.indices });
        } else console.warn('outline level failed:', data.error);
      }
      next();
      if (job && !data.error) onReady();
    };
    return w;
  });
  return workers;
}

function store(t: LevelTile, tol: number, level: Level): void {
  (t.lod ??= new Map()).set(tol, level);
}

function next(): void {
  const ws = workers ?? [];
  for (const w of ws) {
    if (w.busy || !queue.length) continue;
    const job = queue.pop()!;
    const id = ++seq;
    running.set(id, job);
    w.busy = true;
    const t = job.tile;
    w.postMessage({ id, tol: job.tol, length: t.length, positions: t.positions, startIndices: t.startIndices });
  }
}

/** Builds a level at once */
export function buildLevel(t: FlatPolygons, tol: number): Level {
  const p = tol > 0 ? simplifyPolygons(t, tol) : t;
  return { length: p.length, positions: p.positions, startIndices: p.startIndices, indices: triangulate(p) };
}

/** The level of `t` at `tol` when it is built; else null, and it is queued */
export function levelOf(t: LevelTile, tol: number): Level | null {
  const have = t.lod?.get(tol);
  if (have) return have;
  if (!pool()) {
    const level = buildLevel(t, tol);
    store(t, tol, level);
    return level;
  }
  const set = asked.get(t) ?? new Set<number>();
  asked.set(t, set);
  if (!set.has(tol)) {
    set.add(tol);
    queue.push({ tile: t, tol });
  } else {
    // asked again: to the front of the queue
    const k = queue.findIndex(j => j.tile === t && j.tol === tol);
    if (k >= 0 && k !== queue.length - 1) queue.push(queue.splice(k, 1)[0]);
  }
  next();
  return null;
}
