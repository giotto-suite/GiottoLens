---
name: spatial-genes
description: Finding genes with spatial expression patterns (spatially variable genes), Moran's I, binSpect
---

# Spatially variable genes

Template `spatial_genes`: `spatial_network` → `spatial_genes`.

- `spatial_genes` `method`: `moran` (Moran's I with a permutation null, the
  default), `geary` (Geary's C) or `binspect` (Giotto's binSpect: fast, kmeans or
  rank binarization). `top`: genes kept in the ranked
  table. `feats`: all genes, or the highly variable ones on large panels.
- Normalized expression is needed: add `filter` and `process` above if the
  object has none.

Read `workflow_result` of `spatial_genes` (the ranked table: statistic, p value).
Show the top genes with `show_genes` or `colour_by gene=...` and a
`screenshot`. Genes that only mark one abundant cell type rank high too:
check with `summarise_by` by cell type before calling them a spatial pattern.
