# 0045. A giottoMulti is shown as one object, its samples placed per tile

- **Status:** Proposed
- **Date:** 2026-12-18
- **Supersedes:** —
- **Superseded by:** —

## Context

A viewer shows one gobject, and a joined object or a giottoMulti counts as one (adr/0023).
Until now GiottoLens read the spatial layers off a `giotto` object's own slots
(`@spatial_info`, `@feat_info`, `@spatial_locs`, `@images`) and served one tile store per
layer. A giottoMulti has none of those slots: its samples are child `giotto` objects, each
with its own tile stores in its own coordinates, and the multi holds the joint slots
(expression, cell metadata, dim reductions, networks) under `sample::id` cell IDs.

Everything Lens reads that is not geometry already works on a multi unchanged
(`temp/gmulti_test`, `multi_harmony`: FFPE breast preview and Atera FF, 654k cells). The
catalog (`objManifest(detail = "contents")`) lists the joint sources in 8 s, and a pull
through `spatValues(svkey =)` of a metadata column, a gene and a harmony UMAP axis returns
653,985 rows keyed `sample::id` in 7 s. So the gap is spatial only.

The two samples of that project have no `combinedSpace`: each sits in its own frame, and
drawn as they are they overlap.

## Decision

A giottoMulti is one cell table in the multi's namespace (`sample::id`), built from each
sample's own tile stores read off its child. Samples are placed by a 3 × 3 affine per sample:
the multi's `combinedSpace` when it has exactly one, else side by side in a row, a layout
that belongs to the viewer and is not written to the object. R writes the cell table and
tile bounds already placed. Each placed tile carries its sample's affine (`m`) in the
manifest, and the page applies it to what it decodes, before anything else reads it. An
image's placement is its sample's affine on top of its own.

## Consequences

- Rules, hover, visibility and R-side rule evaluation work unchanged, in the one placed
  frame. The pane-per-sample plan (roadmap, "Several spatial views", item 2) builds on this:
  a pane showing one sample is a cell subset and a camera on its placed extent.
- Lasso rings and `rules(code = TRUE)` are in the placed frame, not a sample's native one.
  A ring that should reach the object (a crop, a region) needs the inverse placement.
- Cells the multi's view filtered out are still drawn (tile rows are the child's), with no
  joint values (NA).
- Tile indices are renumbered across samples; store directories mount as `polygons-<i>` and
  `transcripts-<i>`.
- The genes list is the union of the samples' feature caches.
- Export cost is the sum of the samples'. On `multi_harmony` it is about 2 minutes, mostly
  listing 60,563 transcript tile files.

Revisit when a multi can carry a viewer layout of its own (a `combinedSpace` written from
Lens), or when samples need different spatial units at once.

## Alternatives considered

- **One sample at a time** (a sample picker): no JS change, but it gives up comparing
  samples side by side, which is what a multi is for. It also leaves two models of "the
  object shown".
- **One deck.gl layer per sample with a `modelMatrix`**: draws placement on the GPU, but
  the cell table, tile bounds and R's rule evaluation would still need placed coordinates.
  Placing at decode keeps one frame everywhere for a loop over each tile's vertices.
- **Placing through GiottoClass getters** (`getPolygonInfo(mg, space =)`): returns
  geometry, not the tile files the viewer streams.

## References

- `R/multi.R`, `inst/viewer-src/data/place.ts`.
- GiottoClass `.space_composite_affine()` (internal), the per-sample affine of a space.
- GiottoDisk: a multi snapshot writes no `manifest.json`, so the start page lists no keys
  for it.
