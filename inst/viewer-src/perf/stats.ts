// Performance figures of the spatial view (perf/monitor.ts): what the deck
// draws, the benchmark's camera path and the summary of a run.

/** One animation frame recorded by the monitor */
export interface Frame {
  t: number;              // ms since the run started
  frame_ms: number;       // since the frame before
  render_ms: number;      // building the spatial view's layers
  attr_ms: number;        // deck.gl rebuilding layer buffers (attributes)
  swaps: number;          // polygon tiles that changed outline level
  levels_pending: number; // outline levels queued or being built in workers
  moving: number;         // 1 while the camera moves
  zoom: number;
  outlined: number;       // cells drawn with outlines
  vertices: number;       // outline vertices drawn
  dots: number;           // cells drawn as dots or their mark
  tx_points: number;      // transcript points drawn
  lod_um: number;         // outline simplification in µm, 0: full outlines
  lod_px: number;         // largest outline error on screen, pixels, of the levels drawn
  tiles_visible: number;  // polygon tiles in view
  tiles_loaded: number;   // of those, loaded
  pending: number;        // polygon tiles loading
  coverage: number;       // cells of the tiles in view whose tile is loaded, 0 to 1
  cache_mb: number;       // polygon tiles held
  heap_mb: number;        // JS heap (Chrome)
}

export const FRAME_COLUMNS: (keyof Frame)[] = ['t', 'frame_ms', 'render_ms', 'attr_ms', 'swaps', 'levels_pending', 'moving', 'zoom', 'outlined',
  'vertices', 'dots', 'tx_points', 'lod_um', 'lod_px', 'tiles_visible', 'tiles_loaded', 'pending', 'coverage',
  'cache_mb', 'heap_mb'];

/** The `q` quantile of `xs` (linear between ranks); NaN when empty */
export function quantile(xs: number[], q: number): number {
  const s = xs.filter(Number.isFinite).sort((a, b) => a - b);
  if (!s.length) return NaN;
  const i = (s.length - 1) * q, lo = Math.floor(i), hi = Math.ceil(i);
  return s[lo] + (s[hi] - s[lo]) * (i - lo);
}

const mean = (xs: number[]): number => {
  const s = xs.filter(Number.isFinite);
  return s.length ? s.reduce((a, b) => a + b, 0) / s.length : NaN;
};

export interface Scene { outlined: number; vertices: number; dots: number; tx_points: number; layers: number }

const DOT_LAYERS = ['cell-centroids', 'cell-circles', 'cell-squares', 'cell-hexagons'];

/** What the layers draw, by layer id: cells with their polygons (poly-fill-*,
 *  whose outline layer may be left out), cells as dots or marks (cell-*),
 *  transcripts (tx-*) */
export function sceneOf(layers: any[]): Scene {
  const s: Scene = { outlined: 0, vertices: 0, dots: 0, tx_points: 0, layers: 0 };
  for (const l of layers) {
    if (!l) continue;
    s.layers++;
    const id: string = l.id ?? '';
    const d = l.props?.data;
    const n = typeof d?.length === 'number' ? d.length : 0;
    if (id.startsWith('poly-fill-')) {
      s.outlined += n;
      s.vertices += (d?.attributes?.getPolygon?.value?.length ?? 0) / 2;
    } else if (DOT_LAYERS.some(p => id.startsWith(p))) {
      // thinned (render/marks.ts dotShare()): the share drawn, as ranks are uniform
      const share = l.props?.filterRange?.[1];
      s.dots += typeof share === 'number' && share < 1 ? Math.round(n * share) : n;
    }
    else if (id.startsWith('tx-')) s.tx_points += n;
  }
  return s;
}

// ── The benchmark's camera path ──────────────────────────────────────────────

/** A camera position: x and y as fractions of the data extent, dz the zoom
 *  relative to the fitted view */
export interface Pose { x: number; y: number; dz: number }
/** A move to `to` over `ms`, then a stop of `hold` ms */
export interface Leg { to: Pose; ms: number; hold: number }

export const PATH_START: Pose = { x: 0.5, y: 0.5, dz: 0 };
// Zooms at 7 to 8 levels a second and pans at 3 to 4 views a second
export const BENCH_PATH: Leg[] = [
  { to: { x: 0.5, y: 0.5, dz: 6 }, ms: 750, hold: 1000 },      // zoom in at the center
  { to: { x: 0.53, y: 0.5, dz: 6 }, ms: 700, hold: 700 },      // pan
  { to: { x: 0.5, y: 0.5, dz: 0 }, ms: 750, hold: 1000 },      // zoom out to the fitted view
  { to: { x: 0.35, y: 0.4, dz: 4 }, ms: 600, hold: 700 },      // zoom in elsewhere
  { to: { x: 0.55, y: 0.55, dz: 4 }, ms: 1000, hold: 700 },    // pan across
  { to: { x: 0.5, y: 0.5, dz: -0.5 }, ms: 600, hold: 1000 },   // zoom out past the fitted view
  { to: { x: 0.6, y: 0.45, dz: 5 }, ms: 650, hold: 300 },      // zoom in
  { to: { x: 0.6, y: 0.45, dz: 0 }, ms: 650, hold: 1000 },     // and straight back out
];

