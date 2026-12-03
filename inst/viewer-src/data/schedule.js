// Tile scheduling: which tiles are in view, eviction, and load order.
// Anything that moves the camera goes through setViewState() so tiles load.
// Tiles follow the spatial view; with none open nothing loads.
import { state } from '../core/state.js';
import { spatialView } from '../spatial/current.ts';
import { store } from '../core/store.ts';
import { TRANSCRIPT_ZOOM_THRESHOLD, POLYGON_ZOOM_THRESHOLD, MAX_TRANSCRIPT_TILES } from '../core/constants.js';
import { drawnMark } from '../render/marks.ts';
import { widen, nearestFirst, trimPolygons } from './poly-cache.ts';
import { drawMode, tileCache } from '../perf/hooks.ts';
import { visibleTiles, loadTile, abortTiles, invalidateTx, txStride } from './tiles.js';
import { requestRender } from '../render/schedule.js';
import { updateScalebar, viewportSize } from '../ui/dom.js';

export function updateTiles(viewState) {
  const view = spatialView();
  if (!view || !viewState) return;
  view.viewState = viewState;
  const newTier = Math.min(3, Math.max(0, Math.floor(viewState.zoom - TRANSCRIPT_ZOOM_THRESHOLD)));
  if (newTier !== state.txZoomTier) { state.txZoomTier = newTier; invalidateTx(); }
  const { layers } = store.getState();
  const size      = viewportSize(view);
  const txLayer   = state.manifest.layers.transcripts;
  const cellLayer = state.manifest.layers.cells;
  const wantTx    = layers.tx.show && txLayer && viewState.zoom >= TRANSCRIPT_ZOOM_THRESHOLD;
  // Outline tiles in view at every zoom when the cells have polygons
  // (adr/0010); with a mark set, from half a zoom level below outline zoom
  // ('centroids': from half a zoom level below outline zoom; perf/hooks.ts)
  const marked    = !!drawnMark(cellLayer, store.getState().cellMark) || drawMode() === 'centroids';
  const wantPoly  = layers.poly.show && cellLayer?.geometry &&
    (!marked || viewState.zoom >= POLYGON_ZOOM_THRESHOLD - 0.5);
  // with a margin around the view, nearest the center first (data/poly-cache.ts)
  const cached    = tileCache();
  const polyTiles = !wantPoly ? [] : cached
    ? nearestFirst(visibleTiles(viewState, cellLayer.tiles, widen(size)), viewState.target)
    : visibleTiles(viewState, cellLayer.tiles, size);
  const txTiles   = wantTx ? visibleTiles(viewState, txLayer.tiles, size) : [];
  const inScope   = new Set([
    ...polyTiles.map(t => `polygons:${t.index}`),
    ...txTiles.map(t => `transcripts:${t.index}`),
  ]);

  // polygon tiles out of scope stay cached up to a size (data/poly-cache.ts)
  for (const key of state.cache.keys()) {
    if (inScope.has(key) || (cached && key.startsWith('polygons:'))) continue;
    state.cache.delete(key);
  }
  if (cached) trimPolygons(state.cache, inScope);

  abortTiles(inScope);

  requestRender();

  for (const t of polyTiles)
    loadTile('polygons', t, requestRender);

  if (wantTx) {
    const [cx, cy] = viewState.target;
    const txPending = [...state.pending.keys()].filter(k => k.startsWith('transcripts:')).length;
    const stride = txStride();
    txTiles
      .filter(t => !(state.cache.get(`transcripts:${t.index}`)?.stride <= stride) && !state.pending.has(`transcripts:${t.index}`))
      .sort((a, b) =>
        Math.hypot((a.xmin+a.xmax)/2 - cx, (a.ymin+a.ymax)/2 - cy) -
        Math.hypot((b.xmin+b.xmax)/2 - cx, (b.ymin+b.ymax)/2 - cy)
      )
      .slice(0, MAX_TRANSCRIPT_TILES - txPending)
      .forEach(t => loadTile('transcripts', t, vs => { requestRender(); updateTiles(vs); }));
  }
}

// The view closed: loads in flight stop. A view closed by hand also lets go
// of the tiles it had (`release`); one replaced by a layout restore keeps
// them for the view that takes its place.
export function abortAllTiles({ release = false } = {}) {
  clearTimeout(state.tileTimer);
  abortTiles(new Set());
  if (release) state.cache.clear();
}

// Debounced tile update for continuous camera moves (pan, zoom)
export function scheduleTiles(viewState, delay = 150) {
  clearTimeout(state.tileTimer);
  state.tileTimer = setTimeout(() => updateTiles(viewState), delay);
}

// Run `fn(viewState)` after each setViewState() (the saved camera)
const viewHooks = new Set();
export function onSetView(fn) { viewHooks.add(fn); }

// Jump the camera (fit, zoom-to-annotation) and load what is now in view
export function setViewState(viewState) {
  const view = spatialView();
  if (!view) return;
  viewHooks.forEach(fn => fn(viewState));
  view.viewState = viewState;
  view.deck.setProps({ viewState });
  updateScalebar(view);
  updateTiles(viewState);
}
