# 0048. Each object has a row that expands, and a thumbnail of the view as it was last left

- **Status:** Proposed
- **Date:** 2026-12-22
- **Supersedes:** the lineage headers and folding of adr/0039
- **Superseded by:** —

## Context

A project holds one object per dataset (adr/0047), listed together on its page by name.
Nothing showed what a dataset looks like, and an object's versions and saves were spread
over tabs shared with every other object's.

Xenium Explorer 4 shows a picture per dataset on its first page. Its settings database
(`UserSettings.db3`, read, not its code) has a `snapshot` row per dataset with a `screenshot`,
a 201 x 100 PNG, beside a `permalink` holding the view it was taken of (target, zoom, layers,
colours). The picture is that view: the canvas as the user last left it, not one made from the
morphology image. A dataset that never finished opening has an empty one.

## Decision

**A row per object, those worked on first.** The page has two tabs. Objects lists the objects
worked on, the last one first: combined ones, and datasets with a second version or a save. A
dataset only imported is not there. Datasets lists every dataset, in the order made, where they
are ticked and combined. The page opens on Objects, or on Datasets when nothing was worked on.

An object is one row however many versions it has, in columns: its thumbnail, name, cells,
versions, saves and when it was last worked on; on Datasets, its technology too. Open opens it as it was last left, and
the row names what that is: its newest save or work of one's own left, or its newest version if
that was made since. A button expands the row in place to its overview: on the left a larger
thumbnail and what the import read of the run, on the right the saves on it (adr/0026) with
work viewers left, and its versions as a tree (adr/0039). The overview does not repeat the row.
A combined object's samples, which cannot change, are listed once, as links to what each was
made from. On Objects the object worked on last
starts expanded, the others folded. An overview lists the ten latest saves, and the rest when
asked. Saves whose object is not listed come after the objects.

**The thumbnail is the view as last left**, as in Explorer. The page sends the main spatial
view, scaled to 400 x 200, once nothing has been drawn for 1.5 s and when the page is hidden
(`thumbnail`, `ui/thumbnail.ts`). With all of the data in view it is cut to the data, since a
view beside panels is often taller than wide; zoomed in, it is the middle of the view, 2:1.
Toolbars and the scale bar are not on the canvas, so not in it.

**An object never shown gets one drawn from its cells**, where Explorer has none: their
density in Inferno, the whole section. Reading and drawing one took 7 to 12 s for
Xenium sections of 65,506 to 286,883 cells and the three combined (four at once), so a job in
a daemon of its own draws them the first time the project is listed. One per object: a version without one shows its object's.

**Kept in the project**, `lens/thumbnails/<snapshot tag>.png`, by snapshot, as each has its own
view. Those of deleted snapshots are removed when the project is next listed.
`viewer$thumbnails()` gives them from R.

## Consequences

- A thumbnail can show a zoomed-in part or a colouring; it is a reminder of where one was.
- A project that cannot be written to has no thumbnails, and says nothing.
- A viewer closed within 1.5 s of a change can miss it.
- A combined object placed by a `combinedSpace` is drawn side by side until it is opened.

## Alternatives considered

- **Tabs for combined objects, saves and recovered work:** built second; an object and the work
  on it were in different places.
- **A tab per object:** built first; the tabs wrap over several lines in a project of many
  datasets, and only one object is seen at a time.
- **From the morphology image:** not every technology has one, and it says less than the
  cells at this size.
- **Drawn at import:** projects that exist, and objects saved from R, would have none.
- **Drawn in the page from every object's cells:** each object would be read by R on its main
  thread first.

## References

adr/0026, adr/0039, adr/0047; `R/thumbnails.R`; `inst/viewer-src/ui/objects.ts`,
`ui/thumbnail.ts`, `ui/start.ts`.
