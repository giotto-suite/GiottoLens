// Preferences (lens_preferences() in R): defaults every viewer starts from.
// R sends the built-in defaults and the preferences that were set
// ('preferences', handled in main.js); a preference that was not set takes
// the default, so it follows the defaults of the installed GiottoLens. The
// Preferences dialog (ui/preferences.ts) sends changes back ('preferences_set'). Colors read the
// preferences when they draw; config fields that start from a preference
// (the outline, the transcript palette) take a new preference while they
// still hold the old one. The background applies only when set; unset, the
// spatial view keeps the theme's.

import type { Theme } from '../ui/theme.ts';

export interface Prefs {
  seq_palette: string;
  div_palette: string;
  scale_style: 'divergent' | 'sequential';
  gene_style: 'default' | 'divergent' | 'sequential';
  cat_palette: 'default' | 'vivid' | 'okabe_ito';
  tx_palette: 'default' | 'vivid';
  theme: Theme;
  background: string;
  outline_color: string;
  selection_color: string;
  outline_width: number;
  polygons_max_cells: number;
  polygon_render_distance: number;
  dot_density: number;
  slow_warning: 'on' | 'off';
  draw_polygons: 'on' | 'off';
  outline_opacity: number;
  fill_opacity: number;
  expr_values: string;
  de_values: string;
  color_by: string;
  threads: number;
  import_dir: string;
  perf_monitor: 'off' | 'on';
  overview: 'on' | 'off';
  assistant_provider: 'claude' | 'chatgpt' | 'gemini' | 'ollama';
  assistant_model: 'opus' | 'sonnet' | 'haiku';
  assistant_model_chatgpt: string;
  assistant_model_gemini: string;
  assistant_model_ollama: string;
  assistant_accepted: number;
  assistant_accepted_chatgpt: number;
  assistant_accepted_gemini: number;
}
export type PrefName = keyof Prefs;

// Used until R sends its defaults; the same as R's .lens_pref_spec()
export const BUILTIN: Prefs = {
  seq_palette: 'viridis', div_palette: 'blue-white-red', scale_style: 'divergent',
  gene_style: 'default', cat_palette: 'default',
  tx_palette: 'default', theme: 'dark', background: '#0d1117', outline_color: '#000000', selection_color: '#ffdc32', outline_width: 1,
  polygons_max_cells: 5000000, polygon_render_distance: 0, dot_density: 1, slow_warning: 'on', draw_polygons: 'on',
  outline_opacity: 0.8, fill_opacity: 0.9, expr_values: 'normalized', de_values: 'normalized',
  color_by: '', threads: 4, import_dir: '', perf_monitor: 'off',
  overview: 'on',
  assistant_provider: 'claude', assistant_model: 'opus', assistant_model_chatgpt: '', assistant_model_gemini: '',
  assistant_model_ollama: '',
  assistant_accepted: 0, assistant_accepted_chatgpt: 0, assistant_accepted_gemini: 0,
};

let defaults: Prefs = { ...BUILTIN };
let set: Partial<Prefs> = {};
let current: Prefs = { ...BUILTIN };
const listeners = new Set<(next: Prefs, prev: Prefs) => void>();

/** The value of every preference: the one set, else the default */
export const prefs = (): Prefs => current;
/** The built-in defaults R sent */
export const prefDefaults = (): Prefs => defaults;
/** Whether preference `k` was set */
export const prefIsSet = (k: PrefName): boolean => k in set;

/** Calls `fn(next, prev)` after the preferences change */
export function onPrefs(fn: (next: Prefs, prev: Prefs) => void): () => void {
  listeners.add(fn);
  return () => listeners.delete(fn);
}

/** Applies preferences as R sends them */
export function applyPrefs(msg: { defaults?: Partial<Prefs>; set?: Partial<Prefs> }): void {
  const prev = current;
  defaults = { ...BUILTIN, ...(msg.defaults ?? {}) };
  set = { ...(msg.set ?? {}) };
  current = { ...defaults, ...set } as Prefs;
  for (const fn of listeners) fn(current, prev);
}

// "#rrggbb" as [r, g, b]
export const hexRgb = (s: string): [number, number, number] =>
  [parseInt(s.slice(1, 3), 16), parseInt(s.slice(3, 5), 16), parseInt(s.slice(5, 7), 16)];
export const rgbHex = (c: number[]): string =>
  '#' + c.slice(0, 3).map(v => Math.round(v).toString(16).padStart(2, '0')).join('');
