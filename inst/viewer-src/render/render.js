// Builds a spatial view's deck.gl layers from the store and runtime state.
// Called once per frame at most, through render/schedule.js, for each open
// view (spatial/current.ts). A view showing one sample draws its cells,
// tiles, transcripts and images only; a stroke or measurement in progress is
// drawn in the view it is made in (adr/0046).
import { state } from '../core/state.js';
import { store, actions } from '../core/store.ts';
import { TRANSCRIPT_ZOOM_THRESHOLD, POLYGON_ZOOM_THRESHOLD } from '../core/constants.js';
import { txDrawTiles, visibleTiles } from '../data/tiles.js';
import { lodLevel } from '../data/simplify.ts';
import { levelOf } from '../data/poly-levels.ts';
import { pickLevels, levelErrorPx } from './poly-swap.ts';
// @ts-ignore: plain JS module
import { requestRender } from './schedule.js';
import { drawMode, noteSwaps, noteLodPx, noteLod } from '../perf/hooks.ts';
import { viewportSize } from '../ui/dom.js';
import { showCellTooltip, hideCellTooltip } from '../ui/tooltip.js';
import { cellMarkLayer, drawnMark, polygonsOn, drawsPolygons, cellsInView, outlineScale, markRadius, dotShare, cellRanks } from './marks.ts';
import { budgeted, txShare, drawCount } from '../data/tx-budget.ts';
import { prefs } from '../core/prefs.ts';
import { setHoverTargets } from '../ui/cell-hover.ts';
import { liveView } from '../selection/live.ts';
import { samplePositions } from '../selection/selection.ts';
import { SolidPolygonLayer, ScatterplotLayer, PathLayer, PolygonLayer, TextLayer } from 'deck.gl';
import { imageLayer } from './image-layer.ts';
import { Matrix4 } from '@math.gl/core';
import { currentTransform, matrix4 } from '../data/registration.ts';
import { landmarkLayers } from './landmarks.ts';
import { editedAnnotation, editedRing, handles, closeRing, annotHandleHover,
  VERTEX_LAYER, MIDPOINT_LAYER } from '../ui/annot-edit.ts';
import { landmarkHover, renderRegPane, registering } from '../ui/registration.ts';
import { DataFilterExtension } from '@deck.gl/extensions';
import { canvasColor } from '../ui/theme.ts';
import { mainView, viewTiles } from '../spatial/current.ts';
import { viewCellRange, viewCellCount, viewExtent, imageInView, txTileSample } from './samples.ts';

// deck.gl compares `data` by reference: a new object each render means
// re-triangulating every polygon and re-uploading every buffer. Build each
// binary data object once per underlying array.
const _memo = new WeakMap();
// Per view: the outline level drawn last (data/simplify.ts lodLevel()), the
// level each polygon tile shows ({ tol, level }, render/poly-swap.ts) and the
// zoom of its last frame, for its zoom speed
const _perView = new WeakMap();
const viewMemo = view => {
  let m = _perView.get(view);
  if (!m) _perView.set(view, m = { lodTol: null, shown: new WeakMap(), lastZoom: null, lastT: 0 });
  return m;
};
// Polygon tiles that change level in one frame
const SWAPS_PER_FRAME = 1;
// Above this zoom speed (levels a second) tiles keep the level they show,
// while it is within HOLD_MAX_PX screen pixels of the outlines in full
const HOLD_ZOOM_SPEED = 2;
const HOLD_MAX_PX = 2;
// Outlines narrower than this (pixels) are not drawn, except with cells selected
const MIN_OUTLINE_PX = 0.1;
// Per-tile dot data of the cells whose outlines are not drawn yet, by tile
// index, kept per colour array. Not in _memo: `colors` is also the key of the
// whole-table dot data there.
const _tileDots = new WeakMap();
// The cells a view draws as runs for ui/cell-hover.ts: its tiles, each with
// its box, where they cover every cell; else one run
function allCellRuns(tiles, n, from = 0) {
  if (!tiles?.length || from) return [{ offset: from, n }];
  return once(tiles, () => {
    let sum = 0;
    for (const t of tiles) sum += t.n ?? 0;
    return sum === n && tiles.every(t => t.offset != null) ? tiles : [{ offset: 0, n }];
  });
}
function once(key, make) {
  let v = _memo.get(key);
  if (!v) { v = make(); _memo.set(key, v); }
  return v;
}

