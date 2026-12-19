// Commands from R (the LensViewer methods, and so the agent API). Each one
// maps onto store actions; nothing here holds state of its own.
import { state } from './state.js';
import { store, actions, getConfig } from './store.ts';
import { onMessage, sendToR } from './comms.js';
import { setViewState } from '../data/schedule.js';
import { fitZoom, viewportSize, withZoom } from '../ui/dom.js';
import { primeMask, decodeMask } from '../selection/rules.ts';
import { listPanels, openSpatialView } from '../panels/dock.ts';
import { listControls } from '../panels/tray.ts';
import { listDrawer } from '../panels/drawer.ts';
import { noteRuleSeq, syncRuleSeq } from '../selection/selection.ts';
import { SCALE_PRESETS, MAX_SCALE_COLORS } from '../render/colors.ts';
import { isItemKey, parseItemKey, needItems, primeItem, scaleKey, itemColumn } from '../data/items.ts';
import { startRegistration, registrationPayload } from '../ui/registration.ts';
import { apply, compose } from '../data/registration.ts';
import { THEMES } from '../ui/theme.ts';
import { setModule, isModule } from '../panels/modules.ts';
import { mainView, spatialViews, needView, viewById } from '../spatial/current.ts';
import { setViewSample } from '../spatial/view.ts';
import { samples } from '../render/samples.ts';

const LAYERS = ['poly', 'tx', 'annotations', 'img'];

// A field's kind and levels: a metadata column's from the payload, an item's
// once it is loaded (one that is not yet has none)
const fieldInfo = name => isItemKey(name) ? itemColumn(name) : state.metaInfo?.get(name);

// A view's camera plus the data-space box on screen (xmin, xmax, ymin, ymax)
function viewInfo(vs, view = mainView()) {
  const { width, height } = viewportSize(view);
  const s = Math.pow(2, vs.zoom), [cx, cy] = vs.target;
  return {
    target: [cx, cy], zoom: vs.zoom,
    bounds: [cx - width / 2 / s, cx + width / 2 / s, cy - height / 2 / s, cy + height / 2 / s],
  };
}

