---
name: markers-and-de
description: Marker genes of clusters, differential expression between two groups, regions or saved selections
---

# Markers and differential expression

## Each group against the rest

The `markers` step (in Preprocessing, or added after a cluster or cell type
step): `cluster_column`, `method` (scran by default, or gini),
`top` genes per group. `workflow_result` gives the table.

## One group against another

The same `markers` step with `compare` set to `groups` (`group_1` and
`group_2`, categories of `cluster_column`) or to `selections` (`a` and `b`, saved
selections: select cells, `save_selection`, then name them). For a region against the
rest of the tissue, save the region as a selection first (`select_region`,
`save_selection`).

## Within a subset

`subset` (a saved selection) above the other steps keeps only those cells for
the steps below: for example re-cluster only the immune cells, then find their
markers.

Report fold changes and adjusted p values; a gene "up" in one group that is
expressed in few of its cells (see `marker_table`) is weak evidence.
