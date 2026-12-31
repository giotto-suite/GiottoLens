---
name: spatial-coexpression
description: Gene co-expression modules across the tissue, programs of genes expressed together in space (e.g. interferon, hypoxia, EMT), and where each module is high
---

# Spatial co-expression modules

Finds groups of spatially variable genes whose expression rises and falls
together over the tissue, and scores each cell for each module.

## Steps

Template `coexpression`: `spatial_network` → `spatial_genes` (method
`binspect`) → `coexpression`. It needs normalized expression: on an object
without it, add `filter` and `process` steps above.

- `spatial_network` `k` 10–20 (kNN) is a good default; Delaunay suits even tissue.
- `coexpression` `n`: how many spatial genes go into modules (80 by default),
  those with an adjusted p below `padj`; on a small targeted panel, a number
  near the panel's size.
- `coexpression`: `n_modules` (6 by default),
  `smoothing` (spatial smoothing of expression before correlation; keep auto),
  `name` (module score columns are `<name>_1` ...).

Run, then `workflow_result` of `coexpression`: the module table lists each
module's genes. Module scores become cell columns: `colour_by` one and
`screenshot` to see where it is high, `summarise_by` it by cell type.

## A specific program (interferon, hypoxia, ...)

1. Check which of its genes the panel has (`find_items` with a regular
   expression of the program's genes). Interferon response: ISG15, IFI6, IFI27,
   IFI44L, IFIT1/2/3, MX1, MX2, OAS1/2/3, RSAD2, STAT1, IRF7, IRF1, GBP1/4/5,
   CXCL9, CXCL10, CXCL11, IDO1, HLA class I and II.
2. Find the module whose genes overlap the program, if any.
3. `marker_table` of the program's genes by cell type shows who expresses it.
   For spatial pockets: `select_range` of the module's score (or of one gene,
   after `pull_genes`), `screenshot`, `describe by=<cell type column>` to compare
   the pocket's composition with the whole tissue. No step scores a gene list of
   your own: say so when asked for one.
4. A panel with only one or two of the genes cannot show a program: say so.