// The image being registered draws with the registration's transform
// Where an annotation's name goes: the mean of its ring's vertices, the
// closing one left out
function annotCenter(ring) {
  const n = ring.length > 1 && ring[0][0] === ring.at(-1)[0] && ring[0][1] === ring.at(-1)[1]
    ? ring.length - 1 : ring.length;
  let x = 0, y = 0;
  for (let i = 0; i < n; i++) { x += ring[i][0]; y += ring[i][1]; }
  return [x / n, y / n];
}

function modelMatrixOf(name, img, reg) {
  if (!reg || reg.image !== name) return img.modelMatrix;
  return once(reg, () => new Matrix4(matrix4(currentTransform(reg))));
}

// The live brush layer's data and extension, kept for the drag; its data per
// cell range, one for each view's sample
let _live = null;
function liveLayerProps(values, dims, gate, from, to) {
  if (_live?.values !== values || _live.gate !== gate) _live = {
    values, gate, data: new Map(),
    extensions: [new DataFilterExtension({ filterSize: dims, categorySize: gate ? 1 : 0 })],
  };
  const key = `${from}:${to}`;
  let data = _live.data.get(key);
  if (!data) _live.data.set(key, data = { length: to - from, attributes: {
    getPosition: { value: state.cellPositions.subarray(from * 2, to * 2), size: 2 },
    getFilterValue: { value: values.subarray(from * dims, to * dims), size: dims },
    ...(gate && { getFilterCategory: { value: gate.subarray(from, to), size: 1 } }),
  } });
  return { data, extensions: _live.extensions };
}

// A range of the whole cell table as mark data: built once per colour array
// and range
const _rangeData = new WeakMap();
function cellRangeData(colors, ranks, from, to) {
  let m = _rangeData.get(colors);
  if (!m) _rangeData.set(colors, m = new Map());
  const key = `${from}:${to}`;
  let d = m.get(key);
  if (!d) m.set(key, d = { length: to - from, attributes: {
    getPosition:    { value: state.cellPositions.subarray(from * 2, to * 2), size: 2 },
    getFillColor:   { value: colors.subarray(from * 4, to * 4), size: 4, normalized: true },
    getFilterValue: { value: ranks.subarray(from, to), size: 1 },
  } });
  return d;
}

