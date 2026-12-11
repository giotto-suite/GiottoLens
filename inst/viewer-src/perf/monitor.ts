// The performance monitor: a HUD over the spatial view with the frame rate,
// frame and layer build times, what is drawn, the polygon tiles, memory and
// requests; and the benchmark, a fixed camera path (perf/stats.ts) whose
// frames it records. Shown by preference `perf_monitor` (Preferences >
// Developer) or viewer$perf(); run from its buttons or viewer$benchmark().
// Its menu switches how cells are drawn (perf/hooks.ts).
import { state } from '../core/state.js';
import { onMessage } from '../core/comms.js';
import { prefs, onPrefs } from '../core/prefs.ts';
import { spatialView } from '../spatial/current.ts';
import { driveView, fittedView } from '../spatial/view.ts';
// @ts-ignore: plain JS module
import { abortAllTiles, updateTiles } from '../data/schedule.js';
// @ts-ignore: plain JS module
import { requestRender } from '../render/schedule.js';
// @ts-ignore: plain JS module
import { visibleTiles } from '../data/tiles.js';
// @ts-ignore: plain JS module
import { viewportSize, withZoom } from '../ui/dom.js';
import { levelsPending } from '../data/poly-levels.ts';
import { setPerfOn, takeRenderMs, takeSwaps, takeLodPx, lastLod, lastDeckMetrics, drawMode, tileCache, setDrawMode, DRAW_MODES,
  cellPicking, setCellPicking, onDeckDraw, takeLookups, type DrawMode } from './hooks.ts';
import { PanDriver, panDuration } from './pan.ts';
import { sceneOf, pathSteps, pathDuration, poseAt, summarize, framesColumns, toCsv, FRAME_COLUMNS,
  type Frame, type RunRecord } from './stats.ts';

// Wait for the tiles in view after the path, at most
const FINAL_WAIT_MS = 15000;
// The HUD redraws this often
const HUD_MS = 250;

let shown = false;
let hud: HTMLElement | null = null;
let raf = 0;
let lastNow = 0;
let lastHud = 0;
let recent: { now: number; f: Frame }[] = [];
let cacheMb = 0, cacheTiles = 0, lastCache = 0;
const net = { requests: 0, bytes: 0, ms: [] as number[] };
let observer: PerformanceObserver | null = null;
const long = { n: 0, ms: 0 };
let longObserver: PerformanceObserver | null = null;
let lastAttr = 0;

interface Running {
  rec: RunRecord; t0: number; steps: ReturnType<typeof pathSteps>; total: number;
  holdStart: number; holdStep: number; finalStart: number;
  resolve: (r: Result) => void; reject: (e: Error) => void;
  view: any; ext: any; fitZoom: number;
  hover: boolean; pickBefore: boolean | null;   // benchmark `hover`, cell picking to restore
  path: BenchPath;
  pan: PanDriver | null; panStarted: boolean;    // path 'pan' (perf/pan.ts)
  start: [number, number]; panPx: number;        // where the camera began; farthest it moved, px
}
/** The camera path: 'tour', zooms and pans with stops (perf/stats.ts
 *  BENCH_PATH); 'pan', hand panning at the fitted view (perf/pan.ts) */
export type BenchPath = 'tour' | 'pan';
// The pan leg starts this long after the fitted view is set, once it has drawn
const PAN_LEAD_MS = 600;
interface Result { summary: Record<string, number | string | boolean>; frames: Frame[]; holds: number[] }
let running: Running | null = null;
let lastResult: Result | null = null;

// ── Sampling ─────────────────────────────────────────────────────────────────

function cacheStats(now: number): void {
  if (now - lastCache < 500) return;
  lastCache = now;
  let bytes = 0, n = 0;
  const flat = (p: any) => (p?.positions?.byteLength ?? 0) + (p?.startIndices?.byteLength ?? 0) +
    (p?.indices?.byteLength ?? 0);
  for (const [k, d] of state.cache as Map<string, any>) {
    if (!k.startsWith('polygons:')) continue;
    n++;
    bytes += flat(d);
    if (d?.lod) for (const l of d.lod.values()) bytes += l.positions === d.positions ? (l.indices?.byteLength ?? 0) : flat(l);
  }
  cacheMb = bytes / 1048576;
  cacheTiles = n;
}

