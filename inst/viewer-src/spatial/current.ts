// The spatial views on the page. Each is a dock panel (spatial/view.ts) that
// can be closed, so code that draws, moves a camera or reads a view asks here
// and does nothing when there is none. Every view shows the same cells, rules
// and colouring; each has its own camera and selection source, and with a
// giottoMulti may show one sample (adr/0023, adr/0045, adr/0046).

export interface SpatialView {
  id: string;                     // its panel id: 'spatial', 'spatial-2', ...
  source: string;                 // its selection source: 'spatial', 'spatial:<id>'
  sample: number | null;          // the sample it shows (manifest cells.samples index); null: all
  root: HTMLElement;              // .spatial-pane: the panel's content
  canvas: HTMLCanvasElement;
  deck: any;
  viewState: any;                 // null until the pane has a size
  initialViewState: any;          // fitted to what it shows (zoom to fit)
  signal: AbortSignal;            // aborted when the view closes; its listeners go with it
  el: Record<string, HTMLElement>; // its overlays by role ([data-el] in the template)
  regDeck: any;                   // the registered image's pane (ui/registration.ts)
}

const _views = new Map<string, SpatialView>();   // open views, in opening order
let _active: SpatialView | null = null;           // the one last pressed in

export const viewSource = (id: string): string => id === 'spatial' ? 'spatial' : `spatial:${id}`;
export const spatialViews = (): SpatialView[] => [..._views.values()];
export const viewById = (id: string | null | undefined): SpatialView | null => (id && _views.get(id)) || null;
export const viewOfCanvas = (canvas: HTMLCanvasElement): SpatialView | null =>
  spatialViews().find(v => v.canvas === canvas) ?? null;

// The main view: 'spatial' if open, else the first opened. R's commands act
// on it unless they name a view, and an image is registered in it.
export function mainView(): SpatialView | null {
  return _views.get('spatial') ?? _views.values().next().value ?? null;
}
// The view last pressed in, else the main one: where the keyboard and the
// panels act (zoom to an annotation), and what a new view starts from
export const spatialView = (): SpatialView | null => _active ?? mainView();

export function addSpatialView(v: SpatialView): void { _views.set(v.id, v); }
export function removeSpatialView(v: SpatialView): void {
  if (_views.get(v.id) === v) _views.delete(v.id);
  if (_active === v) _active = null;
}
export function setActiveView(v: SpatialView): void { _active = v; }

// For R commands that need a view (set_view, screenshot): the one named, else
// the main one
export function needView(id?: string | null): SpatialView {
  const v = id ? _views.get(id) : mainView();
  if (id && !v) throw new Error(`no spatial view '${id}'; open: ${[..._views.keys()].join(', ') || 'none'}`);
  if (!v?.viewState) throw new Error('no spatial view is open; add one from a + menu');
  return v;
}

// Tiles a view shows: every tile, or with a sample those of its sample
// (manifest tiles carry `sample` for a giottoMulti)
export function viewTiles<T extends { sample?: number }>(view: SpatialView, tiles: T[]): T[] {
  return view.sample == null ? tiles : tiles.filter(t => t.sample === view.sample);
}
