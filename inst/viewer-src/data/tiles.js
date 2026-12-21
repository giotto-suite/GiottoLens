// Tile fetching, decoding and the per-layer caches.
import { state } from '../core/state.js';
import { store } from '../core/store.ts';
import { PALETTES } from '../core/constants.js';
import { readTileColumns } from './parquet.ts';
import { decodePolygons } from './wkb.ts';
import { placePositions } from './place.ts';

// ── Tile visibility ───────────────────────────────────────────────────────────
// `size`: the spatial view in CSS pixels (ui/dom.js viewportSize())
export function visibleTiles(viewState, tiles, { width, height }) {
  const { target: [cx, cy], zoom } = viewState;
  const scale = Math.pow(2, zoom);
  const hw = (width  / 2) / scale;
  const hh = (height / 2) / scale;
  const vp = { xmin: cx - hw, xmax: cx + hw, ymin: cy - hh, ymax: cy + hh };
  return tiles.filter(t =>
    t.xmax > vp.xmin && t.xmin < vp.xmax && t.ymax > vp.ymin && t.ymin < vp.ymax
  );
}

// ── Polygon tile ──────────────────────────────────────────────────────────────
// Outlines as flat arrays for deck.gl binary layers. Row r of the tile is cell
// `tile.offset + r` (data/cells.ts), so no ID lookup is needed to colour or
// select it.
export async function fetchPolygonTile(tile, signal) {
  const cols = await readTileColumns(tile, ['geom'], signal);
  const polys = decodePolygons(cols.geom ?? []);
  placePositions(polys.positions, tile.m);
  return { ...polys, offset: tile.offset ?? 0 };
}

// ── Transcript tile ───────────────────────────────────────────────────────────
// Fetched and decoded in workers (data/tx-pool.js)
export { GENE_UNKNOWN } from './tx-decode.ts';
import { GENE_UNKNOWN } from './tx-decode.ts';
import { fetchTranscriptTile } from './tx-pool.js';
export { fetchTranscriptTile };

// ── Tile loading (onLoad callback avoids circular import with schedule.js) ────
// A transcript tile that failed is retried after this long
const RETRY_MS = 10000;

// Transcript points are decoded at the sampling stride the views need
// (data/schedule.js, data/tx-budget.ts); a tile cached at a coarser stride is
// fetched again when the view zooms in.
export const txStride = () => state.txStride;

// A load is aborted (abortTiles()) when its tile leaves the view: its queued
// or in-flight requests stop and it frees its place for tiles in view.
export async function loadTile(layerName, tile, onLoad) {
  const key = `${layerName}:${tile.index}`;
  const stride = layerName === 'transcripts' ? txStride() : 1;
  const cached = state.cache.get(key);
  if ((cached && !(cached.stride > stride)) || state.pending.has(key)) return;
  if (Date.now() - (state.failed.get(key) ?? -Infinity) < RETRY_MS) return;
  const ctl = new AbortController();
  state.pending.set(key, ctl);
  updateStatus();
  try {
    const data = layerName === 'polygons'
      ? await fetchPolygonTile(tile, ctl.signal)
      : await fetchTranscriptTile(tile, stride, ctl.signal);
    if (!ctl.signal.aborted) state.cache.set(key, data);
  } catch (e) {
    if (!ctl.signal.aborted) {
      console.warn(`Failed to load tile ${key}:`, e);
      // Polygon tiles are few and always retried
      if (layerName !== 'polygons') state.failed.set(key, Date.now());
    }
  } finally {
    // The tile may have left the view and come back: a newer load owns the key
    if (state.pending.get(key) === ctl) state.pending.delete(key);
    updateStatus();
    if (!ctl.signal.aborted) onLoad();
  }
}

// Abort the loads of tiles not in `keep` (a Set of keys). The status line is
// left alone when nothing was aborted, so it keeps 'ready' at boot.
export function abortTiles(keep) {
  let n = 0;
  for (const [key, ctl] of state.pending) {
    if (keep.has(key)) continue;
    state.pending.delete(key);
    ctl.abort();
    n++;
  }
  if (n) updateStatus();
}