function sample(now: number, dt: number, t: number, moving: boolean): Frame | null {
  const view = spatialView();
  if (!view?.deck || !view.viewState) return null;
  const scene = sceneOf(view.deck.props.layers ?? []);
  const cellLayer = state.manifest?.layers?.cells;
  const tiles: any[] = cellLayer?.tiles ? visibleTiles(view.viewState, cellLayer.tiles, viewportSize(view)) : [];
  let all = 0, have = 0, loaded = 0;
  for (const tl of tiles) {
    const n = tl.n ?? 0;
    all += n;
    if (state.cache.has(`polygons:${tl.index}`)) { loaded++; have += n; }
  }
  let pending = 0;
  for (const k of state.pending.keys()) if (k.startsWith('polygons:')) pending++;
  cacheStats(now);
  const mem = (performance as any).memory;
  // deck.gl's attribute time is a running total, reset now and then
  const total = view.deck.stats?.get?.('Update Attributes')?.time ?? 0;
  const attr = total >= lastAttr ? total - lastAttr : total;
  lastAttr = total;
  return {
    t, frame_ms: dt, render_ms: takeRenderMs(), attr_ms: attr, swaps: takeSwaps(), levels_pending: levelsPending(),
    moving: moving ? 1 : 0, zoom: view.viewState.zoom,
    outlined: scene.outlined, vertices: scene.vertices, dots: scene.dots, tx_points: scene.tx_points,
    lod_um: lastLod(), lod_px: takeLodPx(),
    tiles_visible: tiles.length, tiles_loaded: loaded, pending,
    coverage: tiles.length ? (all ? have / all : loaded / tiles.length) : 1,
    cache_mb: cacheMb, heap_mb: mem ? mem.usedJSHeapSize / 1048576 : NaN,
  };
}

const settled = (f: Frame | null): boolean => !!f && f.coverage >= 1 && f.pending === 0;

function tick(now: number): void {
  raf = requestAnimationFrame(tick);
  const dt = lastNow ? now - lastNow : 0;
  lastNow = now;
  let moving = false, t = 0;
  if (running) {
    t = now - running.t0;
    if (running.path === 'pan') moving = panDrive(running, t);
    else {
      moving = drive(running, t);
      if (running.hover) hoverAt(running.view.canvas, t);
    }
  }
  const f = sample(now, dt, t, moving);
  if (f) {
    recent.push({ now, f });
    while (recent.length && now - recent[0].now > 2000) recent.shift();
  }
  if (running) record(running, t, f);
  if (now - lastHud > HUD_MS) { lastHud = now; drawHud(); }
}

function startLoop(): void {
  if (raf) return;
  setPerfOn(true);
  startObserver();
  lastNow = 0;
  raf = requestAnimationFrame(tick);
}

function stopLoop(): void {
  if (!raf) return;
  cancelAnimationFrame(raf);
  raf = 0;
  setPerfOn(false);
  recent = [];
}

