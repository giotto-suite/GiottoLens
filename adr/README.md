# Architecture Decision Records

One file per architectural decision, dated and immutable. An ADR records *why a choice was
made at a point in time*, including what was rejected and what the choice costs. It is
history, not documentation of current behaviour.

## Why these exist alongside the other docs

| Doc | Answers | Tense |
|---|---|---|
| `AGENTS.md` | What invariants hold right now, and where the code is | present, terse |
| `vignettes/articles/design.Rmd` | How the architecture works and hangs together | present, narrative |
| `vignettes/articles/roadmap.Rmd` | What we intend to change | future |
| `adr/` (here) | Why we chose this over the alternatives, and when | past, immutable |

Practical test for where something belongs:

- "Masks are cached per rule object; never mutate a rule" → AGENTS.md.
- "Tiles are read whole on a local link and as merged ranges on a slow one" → design.Rmd.
- "We plan a coarse transcript tier" → roadmap.Rmd.
- "We dropped DuckDB-WASM because hyparquet read the polygon tiles in 245 ms against 1.1 s,
  and a viewer without R is not a goal" → ADR.

AGENTS.md and design.Rmd state the *outcome* of an ADR without rehearsing the argument. When
they disagree, AGENTS.md wins for current behaviour and the ADR for intent, and the
disagreement is a sign that a superseding ADR is owed.

## Writing one

1. Copy `0000-template.md` to `NNNN-short-kebab-title.md`, taking the next free number.
   Numbers are record order, not decision order.
2. Fill it in. Keep it to a page; the extra belongs in design.Rmd, linked from the ADR.
3. Add a row to the index below, and an `adr/NNNN` comment at the code the decision
   constrains, where the tempting edit would be made.

## Amending one

An accepted ADR is not edited, except its `Status` line and added links (`Superseded by`).
Everything else changes by writing a new ADR that supersedes it.

Statuses: **Proposed** · **Accepted** · **Superseded by NNNN** · **Reversed** ·
**Deprecated**.

## Scope

Something an outsider, or you in six months, would otherwise change by accident: a decision
that constrains future code, was contested or non-obvious, or has a cost worth remembering.
Not bug fixes, behaviour-preserving refactors or naming conventions (AGENTS.md
"Conventions").

## Index