// ── Transcript draw buffers ───────────────────────────────────────────────────
// One buffer per tile, rebuilt only when its inputs change (gene selection,
// palette, colour-all, zoom tier). A tile arriving costs only its own points,
// and deck.gl keeps the other tiles' GPU buffers.
let _drawKey = '';
export function invalidateTx() {
  const { genes, colorAll, txPalette } = store.getState();
  // With genes picked, tiles are thinned to the stride; otherwise they hold
  // every point decoded, and the stride only decides what is decoded
  _drawKey = `${genes.join(',')}|${colorAll}|${txPalette}|${genes.length ? state.txStride : ''}`;
}

export function txDrawTiles() {
  const out = [];
  for (const [k, entry] of state.cache) {
    if (!k.startsWith('transcripts:')) continue;
    if (entry.drawKey !== _drawKey) {
      entry.draw = buildTileDraw(entry);
      entry.drawKey = _drawKey;
    }
    if (entry.draw) out.push({ key: k, ...entry.draw });
  }
  return out;
}

function buildTileDraw({ pos, geneIdxs, stride: tileStride = 1 }) {
  const { genes, colorAll, txPalette } = store.getState();
  const selected  = new Set(genes.map(g => state.geneIndex.get(g)));
  const filtering = selected.size > 0;
  const useColor  = filtering || colorAll;
  const pal       = PALETTES[txPalette] ?? PALETTES[0];
  const n         = geneIdxs.length;
  // With every transcript shown, every point decoded, scrambled so any first
  // k are an even sample (data/tx-budget.ts drawCount()). With genes picked,
  // tiles holding finer samples than the stride needs (decoded when zoomed
  // in) are thinned to it.
  const stride    = filtering ? Math.max(1, Math.round(txStride() / tileStride)) : 1;
  const step      = filtering ? 0 : scrambleStep(n);
  let count = 0;
  for (let i = 0; i < n; i += stride)
    if (!filtering || selected.has(geneIdxs[i])) count++;
  if (!count) return null;
  const outPos    = new Float32Array(count * 2);
  const outColors = new Uint8Array(count * 4);
  let off = 0;
  for (let j = 0, r = 0; j < n; j += stride) {
    const i = step ? r : j, gi = geneIdxs[i];
    if (step && (r += step) >= n) r -= n;
    if (filtering && !selected.has(gi)) continue;
    outPos[off * 2]     = pos[i * 2];
    outPos[off * 2 + 1] = pos[i * 2 + 1];
    const c = !useColor ? [100, 180, 255] : gi === GENE_UNKNOWN ? [128, 128, 128] : pal[gi % pal.length];
    outColors[off * 4] = c[0]; outColors[off * 4 + 1] = c[1];
    outColors[off * 4 + 2] = c[2]; outColors[off * 4 + 3] = useColor ? 210 : 160;
    off++;
  }
  // `stride`: the points held are every stride-th of the tile's rows;
  // `scrambled`: in an order whose every prefix is an even sample
  return { length: count, pos: outPos, colors: outColors, stride: tileStride * stride, scrambled: !filtering };
}

// The step of a walk over n rows (r -> r + step mod n) that visits each once
// and spreads every prefix evenly: the golden ratio's share of n, made coprime
// with n. Rows are in Morton order, so evenly spread rows are evenly spread
// points.
export function scrambleStep(n) {
  if (n < 3) return 1;
  let s = Math.max(1, Math.round(n * 0.6180339887498949));
  const gcd = (a, b) => { while (b) [a, b] = [b, a % b]; return a; };
  while (gcd(s, n) !== 1) s++;
  return s;
}

function updateStatus() {
  const $s = document.getElementById('status');
  if ($s) $s.textContent = state.pending.size
    ? `loading ${state.pending.size} tile(s)…`
    : `${state.cache.size} tile(s) loaded`;
}
