# 0045. Analysis modules show the tissue and their results side by side, other panes hidden

- **Status:** Proposed
- **Date:** 2026-12-22
- **Supersedes:** 0031 in part (a module's view shown alone, by maximizing its pane)
- **Superseded by:** —

## Context

adr/0031 made a module a mode for one task that shows one view alone, by maximizing its
pane. Analyses that explore one snapshot (niches, spatial interactions, spatial genes,
co-expression) moved out of the lineage's workflow into analysis modules run in the
session (PLAN_workflow.md, "Sessions, analysis modules and keeping results"). Their results
mean something only beside the tissue: which niche is where, which pair of groups sits
together. The workflow editor, itself a module, hides the tissue while it is on. Three
layouts were weighed with George on 2026-12-15: two panes in the main area, results in the
left drawer, results as an ordinary docked tab; he chose two panes.

dockview maximizes one group at a time (`maximizeGroup()`); it cannot maximize two.

## Decision

A module may list `views` to show side by side instead of one `view` alone
(`panels/modules.ts`). The analyses module lists the spatial view and its results pane
(`results`, a module-only dock view): entering it docks the results pane right of the
spatial view, at about 38% of the dock's width, and hides every other dock group
(`group.api.setVisible(false)`, `showViews()` in `panels/dock.ts`). Leaving gives the
hidden groups back before its views go (`releaseViews()`), so their sizes are given back
too. Any layout without such a module unhides every group, so a layout saved while one was
on comes back whole.

The left drawer holds what is computed (the analysis picked, its runs, their steps'
values); the main area what it shows (tissue, results); the right tray how it is drawn
(the layers control).

## Consequences

- dockview saves a hidden group's visibility in the layout. `applyModule()` sets every
  group's visibility again whenever it runs (the module on, or none).
- While an analysis module is on, the dock's other panes are out of reach; leaving it (the
  tray's leave button, `set_module(NULL)`) brings them back. Pinning a result to the dock
  (later) is how a result is kept beside other panes.
- A module needing views that do not exist creates them on entering; module-only views are
  removed on leaving, as the workflow editor's is.
- Revisit if dockview gains maximizing several groups, or if a module needs other panes
  kept (a scatter beside the results).

## Alternatives considered

- **Results in the left drawer**, the spatial view the one maximized pane: no new layout
  code, but the charts share a narrow drawer with the run's values.
- **Results as an ordinary docked tab**: nothing enforces the side-by-side view and the
  other panes stay.
- **Maximize a group holding both views as tabs**: tabs show one at a time.

## References

adr/0031, adr/0032, adr/0044; `panels/modules.ts` (`views`, `applyModule()`),
`panels/dock.ts` (`showViews()`, `releaseViews()`), `panels/analyses.ts`; test
"an analysis picked in its drawer shows the tissue and its results side by side" in
`tests/testthat/test-analyses.R`.
