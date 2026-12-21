# 0047. With every transcript shown, transcripts are thinned to a density, drawn as a scrambled prefix

- **Status:** Proposed
- **Date:** 2026-12-21
- **Supersedes:** —
- **Superseded by:** —

## Context

Transcripts were sampled by zoom tier: every 16th point at zoom 0 to 1, every 4th at 1 to
2, all of them from 2. The tier ignored how dense the data is. On Atera v1 in a
2560 x 1440 window at device pixel ratio 2, zoom 2 drew 14.4M points at 23.8 ms a frame.
The tiles loaded quickly; drawing them was the slow part.

Cells drawn as dots already thin to a density (adr/0041). A GPU filter on a per-point rank
did the same for transcripts in a first build, but it did not help at zoom 2: 3.7M of 14.4M
points passed and frames still took 20.2 ms. The vertex shader still runs for every point in
the buffer, filtered or not.

## Decision

- **When it applies.** Only with every transcript shown (no genes picked). With genes picked,
  the zoom tiers stay, so the picked genes draw in full from zoom 2. Decoding a rare gene
  more finely is left for later.
- **The share.** `dotShare()` with the preference `tx_density` (default 0.5 a square pixel),
  over the view's transcripts (its sample's, with a giottoMulti) and its extent. The count
  comes from the manifest's tile `n`. A split tile's files share the tile's count by file
  size (`.store_tiles()`), which needs no file to be opened.
- **Decoding.** At the largest power of 4 that keeps at least the share, capped at 256. One
  decode serves a range of zooms, and a tile decoded finer is reused, as before.
- **Drawing.** Each tile's draw arrays hold its decoded points in a scrambled order: a walk
  `r -> r + step (mod n)` with `step` near n times the golden ratio, made coprime with n.
  Any prefix is spread evenly over the rows, and the rows are in Morton order, so the prefix
  is spread evenly in space. A view draws `numInstances = drawCount(share, tile)` of each
  tile. A zoom changes a count, deck.gl keeps the buffer (same attribute object), and the
  GPU never visits the rest.

## Consequences

Measured on Atera v1 (`atera_v1_ff_ingest`), headless Chrome on an M3 Max, 2560 x 1440 at
DPR 2, median frame while panning with the tiles in view loaded:

| zoom | tiers: points, ms | budget: points drawn, ms |
|---|---|---|
| 0 | 6.0M, 27.9 | 1.5M, 27.8 |
| 1 | 8.0M, 24.7 | 2.1M, 16.7 |
| 2 | 14.4M, 23.8 | 3.7M, 16.7 |
| 2.5 | 14.4M, 20.3 | 7.4M, 16.7 |
| 3 | 10.9M, 16.6 | 10.9M, 16.7 |

- Zoom 0 is bound by its 1431 tile layers (one per file of a split tile), not by points.
  Fewer layers would need tiles merged into shared buffers.
- At 1400 x 800, DPR 2, the benchmark camera path ran at 56.6 fps (57.0 before).
- The share follows the data's mean density, as for cells: dense regions show more points
  than sparse ones, and a pan does not change the sample.
- The status label reads a percentage (`tx 13%`) under the budget, and `1/4` or `1/16`
  under the tiers.

## Alternatives considered

- **A GPU filter on a per-point rank:** measured, as above. Zoom 2 stayed at 20.2 ms,
  because every point in the buffer is still processed.
- **Rebuilding the draw arrays to the share on each zoom step:** a CPU pass over every
  decoded point at each step, and a re-upload.
- **Reading a prefix of a scrambled file on disk:** this needs a format made for viewing,
  with rows ordered so any head is a sample. The tiles are Morton sorted for queries.

## References

`inst/viewer-src/data/tx-budget.ts`, `data/tiles.js` (`buildTileDraw()`, `scrambleStep()`),
`data/schedule.js` (`updateTiles()`), `render/render.js`, `R/export.R` (`.store_tiles()`),
`R/preferences.R` (`tx_density`); adr/0041.
