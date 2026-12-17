// Builds the spatial view's deck.gl layers from the store and runtime state.
// Called once per frame at most, through render/schedule.js, for the open
// view (spatial/current.ts).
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
import { prefs } from '../core/prefs.ts';
import { setHoverTargets } from '../ui/cell-hover.ts';
import { liveView } from '../selection/live.ts';
import { SolidPolygonLayer, ScatterplotLayer, PathLayer, PolygonLayer, TextLayer } from 'deck.gl';
import { imageLayer } from './image-layer.ts';
import { Matrix4 } from '@math.gl/core';
import { currentTransform, matrix4 } from '../data/registration.ts';
import { landmarkLayers } from './landmarks.ts';
import { labelPoint } from '../ui/annot-geom.ts';
import { editedAnnotation, editedRing, handles, closeRing, annotHandleHover,
  VERTEX_LAYER, MIDPOINT_LAYER } from '../ui/annot-edit.ts';
import { landmarkHover, renderRegPane, registering } from '../ui/registration.ts';
import { DataFilterExtension } from '@deck.gl/extensions';
import { canvasColor } from '../ui/theme.ts';

// deck.gl compares `data` by reference: a new object each render means
// re-triangulating every polygon and re-uploading every buffer. Build each
// binary data object once per underlying array.
const _memo = new WeakMap();
// The outline level drawn last (data/simplify.ts lodLevel())
let _lodTol = null;
// The level each polygon tile shows: { tol, level } (render/poly-swap.ts)
const _shown = new WeakMap();
// Polygon tiles that change level in one frame
const SWAPS_PER_FRAME = 1;
// Above this zoom speed (levels a second) tiles keep the level they show,
// while it is within HOLD_MAX_PX screen pixels of the outlines in full
const HOLD_ZOOM_SPEED = 2;
const HOLD_MAX_PX = 2;
// Outlines narrower than this (pixels) are not drawn, except with cells selected
const MIN_OUTLINE_PX = 0.1;
let _lastZoom = null, _lastT = 0;
// Per-tile dot data of the cells whose outlines are not drawn yet, by tile
// index, kept per colour array. Not in _memo: `colors` is also the key of the
// whole-table dot data there.
const _tileDots = new WeakMap();
// The annotations' parts as PolygonLayer data, per annotations array
const _annotParts = new WeakMap();
// The whole cell table as runs for ui/cell-hover.ts: its tiles, each with its
// box, where they cover every cell; else one run
function allCellRuns(tiles, n) {
  if (!tiles?.length) return [{ offset: 0, n }];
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

function modelMatrixOf(name, img, reg) {
  if (!reg || reg.image !== name) return img.modelMatrix;
  return once(reg, () => new Matrix4(matrix4(currentTransform(reg))));
}

// The live brush layer's data and extension, kept for the drag
let _live = null;
function liveLayerProps(values, dims, gate) {
  if (_live?.values !== values || _live.gate !== gate) _live = {
    values, gate,
    data: { length: state.cells.n, attributes: {
      getPosition: { value: state.cellPositions, size: 2 },
      getFilterValue: { value: values, size: dims },
      ...(gate && { getFilterCategory: { value: gate, size: 1 } }),
    } },
    extensions: [new DataFilterExtension({ filterSize: dims, categorySize: gate ? 1 : 0 })],
  };
  return { data: _live.data, extensions: _live.extensions };
}

export function renderLayers(view) {
  const viewState = view?.viewState;
  if (!viewState) return;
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
  if (s.layers.img.show && s.layers.img.alpha > 0 && state.images) {
    const shown = [...state.images].filter(([name]) => s.images[name]?.show &&
      !(regOn && name === reg.image && !reg.preview));
    for (const [name, img] of [...shown.filter(([, i]) => i.rgb), ...shown.filter(([, i]) => !i.rgb)])
      layers.push(imageLayer('img-' + img.entry.url, img, s.images[name],
        modelMatrixOf(name, img, reg), s.layers.img.alpha));
  }

  const onHoverCell = idxOf => info => {
    if (!info.picked || info.index < 0) { hideCellTooltip(); return; }
    showCellTooltip(idxOf(info.index), info.x, info.y);
  };

  // The cells drawn as marks, for their tooltip (ui/cell-hover.ts)
  setHoverTargets(null);
  if (s.layers.poly.show && s.layers.poly.alpha > 0 && state.cells) {
    const cellLayer = state.manifest.layers.cells;
    const geometry  = !!cellLayer.geometry;
    // Cells with polygons draw them (render/marks.ts drawsPolygons()), and
    // their mark where they do not
    const mark      = drawnMark(cellLayer, s.cellMark);
    const mode      = drawMode();
    const inView    = geometry ? visibleTiles(viewState, cellLayer.tiles, viewportSize(view)) : [];
    const polygons  = geometry && drawsPolygons(viewState.zoom, state.cells.n,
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
    const tol       = _lodTol = mode === 'simplified' ? lodLevel(viewState.zoom, _lodTol) : 0;
    noteLod(loaded.length ? tol : 0);

    // Levels are built in workers (data/poly-levels.ts); a tile keeps the level
    // it shows until the one wanted is built, and one tile a frame changes
    // level, nearest the center first (render/poly-swap.ts)
    const [cx, cy] = viewState.target;
    const dist = t => Math.hypot((t.xmin + t.xmax) / 2 - cx, (t.ymin + t.ymax) / 2 - cy);
    loaded.sort(([a], [b]) => dist(a) - dist(b));
    // during a fast zoom, tiles that show a level keep it
    const now = performance.now();
    const speed = _lastZoom == null || now <= _lastT ? 0
      : Math.abs(viewState.zoom - _lastZoom) / ((now - _lastT) / 1000);
    _lastZoom = viewState.zoom;
    _lastT = now;
    const picked = pickLevels(loaded.map(([, d]) => {
      const sh = _shown.get(d);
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
      _shown.set(d, { tol: picked.tols[i], level: p });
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
    const ext   = state.manifest.extent;
    const share = dotShare(state.cells.n, (ext.xmax - ext.xmin) * (ext.ymax - ext.ymin), viewState.zoom,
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
        data: once(colors, () => ({ length: state.cells.n, attributes: {
          getPosition:    { value: state.cellPositions, size: 2 },
          getFillColor:   { value: colors, size: 4, normalized: true },
          getFilterValue: { value: ranks, size: 1 },
        } })),
        opacity: s.layers.poly.alpha,
        onHover: onHoverCell(i => i),
      }));
      hoverRuns.push(...allCellRuns(cellLayer.tiles, state.cells.n));
    }
    if (hoverRuns.length)
      setHoverTargets({ runs: hoverRuns, radius: markRadius(mark, viewState.zoom, geometry),
        ranks: share < 1 ? ranks : null, share });

    const selStyle = {
      getFillColor: [...s.selectionColor, 180], getLineColor: selColor,
      stroked: !(polygons || outlines), getLineWidth: 1, lineWidthUnits: 'pixels',
      getRadius: polygons || outlines ? 1.5 : 3, radiusUnits: 'pixels', radiusMinPixels: 1,
    };
    const positions = live ? live.base : state.selPositions;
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
        ...liveLayerProps(values, dims, gate),
        ...selStyle,
        filterRange: dims === 1 ? box[0] : box,
        ...(gate && { filterCategories: [1] }),
      }));
    }
  }

  // Transcript points
  const txSampleEl = view.el.txSample;
  if (!inOverview && s.layers.tx.show && s.layers.tx.alpha > 0) {
    const tier = Math.min(3, Math.max(0, state.txZoomTier));
    const label = ['1/16', '1/4', null, null][tier];
    if (txSampleEl) txSampleEl.textContent = label ? `tx ${label}` : '';
    const radius = Math.max(0.5, Math.min(1.5, viewState.zoom - TRANSCRIPT_ZOOM_THRESHOLD + 0.5));
    for (const tx of txDrawTiles()) {
      layers.push(new ScatterplotLayer({
        id: `tx-${tx.key}`,
        data: once(tx.pos, () => ({ length: tx.length, attributes: {
          getPosition:  { value: tx.pos,    size: 2 },
          getFillColor: { value: tx.colors, size: 4, normalized: true },
        } })),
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
    const shown = drag ? s.annotations.map(a => a.id === drag.id ? { ...a, polys: [[closeRing(drag.ring)]] } : a) : s.annotations;
    // One polygon per part, with its holes; a part picks as its annotation
    let parts = _annotParts.get(shown);
    if (!parts) {
      parts = shown.flatMap(a => a.polys.map(rings => ({ id: a.id, rings })));
      _annotParts.set(shown, parts);
    }
    layers.push(new PolygonLayer({
      id: 'annotations',
      data: parts,
      getPolygon: d => d.rings,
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
      getPosition: d => labelPoint(d.polys),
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

  // Landmarks of the image being registered, on the reference
  if (regOn) layers.push(...landmarkLayers(reg, 'fixed', state.landmarkDrag, landmarkHover('fixed')));

  // In-progress drawing
  const path = (id, d, color, width = 2) => new PathLayer({
    id, data: [d], getPath: p => p, getColor: color, getWidth: width,
    widthUnits: 'pixels', widthMinPixels: 1,
  });
  if (state.rectStart && state.rectPreview) {
    const [x0, y0] = state.rectStart, [x1, y1] = state.rectPreview;
    layers.push(path('rect-preview', [[x0,y0],[x1,y0],[x1,y1],[x0,y1],[x0,y0]], canvasColor('pick')));
  }
  if (state.drawRing.length >= 1) {
    const preview = state.drawRing.length >= 2 ? [...state.drawRing, state.drawRing[0]] : state.drawRing;
    layers.push(path('draw-ring', preview, canvasColor('pick')));
    layers.push(new ScatterplotLayer({
      id: 'draw-verts', data: state.drawRing, getPosition: d => d,
      getFillColor: canvasColor('pick'), getRadius: 4, radiusUnits: 'pixels',
    }));
  }
  if (state.txLassoRing?.length >= 2)
    layers.push(path('tx-lasso-completed', [...state.txLassoRing, state.txLassoRing[0]], canvasColor('guide'), 1.5));
  if (state.lassoRing.length >= 2)
    layers.push(path('lasso-ring', [...state.lassoRing, state.lassoRing[0]],
      canvasColor(s.mode === 'txlasso' ? 'guide' : 'lasso'), 1.5));

  if (s.mode === 'brush' && state.brushPos) {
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

  if (state.rulerStart && state.rulerEnd) {
    layers.push(path('ruler-line', [state.rulerStart, state.rulerEnd], canvasColor('guide'), 1.5));
    layers.push(new ScatterplotLayer({
      id: 'ruler-points', data: [state.rulerStart, state.rulerEnd], getPosition: d => d,
      getFillColor: canvasColor('guide'), getRadius: 3, radiusUnits: 'pixels',
    }));
  }

  view.deck.setProps({ layers });
  renderRegPane();
}