export interface Step { from: Pose; to: Pose; t0: number; t1: number; end: number }

/** The legs of `path` on a timeline, at `speed` */
export function pathSteps(path: Leg[] = BENCH_PATH, start: Pose = PATH_START, speed = 1): Step[] {
  const k = speed > 0 ? 1 / speed : 1;
  const out: Step[] = [];
  let t = 0, from = start;
  for (const leg of path) {
    const t1 = t + leg.ms * k, end = t1 + leg.hold * k;
    out.push({ from, to: leg.to, t0: t, t1, end });
    t = end;
    from = leg.to;
  }
  return out;
}

export const pathDuration = (steps: Step[]): number => steps.length ? steps[steps.length - 1].end : 0;

/** Where the camera is at `t` ms: linear within a move. `step`: the leg;
 *  `moving`: within its move; `done`: past the path */
export function poseAt(steps: Step[], t: number): { pose: Pose; step: number; moving: boolean; done: boolean } {
  for (let i = 0; i < steps.length; i++) {
    const s = steps[i];
    if (t > s.end) continue;
    if (t >= s.t1) return { pose: s.to, step: i, moving: false, done: false };
    const f = Math.max(0, (t - s.t0) / (s.t1 - s.t0));
    const lerp = (a: number, b: number) => a + (b - a) * f;
    return { pose: { x: lerp(s.from.x, s.to.x), y: lerp(s.from.y, s.to.y), dz: lerp(s.from.dz, s.to.dz) },
      step: i, moving: true, done: false };
  }
  const last = steps[steps.length - 1];
  return { pose: last ? last.to : PATH_START, step: steps.length - 1, moving: false, done: true };
}

// ── Summary ──────────────────────────────────────────────────────────────────

export interface RunRecord {
  frames: Frame[];
  holds: number[];             // ms from each stop to all tiles in view loaded; NaN: not before the next move
  final_settle_ms: number;     // after the path; NaN: not within the wait
  requests: number;            // polygon tile requests
  bytes: number;
  request_ms: number[];
  deck_cpu_ms: number[];       // deck.gl's CPU and GPU time per frame, once a second
  deck_gpu_ms: number[];
  gpu_mb: number[];
  cold: boolean;
  speed: number;
  mode: string;                // perf/hooks.ts drawMode()
  long_tasks: number;          // main-thread tasks over 50 ms (Chrome)
  long_task_ms: number;
  tile_cache: boolean;
  path: string;                // 'tour' or 'pan' (perf/monitor.ts BenchPath)
  input_ms: number[];          // pan: each drag move, from due to the first draw after it (perf/pan.ts)
  lookup_ms: number[];         // the cell tooltip's lookups (ui/cell-hover.ts)
  pan_px: number;              // pan: farthest the camera moved from where it began, px
}

const r1 = (x: number): number => Number.isFinite(x) ? Math.round(x * 10) / 10 : NaN;
const r3 = (x: number): number => Number.isFinite(x) ? Math.round(x * 1000) / 1000 : NaN;

