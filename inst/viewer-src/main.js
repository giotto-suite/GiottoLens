import { state } from './core/state.js';
import { store, actions } from './core/store.ts';
import { acquire, initComms, onMessage, reportError, setHello } from './core/comms.js';
import { dataUrl } from './core/base.ts';
import { initGate } from './ui/gate.ts';
import { initRemote } from './core/remote.js';
import { invalidateTx } from './data/tiles.js';
import { loadCells } from './data/cells.ts';
import { setTransfer } from './data/parquet.ts';
import { setMetaInfo, prefetchColumns, pinColumns } from './data/meta.ts';
import { fieldColumn, fieldExists, needFields, isItemKey, scaleKey, setItemPins } from './data/items.ts';
import { openImage } from './data/images.ts';
import { ImagePool } from './data/img-pool.ts';
import { updateTiles, onSetView } from './data/schedule.js';
import { initSelection, recompute } from './selection/selection.ts';
import { onLive } from './selection/live.ts';
import { cellColorBuffer, columnScale } from './render/colors.ts';
import { initRenderScheduler, requestRender } from './render/schedule.js';
import { initAnnotations, generateAnnotId, nextAnnotName } from './ui/annotations.js';
import { initReleaseGuard } from './ui/release.js';
import { initSelectionBar, initRStatus, initPanelsToggle } from './ui/selbar.js';
import { initJobs } from './ui/jobs.ts';
import { initLog, logEntries } from './ui/log.ts';
import { initPerf } from './perf/monitor.ts';
import { onLevelReady } from './data/poly-levels.ts';
import { initRegistration } from './ui/registration.ts';
import { showStartPage } from './ui/start.ts';
import { initDock, refreshBuiltins, refreshCharts, pushPanel, removePanel, panelHandle } from './panels/dock.ts';
import { initTray, refreshControls, showControl, hideControl } from './panels/tray.ts';
import { initToolsRail } from './panels/tools.ts';
import { initDrawer, showDrawer, closeDrawer } from './panels/drawer.ts';
import { initModules, applyModule } from './panels/modules.ts';
import { initSaved, savedList } from './panels/saved.ts';
import { initAnalysis, analysisModel } from './panels/analysis.js';
import { workflowModel } from './panels/workflow.ts';
import { spatialView, spatialViews } from './spatial/current.ts';
import { initInput } from './ui/input.js';
import { saveView, restoreViews } from './spatial/view.ts';
import { applyTheme } from './ui/theme.ts';
import './ui/modal.ts';   // a dialog up makes the page behind it inert
import { initPersist, restoredConfig } from './core/persist.ts';
import { prefs, prefIsSet, applyPrefs, onPrefs } from './core/prefs.ts';
import { prefOutline, prefTxPalette, prefSelection } from './core/store.ts';
import { createIcons, icons } from 'lucide';

// Initialise lucide icons for the selection bar's buttons in the HTML.
// ES modules are deferred, so this runs after DOM is parsed.
createIcons({ icons });

const $status = msg => { document.getElementById('status').textContent = msg; };

// ── Cell colours ──────────────────────────────────────────────────────────────
// The colour-by field is a metadata column or an item (data/items.ts);
// expression items share one scale (scaleKey()), which their legend edits
function recolorCells() {
  if (!state.cells) return;
  const s = store.getState();
  const col = s.colorBy;
  const data = col ? fieldColumn(col) : undefined;
  // Keep the current colours while the field loads
  if (col && !data && fieldExists(col)) {
    needFields([col]).then(() => { if (store.getState().colorBy === col) recolorCells(); }, err => {
      if (store.getState().colorBy !== col) return;
      reportError(err, `cannot color by ${col}`);
      actions.setColorBy(null);
    });
    return;
  }
  const scale = col ? scaleKey(col) : null;
  const { colors, fill, legend } = cellColorBuffer(state.cells.n, data ?? null,
    col ? s.categoryStyles[col] : undefined, columnScale(scale, s.colorScales));
  if (legend?.type === 'continuous') legend.column = scale;
  state.cellColors  = colors;
  state.cellFill    = fill;
  state.colorLegend = legend;
  actions.bumpMeta();
}

// ── Images ────────────────────────────────────────────────────────────────────
// Opened in manifest order, then the ones R added after launch
// (session/images_added.json); the first is shown, and with a giottoMulti the
// first of each sample, so a view showing any sample has an image under it.
// Each sample's channels take the colours in the same order. One that fails
// to open is reported to R and left out.
const IMAGE_COLORS = [[64, 128, 255], [0, 255, 128], [255, 64, 64], [255, 200, 0], [255, 0, 255], [0, 255, 255]];
let imagePool = null;
const pool = () => (imagePool ??= new ImagePool());

function setImageDefaults(img, show) {
  const channels = [...state.images.values()].filter(i => !i.rgb && i.entry.sample === img.entry.sample).length;
  actions.setImage(img.entry.name, img.rgb ? { show, rgb: true } : {
    show, color: IMAGE_COLORS[(channels - 1) % IMAGE_COLORS.length], contrast: img.contrast,
  });
}

