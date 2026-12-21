// Tile scheduling: which tiles are in view, eviction, and load order.
// Anything that moves a camera goes through setViewState() so tiles load.
// Tiles follow every open spatial view from one cache: a tile is kept while
// any view shows it, and a view showing one sample plans that sample's tiles
// only (adr/0046). With no view open nothing loads.
import { state } from '../core/state.js';
import { spatialView, spatialViews, viewTiles } from '../spatial/current.ts';
import { store } from '../core/store.ts';
import { TRANSCRIPT_ZOOM_THRESHOLD, MAX_TRANSCRIPT_TILES } from '../core/constants.js';
import { drawsPolygons, polygonsOn, cellsInView } from '../render/marks.ts';
import { widen, nearestFirst, trimPolygons } from './poly-cache.ts';
import { tileCache } from '../perf/hooks.ts';
import { visibleTiles, loadTile, abortTiles, invalidateTx } from './tiles.js';
import { TX_STRIDES, budgeted, txShare, shareStride } from './tx-budget.ts';
import { requestRender } from '../render/schedule.js';
import { updateScalebar, viewportSize } from '../ui/dom.js';
import { viewCellCount } from '../render/samples.ts';

const txTier = vs => Math.min(3, Math.max(0, Math.floor(vs.zoom - TRANSCRIPT_ZOOM_THRESHOLD)));

export function updateTiles() {
  const views = spatialViews().filter(v => v.viewState);
  if (!views.length) return;
  const { layers } = store.getState();
  const txLayer   = state.manifest.layers.transcripts;
  const cellLayer = state.manifest.layers.cells;
  const cached    = tileCache();
  const polyTiles = new Map(), txTiles = new Map();
  const txViews   = [];
  for (const view of views) {
    const viewState = view.viewState, size = viewportSize(view);
    const cellTiles = cellLayer ? viewTiles(view, cellLayer.tiles) : [];
    // Outline tiles from half a zoom level before polygons are drawn
    // (render/marks.ts drawsPolygons()), the cells in view counted there too
    const ahead    = { ...viewState, zoom: viewState.zoom + 0.5 };
    const wantPoly = layers.poly.show && cellLayer?.geometry &&
      drawsPolygons(ahead.zoom, viewCellCount(view),
        polygonsOn(store.getState().cellMark), cellsInView(visibleTiles(ahead, cellTiles, size)));
    // with a margin around the view, nearest the center first (data/poly-cache.ts)
    if (wantPoly) {
      const ts = cached ? nearestFirst(visibleTiles(viewState, cellTiles, widen(size)), viewState.target)
        : visibleTiles(viewState, cellTiles, size);
      for (const t of ts) if (!polyTiles.has(t.index)) polyTiles.set(t.index, t);
    }
    if (layers.tx.show && txLayer && viewState.zoom >= TRANSCRIPT_ZOOM_THRESHOLD) {
      txViews.push(view);
      for (const t of visibleTiles(viewState, viewTiles(view, txLayer.tiles), size)) txTiles.set(t.index, t);
    }
  }
  // One decode stride for all views: the finest any of them needs, so a tile
  // is decoded once (a coarser view thins it further). With every transcript
  // shown, the budget's (data/tx-budget.ts); with genes picked, the zoom tier's.
  const strideOf = budgeted()
    ? v => shareStride(txShare(v, v.viewState.zoom))
    : v => TX_STRIDES[txTier(v.viewState)];
  const stride = Math.min(...(txViews.length ? txViews : views).map(strideOf));
  if (stride !== state.txStride) { state.txStride = stride; invalidateTx(); }
  const inScope   = new Set([
    ...[...polyTiles.keys()].map(i => `polygons:${i}`),
    ...[...txTiles.keys()].map(i => `transcripts:${i}`),
  ]);

// polygon tiles out of scope stay cached up to a size (data/poly-cache.ts)
  for (const key of state.cache.keys()) {
    if (inScope.has(key) || (cached && key.startsWith('polygons:'))) continue;
    state.cache.delete(key);
  }
  if (cached) trimPolygons(state.cache, inScope);

  abortTiles(inScope);

  requestRender();

  for (const t of polyTiles.values())
    loadTile('polygons', t, requestRender);

  if (txViews.length) {
    // Nearest to a view's centre first
    const dist = t => Math.min(...txViews.map(({ viewState: { target: [cx, cy] } }) =>
      Math.hypot((t.xmin + t.xmax) / 2 - cx, (t.ymin + t.ymax) / 2 - cy)));
    const txPending = [...state.pending.keys()].filter(k => k.startsWith('transcripts:')).length;
    [...txTiles.values()]
      .filter(t => !(state.cache.get(`transcripts:${t.index}`)?.stride <= stride) && !state.pending.has(`transcripts:${t.index}`))
      .sort((a, b) => dist(a) - dist(b))
      .slice(0, MAX_TRANSCRIPT_TILES - txPending)
      .forEach(t => loadTile('transcripts', t, () => { requestRender(); updateTiles(); }));
  }
}

// The last view closed: loads in flight stop. A view closed by hand also lets
// go of the tiles it had (`release`); one replaced by a layout restore keeps
// them for the view that takes its place.
export function abortAllTiles({ release = false } = {}) {
  clearTimeout(state.tileTimer);
  abortTiles(new Set());
  if (release) state.cache.clear();
}

// Debounced tile update for continuous camera moves (pan, zoom)
export function scheduleTiles(delay = 150) {
  clearTimeout(state.tileTimer);
  state.tileTimer = setTimeout(updateTiles, delay);
}

// Run `fn(view, viewState)` after each setViewState() (the saved camera)
const viewHooks = new Set();
export function onSetView(fn) { viewHooks.add(fn); }

// Jump a view's camera (fit, zoom-to-annotation, R; by default the view last
// pressed in) and load what is now in view
export function setViewState(viewState, view = spatialView()) {
  if (!view) return;
  viewHooks.forEach(fn => fn(view, viewState));
  view.viewState = viewState;
  view.deck.setProps({ viewState });
  updateScalebar(view);
  updateTiles();
}
