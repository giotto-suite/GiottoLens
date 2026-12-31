// A spatial view as a dock panel (adr/0023): the deck.gl canvas, its tools,
// HUD, scalebar, overview and overlays, built here and kept by reference, so the panel
// can move, close and open again. There can be several (adr/0046), each with
// its own Deck, camera and selection source, and with a giottoMulti the
// sample it shows; closing one finalizes its Deck and gives back its WebGL
// context, as the scatter panel does.
import { Deck, OrthographicView } from 'deck.gl';
import { createIcons, icons } from 'lucide';
import { state } from '../core/state.js';
import { store, actions } from '../core/store.ts';
// @ts-ignore: plain JS module
import { scheduleTiles, setViewState, abortAllTiles, updateTiles } from '../data/schedule.js';
// @ts-ignore: plain JS module
import { requestRender } from '../render/schedule.js';
// @ts-ignore: plain JS module
import { updateScalebar, fitZoom, dragPan, viewportSize } from '../ui/dom.js';
// @ts-ignore: plain JS module
import { attachInput, updateRulerLabel, updateTxConnector, forgetView } from '../ui/input.js';
// @ts-ignore: plain JS module
import { hideCellTooltip } from '../ui/tooltip.js';
import { attachCellHover } from '../ui/cell-hover.ts';
import { attachSlowNotice, noteMotion } from '../ui/slow-notice.ts';
import { attachRegistration, onMainView } from '../ui/registration.ts';
import { attachOverview } from '../ui/overview.ts';
import { spatialView, spatialViews, mainView, addSpatialView, removeSpatialView, viewById,
  viewSource, type SpatialView } from './current.ts';
import { samples, sampleIndex, viewExtent } from '../render/samples.ts';
import type { SavedView } from '../core/store.ts';
import type { PanelCtx, PanelHandle } from '../panels/dock.ts';
import { noteDeckMetrics } from '../perf/hooks.ts';
import { zoomedBy } from './zoom.ts';

const TEMPLATE = `
  <canvas class="deck-canvas"></canvas>
  <div class="reg-pane" data-el="regPane" style="display:none"><canvas class="reg-canvas" data-el="regCanvas"></canvas><div class="reg-pane-label reg-image-label" data-el="regLabel"></div></div>
  <div class="reg-pane-label reg-ref-label" data-el="regRefLabel"></div>
  <svg class="tx-connector"><line data-el="txLine" x1="0" y1="0" x2="0" y2="0" style="stroke: var(--canvas-guide)" stroke-width="1.5" display="none"/></svg>
  <div class="hud"><span class="hud-item" data-el="txSample"></span><span class="hud-item cursor-coords" data-el="coords"></span></div>
  <select class="sample-pick" data-el="samplePick" title="the sample this view shows (viewer$set_view(sample =))" style="display:none"></select>
  <div class="toolbar">
    <button class="tool-btn active" data-mode="pan" title="pan (or, with any tool, hold Space or drag with the middle button)"><i data-lucide="hand"></i></button>
    <button class="tool-btn" data-el="fit" title="zoom to fit"><i data-lucide="maximize-2"></i></button>
    <div class="tool-group" data-group="measure">
      <button class="tool-btn tool-group-btn" title="measure"><i data-lucide="pencil-ruler"></i></button>
      <div class="tool-submenu">
        <button class="tool-btn" data-mode="ruler" title="ruler"><i data-lucide="ruler"></i></button>
        <button class="tool-btn" data-mode="txlasso" title="transcript lasso — count genes in region"><i data-lucide="scan-search"></i></button>
        <button class="tool-btn" data-el="clearMeasure" title="clear measurements"><i data-lucide="circle-x"></i></button>
      </div>
    </div>
    <div class="tool-sep"></div>
    <div class="tool-group" data-group="draw">
      <button class="tool-btn tool-group-btn" title="draw"><i data-lucide="pen-tool"></i></button>
      <div class="tool-submenu">
        <button class="tool-btn" data-mode="poly" title="polygon"><i data-lucide="pentagon"></i></button>
        <button class="tool-btn" data-mode="rect" title="rectangle"><i data-lucide="square"></i></button>
        <button class="tool-btn" data-mode="freehand" title="freehand"><i data-lucide="spline"></i></button>
      </div>
    </div>
    <div class="tool-sep"></div>
    <div class="tool-group" data-group="select">
      <button class="tool-btn tool-group-btn" title="select"><i data-lucide="mouse-pointer-2"></i></button>
      <div class="tool-submenu">
        <button class="tool-btn" data-mode="lasso" title="lasso (Shift adds, Alt or Ctrl/Cmd subtracts)"><i data-lucide="lasso"></i></button>
        <button class="tool-btn" data-mode="brush" title="brush select ([ and ] resize; Shift adds, Alt or Ctrl/Cmd subtracts)"><i data-lucide="paintbrush-2"></i></button>
      </div>
    </div>
  </div>
  <div class="scalebar"><div class="scalebar-bar" data-el="scalebarBar"></div><span class="scalebar-label" data-el="scalebarLabel"></span></div>
  <div class="zoom-ctl">
    <button class="tool-btn" data-el="zoomOut" title="zoom out (−; viewer$set_view(zoom =))" aria-label="zoom out"><i data-lucide="minus"></i></button>
    <button class="tool-btn" data-el="zoomIn" title="zoom in (+; viewer$set_view(zoom =))" aria-label="zoom in"><i data-lucide="plus"></i></button>
  </div>
  <div class="shot-ctl">
    <button class="tool-btn screenshot" data-el="screenshot" title="save screenshot" aria-label="save screenshot"><i data-lucide="camera"></i></button>
  </div>
  <div class="ruler-label" data-el="ruler"></div>
  <div class="cell-tooltip" data-el="tooltip"></div>
  <div class="tx-lasso-panel" data-el="txPanel">
    <div class="tx-lasso-hdr"><span class="tx-lasso-title" data-el="txTitle"></span><button class="tx-lasso-close" data-el="txClose">×</button></div>
    <div class="tx-lasso-results" data-el="txResults"></div>
  </div>`;