async function loadImages(entries) {
  state.images = new Map();
  const added = await fetch(dataUrl('session/images_added.json'), { cache: 'no-store' }).then(r => r.ok ? r.json() : [], () => []);
  entries = [...entries, ...(Array.isArray(added) ? added : [])];
  if (!entries.length) return;
  const opened = await Promise.allSettled(entries.map(e => openImage(e, pool(), state.manifest.extent)));
  const shown = new Set();   // samples with an image shown
  opened.forEach((r, i) => {
    if (r.status === 'rejected') { reportError(r.reason, `image '${entries[i].name}' is not shown`); return; }
    const img = r.value, first = !shown.has(img.entry.sample);
    shown.add(img.entry.sample);
    state.images.set(img.entry.name, img);
    setImageDefaults(img, first);
  });
}

// An image R adds after launch (LensViewer$add_image()): opened, shown, and
// listed in the images and register panels
async function addImage(entry) {
  if (state.images.has(entry.name)) throw new Error(`there is already an image '${entry.name}'`);
  const img = await openImage(entry, pool(), state.manifest.extent);
  state.images.set(img.entry.name, img);
  setImageDefaults(img, true);
  initRegistration();
  applyModule();   // the tray's controls, and a module that needed an image
  refreshControls(['layers', 'register']);
  return { name: img.entry.name, rgb: img.rgb };
}

// ── Bootstrap ─────────────────────────────────────────────────────────────────
async function main() {
  // The data is readable once R gives this window the viewer (adr/0028)
  initGate();
  $status('connecting to R…');
  await acquire();
  $status('loading manifest…');
  // Never from the cache: the file changes when R loads another object
  state.manifest = await fetch(dataUrl('session/manifest.json'), { cache: 'no-store' }).then(r => {
    if (!r.ok) throw new Error(`manifest.json not found (${r.status})`);
    return r.json();
  });
  // R loaded another object (set_object()): start over with its manifest
  onMessage('reload', () => location.reload());
  setHello({ load: state.manifest.load });
  if (state.manifest.empty) {
    showEmpty(state.manifest.project ?? null);
    return;
  }
  // Tile URLs are relative to this page so the viewer works behind a
  // path-prefixing proxy; fetch resolves them, but keep them absolute anyway
  for (const layer of Object.values(state.manifest.layers))
    for (const t of layer.tiles ?? []) {
      if (!t.url) continue;   // a cell chunk without polygons has no file
      t.url = dataUrl(t.url);
      if (t.file) t.file = dataUrl(t.file);
    }
  setTransfer(state.manifest.transfer ?? 'auto');
  const imagesLoaded = loadImages(state.manifest.images ?? []);

  const txLayer   = state.manifest.layers.transcripts;
  const cellLayer = state.manifest.layers.cells;
  state.geneIndex = new Map((txLayer?.genes ?? []).map((g, i) => [g, i]));
  // Points-only launch: transcripts are all there is to show
  if (txLayer && !cellLayer) actions.setLayer('tx', { show: true });

  if (cellLayer) {
    $status('loading cells…');
    state.cells = await loadCells(cellLayer);
    const { n, x, y } = state.cells;
    state.cellPositions = new Float32Array(n * 2);
    for (let i = 0; i < n; i++) { state.cellPositions[i * 2] = x[i]; state.cellPositions[i * 2 + 1] = y[i]; }
    recolorCells();
  }

  // ── Store subscriptions ───────────────────────────────────────────────────
  initRenderScheduler();
  initInput();   // the keyboard and the button's release, once for every view
  onLive(requestRender);
  initSelection();
  store.subscribe(s => s.colorBy, recolorCells);
  // The item or column colouring the cells stays loaded; an item goes to the
  // front of the colour-by menu's recent group
  setItemPins(() => [store.getState().colorBy].filter(isItemKey));
  pinColumns(() => [store.getState().colorBy].filter(c => c && !isItemKey(c)));
  store.subscribe(s => s.colorBy, c => { if (isItemKey(c)) actions.noteItem(c); });
  store.subscribe(s => s.categoryStyles, recolorCells);
  store.subscribe(s => s.colorScales, recolorCells);
  store.subscribe(s => s.layers, () => { invalidateTx(); updateTiles(); });
  store.subscribe(s => s.cellMark, () => updateTiles());
  onPrefs((next, prev) => {
    if (['polygons_max_cells', 'polygon_render_distance', 'draw_polygons']
        .some(k => next[k] !== prev[k]))
      updateTiles();
    if (next.dot_density !== prev.dot_density || next.overview !== prev.overview
        || next.theme !== prev.theme) requestRender();
  });
  store.subscribe(s => [s.genes, s.txPalette, s.colorAll], invalidateTx,
    { equalityFn: (a, b) => a.every((v, i) => v === b[i]) });
  followTheme();

  initAnnotations();
  initReleaseGuard();
  initSelectionBar();
  initJobs();
  initLog();
  initSaved(() => showControl('selection'));
  // The tray beside the dock, so the dock lays out at its own width
  initTray(document.getElementById('tray'));
  initDrawer(document.getElementById('drawer'));
  // The spatial view is a panel: the dock builds it (spatial/view.ts), and it
  // fits itself to the data once laid out
  initDock(document.getElementById('dock'));
  initModules();
  initPanelsToggle();
  initToolsRail(document.getElementById('tools-rail'));

  // ── R → viewer messages ───────────────────────────────────────────────────
  let metaCount = 0;
  onMessage('load_metadata', ({ columns }) => {
    // A reconnect re-sends the current metadata; keep the panels as they are
    if (!state.cells || !setMetaInfo(columns ?? [])) return;
    metaCount++;
    const colorBy = store.getState().colorBy;
    // A first launch colors by the first column of the color_by preference
    const first = !colorBy && !restoredConfig() && metaCount === 1
      ? prefs().color_by.split(',').map(c => c.trim()).find(c => c && state.metaInfo.has(c)) : null;
    if (first) actions.setColorBy(first);
    else if (colorBy && !isItemKey(colorBy) && !state.metaInfo.has(colorBy)) actions.setColorBy(null);
    else recolorCells();
    // Rules on metadata columns re-evaluate against the new columns
    recompute({ reset: true });
    refreshBuiltins();
    // Whatever the view and panels asked for loads first
    prefetchColumns();
  });

  // Analysis: the panel opens when R starts one (viewer$analysis())
  initAnalysis({ place: () => showDrawer('analysis') });
  onMessage('add_image', ({ entry }) => addImage(entry));

  onMessage('push_panel', pushPanel);
  onMessage('remove_panel', ({ id }) => { removePanel(id) || hideControl(id) || closeDrawer(id); });

  // R refuses taken names; one taken here since R last heard gets a default
  onMessage('push_polygons', ({ polygons }) => {
    const names = store.getState().annotations.map(a => a.name);
    actions.addAnnotations((polygons ?? []).map(p => {
      const name = p.name && !names.includes(p.name) ? p.name : nextAnnotName(names);
      names.push(name);
      return { id: generateAnnotId(), name, coords: p.coords };
    }));
  });

  // Before R can ask about images
  await imagesLoaded;
  applyModule();   // the images' section, the register panel and a saved module, now that images are open
  refreshControls(['layers']);
  initRegistration();

  initRemote();
  initPerf();
  onLevelReady(requestRender);
  // Preferences come before the saved config. A config field still holding
  // the old preference takes the new one.
  onMessage('preferences', applyPrefs);
  onPrefs((next, prev) => {
    const s = store.getState();
    if (JSON.stringify(s.outline) === JSON.stringify(prefOutline(prev))) actions.setOutline(prefOutline(next));
    if (s.txPalette === prefTxPalette(prev)) actions.setTxPalette(prefTxPalette(next));
    if (JSON.stringify(s.selectionColor) === JSON.stringify(prefSelection(prev)))
      actions.setSelectionColor(prefSelection(next));
    // Every spatial view's background (index.html .spatial-pane)
    document.documentElement.style.setProperty('--view-bg', prefIsSet('background') ? next.background : '');
    recolorCells();
  });
  // The saved config comes from R on connect ('restore'), over the defaults
  // set above, images included
  initPersist();
  // Saved cameras and samples replace the fitted ones (a view not laid out
  // yet starts from its own itself)
  store.persist.onFinishHydration(s => restoreViews(s.views));
  onSetView(saveView);
  store.persist.rehydrate();
  initComms();   // after every handler is registered

  $status('ready');
}

