# 0038. An import runs the reader and saveGiotto(); a project takes several, and nothing undoes them

- **Status:** Proposed
- **Date:** 2026-12-10
- **Supersedes:** 0035 (in part: one dataset per project, and a failed import removing what
  it wrote), 0036 (in part: "Add dataset…" only for a project without snapshots)
- **Superseded by:** —

## Context

adr/0035 let a project take one dataset, so that an import could be undone as a unit. Before
an import GiottoLens recorded the files in the project folder and the bytes of
`giottodir.json` (`.lens_import.json`). To undo an import, or after one failed, it deleted
the files that had appeared and wrote the old `giottodir.json` back.

That treats a project as plain files. GiottoDisk owns what is in a project: the registry, the
vault and the snapshots. Since GiottoDisk's schema v3 the registry is a series of versions,
of which GiottoDisk keeps the last two. An undo deleted them all as added files. The project
then reported schema v2, GiottoDisk refused to write to it, and the records from before the
import were lost (GiottoLens#111). `giottodir.json` is only a stub that marks the project and
gives its schema version; writing it back restores nothing.

GiottoDisk already removes data: `snapshotDelete()` drops a snapshot, and `sourcePrune()`
removes what no snapshot refers to.

## Decision

**An import is the reader run as R code would run it.** A project is made only when there is
none to import into: the job opens a project with `gDirSource()`, and calls `sourceCreate()`
only for a new or empty folder (the start page's new project form, or `import_dataset()` given
one). It then points the artifact dump at the project's vault (`setArtifactDumpDir(src)`),
runs the platform's reader with `backend = src`, and calls `saveGiotto(g, name = )`. The R
code the form shows is the same.

**No undo, and no rollback.** GiottoLens writes into a project only through GiottoDisk. The
start page has no "Remove this import…". What a failed or cancelled import wrote stays in the
project, where no snapshot refers to it, so `sourcePrune()` removes it. A project folder made
for an import also stays: a second try can import into it. Removing a dataset is
`snapshotDelete()` and `sourcePrune()`, which belong with the start page's snapshot list
when it grows a view of the snapshots' history. They are not part of an import.

**A project takes several datasets.** "Add dataset…" is on every project's page. Each import
saves a snapshot of its own. Its default name is `imported`, else `imported_2`,
`imported_3`... (the first not taken): `import_detect` takes the project imported into
(`project`), and `import_dataset(snapshot = NULL)` does the same. A name already taken is
refused before the job starts, not by `snapshotSave()` after the reader has run.

**The reader runs with preference `threads` workers.** tilework spreads a reader's tiles over
future's plan, which is sequential unless set, so imports ran on one core with a warning. With
more than one thread the job sets `future.mirai::mirai_multisession` (else
`future::multisession`) with that many workers, and sets the plan back to sequential when it
ends.

## Consequences

- The reader writes its stores straight into the vault. With the dump set to the project
  folder, as before, they were written loose at the project's top level until the save moved
  them, where `sourcePrune()` would not find them after a failed import.
- An existing project can take an import from the page. The page can make R write into any
  project it can open, not only an empty one; the token still guards this (SECURITY.md).
- A failed import leaves files in the project until it is pruned. A project made for it stays,
  holding no snapshot.
- Projects that have a `.lens_import.json` keep it. Nothing reads it any more.
- Each import starts `threads` workers inside its own daemon, each loading Giotto and
  GiottoDisk (seconds). For a small dataset that can take longer than the work it spreads.
- The R code shown does not set a plan. Run as shown, it reads sequentially.

## Alternatives considered

- **Keep the record, and undo through GiottoDisk:** each removal is already
  `snapshotDelete()` and `sourcePrune()`; a second path for imports alone would duplicate them.
- **Remove a failed import's project folder:** an undo by another name; the folder also holds
  what the viewer wrote there.
- **The sample's name as the snapshot's default name:** clearer in a project with several
  datasets, but a change to naming that this decision does not need.

## References

`R/import.R` (`.jw_import()`, `.import_code()`, `.import_project_check()`,
`.import_snapshot_default()`, `.import_snapshot_check()`), `R/viewer.R` (`import_dataset`,
`import_detect`, `start_import`), `inst/viewer-src/ui/start.ts`,
`inst/viewer-src/ui/import.ts`; `tests/testthat/test-import.R`. GiottoLens#111.