// Each view's camera and sample are saved with the config, a moment after it
// stops moving
const viewTimers = new Map<string, ReturnType<typeof setTimeout>>();
const sampleName = (view: SpatialView): string | null =>
  view.sample == null ? null : samples()[view.sample]?.name ?? null;
export function saveView(view: SpatialView, viewState: any): void {
  clearTimeout(viewTimers.get(view.id));
  viewTimers.set(view.id, setTimeout(() => actions.setView(view.id, {
    target: [viewState.target[0], viewState.target[1]], zoom: viewState.zoom,
    ...(view.sample != null && { sample: sampleName(view) }),
  }), 250));
}

// A camera move from deck.gl's controller or a drag pan
function moveView(view: SpatialView, viewState: any): void {
  saveView(view, viewState);
  view.viewState = viewState;
  view.deck.setProps({ viewState });
  updateScalebar(view);
  updateRulerLabel();
  updateTxConnector();
  if (view === mainView()) onMainView(viewState);
  requestRender();
  scheduleTiles();
  noteMotion();
}

/** Moves the spatial view as deck.gl's controller does (perf/monitor.ts) */
export function driveView(viewState: any): void {
  const view = spatialView();
  if (view) moveView(view, viewState);
}

// The zoom buttons and keys: one doubling a step, eased over ZOOM_MS unless
// the system asks for reduced motion. A step while one runs starts from the
// step's end, so quick clicks add up.
const ZOOM_MS = 180;
const zoomAnims = new Map<string, { to: number; frame: number }>();
function zoomStep(view: SpatialView, steps: number): void {
  if (!view.viewState) return;
  const fromZoom = view.viewState.zoom;
  const zoomAnim = zoomAnims.get(view.id) ?? null;
  if (zoomAnim) cancelAnimationFrame(zoomAnim.frame);
  // The limits are the fitted view's: after a wheel zoom deck.gl's controller
  // hands back a view state with maxZoomX/maxZoomY in place of maxZoom
  const lim = view.initialViewState ?? {};
  const to = zoomedBy({ zoom: zoomAnim?.to ?? fromZoom, minZoom: view.viewState.minZoom ?? lim.minZoom,
    maxZoom: view.viewState.maxZoom ?? lim.maxZoom }, steps).zoom;
  if (to === fromZoom) { zoomAnims.delete(view.id); return; }
  // deck.gl draws at zoomX/zoomY when the view state has them, as the
  // controller's does after a wheel zoom or a drag: set all three
  const at = (zoom: number) => moveView(view, { ...view.viewState, zoom, zoomX: zoom, zoomY: zoom });
  if (matchMedia('(prefers-reduced-motion: reduce)').matches) {
    zoomAnims.delete(view.id);
    at(to);
    return;
  }
  const t0 = performance.now();
  const tick = (now: number) => {
    const t = Math.min(1, (now - t0) / ZOOM_MS);
    const ease = 1 - (1 - t) ** 3;
    at(fromZoom + (to - fromZoom) * ease);
    const a = zoomAnims.get(view.id);
    if (t < 1 && a) a.frame = requestAnimationFrame(tick); else zoomAnims.delete(view.id);
  };
  zoomAnims.set(view.id, { to, frame: requestAnimationFrame(tick) });
}

