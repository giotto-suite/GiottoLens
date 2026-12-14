# 0039. Snapshots are shown as a tree; the page deletes them and prunes

- **Status:** Proposed
- **Date:** 2026-12-11
- **Supersedes:** 0019 in part (the flat snapshot list)
- **Superseded by:** —

## Context

adr/0019 listed a project's snapshots flat, newest first, and left the tree for later. Each
snapshot's `snapshot.json` names the snapshots it was made from (`parents`, main line first),
and history is read from those sidecars, with no log of its own (adr/0018). With hand-over
saves, imports and analyses all saving into one project, often from more than one session,
a flat list does not say which object came from which.

Removing a dataset is `snapshotDelete()` and then `sourcePrune()` (adr/0038), and only R
could do either. GiottoDisk reports what each snapshot would free and what a prune would
remove (`snapshotInfo(sizes = TRUE)`, `sourceInfo()`) from manifests, in about 45 ms on the
27 GB Atera project, so the page can show them every time it lists a project.

## Decision

**The Objects tab draws the snapshots as a tree.** Rows stay newest first; a graph cell left
of each draws lines to the snapshots it was made from, as `git log --graph` does
(`layoutTree()` in `ui/tree.ts`): a snapshot takes the lane of the first line waiting for it
and hands it to its first parent; another parent gets a lane of its own. Lanes never move
sideways. A project whose snapshots name no parents (saved before GiottoDisk recorded them)
is drawn as the list it was.

**One tree per lineage.** A lineage is the snapshots of one object, which share its uid
(`object` in the sidecar, `GiottoClass::objUID()`); a reader, a join or a multi makes a new
object with a new uid. Lineages are listed one after another, the one changed last first, each
under a header that folds it, so a line never runs past another object's rows: in date order
across the project, an object left alone for a month would keep a lane open beside everything
since. A project with more than three opens with all but the lineage changed last and the one
shown folded. A parent in another lineage (a join's other objects) is a link under the row,
"from <name>", that unfolds its lineage and shows that row. Snapshots saved before the uid
was recorded form one lineage of their own, listed last. With one lineage there is no header.

**Lines go on through snapshots not shown.** A deleted snapshot keeps its sidecar, so R
walks through it to the live snapshots it was made from (`.live_parents()`); the page does
the same through the automatic snapshots it hides (`shownTree()`). Deleted snapshots are not
listed.

**Sizes come with the list.** Each row says what its snapshot reaches; its title says what
deleting it and pruning would free. Under the tree, the project's disk use and what no
snapshot holds.

**The page deletes a snapshot and prunes.** Delete on a row asks R (`delete_snapshot`),
which calls `snapshotDelete()`; never for the snapshot shown, whose object the worker holds.
The confirm names the saves on it, which stay but cannot be opened without it. Prune asks R
(`prune`), which calls `sourcePrune()` with its grace period; refused while this viewer's
jobs run, since what they write is held by no snapshot until they save one. Its confirm says
how recent the newest of it is when that is under a day: it may be another session's work
not saved yet.

No `LensViewer` method: `GiottoDisk::snapshotDelete()` and `GiottoDisk::sourcePrune()` are
the R equivalents.

## Consequences

- Lines cross no other row's text: the graph cell is as wide as the widest lineage's lanes.
- A join's parents are links, not lines: what it was made from is one click away, not drawn.
- A deleted snapshot's line joins its children to its parents with nothing to mark the gap.
- A prune can remove work of another session that has not saved yet; the page warns only
  from the time of the newest artifact. A bulk cleanup of automatic snapshots waits for the
  end-of-session cleanup of hand-over saves (adr/0018), which knows which viewers still run.
- Deleting is on every row but the one shown. There is no undo beyond GiottoDisk's grace
  period.

## Alternatives considered

- **A separate request for sizes, after the list:** not needed at 45 ms on the largest
  project here.
- **One tree over the whole project, in date order:** long empty lanes for objects not
  touched in a while, and a graph as wide as the objects in progress at once.
- **A filter to one lineage:** hides that other objects exist and what a join came from;
  folding gives the same view and keeps both.
- **Deleted snapshots drawn as hollow nodes:** they cannot be opened, and a project with many
  replaced saves would list mostly them.
- **Prune refused while any viewer of the project runs:** the page cannot tell a viewer on
  another machine that stopped from one that runs without the heartbeat files (adr/0033),
  which cover saves, not jobs.

## References

adr/0018, adr/0019, adr/0033, adr/0038; `.project_snapshots()`, `.live_parents()`,
`.project_disk()` in `R/projects.R`; the `delete_snapshot` and `prune` asks in `R/viewer.R`;
`layoutTree()`, `lineages()` in `inst/viewer-src/ui/tree.ts`; `snapshotRow()`,
`lineageHead()`, `diskBar()` in `inst/viewer-src/ui/start.ts`.
