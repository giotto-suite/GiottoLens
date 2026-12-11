# 0040. Polygons are limited by cells in view and switch at a scale bar length

- **Status:** Proposed
- **Date:** 2026-12-11
- **Supersedes:** 0037, for the cell count and the 2 px switch
- **Superseded by:** 0042, for the render distance's default (now 0, off)

## Context

adr/0037 draws cells with polygons as polygons at every zoom up to `polygons_every_zoom`
cells (a preference), and above that from a fixed 2 px a cell (the launch mark's size on
screen). Users could not tell what `polygons_every_zoom` did from its name, and could not
set the switch at all. The count also bounds a dataset as a whole, not what is drawn: a
large screen can fill with 2 px polygons. A cell's width in pixels is not something a user
sees; the scale bar's length is.

## Decision

Two preferences. `polygons_max_cells` ("Max cell polygons", default 5,000,000; 0: no limit)
is the most cells on screen drawn as polygons: with more in view, cells draw as their mark
and polygon tiles do not load. A layer within it draws polygons at every zoom, which is
what `polygons_every_zoom` did, so that preference goes. `polygon_render_distance`
("Polygon render distance", default 500 µm) is the scale bar length from which a larger
layer draws polygons; it replaces the 2 px a cell, which for ~10 µm Xenium cells falls where
the bar shows 500 µm. Cells in view are counted by the cell layer's tiles in view, each
whole (manifest `n`), at the zoom tiles are scheduled for (half a level ahead) and the zoom
drawn. R's `.polygons_drawn()` follows the same rules for `describe()`.

## Consequences

- The default is 5,000,000, up from adr/0037's 200,000, so polygons show at every zoom in
  nearly every dataset in hand. Measured on 5,027,208 cells (24 tiled copies of a Xenium
  section, 449 tiles; Chrome, 64 GB Mac, `viewer$benchmark()`): with the limit above the
  dataset, 4.57M cells drew as polygons at once (23M vertices) at 60 fps once loaded, with a
  5.6 GB peak heap and 1.3 GB fetched; at 5M, 3.5 GB and 819 MB; at 1M, 2.6 GB and 83 MB.
  The default may come down for smaller machines. Above it, polygons also wait for at most that many cells
  in view, and the switch no longer depends on the cell size:
  bins and large cells switch at the same zoom.
- The switch is in steps of the scale bar's values (1, 2, 5 × 10ⁿ µm), and the count is per
  tile, so it over-counts at the view's edges; panning near the limit can swap polygons and
  marks back and forth (no hysteresis).
- The scale bar reads data units as microns, as the bar itself does.
- `polygons_every_zoom` set in a preferences file is dropped on read, as any unknown entry.
- These are preferences, not per-viewer settings: `set_mark()` does not take them.

## Alternatives considered

- **Keep `polygons_every_zoom` beside a limit in view:** three settings, one of which users
  did not understand; the limit in view covers it.
- **The switch as a cell width in pixels (`polygons_min_px`):** follows cell size, but
  not something a user can see on screen.
- **Count only centroids inside the view:** exact, but a scan of every cell per frame; the
  tile sum is a few additions.
- **A vertex budget, nearest tiles first (adr/0037's alternative):** degrades tile by tile,
  but more machinery; revisit if the tile-step switch is too coarse.

## References

`render/marks.ts` (`drawsPolygons()`, `cellsInView()`), `ui/scalebar.ts`,
`data/schedule.js`, `render/render.js`, `ui/preferences.ts`, `core/prefs.ts`; R
`.lens_pref_spec()`, `.polygons_drawn()` in `R/marks.R`.
