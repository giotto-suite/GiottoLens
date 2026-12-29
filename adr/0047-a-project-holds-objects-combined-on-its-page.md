# 0047. A project holds one object per dataset; combining them is a step on its page

- **Status:** Proposed
- **Date:** 2026-12-22
- **Supersedes:** —
- **Superseded by:** —

## Context

The import form takes several datasets at once, each imported as an object of its own
(adr/0038). Its first version also combined them: a switch, on by default, ran one more job
that made a giottoMulti of the batch. That tied a combined object to one import. A dataset
that came later could be added to the project, but the page had no way to combine it with
those already there, short of importing them all again into a new project.

Saving a giottoMulti, GiottoDisk also saves each sample as a snapshot `<name>_<sample>`, whose
tag keeps the sample's data from a prune. A project of three datasets, combined, listed seven
objects. A combined object shares its samples' data: on a 6 GB project of three Xenium
datasets it added 141 MB.

## Decision

**Importing only imports.** Each dataset is an object of the project. The import form has no
combine.

**Objects are combined on the project's page.** Each single-dataset object has a tick box;
Combine makes a giottoMulti of those ticked, saved as an object of the project and opened
(`combine`, `viewer$combine_snapshots()`). The objects are not changed. A dataset imported
later is ticked with whichever others are wanted, and gives another combined object.

**One version of an object at a time.** Any version can be combined, a filtered one for
example; an object's header ticks its newest. The sample is named by its object, its first
version's name, so its cell IDs (`sample::id`) are the same whichever version is combined.

**A combined object is one row.** Its parts are not listed, and their sizes are counted in it.
GiottoDisk records them with the combined object (`snapshotInfo()$members`, 0.0.0.27), which
`.combined_parts()` reads without loading an object. Deleting a combined object deletes
its parts (GiottoDisk); deleting an object leaves those combined from it working.

**A combine that fails or is stopped leaves nothing.** Parts are saved first, and would keep
the name taken: `.combine_undo()` deletes those saved since it started.

## Consequences

- Adding a dataset to a combined object makes a new one. Analysis done on the earlier one
  (clusters, a joint reduction) stays there and is run again on the new one: it was computed on
  other cells.
- A combined object cannot be combined further; the objects it was made from can.
- A combined object saved by an older GiottoDisk has no members recorded, so its parts are listed.
  GiottoClass 0.8.23 cannot read its joint slots either: it is combined again.

## Alternatives considered

- **Combining at import, as a switch:** the case above; it also decided for the user that
  datasets imported together belong together.
- **Adding a dataset to a combined object in place:** its joint slots would describe some of
  its cells and not others.
- **Parts told by name and save time:** what this did before GiottoDisk recorded members. It
  failed when GiottoDisk began writing manifest.json for a giottoMulti.

## References

adr/0038, adr/0039, adr/0045; `.combined_parts()` in `R/projects.R`; `.combine_check()`,
`.jw_combine()`, `.combine_undo()` in `R/import.R`; `inst/viewer-src/ui/combine.ts`.