export function renderLayers(view) {
  const viewState = view?.viewState;
  if (!viewState) return;
  const memo = viewMemo(view);
  const s = store.getState();
  const layers = [];
  const inOverview = viewState.zoom < TRANSCRIPT_ZOOM_THRESHOLD;
  const outlines   = viewState.zoom >= POLYGON_ZOOM_THRESHOLD;
  const sel        = s.selection;
  const live       = liveView();

  // Images, under everything else, RGB first. A hidden image is left out
  // rather than made invisible, so its tiles stop loading. While an image is
  // registered it has its own pane, and shows here only as a preview
  const reg = s.registration;
  const regOn = registering();
  const regView = view === mainView();   // an image is registered in the main view
  if (s.layers.img.show && s.layers.img.alpha > 0 && state.images) {
    const shown = [...state.images].filter(([name, img]) => s.images[name]?.show &&
      imageInView(view, img.entry) && !(regOn && regView && name === reg.image && !reg.preview));
    for (const [name, img] of [...shown.filter(([, i]) => i.rgb), ...shown.filter(([, i]) => !i.rgb)])
      layers.push(imageLayer('img-' + img.entry.url, img, s.images[name],
        modelMatrixOf(name, img, reg), s.layers.img.alpha));
  }

  const onHoverCell = idxOf => info => {
    if (!info.picked || info.index < 0) { hideCellTooltip(); return; }
    showCellTooltip(idxOf(info.index), info.x, info.y, view);
  };

  // The cells drawn as marks, for their tooltip (ui/cell-hover.ts)
  setHoverTargets(view, null);
  if (s.layers.poly.show && s.layers.poly.alpha > 0 && state.cells) {
    const cellLayer = state.manifest.layers.cells;
    const geometry  = !!cellLayer.geometry;
    // Cells with polygons draw them (render/marks.ts drawsPolygons()), and
    // their mark where they do not
    const mark      = drawnMark(cellLayer, s.cellMark);
    const mode      = drawMode();
    const [from, to] = viewCellRange(view);
    const inView    = geometry ? visibleTiles(viewState, viewTiles(view, cellLayer.tiles), viewportSize(view)) : [];
    const polygons  = geometry && drawsPolygons(viewState.zoom, viewCellCount(view),
      polygonsOn(s.cellMark), cellsInView(inView));
    const tiles     = polygons ? inView : [];
    const loaded    = tiles.map(t => [t, state.cache.get(`polygons:${t.index}`)]).filter(([, d]) => d);
    const colors    = state.cellColors;
    const mask      = sel.mask;
    const colored   = s.colorBy != null && colors && state.cellFill;
    const fillA     = state.cellFill;
    // outline style from the store (set_outline); selected cells draw 1 px wider
    const lineColor = [...s.outline.color, Math.round(s.outline.alpha * 255)];
    const lineWidth = s.outline.width;
    const selWidth  = lineWidth + 1;
    const selColor  = [...s.selectionColor, 255];
    const lineKey   = lineColor.join(',') + ';' + selColor.join(',');
    // outlines simplified by zoom (data/simplify.ts)
    const tol       = memo.lodTol = mode === 'simplified' ? lodLevel(viewState.zoom, memo.lodTol) : 0;
    noteLod(loaded.length ? tol : 0);

    // Levels are built in workers (data/poly-levels.ts); a tile keeps the level
    // it shows until the one wanted is built, and one tile a frame changes
    // level, nearest the center first (render/poly-swap.ts)
    const [cx, cy] = viewState.target;
    const dist = t => Math.hypot((t.xmin + t.xmax) / 2 - cx, (t.ymin + t.ymax) / 2 - cy);
    loaded.sort(([a], [b]) => dist(a) - dist(b));
    // during a fast zoom, tiles that show a level keep it
    const now = performance.now();
    const speed = memo.lastZoom == null || now <= memo.lastT ? 0
      : Math.abs(viewState.zoom - memo.lastZoom) / ((now - memo.lastT) / 1000);
    memo.lastZoom = viewState.zoom;
    memo.lastT = now;
    const picked = pickLevels(loaded.map(([, d]) => {
      const sh = memo.shown.get(d);
      return { shown: sh?.level ?? null, shownTol: sh?.tol ?? null, want: tol, ready: levelOf(d, tol) };
    }), SWAPS_PER_FRAME, speed > HOLD_ZOOM_SPEED, Math.pow(2, viewState.zoom), HOLD_MAX_PX);
    noteSwaps(picked.swaps);
    noteLodPx(levelErrorPx(picked.tols, Math.pow(2, viewState.zoom)));
    if (picked.deferred) requestRender();
    const drawn = new Set();
    // Outlines fade in as cells grow on screen (render/marks.ts outlineScale());
    // no outline layer while they are too narrow to see and nothing is selected
    const fade  = outlineScale(cellLayer, viewState.zoom);
    const lines = fade > 0 && (lineWidth * fade >= MIN_OUTLINE_PX || sel.count > 0);

    loaded.forEach(([t, d], i) => {
      const p = picked.use[i];
      if (!p) return;
      memo.shown.set(d, { tol: picked.tols[i], level: p });
      drawn.add(t.index);
      const off = d.offset;
      const fillData = once(p, () => ({ length: p.length, startIndices: p.startIndices,
        attributes: { getPolygon: { value: p.positions, size: 2 }, indices: p.indices } }));
      const lineData = once(p.positions, () => ({ length: p.length, startIndices: p.startIndices,
        attributes: { getPath: { value: p.positions, size: 2 } } }));
      layers.push(new SolidPolygonLayer({
        id: `poly-fill-${t.index}`, data: fillData, _normalize: false,
        getFillColor: (_, { index }) => {
          if (!colored) return [255, 255, 255, 20];
          const k = (off + index) * 4;
          return [colors[k], colors[k + 1], colors[k + 2], fillA[off + index]];
        },
        opacity: s.layers.poly.alpha, pickable: true,
        onHover: onHoverCell(i => off + i),
        updateTriggers: { getFillColor: [s.metaVersion, s.colorBy] },
      }));
      if (lines) {
        layers.push(new PathLayer({
          id: `poly-line-${t.index}`, data: lineData,
          getColor: (_, { index }) => mask && mask[off + index] ? selColor : lineColor,
          getWidth: (_, { index }) => mask && mask[off + index] ? selWidth : lineWidth,
          widthUnits: 'pixels', widthScale: fade, widthMinPixels: 0,
          opacity: s.layers.poly.alpha,
          updateTriggers: { getColor: [sel.version, lineKey], getWidth: [sel.version, lineWidth] },
        }));
      }
    });

    // Cells of the tiles in view whose outlines are not drawn yet, as a dot or their mark
    const hoverRuns = [];
    // Cells as marks thinned to `dot_density` (render/marks.ts dotShare())
    const ext   = viewExtent(view);
    const share = dotShare(to - from, (ext.xmax - ext.xmin) * (ext.ymax - ext.ymin), viewState.zoom,
      prefs().dot_density);
    const ranks = cellRanks(state.cells.n);
    let tileDots = colors ? _tileDots.get(colors) : null;
    if (colors && !tileDots) _tileDots.set(colors, tileDots = new Map());
    for (const t of tileDots ? tiles : []) {
      const off = t.offset ?? 0, n = t.n ?? 0;
      if (!n || drawn.has(t.index)) continue;
      let data = tileDots.get(t.index);
      if (!data) {
        data = { length: n, attributes: {
          getPosition:  { value: state.cellPositions.subarray(off * 2, (off + n) * 2), size: 2 },
          getFillColor: { value: colors.subarray(off * 4, (off + n) * 4), size: 4, normalized: true },
          getFilterValue: { value: ranks.subarray(off, off + n), size: 1 },
        } };
        tileDots.set(t.index, data);
      }
      layers.push(cellMarkLayer({ mark, zoom: viewState.zoom, data, id: `-${t.index}`, trueSize: geometry,
        share, opacity: s.layers.poly.alpha, onHover: onHoverCell(i => off + i) }));
      hoverRuns.push(t);
    }

    // Cells drawn from the cell table, as a dot or their mark, where no
    // outlines are drawn
    if (!polygons) {
      layers.push(cellMarkLayer({
        mark, zoom: viewState.zoom, trueSize: geometry, share,
        data: from === 0 && to === state.cells.n
          ? once(colors, () => ({ length: state.cells.n, attributes: {
            getPosition:    { value: state.cellPositions, size: 2 },
            getFillColor:   { value: colors, size: 4, normalized: true },
            getFilterValue: { value: ranks, size: 1 },
          } }))
          : cellRangeData(colors, ranks, from, to),
        opacity: s.layers.poly.alpha,
        onHover: onHoverCell(i => from + i),
      }));
      hoverRuns.push(...allCellRuns(cellLayer.tiles, to - from, from));
    }
    if (hoverRuns.length)
      setHoverTargets(view, { runs: hoverRuns, radius: markRadius(mark, viewState.zoom, geometry),
        ranks: share < 1 ? ranks : null, share });

    const selStyle = {
      getFillColor: [...s.selectionColor, 180], getLineColor: selColor,
      stroked: !(polygons || outlines), getLineWidth: 1, lineWidthUnits: 'pixels',
      getRadius: polygons || outlines ? 1.5 : 3, radiusUnits: 'pixels', radiusMinPixels: 1,
    };
    const positions = samplePositions(live ? live.base : state.selPositions, view.sample);
    if (positions?.length) {
      layers.push(new ScatterplotLayer({
        id: 'selected-cells',
        data: once(positions, () => ({ length: positions.length / 2,
          attributes: { getPosition: { value: positions, size: 2 } } })),
        ...selStyle,
      }));
    }
    // A panel's brush being dragged (adr/0013): every cell, filtered on the
    // GPU to those in the box (and passing the other rules, `gate`). Its
    // buffers are uploaded once per drag; a move changes only the range.
    if (live?.box) {
      const { values, dims, gate, box } = live;
      layers.push(new ScatterplotLayer({
        id: `selected-live-${dims}-${gate ? 1 : 0}`,
        ...liveLayerProps(values, dims, gate, from, to),
        ...selStyle,
        filterRange: dims === 1 ? box[0] : box,
        ...(gate && { filterCategories: [1] }),
      }));
    }
  }

  // Transcript points
  const txSampleEl = view.el.txSample;
  if (!inOverview && s.layers.tx.show && s.layers.tx.alpha > 0) {
    // The share of the points drawn: the budget's (data/tx-budget.ts), else
    // the zoom tier's stride
    const share = budgeted() ? txShare(view, viewState.zoom) : 1 / state.txStride;
    const label = share >= 1 ? '' : budgeted() ? `${+(share * 100).toPrecision(2)}%` : `1/${state.txStride}`;
    if (txSampleEl) txSampleEl.textContent = label && `tx ${label}`;
    const radius = Math.max(0.5, Math.min(1.5, viewState.zoom - TRANSCRIPT_ZOOM_THRESHOLD + 0.5));
    for (const tx of txDrawTiles()) {
      if (view.sample != null && txTileSample(Number(tx.key.slice(12))) !== view.sample) continue;
      layers.push(new ScatterplotLayer({
        id: `tx-${tx.key}`,
        data: once(tx.pos, () => ({ length: tx.length, attributes: {
          getPosition:  { value: tx.pos,    size: 2 },
          getFillColor: { value: tx.colors, size: 4, normalized: true },
        } })),
        // A scrambled tile draws its first points: the budget's share of them
        ...(tx.scrambled && { numInstances: drawCount(share, tx) }),
        opacity: s.layers.tx.alpha,
        getRadius: radius, radiusUnits: 'pixels', radiusMinPixels: 0.5,
      }));
    }
  } else if (txSampleEl) {
    txSampleEl.textContent = '';
  }

  // Annotations; the one being edited (ui/annot-edit.ts) with its handles,
  // and drawn with the ring being dragged
  if (s.layers.annotations.show && s.layers.annotations.alpha > 0 && s.annotations.length > 0) {
    const selId = s.selectedAnnotId;
    const { color, width, alpha } = s.annotOutline;
    const pick = canvasColor('pick');
    const drag  = state.annotDrag;
    const shown = drag ? s.annotations.map(a => a.id === drag.id ? { ...a, coords: closeRing(drag.ring) } : a) : s.annotations;
    layers.push(new PolygonLayer({
      id: 'annotations',
      data: shown,
      getPolygon: d => d.coords,
      filled: true,
      getFillColor: d => d.id === selId ? canvasColor('pick', 50) : [...color, 25],
      stroked: true,
      getLineColor: d => d.id === selId ? pick : [...color, Math.round(alpha * 255)],
      getLineWidth: d => d.id === selId ? Math.max(width, 2) : width,
      lineWidthUnits: 'pixels', lineWidthMinPixels: 0.01,
      opacity: s.layers.annotations.alpha,
      pickable: true,
      onClick: ({ object }) => actions.selectAnnotation(object?.id === selId ? null : object?.id ?? null),
      updateTriggers: { getFillColor: [selId, color, pick], getLineColor: [selId, color, alpha, pick],
        getLineWidth: [selId, width] },
    }));
    // Names at each shape's vertex mean, in the outline's color
    if (s.annotNames) layers.push(new TextLayer({
      id: 'annotation-names',
      data: shown,
      getPosition: d => annotCenter(d.coords),
      getText: d => d.name,
      getColor: d => d.id === selId ? pick : [...color, 255],
      getSize: 12, sizeUnits: 'pixels',
      fontFamily: 'monospace', characterSet: 'auto',
      background: true, getBackgroundColor: canvasColor('label-bg'), backgroundPadding: [3, 1],
      opacity: s.layers.annotations.alpha,
      updateTriggers: { getColor: [selId, color, pick] },
    }));
    const edited = editedAnnotation();
    if (edited) {
      const { vertices, midpoints } = handles(editedRing(edited), viewState.zoom);
      const handle = (id, data, fill, radius) => new ScatterplotLayer({
        id, data, getPosition: d => d.pos, getFillColor: fill, getLineColor: pick,
        stroked: true, getLineWidth: 1.5, lineWidthUnits: 'pixels', getRadius: radius, radiusUnits: 'pixels',
        pickable: true, onHover: annotHandleHover,
      });
      layers.push(handle(MIDPOINT_LAYER, midpoints, canvasColor('pick', 60), 3.5),
                  handle(VERTEX_LAYER, vertices, canvasColor('handle'), 5));
    }
  }

  // Landmarks of the image being registered, on the reference, in the view
  // it is registered in
  if (regOn && regView) layers.push(...landmarkLayers(reg, 'fixed', state.landmarkDrag, landmarkHover('fixed')));

  // In-progress drawing, in the view drawn in; measurements in the one
  // measured in
  const path = (id, d, color, width = 2) => new PathLayer({
    id, data: [d], getPath: p => p, getColor: color, getWidth: width,
    widthUnits: 'pixels', widthMinPixels: 1,
  });
  const drawing = state.drawView === view.id, measuring = state.measureView === view.id;
  if (drawing && state.rectStart && state.rectPreview) {
    const [x0, y0] = state.rectStart, [x1, y1] = state.rectPreview;
    layers.push(path('rect-preview', [[x0,y0],[x1,y0],[x1,y1],[x0,y1],[x0,y0]], canvasColor('pick')));
  }
  if (drawing && state.drawRing.length >= 1) {
    const preview = state.drawRing.length >= 2 ? [...state.drawRing, state.drawRing[0]] : state.drawRing;
    layers.push(path('draw-ring', preview, canvasColor('pick')));
    layers.push(new ScatterplotLayer({
      id: 'draw-verts', data: state.drawRing, getPosition: d => d,
      getFillColor: canvasColor('pick'), getRadius: 4, radiusUnits: 'pixels',
    }));
  }
  if (measuring && state.txLassoRing?.length >= 2)
    layers.push(path('tx-lasso-completed', [...state.txLassoRing, state.txLassoRing[0]], canvasColor('guide'), 1.5));
  if (drawing && state.lassoRing.length >= 2)
    layers.push(path('lasso-ring', [...state.lassoRing, state.lassoRing[0]],
      canvasColor(s.mode === 'txlasso' ? 'guide' : 'lasso'), 1.5));

  if (drawing && s.mode === 'brush' && state.brushPos) {
    layers.push(new ScatterplotLayer({
      id: 'brush-cursor',
      data: [state.brushPos], getPosition: d => d,
      getFillColor: canvasColor('lasso', state.brushDown ? 30 : 10),
      getLineColor: canvasColor('lasso', 180),
      stroked: true, filled: true,
      getLineWidth: 1.5, lineWidthUnits: 'pixels',
      getRadius: s.brushRadius / Math.pow(2, viewState.zoom),
      updateTriggers: { getFillColor: state.brushDown },
    }));
  }

  if (measuring && state.rulerStart && state.rulerEnd) {
    layers.push(path('ruler-line', [state.rulerStart, state.rulerEnd], canvasColor('guide'), 1.5));
    layers.push(new ScatterplotLayer({
      id: 'ruler-points', data: [state.rulerStart, state.rulerEnd], getPosition: d => d,
      getFillColor: canvasColor('guide'), getRadius: 3, radiusUnits: 'pixels',
    }));
  }

  view.deck.setProps({ layers });
  if (regView) renderRegPane();
}