/** The view fitted to what it shows at the pane's size (the main view by default) */
export const fittedView = (view: SpatialView | null = mainView()): any => fitted(view);

// The view fitted to what it shows (its sample, else everything) at the
// pane's size
function fitted(view: SpatialView | null): any {
  const ext = viewExtent(view);
  const zoom = fitZoom(ext.xmax - ext.xmin, ext.ymax - ext.ymin, viewportSize(view ?? undefined)) - 0.3;
  return { target: [(ext.xmin + ext.xmax) / 2, (ext.ymin + ext.ymax) / 2, 0],
    zoom, minZoom: zoom - 2, maxZoom: zoom + 12 };
}

// A saved camera over the view's fitted one
const savedCamera = (view: SpatialView, saved: SavedView) =>
  ({ ...view.initialViewState, target: [saved.target[0], saved.target[1], 0], zoom: saved.zoom });

// Once the pane has a size: its saved camera, else the camera of the view it
// was opened from (`seed`), else (the only view, opened again) the camera the
// last one closed kept, else the fitted one
function start(view: SpatialView, seed: SavedView | null, seedSample: number | null): void {
  view.initialViewState = fitted(view);
  const views = store.getState().views;
  // A view given another sample before its first size fits to that sample
  const fromSeed = seed && view.sample === seedSample ? seed : null;
  const saved = views[view.id] ?? fromSeed ?? (spatialViews().length === 1 ? Object.values(views)[0] : undefined);
  setViewState(saved ? savedCamera(view, saved) : view.initialViewState, view);
}

/** Shows sample `name` in a view (null: all of them) and fits the camera to it */
export function setViewSample(view: SpatialView, name: string | null): void {
  const i = sampleIndex(name);
  if (name != null && i == null)
    throw new Error(`no sample '${name}'; samples: ${samples().map(s => s.name).join(', ') || 'none'}`);
  view.sample = i;
  (view.el.samplePick as HTMLSelectElement).value = i == null ? '' : String(i);
  if (!view.viewState) return;
  view.initialViewState = fitted(view);
  setViewState({ ...view.initialViewState }, view);
  saveView(view, view.viewState);
  requestRender();
}

/** Saved cameras and samples over the open views' (a restored config) */
export function restoreViews(views: Record<string, SavedView> | undefined): void {
  for (const [id, saved] of Object.entries(views ?? {})) {
    const view = viewById(id);
    if (!view) continue;
    view.sample = sampleIndex(saved.sample);
    (view.el.samplePick as HTMLSelectElement).value = view.sample == null ? '' : String(view.sample);
    if (!view.initialViewState) continue;
    view.initialViewState = fitted(view);
    setViewState(savedCamera(view, saved), view);
  }
}

