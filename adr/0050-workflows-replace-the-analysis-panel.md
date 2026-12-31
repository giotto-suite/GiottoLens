# 0050. Workflows replace the Analysis panel

- **Status:** Proposed
- **Date:** 2026-12-30
- **Supersedes:** 0022; 0021 and 0032 in part (`LensAnalysis` and the panel's analyses)
- **Superseded by:** —

## Context

The viewer had two ways to run Giotto steps: the Analysis panel's catalog (adr/0022) and
workflows, first an experimental view inside that panel. Both held the same Giotto calls, each
with its own worker side, step keys, protocol messages and tests. The catalog's analyses had
been ported to templates of the workflow.

## Decision

`viewer$analysis()`, `LensAnalysis`, the catalog, its messages (`analysis_*` from the page;
protocol 19) and the preferences `history` and `network_dir` are removed. The left tray shows
the workflow alone, and an import's "Run Preprocessing" adds the `preprocess` template and
starts it. What was not ported goes with the panel rather than holding it back: Automatic types,
the number of clusters chosen by silhouette width, run history, settings files, regions,
clusters colored as their cell type, defaults by platform and number of features, and
networks kept between sessions.

The panel keeps its id `analysis` in the page, `panels()` and `remove_panel()`, and
`analysis_color` its name: saved layouts name the id.

## Consequences

- One set of steps, keys and messages to change and test.
- A workflow's steps wait for Run; Preprocessing reran by itself on each change.
- Scripts calling `viewer$analysis()` stop with an error.
- Labels from a marker list need a workflow step of their own to come back.

## Alternatives considered

- **Port the rest first.** Keeps two systems until the last feature is ported; each can be
  added to workflows as a step when it is asked for.
- **Keep `viewer$analysis()` as an alias of `workflow()`.** Its arguments and the object it
  returned have no equivalent; an alias would fail later and less clearly.
