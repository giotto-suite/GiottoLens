# 0043. Workflows connect only through saves, and live in workflow projects per lineage

- **Status:** Proposed
- **Date:** 2026-12-14
- **Supersedes:** —
- **Superseded by:** —

## Context

The first version of workflow tabs (GiottoLens#109) let a step take another tab's output
item by item. An empty item parameter took, after an item made above it and a default for
its kind, the newest output of that kind in any other tab, and the worker copied each item
onto the reading step's object (`.cw_take_items()`).

That made the graph between tabs an output of planning, not an input:

- To plan one tab, the set planned the others, which planned the others, with each tab
  being planned left out to avoid cycles. Planning one of n tabs went over every order of
  the others, (n−1)!: with 7 tabs, one pass of `steps()` took 75 s on the test fixture, and on a
  209,467-cell Xenium object steps of 1–5 s kept R busy for 2–11 minutes (GiottoLens#110).
- Each tab saw the others with itself left out, so there was no single plan of the set. Two
  Preprocessing tabs each read the other's normalized values (the `process` step prefers
  `raw`, but another tab's newest output came first), so the second tab normalized values
  that were already normalized, and running either recursed about 1,150 levels deep.
- Items copied from another tab's object were joined by cell ID, with no check that the two
  tabs had the same cells.

The tabs also lived in the viewer: in `state.json` of the Lens save, tied to the snapshot
shown, and dropped by `set_object()`. Lens saves are static (adr/0033); workflows change all
the time. Steps read saved selections as rules, evaluated against the viewer's data when a
step ran, so a step could read a cluster as the viewer had it, not as its own input did, and
a change of the viewer's data did not make the step stale.

## Decision

**Tabs connect only through saves.** A tab's input is a snapshot of the object's lineage,
chosen when the tab is made (by default the one the viewer shows); its root key is
`snapshot:<tag>`. A **Save** step writes a snapshot (`keep = TRUE`) under a name. Another
tab may take that name as its input: it follows the name, so a new tag of it changes the
tab's root key and every step below is stale. Nothing else crosses between tabs; results,
tables and colours stay in their tab or go to the viewer.

- A Save step overwrites only a name whose live tag is the one it last wrote (kept with its
  result); a name another wrote stops it, unless its `replace` is `any`. It writes a new tag
  only when its key changed.
- When a Save step writes a new tag, the tabs of the same workflow project that take the name
  start. A save from elsewhere (R, another viewer) only makes them stale.
- A link that would make a cycle (a tab taking, through saves, its own output) is refused
  when it is made.
- Selections a step reads are frozen: the cell IDs, taken from the viewer when the parameter
  is set, are kept with the workflow, and the step is keyed by them.
- After each object step runs, its object is saved as a checkpoint (`keep = FALSE`, one name
  per step, overwritten), so a step whose input the worker no longer holds loads it instead of
  running the steps above again, in this session or a later one.

**Tabs live in a workflow project.** A workflow project is the set of tabs, stored in the
project at `lens/workflows/<id>/` (JSON and parquet), for one lineage (`objUID()`), with an
owner. It is set up when the workflow pane opens or `viewer$workflows()` is called, written
on its first change and then after every change, and never part of a Lens save. Only its owner
changes or runs it; others open it to read or copy it. A second session of the owner opens it
to read while the first holds it.

## Consequences

- Planning is per tab and linear: a tab's input is a name looked up in the project's
  snapshots, and planning never plans another tab. The (n−1)! search, its memo and the cycle
  guard of GiottoLens#110 are not needed.
- A tab cannot combine items from two others. Exploring side by side and merging needs a
  merge step with a rule for cells that differ; there is none.
- Every link costs a snapshot. The object's in-memory part is saved as qs2 when installed;
  on-disk data is shared through the vault, not copied.
- A step that leaves polygons or points in memory cannot be saved or checkpointed: a snapshot
  of in-memory terra objects loads back with dead pointers. Such a Save step fails with that
  reason, and such an object step is not checkpointed.
- Workflows are no longer unsaved work of the viewer, and opening a Lens save does not
  restore them; a Lens save made before this holds its workflow, which is moved into a new
  workflow project of the user's when it is opened.
- The worker holds an object per root (`snapshot:<tag>`) instead of one, under the same cap.

## Alternatives considered

- **Keep per-item links and memoize planning** (GiottoLens#110). Planning falls to
  n·(2^(n−1)−1) plans per change, but the views of the set still disagree, and the cycle and
  the double normalization stay.
- **Freeze nothing; take another tab's output only when wired explicitly.** Removes the cycle
  from empty parameters, but keeps item copying between objects with different cells and the
  planning across tabs.
- **Loose checkpoints in the session folder.** Cheaper, but not registered, so they protect no
  artifacts: `sourcePrune()` may remove what they need, and the snapshot tree does not show them.
- **Workflows in the Lens save.** Static saves would freeze a changing thing, and which save
  holds the newest workflow becomes a question.

## References

- `R/workflow-set.R` (`.LensWorkflowSet`: tabs, inputs, the trigger, storage), `R/workflow.R`
  (root per tab, the Save step's guard, checkpoints, frozen selections), `R/viewer.R`
  (`workflows()`, setup when the pane opens).
- `vignettes/articles/PLAN_workflow.md`, "Workflow projects and saves".
- GiottoLens#109, #110; adr/0018 (hand-over snapshots, `keep`), adr/0026, adr/0033 (saves are
  static), adr/0039 (snapshot tree).