// The config's theme when set (set_theme()), else the preference
function followTheme() {
  let theme = null;
  const themeNow = () => {
    const t = store.getState().theme ?? prefs().theme;
    if (t === theme) return;
    const first = theme === null;
    theme = t;
    applyTheme(t);
    if (!first) { refreshCharts(); requestRender(); }
  };
  themeNow();
  store.subscribe(s => s.theme, themeNow);
  onPrefs(themeNow);
}

// No object loaded: the start page, to open a project and one of its
// snapshots (`project`: the project R has open), or wait for R to load one.
// It takes the theme preference: there is no config yet.
function showEmpty(project) {
  document.body.classList.add('empty');
  const host = document.createElement('div');
  host.className = 'start-host';
  document.getElementById('main-layout').prepend(host);
  showStartPage(host, project);
  initRStatus();
  initJobs();    // an import's progress (ui/import.ts)
  initLog();
  onMessage('preferences', applyPrefs);
  followTheme();
  initComms();
  $status('no object');
}

// Handles for tests and debugging from the browser console
window.__giottolens = { state, store, actions, dataUrl, panel: panelHandle, saved: savedList,
  analysis: analysisModel, workflow: workflowModel, get spatial() { return spatialView(); }, get views() { return spatialViews(); },
  get log() { return logEntries(); } };

main().catch(err => {
  $status('error: ' + err.message);
  initGate();
  initComms();   // so the error still reaches R
  reportError(err, 'boot');
});
