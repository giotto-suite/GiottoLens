// A note at the bottom right of the spatial view when panning or zooming runs
// well under 60 frames a second, pointing at the Performance preferences
// (preference `slow_warning`). Frames are timed only while the camera moves
// (noteMotion(), from spatial/view.ts), so nothing runs while the view is
// still, and not while the perf monitor or benchmark runs (perf/hooks.ts).
// Shown at most once a page. The note takes no focus and only its own box
// takes the pointer; it fades on its own.
import { prefs, onPrefs } from '../core/prefs.ts';
// @ts-ignore: plain JS module
import { sendToR } from '../core/comms.js';
import { perfOn } from '../perf/hooks.ts';
import { openPreferences } from './preferences.ts';

// The note shows when the frame rate over WINDOW_MS of moving is under this
export const SLOW_FPS = 40;
export const WINDOW_MS = 2000;
// The camera counts as moving this long after its last move
const IDLE_MS = 250;
// The note fades after this long without the pointer on it
const SHOW_MS = 12000;

/** Frame times while the camera moves, over the last WINDOW_MS of moving */
export class FrameWindow {
  private dts: number[] = [];
  private sum = 0;
  add(dt: number): void {
    this.dts.push(dt);
    this.sum += dt;
    while (this.dts.length > 1 && this.sum - this.dts[0] >= WINDOW_MS) this.sum -= this.dts.shift()!;
  }
  /** Frames a second over a full window; null until one has filled */
  fps(): number | null { return this.sum >= WINDOW_MS ? this.dts.length * 1000 / this.sum : null; }
  clear(): void { this.dts = []; this.sum = 0; }
}

const win = new FrameWindow();
let host: HTMLElement | null = null;
let raf = 0, prev = 0, lastMove = 0;
let done = false;        // shown once this page
let card: HTMLElement | null = null;
let fade: ReturnType<typeof setTimeout> | undefined;

const watching = () => !done && !!host && prefs().slow_warning === 'on';

/** The camera moved: frames are timed until it stops */
export function noteMotion(): void {
  lastMove = performance.now();
  if (!raf && watching()) { prev = 0; raf = requestAnimationFrame(tick); }
}

function tick(now: number): void {
  raf = 0;
  if (!watching()) return;
  // The perf monitor and benchmark time frames themselves, and a hidden page
  // has none
  if (perfOn() || document.visibilityState !== 'visible') win.clear();
  else if (prev) win.add(now - prev);
  prev = now;
  const fps = win.fps();
  if (fps != null && fps < SLOW_FPS) { show(fps); return; }
  if (now - lastMove < IDLE_MS) raf = requestAnimationFrame(tick);
}

function hide(): void {
  clearTimeout(fade);
  card?.remove();
  card = null;
}

function show(fps: number): void {
  done = true;
  if (!host) return;
  const el = (tag: string, className: string, text = '') =>
    Object.assign(document.createElement(tag), { className, textContent: text });
  card = el('div', 'slow-note');
  card.setAttribute('role', 'status');
  card.setAttribute('aria-live', 'polite');
  const close = el('button', 'slow-note-close', '\u00d7') as HTMLButtonElement;
  close.title = 'close';
  const settings = el('button', 'slow-note-btn', 'Performance settings') as HTMLButtonElement;
  const never = el('button', 'slow-note-btn quiet', 'Don\u2019t show again') as HTMLButtonElement;
  const actions = el('div', 'slow-note-actions');
  actions.append(settings, never);
  card.append(close, el('div', 'slow-note-title', `Drawing is slow (${Math.round(fps)} fps)`),
    el('div', 'slow-note-text', 'Lowering Dot density or Max cell polygons can make panning smoother.'), actions);
  close.addEventListener('click', hide);
  settings.addEventListener('click', () => { hide(); openPreferences('Performance'); });
  never.addEventListener('click', () => { hide(); sendToR('preferences_set', { set: { slow_warning: 'off' } }); });
  // Kept while the pointer is on it
  card.addEventListener('mouseenter', () => clearTimeout(fade));
  card.addEventListener('mouseleave', () => { clearTimeout(fade); fade = setTimeout(hide, SHOW_MS / 2); });
  host.append(card);
  fade = setTimeout(hide, SHOW_MS);
}

/** Watches a spatial view's frame rate while it moves */
export function attachSlowNotice(view: { root: HTMLElement; signal: AbortSignal }): void {
  host = view.root;
  const stop = onPrefs(next => { if (next.slow_warning !== 'on') hide(); });
  view.signal.addEventListener('abort', () => {
    stop();
    hide();
    cancelAnimationFrame(raf);
    raf = 0;
    win.clear();
    if (host === view.root) host = null;
  });
}
