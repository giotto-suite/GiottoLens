// Timings the performance monitor (perf/monitor.ts) collects while it is on:
// the time spent building the spatial view's layers, and deck.gl's metrics
let on = false;
let renderMs = 0;
let deckMetrics: Record<string, number> | null = null;

export const perfOn = (): boolean => on;
export function setPerfOn(v: boolean): void { on = v; renderMs = 0; }

/** Adds `ms` to the layer build time of the current frame */
export function noteRender(ms: number): void { if (on) renderMs += ms; }
/** The layer build time since the last call */
export function takeRenderMs(): number { const v = renderMs; renderMs = 0; return v; }

/** deck.gl's metrics, sent once a second (Deck `_onMetrics`) */
export function noteDeckMetrics(m: Record<string, number>): void { if (on) deckMetrics = { ...m }; }
export const lastDeckMetrics = (): Record<string, number> | null => deckMetrics;
