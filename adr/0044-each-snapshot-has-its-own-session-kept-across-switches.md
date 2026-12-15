# 0044. Each snapshot has its own session, kept when the viewer switches away

- **Status:** Proposed
- **Date:** 2026-12-15
- **Supersedes:** 0017 in part (the clean slate on a switch)
- **Superseded by:** —

## Context

adr/0017 starts every load from a clean slate: the working bundle of the object shown is
deleted on a switch, and `set_object()` refuses to switch with work not saved. It rejected
keeping each object's state for when it is shown again, as a second place for Lens work
besides the save, lost on `close()`, invisible, hard to key (spatial unit, feature type,
which cells) and hard to keep out of pruning.

Since then the working bundle became the one place for a viewer's work (adr/0026), stored in
the project and kept by `close()` (adr/0033); workflows moved out of it into workflow
projects per lineage (adr/0043). The viewer is moving towards workflows as the ordered
record on the lineage and analysis modules as exploration of one state. Exploring means
moving between the lineage's snapshots, including from a step of a workflow, and coming back
to one should find its work. A refusal or a lost bundle on every move does not fit that.

## Decision

A **session** is the work done on one snapshot: one working bundle, `bundle.json` naming the
snapshot's tag, object, spatial unit and feature type, as it does now. A viewer shows one
session at a time, so a working bundle now has an id of its own (`work`, folder
`session-<work id>`, one per load) rather than the viewer's session id.

- **Switching sets the session aside.** `load()` (and `load_empty()`) no longer deletes a
  working bundle with work in a project: it writes it a last time, before the hand-over moves
  the project and snapshot shown (`leaving()`), and marks it `aside` in `bundle.json`
  (`set_aside()`). An aside bundle is never live (`.session_live()`), whichever viewer left
  it. `set_object()`, `checkout()`, `open_project()` and the page's `open` no longer refuse
  for work not saved; `discard = TRUE` drops it instead. Only work outside a project, which
  a switch would lose, is still refused. A bundle without work is deleted, as before.
- **Opening a snapshot reopens its session**: after the tabs are told to reload, the R
  user's most recently updated session on that tag, spatial unit and feature type that no
  viewer holds is restored as a save is, then removed (`reopen_session()`); else the new
  bundle starts empty. `open_save()` does not reopen one under the bundle it opens.
- **A session keeps its snapshot.** Setting a session aside, and `close()` keeping work, set
  `keep = TRUE` on its snapshot, as `save()` does, so a hand-over snapshot is not tombstoned
  or pruned under it. A workflow checkpoint is overwritten by its step's next run, so
  exploring one shows a kept copy of it (`<step>_explored`) rather than the checkpoint.
- **A session goes with its snapshot.** Deleting a snapshot (adr/0039) deletes its sessions
  that no viewer holds, and its confirm says so; saves on it stay.

A named save (adr/0026) stays: a frozen copy of a session under a name.

## Consequences

- The tag fixes the cells, so a session's cell-ordered work (metadata, `ids` rules, panels
  with `_idx`) always fits when reopened; no fingerprint check is needed for a session's own
  bundle.
- Exploring keeps snapshots: every checkpoint opened from a workflow gets a kept copy, reused
  when explored again. They show in the snapshot tree and are deleted from it; nothing deletes
  them on its own.
- Sessions pile up in the project, one per snapshot explored with work. The start page lists
  them as recovered work, as before; listing them by snapshot is still to do.
- `add_image()` asks only a tab on the current load: a tab still reloading opens the image
  from `images_added.json`. Restoring a session's added images would otherwise wait on it.
- The unsaved-work check is left for `close()`: a switch loses nothing.
- Revisit if sessions need sharing between users: a session stays its owner's, as a workflow
  project does.

## Alternatives considered

- **Keep 0017's clean slate.** Every move in the lineage either refuses or asks to discard;
  exploration from a workflow step loses its work on the next step explored.
- **State per object in memory, by `objUID()`** (0017's rejected option). The reasons it was
  rejected hold for it, and do not for this: the bundle is the one place for session work
  already, on disk, kept by `close()`, listed on the start page; the tag in `bundle.json`
  is the key; the bundle is under `lens/`, which pruning does not touch, and the snapshot is
  kept by `keep`.
- **One session per lineage, following the viewer.** Its cell-ordered work would not fit
  another snapshot's cells; each move would drop or remap it.
- **Results exported as RDS or qs2 in the session folder.** Bundles are JSON and parquet
  only: the project is writable by others and reading RDS or qs2 can run code. Results kept
  as an object go into a child snapshot through GiottoDisk instead (plan, "Sessions,
  analysis modules and keeping results").

## References

adr/0017, adr/0026, adr/0033, adr/0039, adr/0043; `R/bundle.R` (`bundle.json`,
`.session_live()`, `.lens_saves()`); `vignettes/articles/PLAN_workflow.md`, "Sessions,
analysis modules and keeping results".
