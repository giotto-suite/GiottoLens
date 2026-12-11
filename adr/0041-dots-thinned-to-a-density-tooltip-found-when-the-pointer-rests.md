# 0041. Dots are thinned to a density, and their tooltip is found when the pointer rests

- **Status:** Proposed
- **Date:** 2026-12-11
- **Supersedes:** —
- **Superseded by:** —

## Context

Zoomed out on 5,027,208 cells (24 tiled copies of a Xenium breast section), every cell
draws as a dot and hand panning lagged badly. Two causes, measured by hand-style panning
at the fitted view through deck.gl's controller (six drags with mouse events, each followed
by the mouse moving back with no button held and resting; Chrome, 64 GB Mac, 3 runs each;
the tool is on branch `feat/pan-benchmark`):

- **Hover picking.** The dot layers were `pickable` for the cell tooltip. On every frame the
  mouse moves with no button held, deck.gl 9.4 draws every pickable instance into its
  picking buffer and reads the pixel back with a synchronous `readPixels` on WebGL
  (`pickAsync: 'auto'` resolves to `'sync'`), so the main thread waits for the GPU. Each drag
  starts and ends with such moves.
- **Overdraw.** 5M dots of 2 px radius cover the canvas many times over, so a frame that
  moves the camera takes about 60 ms on the GPU.

| | fps while dragging | Move to frame, median | 95th pct | Slowest |
|---|---|---|---|---|
| Before | 16–18 | 54–70 ms | 790–835 ms | 0.94 s |
| Tooltip found on the CPU | 16 | 63–66 ms | 160–215 ms | 0.33 s |
| And dots thinned (`dot_density` 1) | 59.6 | 11 ms | 27–30 ms | 61 ms |

The camera tour of `viewer$benchmark()` hardly pans at the fitted view, so it showed 55 fps
before; with a mouse moving every frame it showed the picking cost (95th percentile frame
33 ms against 17.6 ms, main-thread long tasks 3.0–3.6 s against 0.4–0.5 s).

## Decision

- **Cells drawn as dots or marks are not pickable by deck.gl.** Their tooltip waits for the
  pointer to rest 100 ms, then finds the nearest drawn cell within the mark's reach on the
  CPU, scanning only the tiles whose box is within reach (`ui/cell-hover.ts`;
  `render/render.js` records each frame which cell runs are drawn as marks and how far a mark
  reaches, `markRadius()`). A lookup took at most 0.2 ms. Polygon fills keep deck.gl's
  picking: their count is held to `polygons_max_cells`.
- **Dots are thinned to `dot_density`** ("Dot density", default 1; 0 draws every cell): at
  most that many per square pixel of the data's extent on screen. Each cell has a fixed rank
  in [0, 1), an integer hash of its index (`cellRank()`), and draws while its rank is under
  the share for the zoom (`dotShare()`): an even sample, the same on every load, that does
  not change while panning and fills in as the view zooms in. The rank is a
  `DataFilterExtension` value, so a zoom changes the filter range, a uniform, not a buffer.
  At the fitted view of 5M cells, 497k dots draw at density 1.
- A note at the bottom right of the spatial view (`slow_warning`, `ui/slow-notice.ts`) points
  to the Performance preferences when moving the camera runs under 40 fps over 2 s of motion.

## Consequences

- The tooltip shows after the pointer rests, not while it moves; moving hides it.
- Zoomed out, rare categories show fewer dots, in proportion; selected cells draw in their
  own layer, all of them. `dot_density` 0 brings every dot back.
- The lookup scans every cell where the cell layer has no tiles (no polygons): not measured;
  about 5M distance checks per rest at that size.
- Click picks (annotations, landmarks, the polygon tool) are unchanged: only the cell mark
  layers left deck.gl's picking.
- The perf monitor counts the dots drawn after thinning.

## Alternatives considered

- **`pickable: false` only zoomed out, or above a cell count:** no tooltip there at all.
- **deck.gl's `_pickable: false`:** turns off every pick, clicks included.
- **`pickAsync`:** no main-thread wait, but only with WebGPU.
- **A subset per level in its own buffers:** a re-upload at each level change and more
  memory; the rank filter needs one more attribute (4 bytes a cell) uploaded once.
- **A density image** (`panels/density.ts` bins in 2D): fastest, but loses each cell's colour
  and its tooltip.

## References

`render/marks.ts` (`cellMarkLayer()`, `dotShare()`, `cellRank()`, `cellRanks()`,
`markRadius()`), `render/render.js`, `ui/cell-hover.ts`, `ui/slow-notice.ts`,
`spatial/view.ts`, `perf/stats.ts` (`sceneOf()`), `core/prefs.ts`, `ui/preferences.ts`; R
`.lens_pref_spec()`.
