// The left tray (adr/0032): a workbench panel beside the tools rail, outside
// the dock, as the controls' tray is at the right edge. One panel at a time,
// opened and closed by its rail button (panels/tools.ts) or by R: the workflow
// panel, whose id is `analysis` (saved layouts name it so), and the Assistant
// panel. Its right edge drags its width. Which panel is open and the
// width are saved with the config (store `drawer`, `drawerWidth`). The panels
// toggle hides it with the right tray; a module leaves it as it is.
//
// The panel is built the first time it opens and keeps its DOM while closed,
// catching up in show() when opened again.
//
// A panel can have a narrow form (the workflow as glyphs): it
// says when it shows it (`ctx.setNarrow()`), and the tray is then a strip
// without its head. Dragging the edge left past MIN_WIDTH - SNAP asks the
// panel for it (`handle.narrow(true)`); dragging a strip right by SNAP asks it
// back. The width dragged stays the wide form's.
//
// A panel may put buttons of its own in the head (`ctx.setTools()`, the
// workflow panel's layout and expand buttons) in place of its close button:
// it is then closed by its rail button.
import { state } from '../core/state.js';
import { store, actions } from '../core/store.ts';
// @ts-ignore: plain JS module
import { reportError } from '../core/comms.js';
import type { PanelCtx, PanelHandle } from './dock.ts';
import { sash } from './tray.ts';
// @ts-ignore: plain JS module
import { createAnalysisPanel } from './analysis.js';
import { createAssistantPanel } from './assistant.ts';

export interface DrawerCtx extends PanelCtx {
  setNarrow(on: boolean): void;
  // Buttons for the head, in place of its close button; null: the close button
  setTools(tools: HTMLElement[] | null): void;
}
// `narrow(on)`: switch to or from the narrow form; false when it has none now
export interface DrawerHandle extends PanelHandle {
  narrow?(on: boolean): boolean;
}
interface DrawerPanel {
  create(body: HTMLElement, ctx: DrawerCtx): DrawerHandle;
  title: string;
  available(): boolean;
}
// A giotto object shown: R has a catalog, and a workflow can run on it
const DRAWERS = {
  analysis: { create: createAnalysisPanel, title: 'workflow',
              available: () => !!state.cells && !!state.manifest?.catalog },
  // The assistant, acting on the viewer through R (adr/0051); it says itself when
  // R cannot run it
  assistant: { create: createAssistantPanel, title: 'assistant', available: () => !!state.cells },
} satisfies Record<string, DrawerPanel>;
export type DrawerId = keyof typeof DRAWERS;
const drawerOf = (id: string | null | undefined): DrawerPanel | undefined =>
  id ? (DRAWERS as Record<string, DrawerPanel>)[id] : undefined;
export const isDrawer = (id: string): id is DrawerId => !!drawerOf(id);
export const drawerAvailable = (id: DrawerId): boolean => drawerOf(id)!.available();

export const DRAWER_WIDTH = 360;   // px, until dragged
const MIN_WIDTH = 260;
const MAX_WIDTH = 0.5;             // of the window
const SNAP = 80;                   // px past MIN_WIDTH (or out of a strip) that switches the form

let host: HTMLElement | null = null;
let titleEl: HTMLElement | null = null;
let toolsEl: HTMLElement | null = null;
let closeEl: HTMLElement | null = null;
let bodyHost: HTMLElement | null = null;
let hidden = false;                // the panels toggle
const built = new Map<DrawerId, { el: HTMLElement; title: string; handle: DrawerHandle | null; narrow: boolean;
  tools: HTMLElement[] | null }>();

const el = (tag: string, className = '', text = '') =>
  Object.assign(document.createElement(tag), { className, textContent: text });

// The panel open, while this launch can show it
export function openDrawer(): DrawerId | null {
  const id = store.getState().drawer;
  return id && isDrawer(id) && drawerAvailable(id) ? id : null;
}
const shownNow = () => !hidden && !!openDrawer();

// The panels toggle hides the drawer, not closes it: it comes back with the
// panels. While hidden its rail button is dark (onDrawerHidden) and what floats
// beside it, the workflow library, hides with it (body.drawer-hidden)
const hiddenWatchers = new Set<() => void>();
export function onDrawerHidden(fn: () => void): () => void {
  hiddenWatchers.add(fn);
  return () => hiddenWatchers.delete(fn);
}
function setHidden(on: boolean): void {
  if (hidden === on) return;
  hidden = on;
  document.body.classList.toggle('drawer-hidden', on);
  for (const fn of hiddenWatchers) fn();
}

