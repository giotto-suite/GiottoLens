---
name: spatial-interactions
description: Which cell types are neighbors more often than chance (proximity enrichment), cell-cell interactions
---

# Spatial interactions

Needs a cell type column (cell-type-annotation first).

## Proximity enrichment

Template `interactions`: `spatial_network` → `proximity`. Set `proximity`
`cell_types` to the cell type column. The result table gives each pair of
types: the log2 enrichment of their links over random relabelings; positive is
more often neighbors than by chance. Show a pair with `select_categories` on the
two types and `screenshot`.

## Not in the library

Genes that change next to another cell type (interaction-changed features) and
ligand-receptor tests have no step here: say so when asked for them.