/** The figures of a run */
export function summarize(run: RunRecord): Record<string, number | string | boolean> {
  const f = run.frames;
  const dur = f.length ? f[f.length - 1].t : 0;
  const ft = f.slice(1).map(x => x.frame_ms);
  const moving = f.filter(x => x.moving);
  const drawn = f.filter(x => x.outlined > 0);
  const levels = [...new Set(f.map(x => x.lod_um))].sort((a, b) => a - b);
  const movingFt = moving.map(x => x.frame_ms);
  return {
    path: run.path,
    mode: run.mode,
    tile_cache: run.tile_cache,
    cold: run.cold,
    speed: run.speed,
    duration_s: r1(dur / 1000),
    frames: f.length,
    fps_mean: r1(dur > 0 ? (f.length - 1) / (dur / 1000) : NaN),
    fps_moving: r1(moving.length > 1 ? 1000 / mean(moving.map(x => x.frame_ms)) : NaN),
    frame_ms_p50: r1(quantile(ft, 0.5)),
    frame_ms_p95: r1(quantile(ft, 0.95)),
    frame_ms_p99: r1(quantile(ft, 0.99)),
    frame_ms_max: r1(ft.length ? Math.max(...ft) : NaN),
    long_frames_33: ft.filter(x => x > 33.4).length,
    long_frames_50: ft.filter(x => x > 50).length,
    frame_ms_moving_p95: r1(quantile(movingFt, 0.95)),
    frame_ms_moving_max: r1(movingFt.length ? Math.max(...movingFt) : NaN),
    long_frames_moving_33: movingFt.filter(x => x > 33.4).length,
    input_events: run.input_ms.length,
    input_ms_p50: r1(quantile(run.input_ms, 0.5)),
    input_ms_p95: r1(quantile(run.input_ms, 0.95)),
    input_ms_max: r1(run.input_ms.length ? Math.max(...run.input_ms) : NaN),
    lookups: run.lookup_ms.length,
    lookup_ms_p50: r1(quantile(run.lookup_ms, 0.5)),
    lookup_ms_max: r1(run.lookup_ms.length ? Math.max(...run.lookup_ms) : NaN),
    pan_px: r1(run.pan_px),
    render_ms_p50: r1(quantile(f.map(x => x.render_ms), 0.5)),
    render_ms_p95: r1(quantile(f.map(x => x.render_ms), 0.95)),
    render_ms_max: r1(f.length ? Math.max(...f.map(x => x.render_ms)) : NaN),
    attr_ms_p95: r1(quantile(f.map(x => x.attr_ms), 0.95)),
    attr_ms_max: r1(f.length ? Math.max(...f.map(x => x.attr_ms)) : NaN),
    attr_ms_total: r1(f.reduce((a, x) => a + (Number.isFinite(x.attr_ms) ? x.attr_ms : 0), 0)),
    swaps: f.reduce((a, x) => a + x.swaps, 0),
    long_tasks: run.long_tasks,
    long_task_ms: r1(run.long_task_ms),
    deck_cpu_ms: r1(mean(run.deck_cpu_ms)),
    deck_gpu_ms: r1(mean(run.deck_gpu_ms)),
    outlined_max: f.length ? Math.max(...f.map(x => x.outlined)) : 0,
    outlined_mean: Math.round(mean(f.map(x => x.outlined)) || 0),
    vertices_max: f.length ? Math.max(...f.map(x => x.vertices)) : 0,
    vertices_per_cell: r1(drawn.length ? mean(drawn.map(x => x.vertices / x.outlined)) : NaN),
    dots_max: f.length ? Math.max(...f.map(x => x.dots)) : 0,
    lod_levels_um: levels.join(' '),
    lod_px_p95: r1(quantile(f.map(x => x.lod_px), 0.95)),
    lod_px_max: r1(f.length ? Math.max(...f.map(x => x.lod_px)) : NaN),
    lod_over_2px_pct: r1(f.length ? 100 * f.filter(x => x.lod_px > 2).length / f.length : NaN),
    coverage_moving: r3(mean(moving.map(x => x.coverage))),
    incomplete_frames_pct: r1(moving.length ? 100 * moving.filter(x => x.coverage < 1).length / moving.length : NaN),
    settle_ms_mean: r1(mean(run.holds)),
    settle_ms_max: r1(run.holds.some(Number.isFinite) ? Math.max(...run.holds.filter(Number.isFinite)) : NaN),
    stops_not_settled: run.holds.filter(x => !Number.isFinite(x)).length,
    final_settle_ms: r1(run.final_settle_ms),
    requests: run.requests,
    mb_fetched: r1(run.bytes / 1048576),
    request_ms_p50: r1(quantile(run.request_ms, 0.5)),
    request_ms_p95: r1(quantile(run.request_ms, 0.95)),
    cache_mb_end: r1(f.length ? f[f.length - 1].cache_mb : NaN),
    heap_mb_max: r1(f.length ? Math.max(...f.map(x => x.heap_mb)) : NaN),
    gpu_mb_max: r1(run.gpu_mb.length ? Math.max(...run.gpu_mb) : NaN),
  };
}

/** `frames` as columns, for R */
export function framesColumns(frames: Frame[]): Record<string, number[]> {
  const out: Record<string, number[]> = {};
  for (const c of FRAME_COLUMNS) out[c] = frames.map(f => f[c]);
  return out;
}

/** CSV of `rows` (objects with the same keys) */
export function toCsv(rows: Record<string, unknown>[]): string {
  if (!rows.length) return '';
  const keys = Object.keys(rows[0]);
  const cell = (v: unknown) => {
    const s = typeof v === 'number' && !Number.isFinite(v) ? 'NA' : String(v ?? 'NA');
    return /[",\n]/.test(s) ? `"${s.replace(/"/g, '""')}"` : s;
  };
  return [keys.join(','), ...rows.map(r => keys.map(k => cell(r[k])).join(','))].join('\n') + '\n';
}