export function showDrawer(id: DrawerId): void {
  if (!drawerAvailable(id)) return;
  setHidden(false);
  actions.setDrawer(id);
  place();
}
export function toggleDrawer(id: DrawerId): void {
  if (openDrawer() === id && !hidden) actions.setDrawer(null);
  else showDrawer(id);
}
// R's remove_panel(): false for an id that is not a drawer panel
export function closeDrawer(id: string): boolean {
  if (!isDrawer(id)) return false;
  if (openDrawer() === id) actions.setDrawer(null);
  return true;
}
export const drawerHidden = (): boolean => hidden;
export function setDrawerHidden(on: boolean): void {
  if (hidden === on) return;
  setHidden(on);
  place();
}

// For R's state(): the panel open, after the trays' controls
export function listDrawer(): { id: string; kind: string; title: string; group: string; visible: boolean }[] {
  const id = openDrawer();
  if (!id || hidden) return [];
  return [{ id, kind: id, title: built.get(id)?.title ?? id, group: 'drawer', visible: true }];
}

const setWidth = (w: number) => host?.style.setProperty('--drawer-width', `${w}px`);

// The open panel shown, built the first time; the others kept, hidden
function place(): void {
  if (!host || !bodyHost || !titleEl) return;
  const id = openDrawer();
  const on = shownNow();
  host.classList.toggle('open', on);
  host.classList.toggle('narrow', on && !!id && !!built.get(id)?.narrow);
  for (const [k, b] of built) b.el.style.display = k === id ? '' : 'none';
  if (!on || !id) return;
  let b = built.get(id);
  if (!b) {
    const body = el('div', 'drawer-panel');
    body.dataset.panel = id;   // a hook for tests, as in the dock and the tray
    bodyHost.append(body);
    b = { el: body, title: drawerOf(id)!.title, handle: null, narrow: false, tools: null };
    built.set(id, b);
    const entry = b;
    const ctx: DrawerCtx = {
      id,
      setTitle: t => { entry.title = t; if (openDrawer() === id) titleEl!.textContent = t; },
      visible: () => shownNow() && openDrawer() === id,
      setNarrow: n => {
        if (entry.narrow === n) return;
        entry.narrow = n;
        if (openDrawer() === id) host?.classList.toggle('narrow', n && shownNow());
      },
      setTools: t => { entry.tools = t; if (openDrawer() === id) showTools(t); },
    };
    try { b.handle = drawerOf(id)!.create(body, ctx); } catch (e) { reportError(e, `panel '${id}'`); }
  } else b.handle?.show?.();
  titleEl.textContent = b.title;
  showTools(b.tools);
  host.classList.toggle('narrow', b.narrow);
}
function showTools(t: HTMLElement[] | null): void {
  toolsEl?.replaceChildren(...(t ?? []));
  if (closeEl) closeEl.style.display = t ? 'none' : '';
}

export function initDrawer(el0: HTMLElement): void {
  host = el0;
  setWidth(store.getState().drawerWidth ?? DRAWER_WIDTH);
  store.subscribe(s => s.drawerWidth, w => setWidth(w ?? DRAWER_WIDTH));
  const head = el('div', 'tray-head drawer-head');
  titleEl = el('span', 'tray-title', '');
  toolsEl = el('span', 'tray-tools');
  const x = el('button', 'flyout-close', '×') as HTMLButtonElement;
  x.title = 'close';
  x.addEventListener('click', () => actions.setDrawer(null));
  closeEl = x;
  head.append(titleEl, toolsEl, x);
  bodyHost = el('div', 'drawer-body');
  // Its right edge: dragged right, it widens; past the narrowest, the panel's
  // narrow form, and out of that, the wide form again
  const edge = sash('col', () => {
    if (!shownNow() || !host) return null;
    const b = built.get(openDrawer()!);
    if (b?.narrow) {
      let out = false;
      return {
        move: d => { out = d > SNAP; host!.classList.toggle('snapping', out); },
        end: () => { host!.classList.remove('snapping'); if (out) b.handle?.narrow?.(false); },
      };
    }
    const w0 = host.getBoundingClientRect().width;
    let w = w0;
    let snap = false;
    return {
      move: d => {
        snap = w0 + d < MIN_WIDTH - SNAP;
        host!.classList.toggle('snapping', snap);
        w = Math.round(Math.min(Math.max(w0 + d, MIN_WIDTH), MAX_WIDTH * window.innerWidth));
        setWidth(w);
      },
      end: () => {
        host!.classList.remove('snapping');
        if (snap && b?.handle?.narrow?.(true)) { setWidth(store.getState().drawerWidth ?? DRAWER_WIDTH); return; }
        actions.setDrawerWidth(w);
      },
    };
  });
  edge.classList.add('drawer-sash');
  host.append(head, bodyHost, edge);
  store.subscribe(s => s.drawer, place);
  place();
}
