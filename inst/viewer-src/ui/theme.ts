// The page's colours (store `theme`): the colour tokens in index.html,
// switched by data-theme on the root ('dark' is the default and sets none),
// and data-tone="light" for the bright ones.
// The spatial view and the scatter canvas are dark in every theme. Charts drawn on a canvas (Vega, the
// density bins) cannot use the CSS variables, so they take the token values
// when built and are rebuilt when the theme changes (panels/dock.ts
// refreshCharts()). What the canvases draw over the cells (selection, lasso,
// ruler, landmarks) comes from the --canvas-* tokens (canvasColor()), read
// each frame from a cache the theme change empties.
// Keep in step with .lens_themes in R/preferences.R
export const THEMES = ['dark', 'graphite', 'microscope', 'stone', 'dim', 'light', 'paper', 'contrast'] as const;
export type Theme = typeof THEMES[number];
const BRIGHT: Theme[] = ['light', 'paper', 'contrast'];

export function applyTheme(theme: Theme): void {
  const root = document.documentElement;
  if (theme !== 'dark' && THEMES.includes(theme)) root.dataset.theme = theme;
  else delete root.dataset.theme;
  if (BRIGHT.includes(theme)) root.dataset.tone = 'light';
  else delete root.dataset.tone;
  rgba.clear();
}

// A token's value on the page, e.g. token('fg-2') is '#9ca3af' when dark
export const token = (name: string): string =>
  getComputedStyle(document.documentElement).getPropertyValue(`--${name}`).trim();

export const tokenRGB = (name: string): [number, number, number] => {
  const h = token(name);
  return [parseInt(h.slice(1, 3), 16), parseInt(h.slice(3, 5), 16), parseInt(h.slice(5, 7), 16)];
};

export type RGBA = [number, number, number, number];
const rgba = new Map<string, RGBA>();

// A --canvas-* token (#rrggbb or #rrggbbaa) as deck.gl's [r, g, b, a]; `alpha`
// (0-255) replaces the token's own
export function canvasColor(name: string, alpha?: number): RGBA {
  let c = rgba.get(name);
  if (!c) {
    c = hexRGBA(token(`canvas-${name}`));
    rgba.set(name, c);
  }
  return alpha == null ? c : [c[0], c[1], c[2], alpha];
}

export function hexRGBA(h: string): RGBA {
  const v = (i: number) => parseInt(h.slice(i, i + 2), 16);
  return [v(1), v(3), v(5), h.length >= 9 ? v(7) : 255];
}

// Vega axis colours; titles are each chart's own
export const chartAxis = () => ({
  labelColor: token('fg-2'), domainColor: token('bg-3'), tickColor: token('bg-3'), gridColor: token('bg-2'),
});