function startObserver(): void {
  if (observer || typeof PerformanceObserver === 'undefined') return;
  try { performance.setResourceTimingBufferSize(5000); } catch { /* not supported */ }
  observer = new PerformanceObserver(list => {
    for (const e of list.getEntries() as PerformanceResourceTiming[]) {
      if (!/\/(data|files)\/polygons\//.test(e.name)) continue;
      net.requests++;
      net.bytes += e.transferSize || e.encodedBodySize || 0;
      net.ms.push(e.duration);
    }
  });
  observer.observe({ type: 'resource', buffered: false });
  try {
    longObserver = new PerformanceObserver(list => {
      for (const e of list.getEntries()) { long.n++; long.ms += e.duration; }
    });
    longObserver.observe({ type: 'longtask', buffered: false });
  } catch { /* long tasks are Chrome's */ }
}

// ── Drawing method ───────────────────────────────────────────────────────────

/** Switches how cells with polygons are drawn and whether tiles are cached
 *  (perf/hooks.ts); the tiles held are dropped */
export function useDrawMode(mode: DrawMode, cache: boolean = tileCache()): void {
  if (!DRAW_MODES.includes(mode)) throw new Error(`mode must be one of ${DRAW_MODES.join(', ')}`);
  setDrawMode(mode, cache);
  abortAllTiles({ release: true });
  updateTiles(spatialView()?.viewState);
  requestRender();
  syncControls();
}

// ── Benchmark ────────────────────────────────────────────────────────────────

// A mouse moving over the canvas with no button held, as between hand drags:
// deck.gl runs a hover pick on the next frame for each (benchmark `hover`).
// The pointer circles the center at a third of the canvas, a turn in 4 s.
function hoverAt(canvas: HTMLCanvasElement, t: number): void {
  const r = canvas.getBoundingClientRect();
  const a = (t / 4000) * 2 * Math.PI, d = Math.min(r.width, r.height) / 3;
  const at = { bubbles: true, buttons: 0, clientX: r.left + r.width / 2 + d * Math.cos(a),
    clientY: r.top + r.height / 2 + d * Math.sin(a) };
  // Both, as a browser sends: deck.gl's hover comes from mousemove (mjolnir.js MoveInput)
  canvas.dispatchEvent(new PointerEvent('pointermove', { ...at, pointerType: 'mouse', pointerId: 1, isPrimary: true }));
  canvas.dispatchEvent(new MouseEvent('mousemove', at));
}

// The pan leg: its mouse events start after PAN_LEAD_MS; true while a drag
// is under way. Notes how far the camera went, to check that the events moved it.
function panDrive(r: Running, t: number): boolean {
  if (!r.pan) return false;
  if (!r.panStarted && t >= PAN_LEAD_MS) { r.pan.start(performance.now()); r.panStarted = true; }
  const vs = r.view.viewState;
  if (vs) {
    const s = Math.pow(2, vs.zoom);
    r.panPx = Math.max(r.panPx, Math.hypot(vs.target[0] - r.start[0], vs.target[1] - r.start[1]) * s);
  }
  return r.panStarted && r.pan.phase === 'drag';
}

// Moves the camera to where the path is at `t`; true while it moves
function drive(r: Running, t: number): boolean {
  const at = poseAt(r.steps, Math.min(t, r.total));
  const { ext, fitZoom } = r;
  const vs = withZoom({ ...r.view.viewState,
    target: [ext.xmin + at.pose.x * (ext.xmax - ext.xmin), ext.ymin + at.pose.y * (ext.ymax - ext.ymin), 0] },
    fitZoom + at.pose.dz);
  if (at.moving || r.holdStep !== at.step) driveView(vs);
  return at.moving && !at.done;
}

function record(r: Running, t: number, f: Frame | null): void {
  if (f) r.rec.frames.push(f);
  const at = poseAt(r.steps, t);
  if (t <= r.total) {
    // A stop: from the end of its move until all tiles in view are loaded
    if (!at.moving && r.holdStep !== at.step) {
      r.holdStep = at.step;
      r.holdStart = t;
      r.rec.holds[at.step] = NaN;
    }
    if (!at.moving && r.holdStart >= 0 && Number.isNaN(r.rec.holds[at.step]) && settled(f)) {
      r.rec.holds[at.step] = t - r.holdStart;
      r.holdStart = -1;
    }
    if (at.moving) r.holdStart = -1;
    return;
  }
  if (r.finalStart < 0) r.finalStart = t;
  // The pan leg ends at the fitted view, where no polygon tiles load: no wait
  if (r.pan || settled(f) || t - r.finalStart > FINAL_WAIT_MS) {
    r.rec.final_settle_ms = settled(f) ? t - r.finalStart : NaN;
    finish(r);
  }
}

function finish(r: Running): void {
  running = null;
  const rec = r.rec;
  if (r.pan) {
    r.pan.stop();
    onDeckDraw(null);
    rec.input_ms = r.pan.input_ms.slice();
    rec.pan_px = r.panPx;
  }
  rec.lookup_ms = takeLookups();
  rec.requests = net.requests;
  rec.bytes = net.bytes;
  rec.request_ms = net.ms.slice();
  rec.long_tasks = long.n;
  rec.long_task_ms = long.ms;
  if (rec.frames.length) {
    const t0 = rec.frames[0].t;
    for (const f of rec.frames) f.t -= t0;
  }
  rec.holds = Array.from({ length: r.steps.length }, (_, i) => rec.holds[i] ?? NaN);
  const result = { summary: summarize(rec), frames: rec.frames, holds: rec.holds };
  lastResult = result;
  if (!shown) stopLoop();
  drawHud();
  if (r.pickBefore != null) { setCellPicking(r.pickBefore); requestRender(); }
  // Drags that did not move the camera measured nothing
  if (r.pan && r.panPx < 20) {
    r.reject(new Error('the pan leg\'s mouse events did not move the camera (a drawing tool on?)'));
    return;
  }
  r.resolve(result);
}

let metricsTimer = 0;

/** Runs the camera path from the fitted view and records its frames. `cold`
 *  drops the loaded tiles first; `speed` scales the path's pace; `hover`
 *  moves a mouse over the canvas every frame; `pick` false makes cell marks
 *  unpickable for the run. */
export function runBenchmark({ cold = true, speed = 1, mode, cache, hover = false, pick, path = 'tour' }:
    { cold?: boolean; speed?: number; mode?: DrawMode; cache?: boolean; hover?: boolean; pick?: boolean;
      path?: BenchPath } = {}): Promise<Result> {
  if (path !== 'tour' && path !== 'pan') return Promise.reject(new Error('path must be tour or pan'));
  if (running) return Promise.reject(new Error('a benchmark is already running'));
  if (mode != null || cache != null) {
    try { useDrawMode(mode ?? drawMode(), cache ?? tileCache()); }
    catch (e) { return Promise.reject(e); }
  }
  const view = spatialView();
  if (!view?.viewState) return Promise.reject(new Error('no spatial view'));
  const ext = state.manifest?.extent;
  if (!ext) return Promise.reject(new Error('no data extent'));
  if (cold) abortAllTiles({ release: true });
  try { performance.clearResourceTimings(); } catch { /* not supported */ }
  net.requests = 0; net.bytes = 0; net.ms = [];
  long.n = 0; long.ms = 0;
  startLoop();
  takeRenderMs();
  takeLookups();
  const pan = path === 'pan' ? new PanDriver(view.canvas) : null;
  if (pan) { driveView({ ...view.viewState, ...fittedView() }); onDeckDraw(now => pan.drew(now)); }
  const steps = pan ? [] : pathSteps(undefined, undefined, speed);
  const rec: RunRecord = { frames: [], holds: [], final_settle_ms: NaN, requests: 0, bytes: 0, request_ms: [],
    deck_cpu_ms: [], deck_gpu_ms: [], gpu_mb: [], cold, speed, mode: drawMode(), tile_cache: tileCache(),
    long_tasks: 0, long_task_ms: 0, path, input_ms: [], lookup_ms: [], pan_px: NaN };
  clearInterval(metricsTimer);
  metricsTimer = window.setInterval(() => {
    if (!running) { clearInterval(metricsTimer); return; }
    const m = lastDeckMetrics();
    if (!m) return;
    rec.deck_cpu_ms.push(m.cpuTimePerFrame);
    rec.deck_gpu_ms.push(m.gpuTimePerFrame);
    rec.gpu_mb.push((m.gpuMemory ?? 0) / 1048576);
  }, 1000);
  return new Promise((resolve, reject) => {
    let pickBefore: boolean | null = null;
    if (pick != null && pick !== cellPicking()) { pickBefore = cellPicking(); setCellPicking(pick); requestRender(); }
    const c0 = view.viewState.target;
    running = { rec, hover, pickBefore, path, pan, panStarted: false, start: [c0[0], c0[1]], panPx: 0,
      t0: performance.now(), steps, total: pan ? PAN_LEAD_MS + panDuration() : pathDuration(steps), holdStart: -1, holdStep: -1,
      finalStart: -1, resolve, reject, view, ext, fitZoom: fittedView().zoom };
    drawHud();
  });
}

// ── HUD ──────────────────────────────────────────────────────────────────────

const k = (n: number): string => !Number.isFinite(n) ? '–'
  : n >= 1e6 ? (n / 1e6).toFixed(1) + 'M' : n >= 1e4 ? Math.round(n / 1e3) + 'k'
  : n >= 1e3 ? (n / 1e3).toFixed(1) + 'k' : String(Math.round(n));
const ms = (n: number): string => Number.isFinite(n) ? (n < 10 ? n.toFixed(1) : String(Math.round(n))) : '–';

function download(name: string, text: string): void {
  const a = document.createElement('a');
  a.href = URL.createObjectURL(new Blob([text], { type: 'text/csv' }));
  a.download = name;
  document.body.appendChild(a);
  a.click();
  document.body.removeChild(a);
  setTimeout(() => URL.revokeObjectURL(a.href), 1000);
}

const stamp = (): string => new Date().toISOString().slice(0, 19).replace(/[T:]/g, '-');

function buildHud(): HTMLElement {
  const el = document.createElement('div');
  el.className = 'perf-hud';
  el.style.cssText = 'position:absolute;top:8px;right:8px;z-index:30;font:11px/1.45 ui-monospace,SFMono-Regular,Menlo,monospace;' +
    'background:rgba(13,17,23,0.88);color:#e6edf3;padding:6px 8px;border-radius:6px;white-space:pre;pointer-events:auto;min-width:250px';
  const text = document.createElement('div');
  text.className = 'perf-text';
  const opts = document.createElement('div');
  opts.style.cssText = 'display:flex;gap:8px;align-items:center;margin-top:4px';
  const sel = document.createElement('select');
  sel.className = 'perf-mode';
  sel.title = 'how cells with polygons are drawn: outlines simplified by zoom level, or in full';
  sel.style.cssText = 'font:inherit;color:inherit;background:#30363d;border:0;border-radius:4px;padding:1px 4px';
  for (const m of DRAW_MODES) sel.append(new Option(m, m));
  sel.addEventListener('change', () => useDrawMode(sel.value as DrawMode));
  const lab = document.createElement('label');
  lab.title = 'tiles around the view load too, and stay after they leave it; off: only the tiles in view';
  lab.style.cssText = 'display:flex;gap:4px;align-items:center;cursor:pointer';
  const box = document.createElement('input');
  box.type = 'checkbox';
  box.className = 'perf-cache';
  box.addEventListener('change', () => useDrawMode(drawMode(), box.checked));
  lab.append(box, document.createTextNode('tile cache'));
  opts.append(sel, lab);
  const row = document.createElement('div');
  row.style.cssText = 'display:flex;gap:4px;margin-top:4px';
  const btn = (label: string, title: string, fn: () => void) => {
    const b = document.createElement('button');
    b.textContent = label;
    b.title = title;
    b.style.cssText = 'font:inherit;color:inherit;background:#30363d;border:0;border-radius:4px;padding:1px 6px;cursor:pointer';
    b.addEventListener('click', fn);
    row.append(b);
  };
  btn('run cold', 'benchmark: drop the loaded tiles, then follow the camera path', () => { void runBenchmark({ cold: true }).catch(() => {}); });
  btn('run warm', 'benchmark: keep the loaded tiles, then follow the camera path', () => { void runBenchmark({ cold: false }).catch(() => {}); });
  btn('frames csv', 'the last run, one row per frame', () => {
    if (lastResult) download(`giottolens-frames-${lastResult.summary.mode}-${lastResult.summary.cold ? 'cold' : 'warm'}-${stamp()}.csv`,
      toCsv(lastResult.frames.map(f => Object.fromEntries(FRAME_COLUMNS.map(c => [c, f[c]])))));
  });
  btn('summary csv', 'the last run, one row', () => {
    if (lastResult) download(`giottolens-summary-${lastResult.summary.mode}-${lastResult.summary.cold ? 'cold' : 'warm'}-${stamp()}.csv`,
      toCsv([{ ...lastResult.summary, holds_ms: lastResult.holds.map(h => Number.isFinite(h) ? Math.round(h) : 'NA').join(' ') }]));
  });
  el.append(text, opts, row);
  return el;
}

function syncControls(): void {
  if (!hud) return;
  const sel = hud.querySelector('.perf-mode') as HTMLSelectElement | null;
  const box = hud.querySelector('.perf-cache') as HTMLInputElement | null;
  if (sel) sel.value = drawMode();
  if (box) box.checked = tileCache();
}

function drawHud(): void {
  const view = spatialView();
  if (!shown && !running) { hud?.remove(); return; }
  if (!view?.root) return;
  if (!hud) { hud = buildHud(); syncControls(); }
  if (hud.parentElement !== view.root) view.root.append(hud);
  const fs = recent.map(r => r.f);
  const last = fs[fs.length - 1];
  const dts = fs.slice(1).map(f => f.frame_ms).sort((a, b) => a - b);
  const span = recent.length > 1 ? recent[recent.length - 1].now - recent[0].now : 0;
  const fps = span > 0 ? (recent.length - 1) / (span / 1000) : NaN;
  const p95 = dts.length ? dts[Math.floor(0.95 * (dts.length - 1))] : NaN;
  const max = dts.length ? dts[dts.length - 1] : NaN;
  const rnd = fs.length ? fs.reduce((a, f) => a + f.render_ms, 0) / fs.length : NaN;
  const m = lastDeckMetrics();
  const lines = [
    `fps ${ms(fps)}   frame p95 ${ms(p95)} ms   max ${ms(max)} ms`,
    `layers ${ms(rnd)} ms   deck cpu ${ms(m?.cpuTimePerFrame ?? NaN)}   gpu ${ms(m?.gpuTimePerFrame ?? NaN)} ms`,
    `rebuild max ${ms(fs.length ? Math.max(...fs.map(f => f.attr_ms)) : NaN)} ms   ` +
      `swaps ${fs.reduce((a, f) => a + f.swaps, 0)}   building ${last?.levels_pending ?? 0}   long tasks ${long.n}`,
  ];
  if (last) {
    lines.push(
      `outlined ${k(last.outlined)}   dots ${k(last.dots)}   tx ${k(last.tx_points)}`,
      `vertices ${k(last.vertices)}   ${last.outlined ? ms(last.vertices / last.outlined) : '–'}/cell   ` +
        `level ${last.lod_um ? last.lod_um + ' µm' : 'full'} (${ms(last.lod_px)} px)   zoom ${last.zoom.toFixed(2)}`,
      `tiles ${last.tiles_loaded}/${last.tiles_visible} in view   loading ${last.pending}   ` +
        `coverage ${Math.round(100 * last.coverage)}%`,
      `cache ${ms(last.cache_mb)} MB (${cacheTiles} tiles)   heap ${ms(last.heap_mb)} MB   gpu ${ms((m?.gpuMemory ?? NaN) / 1048576)} MB`,
      `requests ${net.requests}   ${ms(net.bytes / 1048576)} MB`,
    );
  }
  if (running) {
    const t = performance.now() - running.t0;
    lines.push(`benchmark ${running.rec.mode} ${running.rec.cold ? 'cold' : 'warm'}: ` +
      (t <= running.total ? `${(t / 1000).toFixed(1)} / ${(running.total / 1000).toFixed(1)} s` : 'waiting for tiles…'));
  } else if (lastResult) {
    const s = lastResult.summary;
    lines.push(`last run (${s.mode}${s.tile_cache ? '' : ', no cache'}, ${s.cold ? 'cold' : 'warm'}): fps ${s.fps_mean}   p95 ${s.frame_ms_p95} ms   long ${s.long_frames_50}`,
      `  coverage ${s.coverage_moving}   settle ${s.settle_ms_mean} / ${s.settle_ms_max} ms   ${s.mb_fetched} MB`,
      `  rebuild p95 ${s.attr_ms_p95} / max ${s.attr_ms_max} ms   long tasks ${s.long_tasks}`);
  }
  (hud.querySelector('.perf-text') as HTMLElement).textContent = lines.join('\n');
}

// ── On and off ───────────────────────────────────────────────────────────────

/** Shows or hides the monitor */
export function showPerf(on: boolean): void {
  shown = on;
  if (on) startLoop();
  else if (!running) stopLoop();
  drawHud();
}

/** Before initComms(): preference `perf_monitor`, and R's 'perf',
 *  'draw_mode' and 'benchmark' */
export function initPerf(): void {
  if (prefs().perf_monitor === 'on') showPerf(true);
  onPrefs((next, prev) => { if (next.perf_monitor !== prev.perf_monitor) showPerf(next.perf_monitor === 'on'); });
  onMessage('perf', ({ show }: { show?: boolean }) => { showPerf(show !== false); return { shown }; });
  onMessage('draw_mode', ({ mode, cache }: { mode?: DrawMode; cache?: boolean }) => {
    useDrawMode(mode ?? drawMode(), typeof cache === 'boolean' ? cache : tileCache());
    return { mode: drawMode(), cache: tileCache() };
  });
  onMessage('benchmark', async ({ cold, speed, mode, cache, hover, pick, path }:
      { cold?: boolean; speed?: number; mode?: DrawMode; cache?: boolean; hover?: boolean; pick?: boolean;
        path?: BenchPath }) => {
    const r = await runBenchmark({ cold: cold !== false, speed: Number.isFinite(speed) && speed! > 0 ? speed : 1,
      mode: mode ?? undefined, cache: typeof cache === 'boolean' ? cache : undefined,
      hover: hover === true, pick: typeof pick === 'boolean' ? pick : undefined, path: path ?? 'tour' });
    return { summary: r.summary, frames: framesColumns(r.frames), holds: r.holds };
  });
}