export function initRemote() {
  onMessage('get_state', () => ({
    config: { ...getConfig(), annotations: undefined, layout: undefined },
    panels: [...listPanels(), ...listControls(), ...listDrawer()],
    view: mainView()?.viewState ? viewInfo(mainView().viewState) : null,
    // Every open spatial view (adr/0046): its id, rule source and sample
    views: spatialViews().filter(v => v.viewState).map(v => ({ id: v.id, source: v.source,
      sample: v.sample == null ? null : samples()[v.sample]?.name ?? null, ...viewInfo(v.viewState, v) })),
    n_cells: state.cells?.n ?? 0,
    selected: store.getState().selection.count,
    metadata: state.metaInfo ? [...state.metaInfo.keys()] : [],
  }));

  onMessage('set_rule', ({ source, rule, replace, combine, seq }) => {
    if (seq != null) noteRuleSeq(seq);   // applied with the recompute these changes start
    if (combine) actions.setCombine(combine);
    if (rule?.kind === 'ids' && state.cells) primeMask(rule, decodeMask(rule.params.mask, state.cells.n));
    if (replace) actions.setRules(rule ? { [source]: rule } : {});
    else actions.setRule(source, rule ?? null);
    return { selected: store.getState().selection.count };
  });

  onMessage('rule_seq', ({ seq }) => { if (seq != null) syncRuleSeq(seq); });

  // `view`: a view's id (the main view by default). `sample`: a giottoMulti's
  // sample to show (fits the camera to it; `""` shows them all), before any
  // camera given
  onMessage('set_view', ({ view: id, target, zoom, bounds, sample }) => {
    const view = needView(id);
    if (sample != null) setViewSample(view, sample === '' ? null : sample);
    let vs = { ...view.viewState };
    if (bounds) {
      const [xmin, xmax, ymin, ymax] = bounds;
      vs.target = [(xmin + xmax) / 2, (ymin + ymax) / 2, 0];
      vs = withZoom(vs, fitZoom(xmax - xmin, ymax - ymin, viewportSize(view)) - 0.2);
    }
    if (target) vs.target = [target[0], target[1], 0];
    if (zoom != null) vs = withZoom(vs, zoom);
    setViewState(vs, view);
    return viewInfo(vs, view);
  });

  // A metadata column or an item key; R sends an item's file with it
  onMessage('set_color_by', async ({ column, item }) => {
    if (column != null && isItemKey(column)) {
      if (!parseItemKey(column)) throw new Error(`'${column}' is not an item key`);
      await (item ? primeItem(column, item) : needItems([column]));
    } else if (column != null && !state.metaInfo?.has(column)) throw new Error(`no metadata column '${column}'`);
    actions.setColorBy(column ?? null);
  });

  onMessage('set_layer', ({ name, show, alpha }) => {
    if (!LAYERS.includes(name)) throw new Error(`layer must be one of ${LAYERS.join(', ')}`);
    actions.setLayer(name, { ...(show != null && { show }), ...(alpha != null && { alpha }) });
  });

  onMessage('set_category_style', ({ column, all, styles, reset }) => {
    const name = column ?? store.getState().colorBy;
    if (name == null) throw new Error('no column given and cells are not colored by one');
    const col = fieldInfo(name);   // kind and levels: no need to load it
    if (!col) throw new Error(`no metadata column '${name}'`);
    if (col.kind !== 'categorical') throw new Error(`'${name}' is not categorical`);
    const levels = col.levels ?? [];
    const check = (st, where) => {
      if (st.color != null && !(Array.isArray(st.color) && st.color.length === 3 &&
          st.color.every(v => Number.isInteger(v) && v >= 0 && v <= 255)))
        throw new Error(`${where}: color must be three integers 0-255`);
      if (st.alpha != null && !(typeof st.alpha === 'number' && st.alpha >= 0 && st.alpha <= 1))
        throw new Error(`${where}: alpha must be a number in [0, 1]`);
      if (st.show != null && typeof st.show !== 'boolean')
        throw new Error(`${where}: show must be TRUE or FALSE`);
      const out = {};
      if (st.color != null) out.color = st.color;
      if (st.alpha != null) out.alpha = st.alpha;
      if (st.show != null) out.show = st.show;
      return out;
    };
    const unknown = Object.keys(styles ?? {}).filter(l => !levels.includes(l));
    if (unknown.length) throw new Error(`not categories of '${name}': ${unknown.join(', ')}`);
    if (reset) actions.resetCategoryStyles(name);
    const patch = {};
    if (all) { const a = check(all, 'all'); for (const l of levels) patch[l] = { ...a }; }
    for (const [l, st] of Object.entries(styles ?? {})) patch[l] = { ...(patch[l] ?? {}), ...check(st, l) };
    if (Object.keys(patch).length) actions.setCategoryStyles(name, patch);
    return { column: name };
  });

  onMessage('set_color_scale', ({ column, style, preset, colors, reverse, midpoint, limits, reset }) => {
    const field = column ?? store.getState().colorBy;
    if (field == null) throw new Error('no column given and cells are not colored by one');
    const col = fieldInfo(field);
    if (!col) throw new Error(`no metadata column '${field}'`);
    if (col.kind !== 'continuous') throw new Error(`'${field}' is not continuous`);
    // Expression items share one scale
    const name = scaleKey(field);
    if (preset != null && preset !== 'custom' && !(preset in SCALE_PRESETS))
      throw new Error(`preset must be one of ${Object.keys(SCALE_PRESETS).join(', ')}`);
    if (colors != null && !(Array.isArray(colors) && colors.length >= 2 && colors.length <= MAX_SCALE_COLORS &&
        colors.every(c => Array.isArray(c) && c.length === 3 && c.every(v => Number.isInteger(v) && v >= 0 && v <= 255))))
      throw new Error(`colors must be 2 to ${MAX_SCALE_COLORS} colors`);
    if (reverse != null && typeof reverse !== 'boolean') throw new Error('reverse must be TRUE or FALSE');
    if (style != null && style !== 'divergent' && style !== 'sequential')
      throw new Error("style must be 'divergent' or 'sequential'");
    if (midpoint != null && midpoint !== 'auto' && !(typeof midpoint === 'number' && Number.isFinite(midpoint)))
      throw new Error('midpoint must be a number');
    if (limits != null && limits !== 'auto' && !(Array.isArray(limits) && limits.length === 2 &&
        limits.every(v => typeof v === 'number' && Number.isFinite(v)) && limits[0] < limits[1]))
      throw new Error('limits must be c(low, high) with low < high');
    if (reset) actions.resetColorScale(name);
    const patch = {};
    if (style != null) patch.style = style;
    if (midpoint != null) patch.midpoint = midpoint === 'auto' ? null : midpoint;
    if (limits != null) patch.limits = limits === 'auto' ? null : limits;
    if (colors != null) { patch.preset = 'custom'; patch.colors = colors; }
    else if (preset != null) patch.preset = preset;
    if (reverse != null) patch.reverse = reverse;
    if (patch.preset === 'custom' && !patch.colors && !store.getState().colorScales[name]?.colors)
      throw new Error("preset 'custom' needs colors");
    if (Object.keys(patch).length) actions.setColorScale(name, patch);
    return { column: name };
  });

  // An outline's color, width and opacity from R, the ones given
  const outlinePatch = ({ color, width, alpha }) => {
    if (color != null && !(Array.isArray(color) && color.length === 3 &&
        color.every(v => Number.isInteger(v) && v >= 0 && v <= 255)))
      throw new Error('color must be three integers 0-255');
    if (width != null && !(typeof width === 'number' && width >= 0.01 && width <= 20))
      throw new Error('width must be a number in [0.01, 20]');
    if (alpha != null && !(typeof alpha === 'number' && alpha >= 0 && alpha <= 1))
      throw new Error('alpha must be a number in [0, 1]');
    return { ...(color != null && { color }), ...(width != null && { width }), ...(alpha != null && { alpha }) };
  };
  onMessage('set_outline', d => { actions.setOutline(outlinePatch(d)); });
  onMessage('set_annotation_style', ({ names, ...d }) => {
    if (names != null && typeof names !== 'boolean') throw new Error('names must be TRUE or FALSE');
    actions.setAnnotOutline(outlinePatch(d));
    if (names != null) actions.setAnnotNames(names);
  });

  onMessage('set_selection_color', ({ color, reset }) => {
    if (!reset && !(Array.isArray(color) && color.length === 3 &&
        color.every(v => Number.isInteger(v) && v >= 0 && v <= 255)))
      throw new Error('color must be three integers 0-255');
    actions.setSelectionColor(reset ? null : color);
  });

  onMessage('set_module', ({ module }) => {
    if (module != null && !isModule(module)) throw new Error(`no module '${module}'`);
    setModule(module ?? null);
  });

  onMessage('set_theme', ({ theme, reset }) => {
    if (!reset && !THEMES.includes(theme)) throw new Error(`theme must be one of ${THEMES.join(', ')}`);
    actions.setTheme(reset ? null : theme);
  });

  onMessage('set_mark', ({ mark, reset }) => {
    if (!state.manifest?.layers?.cells) throw new Error('the viewer has no cells');
    actions.setCellMark(reset ? null : mark);
  });

  onMessage('set_image', ({ name, show, color, contrast }) => {
    const img = store.getState().images[name];
    if (!img) throw new Error(`no image '${name}'`);
    if (img.rgb && (color || contrast))
      throw new Error(`'${name}' is an RGB image; it has no colour or contrast to set`);
    actions.setImage(name, { ...(show != null && { show }), ...(color && { color }),
      ...(contrast && { contrast }) });
  });

  // Start, change or drop the registration of an image; `mode` true enters
  // the landmark tool. Landmarks give `fixed` in data coordinates or
  // `fixed_ref` in reference pixels; `alignment` (image pixels → reference
  // pixels, as [a, b, c, d, e, f]) places the image before any fit. Returns
  // the registration as R keeps it
  onMessage('set_registration', ({ image, reference, landmarks, alignment, reset, mode }) => {
    if (reset) {
      actions.setRegistration(null);
      if (store.getState().mode === 'landmark') actions.setMode('pan');
      return registrationPayload(null);
    }
    const reg = store.getState().registration;
    const name = image ?? reg?.image;
    if (!name) throw new Error('no image is being registered; give `image`');
    const same = reg?.image === name;
    const ref = reference !== undefined ? reference : same ? reg.reference : null;
    const refT = ref ? state.images?.get(ref)?.transform : null;
    if ((alignment || landmarks?.some(l => l.fixed_ref)) && !refT)
      throw new Error('alignment and keypoints are in reference pixels; give `reference`');
    const lms = landmarks?.map(l => ({ moving: l.moving ?? null,
      fixed: l.fixed_ref ? apply(refT, l.fixed_ref) : l.fixed ?? null }));
    startRegistration(name, ref, {
      base: alignment ? compose(refT, alignment) : undefined,
      landmarks: lms ?? (same ? reg.landmarks : undefined),
    });
    if (mode === true) actions.setMode('landmark');
    if (mode === false && store.getState().mode === 'landmark') actions.setMode('pan');
    return registrationPayload(store.getState().registration);
  });

  onMessage('set_genes', ({ genes }) => {
    const names = (genes ?? []).filter(g => state.geneIndex.has(g));
    actions.clearGenes();
    actions.addGenes(names);
    return { matched: names.length };
  });

  // Another spatial view beside the main one, showing `sample` (a
  // giottoMulti's) or what the view it is opened from shows
  onMessage('add_view', async ({ sample }) => {
    const id = openSpatialView();
    // The dock mounts a panel's content after adding it: a few frames
    let view = viewById(id);
    for (let i = 0; !view && i < 60; i++) {
      await new Promise(r => requestAnimationFrame(r));
      view = viewById(id);
    }
    if (!view) throw new Error('no spatial view could be opened');
    if (sample != null) setViewSample(view, sample === '' ? null : sample);
    return { id };
  });

  onMessage('screenshot', ({ view: id } = {}) => {
    const view = needView(id);
    view.deck.redraw('screenshot');
    return { png: view.canvas.toDataURL('image/png') };
  });

  // A short log of what the user did, for R and agents to read back
  const log = (action, detail) => sendToR('log', { action, detail });
  store.subscribe(s => s.rules, (rules, prev) => {
    for (const src of new Set([...Object.keys(rules), ...Object.keys(prev)]))
      if (rules[src] !== prev[src]) log(rules[src] ? 'select' : 'clear', { source: src, kind: rules[src]?.kind ?? null });
  });
  store.subscribe(s => s.colorBy, c => log('color_by', { column: c }));
  store.subscribe(s => s.images, (imgs, prev) => {
    for (const [name, v] of Object.entries(imgs))
      if (prev[name] && v.show !== prev[name].show) log('image', { name, show: v.show });
  });
  store.subscribe(s => s.combine, c => log('combine', { mode: c }));
  store.subscribe(s => s.annotations.length, n => log('annotations', { count: n }));
}
