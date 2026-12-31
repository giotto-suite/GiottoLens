---
name: cell-type-annotation
description: Naming clusters as cell types from marker genes, merging clusters into types, writing a cell type column
---

# Cell type annotation

## Evidence

1. Find the panel's markers with `find_items` (regular expressions such as
   `^(EPCAM|KRT|PTPRC|CD3|CD8|MS4A1|CD68|PECAM1|PDGFR|ACTA2)`). Targeted panels
   miss many genes; never assume one is there.
2. `marker_table` of 20–40 lineage markers by the cluster column: mean and %
   of cells expressing per cluster, in one call.
3. The `markers` step's table (`workflow_result`) gives each cluster's top
   genes without a prior list (`groups` picks clusters): use it to name clusters
   your list misses.
4. Low-quality clusters (few genes per cell, no clear markers) are labelled as
   such, not forced into a type.

Common lineage markers: epithelial EPCAM, KRT8/18/19, CDH1; basal/myoepithelial
KRT5, KRT14, ACTA2, MYH11; T cells CD3E, CD2, TRAC (CD8A, CD4); NK NKG7, GNLY;
B cells MS4A1, CD79A; plasma cells MZB1, JCHAIN, IGKC; macrophages CD68, CD163,
C1QA, ITGAX; dendritic cells LAMP3, CD1C; mast cells CPA3, TPSAB1, KIT;
endothelial PECAM1, VWF; lymphatic LYVE1, PROX1; fibroblasts PDGFRA, DCN,
LUM, SFRP4; pericytes/smooth muscle PDGFRB, RGS5, ACTA2; adipocytes ADIPOQ;
proliferation MKI67, TOP2A. Tissue-specific tumor states need the tissue's own
markers (breast: ESR1, FOXA1, ERBB2, CEACAM6).

## Writing the labels

Use the workflow's `cell_types` step (the Preprocessing template has one), else add
it below the cluster step (`workflow_add step=cell_types`). Set `cluster_column` to the cluster column and `labels` to the grouping, with
`workflow_set`:

```json
{"labels": {"outputs": [{"name": "T cell", "members": ["1", "7"]},
                        {"name": "Macrophage", "members": ["2"]}],
            "unassigned": "keep"}}
```

Each output is a label and the clusters it takes. To name an existing column's
clusters, the step alone is enough: `cluster_column` takes any grouping the object has. Set `name` to a new column (e.g.
`cell_type_new`) when the object has a `cell_type` already. Clusters given the
same label merge into one type. Run, then `column_values` of the new column.

Say which calls are uncertain (mixed markers, few cells) and what would settle
them (more markers, the spatial layout: `colour_by` the column and `screenshot`).