| # | Title | Status | Date |
|---|---|---|---|
| [0001](0001-selections-are-rules-over-all-cells.md) | Selections are rules over all cells, evaluated in the browser and in R | Accepted | 2026-10-30 |
| [0002](0002-cells-numbered-by-polygon-tile.md) | Cells are numbered by concatenated polygon tiles; the browser holds no string IDs | Accepted | 2026-10-30 |
| [0003](0003-no-browser-data-model.md) | No browser-side data model: DuckDB-WASM and Mosaic removed | Accepted | 2026-10-30 |
| [0004](0004-tile-transfer-whole-or-merged-columns.md) | Tiles are read whole on a fast link and as merged column ranges on a slow one | Accepted | 2026-10-30 |
| [0005](0005-own-point-decoder-sampling-before-decode.md) | Transcript tiles use an own JS decoder that samples before decoding | Accepted | 2026-10-30 |
| [0006](0006-localhost-token-advisory-origin.md) | Serve on localhost under a per-launch token path; the Origin check is advisory | Accepted | 2026-10-30 |
| [0007](0007-interactive-selection-not-through-spatrelate.md) | Interactive selection does not go through `spatRelate()` | Accepted | 2026-10-30 |
| [0008](0008-images-read-by-the-browser-from-the-tiff.md) | Images are read by the browser from their TIFF file, JPEG-2000 decoded in workers | Accepted | 2026-10-31 |
| [0009](0009-panels-docked-with-dockview-config-held-by-r.md) | Panels are docked with dockview-core 4; R holds the saved config | Accepted | 2026-11-02 |
| [0010](0010-cells-are-a-table-drawn-as-marks.md) | Cells are a table drawn as marks; polygons are optional detail | Proposed | 2026-11-02 |
| [0011](0011-binned-features-drawn-as-a-texture.md) | Binned feature data is drawn as a texture | Proposed | 2026-11-02 |
| [0012](0012-density-panel-drawn-as-one-image.md) | The density panel is drawn as one image, its rectangle as two ranges | Accepted | 2026-11-02 |
| [0013](0013-panel-brush-drags-are-live.md) | A panel brush drag is live; its rule is set on release | Accepted | 2026-11-05 |
| [0014](0014-images-registered-by-landmarks-in-the-browser.md) | Images are registered by landmarks in the browser | Proposed | 2026-11-03 |
| [0016](0016-controls-dock-as-self-contained-panels.md) | The side panel's controls dock as self-contained panels | Proposed | 2026-11-07 |
| [0017](0017-objects-switch-within-a-session.md) | A viewer switches objects within its session, each from a clean slate | Proposed | 2026-11-11 |
| [0018](0018-object-shown-from-a-snapshot.md) | The viewer shows a snapshot of the object, in the object's project | Proposed | 2026-11-12 |
| [0019](0019-projects-opened-from-the-page.md) | Projects are opened from the page, and R does the opening | Proposed | 2026-11-12 |
| [0020](0020-regions-held-by-r-compared-in-a-job.md) | Regions are held by R and compared in a job; a picked gene colours by item key | Proposed | 2026-11-18 |
| [0021](0021-analysis-mode-runs-giotto-in-a-worker.md) | An analysis runs its Giotto steps as jobs, as a step tree keyed from the snapshot | Proposed | 2026-11-19 |
| [0022](0022-analysis-catalog-and-session-history.md) | Analyses are catalog entries added from a dialog; finished runs are kept for the session | Proposed | 2026-11-11 |
| [0023](0023-spatial-view-docks-one-deck-per-view.md) | The spatial view docks, one Deck per view; page controls move to a tools bar and a selection bar | Proposed | 2026-11-17 |
| [0024](0024-fields-hold-item-keys-items-are-cached-not-metadata.md) | A field holds an item key; items are cached by the page, not added to the metadata | Proposed | 2026-11-18 |
| [0025](0025-jobs-run-in-one-mirai-daemon-holding-the-object.md) | Jobs run in one mirai daemon per viewer, which holds the object shown | Proposed | 2026-11-18 |
| [0026](0026-lens-work-saved-as-a-bundle-in-the-project.md) | Lens work is saved as a bundle directory in the object's project | Proposed | 2026-11-19 |
| [0027](0027-controls-in-a-tray-beside-the-dock.md) | The controls are in a fixed-width tray beside the dock; the dock holds views | Proposed | 2026-11-19 |
| [0028](0028-one-window-shows-the-viewer-data-under-a-secret-path.md) | One window shows the viewer; the data is served under a secret sent to it | Proposed | 2026-11-19 |
| [0029](0029-saved-selections-are-rule-sets.md) | Saved selections are rule sets, restored editable | Proposed | 2026-11-20 |
| [0030](0030-tray-shows-several-controls.md) | The tray shows several controls at once, stacked, and its dividers drag | Proposed | 2026-11-22 |
| [0031](0031-modules-are-modes-for-one-task.md) | Modules are modes for one task: their controls in the tray, their view alone | Proposed | 2026-11-22 |
| [0032](0032-analysis-in-a-left-tray.md) | The Analysis panel is a left tray beside the tools rail, not a dock pane | Proposed | 2026-11-23 |
| [0033](0033-saves-deleted-from-the-page-working-bundles-named-by-owner.md) | Saves are deleted from the page; a working bundle names its user and beats | Proposed | 2026-11-23 |
| [0034](0034-page-actions-report-to-the-page.md) | What the page asks R to do reports to the page, not the console | Proposed | 2026-11-24 |
| [0035](0035-datasets-imported-from-the-page-through-giotto-readers.md) | Datasets are imported from the page through Giotto's readers, in a job of their own | Proposed | 2026-11-19 |
| [0036](0036-new-projects-made-from-a-dataset-named-from-its-run.md) | New projects are made from a dataset on the start page, named from the run's files | Proposed | 2026-11-25 |
| [0037](0037-polygon-cells-drawn-as-polygons-up-to-a-cap.md) | Cells with polygons are drawn as polygons at every zoom, up to a cell count | Proposed | 2026-12-05 |
| [0038](0038-an-import-runs-the-reader-several-per-project.md) | An import runs the reader and saveGiotto(); a project takes several, and nothing undoes them | Proposed | 2026-12-10 |
| [0039](0039-snapshots-shown-as-a-tree-deleted-and-pruned-from-the-page.md) | Snapshots are shown as a tree; the page deletes them and prunes | Proposed | 2026-12-11 |
| [0040](0040-polygons-limited-by-cells-in-view-and-a-scale-bar-length.md) | Polygons are limited by cells in view and switch at a scale bar length | Proposed | 2026-12-11 |
| [0041](0041-dots-thinned-to-a-density-tooltip-found-when-the-pointer-rests.md) | Dots are thinned to a density, and their tooltip is found when the pointer rests | Proposed | 2026-12-11 |
| [0042](0042-polygon-render-distance-optional-off-by-default.md) | The polygon render distance is optional, off by default | Proposed | 2026-12-11 |
| [0045](0045-a-gmulti-is-one-object-its-samples-placed-per-tile.md) | A giottoMulti is shown as one object, its samples placed per tile | Proposed | 2026-12-18 |
| [0046](0046-several-spatial-views-each-may-show-one-sample.md) | Several spatial views share the cells; each has its own camera, rule and sample | Proposed | 2026-12-18 |
| [0050](0050-workflows-replace-the-analysis-panel.md) | Workflows replace the Analysis panel | Proposed | 2026-12-30 |
| [0051](0051-assistant-is-headless-claude-code-driving-the-r-api.md) | The assistant is headless Claude Code driving the R API through an MCP endpoint | Proposed | 2026-12-08 |
| [0052](0052-assistant-chats-saved-as-json-in-the-project.md) | Assistant chats are saved as JSON in the project, shown read-only | Proposed | 2026-12-10 |
| [0053](0053-assistant-providers-run-in-their-own-apps.md) | ChatGPT and Gemini join Claude, each in its company's own app, locked to the viewer's tools | Proposed | 2026-12-30 |
| [0054](0054-local-models-through-ollama-run-the-tools-in-r.md) | Local models through Ollama: R holds the conversation and runs the tools | Proposed | 2026-12-30 |
