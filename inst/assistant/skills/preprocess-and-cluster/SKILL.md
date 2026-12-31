---
name: preprocess-and-cluster
description: QC filtering, normalization, PCA, UMAP and Leiden clustering, or re-clustering an object that is over- or under-clustered
---

# Preprocess and cluster

Use when the user asks to cluster, re-cluster, clean up low-quality cells, or
change the number of clusters.

## Steps

The Preprocessing template is the chain: `filter` → `process` → `hvf` → `pca`
→ `nn_network` → `cluster` → `markers` → `umap` → `cell_types`. Add it with
`workflow_add template=preprocess`, or add single steps when only part is
needed. When the workflow already has these steps (`workflow_steps`), set their
parameters instead of adding them again: to change the number of clusters, set
`cluster`'s `resolution` and run.

1. Look first: `list_columns`, `column_values` on any existing cluster column,
   and `summarise_by` of a QC column (`qc_nr_feats`, `nr_feats`, `total_expr`)
   by cluster. Clusters whose cells have very few genes detected are
   low-quality, not a cell type.
2. `filter`: `min_det_feats_per_cell` (genes a cell must have) removes
   low-quality cells; `feat_det_in_min_cells` removes rare genes. On targeted
   panels (a few hundred genes: Xenium, MERSCOPE, CosMx) cells have few genes:
   5–20 genes is a typical floor; whole-transcriptome data takes 100+.
   Read the QC distribution with `column_values` before choosing.
3. `process`: normalization (defaults are fine; it writes `normalized`).
4. `hvf`: on a targeted panel (< 1000 genes) skip it and set `pca`
   `feats_to_use = all`.
5. `pca` `ncp`: 30–50 is enough for most data; `nn_network` and `umap`
   `dimensions_to_use`: 1:15 to 1:30, the same for both.
6. `cluster` `resolution`: lower gives fewer clusters (0.1–0.3 for broad cell
   types on 100,000+ cells; 0.5–1 for finer states). Set `name` to a new
   column name (e.g. `leiden_new`) when the object already has a cluster
   column, so both stay to compare.
7. `workflow_run`, then `workflow_result` of `cluster` and `markers`.

## Judging the result

- Profile clusters with `marker_table` (a marker panel by cluster in one call)
  and the `markers` step's table. Two clusters with the same markers are one
  type at this resolution: lower it, or merge them in `cell_types`.
- Large datasets take minutes per step; say so, and that the Workflow panel
  shows progress.
- Naming clusters: read the cell-type-annotation guide before setting the
  `cell_types` step's `labels`; it shows the form they take.
