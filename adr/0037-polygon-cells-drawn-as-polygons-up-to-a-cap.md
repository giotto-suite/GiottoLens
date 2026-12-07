# 0037. Cells with polygons are drawn as polygons at every zoom, up to a cell count

- **Status:** Proposed
- **Date:** 2026-12-05
- **Supersedes:** 0010, for how cells with polygons are drawn
- **Superseded by:** —

## Context

adr/0010 draws every cell from the cell table as a dot or a mark, with polygon outlines in
their place only near outline zoom. Zoomed out, a segmented sample then looks like dots,
not tissue. #100 drew polygons at every zoom instead, simplified by zoom level within one
screen pixel and built in workers. On a 170k-cell Xenium section (Atera) that ran at 60 fps,
but the fitted view loaded every polygon tile: 906k vertices, 418 MB heap, 79 MB GPU at
most. The 256 MB tile cache bounds only tiles out of view, so what loads at the fitted view
grows with the dataset, towards the 10-20M cells of adr/0001.

Outlines drawn at any visible width on cells a few pixels across pile onto their
neighbours, hiding the fills and slowing deck.gl down.

## Decision

Cells with polygons are drawn as polygons at every zoom while the layer has at most
`polygons_every_zoom` cells (a preference, default 200,000) and no mark is turned on.
Otherwise a cell under 2 px across (the launch mark's size on screen) is drawn as the mark:
the launch mark at true size even when not turned on, hard-edged, down to 0.5 px radius, or
dots when `set_mark(show = FALSE)`. Polygon tiles load only from half a zoom level before
that, so what loads is bounded by the screen's area. Outlines fade in as a cell grows from 4
to 8 px, through the outline layer's `widthScale`.

## Consequences

- Up to the cap, the zoomed-out view looks like tissue; above it, true-size circles read
  much the same at 1-2 px.
- One size per layer: the median neighbour spacing for segmented cells. In tissue with mixed
  cell sizes the circles and the switch are off for the smallest and largest cells. A per-cell
  size from the polygon areas would fix both; revisit when one is written.
- `polygons_every_zoom` is a cell count, not a measure of memory or vertices: a dataset with
  many-vertex cells reaches the same memory with fewer cells.
- The fade's 4 and 8 px are starting values, not measured.

## Alternatives considered

- **Polygons at every zoom, no cap (#100):** memory and fetched bytes grow with the dataset.
- **One switch from the layer's mark at 4 px, circles with the 2 px dot minimum:** the
  minimum clamped every circle below the switch, so it drew dev's dots.
- **A vertex or cell budget per view, tiles nearest the center first:** bounds memory finely
  and degrades tile by tile, but more machinery than a count for the datasets in hand.
- **Coarse polygon levels written at export, as a job:** lowers bytes per cell, not the
  count of cells loaded.
- **Outline width 0.01 px by default (#100):** hid outlines when zoomed in as well.

## References

#100, #102, #104; `render/marks.ts` (`drawsPolygons()`, `shapeMark()`, `outlineScale()`),
`data/schedule.js`, `render/render.js`; R `.zoomed_out_mark()` in `R/marks.R`. Atera
benchmarks with `viewer$benchmark(cold = TRUE)`.
