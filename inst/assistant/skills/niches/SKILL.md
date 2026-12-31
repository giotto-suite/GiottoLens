---
name: niches
description: Tissue niches or neighborhoods, grouping cells by the mix of cell types around them, cellular neighborhoods
---

# Niches

Needs a cell type column (cell-type-annotation first).

Template `niches`: `spatial_network` → `composition` → `niches`.

- `spatial_network` `k`: the neighborhood size; 10–30 neighbors (kNN), larger
  for broader niches.
- `composition`: `groups` is the cell type column; each cell gets the share of
  each type among its neighbors.
- `niches`: k-means of those shares into `k` niches (6 by default). `name` is the column (default `niche`).

Then `marker_table` is not the right summary: use `summarise_by` of each
proportion column by `niche`, or `describe by=<cell type column>` after
`select_categories` of one niche, to name niches by their composition (e.g.
"tumor–macrophage border", "lymphoid aggregate"). `colour_by column=niche` and
`screenshot` shows them in the tissue.