export function createSpatialPanel(body: HTMLElement, ctx: PanelCtx): PanelHandle {
  // A view opened beside another starts where that one is looking, showing
  // the same sample
  const from = spatialView();
  const seed: SavedView | null = from?.viewState ? { target: from.viewState.target, zoom: from.viewState.zoom } : null;
  const root = document.createElement('div');
  root.className = 'spatial-pane';
  root.innerHTML = TEMPLATE;
  body.append(root);
  const el: Record<string, HTMLElement> = {};
  root.querySelectorAll<HTMLElement>('[data-el]').forEach(e => { el[e.dataset.el!] = e; });
  // Polygons-only launch: no transcript tools
  if (!state.manifest.layers.transcripts) root.querySelector('[data-mode="txlasso"]')?.remove();
  createIcons({ icons, root });

  const off = new AbortController();
  const canvas = root.querySelector('.deck-canvas') as HTMLCanvasElement;
  const saved = store.getState().views[ctx.id];
  const view: SpatialView = { id: ctx.id, source: viewSource(ctx.id),
    sample: saved ? sampleIndex(saved.sample) : from?.sample ?? null,
    root, canvas, deck: null, viewState: null, initialViewState: null,
    signal: off.signal, el, regDeck: null };
  view.deck = new Deck({
    canvas, width: '100%', height: '100%',
    views: new OrthographicView({ id: 'ortho', controller: true, flipY: false }),
    viewState: { target: [0, 0, 0], zoom: 0 }, controller: { doubleClickZoom: false },
    onViewStateChange: ({ viewState }: any) => moveView(view, viewState), layers: [],
    _onMetrics: (m: any) => noteDeckMetrics(m),
  } as any);
  addSpatialView(view);
  dragPan(canvas, () => view.viewState, (vs: any) => moveView(view, vs), { signal: off.signal });

  // A giottoMulti's samples: the view shows one or all of them
  const pick = el.samplePick as HTMLSelectElement;
  if (samples().length > 1) {
    pick.replaceChildren(new Option('all samples', ''),
      ...samples().map((s, i) => new Option(s.name, String(i))));
    pick.value = view.sample == null ? '' : String(view.sample);
    pick.style.display = '';
    pick.addEventListener('change', () => setViewSample(view, pick.value === '' ? null : samples()[+pick.value].name),
      { signal: off.signal });
  }

  el.fit.addEventListener('click', () => { if (view.viewState) setViewState({ ...fitted(view) }, view); });
  el.zoomIn.addEventListener('click', () => zoomStep(view, 1), { signal: off.signal });
  el.zoomOut.addEventListener('click', () => zoomStep(view, -1), { signal: off.signal });
  // + and - (= and _ on the same keys) zoom the view last pressed in too, but
  // not while typing, and not with Cmd/Ctrl: that is the browser's own zoom
  document.addEventListener('keydown', e => {
    const t = e.target as HTMLElement | null;
    if (spatialView() !== view) return;
    if (e.metaKey || e.ctrlKey || e.altKey || t?.closest?.('input, textarea, select, [contenteditable]')) return;
    if (e.key === '+' || e.key === '=') zoomStep(view, 1);
    else if (e.key === '-' || e.key === '_') zoomStep(view, -1);
  }, { signal: off.signal });
  el.screenshot.addEventListener('click', () => {
    const a = document.createElement('a');
    a.href = viewPng(view);
    a.download = `giottolens-${new Date().toISOString().slice(0, 19).replace(/[T:]/g, '-')}.png`;
    document.body.appendChild(a);
    a.click();
    document.body.removeChild(a);
  });

  attachInput(view);
  attachCellHover(view);
  attachSlowNotice(view);
  attachOverview(view, (vs: any) => moveView(view, vs));
  const detachReg = attachRegistration(view);

  // Started at its first size; resizes (dragging a sash, the panels toggle)
  // load what came into view
  const ro = new ResizeObserver(() => {
    const { width, height } = viewportSize(view);
    if (!width || !height) return;
    if (!view.viewState) { start(view, seed, from?.sample ?? null); return; }
    updateScalebar(view);
    requestRender();
    scheduleTiles(50);
  });
  ro.observe(root);

  return {
    destroy() {
      // A camera not saved yet goes with its view: a restore removes the view
      // the page started with, and its fitted camera would land on the restored one
      clearTimeout(viewTimers.get(view.id));
      const anim = zoomAnims.get(view.id);
      if (anim) { cancelAnimationFrame(anim.frame); zoomAnims.delete(view.id); }
      off.abort();
      ro.disconnect();
      detachReg();
      hideCellTooltip();
      const gl = view.deck?.device?.gl;
      view.deck?.finalize();
      gl?.getExtension('WEBGL_lose_context')?.loseContext();
      forgetView(view);
      removeSpatialView(view);
      // The others keep what they show; the last view's loads stop
      if (spatialViews().length) updateTiles(); else abortAllTiles();
      requestRender();
      root.remove();
    },
  };
}

// The view as a PNG data URL (the camera button, viewer$screenshot()), drawn
// on the pane's background: the canvas is transparent where nothing is drawn,
// so the frame alone looks blank around the marks
export function viewPng(view: SpatialView): string {
  view.deck.redraw('screenshot');
  const src = view.canvas;
  const out = document.createElement('canvas');
  out.width = src.width;
  out.height = src.height;
  const ctx = out.getContext('2d')!;
  for (let e: HTMLElement | null = src; e; e = e.parentElement) {
    const c = getComputedStyle(e).backgroundColor;
    if (c && c !== 'transparent' && !/^rgba\(.*,\s*0\)$/.test(c)) {
      ctx.fillStyle = c;
      ctx.fillRect(0, 0, out.width, out.height);
      break;
    }
  }
  ctx.drawImage(src, 0, 0);
  return out.toDataURL('image/png');
}
