# 0035. Datasets are imported from the page through Giotto's readers, in a job of their own

- **Status:** Proposed
- **Date:** 2026-11-19
- **Supersedes:** —
- **Superseded by:** 0036 (in part: "A project first, then its dataset"); 0038 (in part: one
  dataset per project, and a failed import removing what it wrote)

## Context

Since adr/0019 the start page opens existing GiottoDisk projects only; making one from a
platform's output folder needed R code (`sourceCreate()`, `createGiotto<Platform>Object(...,
backend = src)`, `snapshotSave()`). Giotto's readers already know each platform's layout:
`importXenium(dir)` finds the transcripts, boundaries, expression, cell metadata, panel and
image files when it is created (`@paths`, `@micron`), and its `create_gobject` closure
carries the defaults of every loading option in its formals. With `backend =`, the same call
writes a disk-backed project (GiottoDisk's `XeniumDiskReader`).

An import of a whole section takes minutes and writes gigabytes. adr/0025's jobs run in one
daemon per viewer that holds the object shown and writes to that object's vault.

## Decision

**R detects, the page edits, R imports.** The page asks `import_detect` (`platform`, `dir`);
R creates the platform's reader without a backend and answers a form: one field per
argument of `createGiotto<Platform>Object()`, filled from the reader's paths and its
`create_gobject` defaults, each path with whether it exists and a file's size, the reader's
warnings, and a snapshot name. The page shows it for editing and sends
`import_run` with the edited values. R passes only the arguments whose value differs from
the detected one, so every default stays the reader's. A detection error is the reader's
own error; the form is not filled around it.

**Paths come from dialogs, not from the page.** Each path in the form is picked in a dialog
on the screen of the person running R (`browse`): RStudio's through rstudioapi, else the
operating system's (osascript on macOS, PowerShell on Windows, zenity or kdialog on Linux).
R keeps the paths picked; `import_detect`, `import_code` and `import_run` take a path only
when it was picked or is in the form R detected for the picked dataset folder, and refuse
others before reading them. A path's status gives a file's size and no folder size. The
project is a folder name from the page, of letters, digits, `.`, `_` and `-`, in a folder
picked or the form's default.

**A project first, then its dataset.** The start page's "Start a new project…" asks R
(`new_project`) to open a folder dialog, starting in preference `import_dir`; the folder
picked must be new or empty, local (not cloud-synced) and writable, and R makes it a
GiottoDisk project (`sourceCreate()`) and lists it with the recent ones. Its page shows "Add
dataset…" while it has no snapshot; the form imports into it. One dataset per project for
now: a project with a snapshot takes no other. `import_dataset()` in R also takes a new
folder, by default preference `import_dir` (else the parent of the project open) joined with
a name made from the dataset folder.

**The import runs as a job in a daemon of its own**, started for it and stopped when it ends:
it calls `setArtifactDumpDir()`, `sourceCreate()`, the platform's `createGiotto*Object(...,
backend = src)` and `snapshotSave()` (creator `GiottoLens`, kept). It is listed and cancelled
as other jobs are (`job` messages, `cancel_job`), with the reader's messages as its progress
text, and is not cancelled when the object shown changes. Its `job` messages also carry a
checklist (`steps`: id, label, state, start and end times, tiles done of total) and the
last messages (`log`): R plans the steps from the form and the reader's arguments, the job
starts and ends them on GiottoDisk's `giottodisk_step` conditions and counts the running
step's tiles from tilework's progressr updates, and writes them beside the progress file
(`.lens_step_tracker()`). The page shows each step with a timer, a tick or a cross, and a
bar while tiles are counted. A failed or cancelled import
deletes the project folder it created, or what it added to the project it was given, whose
`giottodir.json` it puts back as it was. The answer is the project path and snapshot name;
the page then opens the snapshot with `open`, which asks before dropping Lens work. With
"Run Preprocessing" (on by default), opening that snapshot starts the Analysis panel's
Preprocessing, as a Run would (adr/0021).

`viewer$detect_dataset()` and `viewer$import_dataset()` do the same from R. The form and the
result carry the R code of the import; the page's `import_code` gives it for edited values.

## Consequences

- The page can make R write a new project only in a new or empty folder picked in a dialog,
  and import only into a project without snapshots. The token still guards this
  (SECURITY.md).
- Several datasets in one project wait for the viewer to show more than one.
- The page cannot ask whether a path exists, how large it is, or point the reader at a
  folder of its choosing.
- No import from the page in an R session without a screen (R over SSH); `import_dataset()`
  works there. The dialog blocks R until it closes.
- A second daemon runs during an import, loading Giotto and GiottoDisk again (seconds) and
  holding the import's memory, which is released when it stops.
- The form follows the reader: a new argument of `createGiotto<Platform>Object()` needs a
  field. A reader that stops at detection (Giotto's Xenium reader when no expression matrix is
  found) leaves nothing to edit.
- One platform module per reader in `R/import.R`: Xenium, MERSCOPE, Atera, CosMx, Visium,
  Visium HD, Stereo-seq. Visium, Visium HD and Stereo-seq import through
  `import<Platform>(..., backend = src)$create_gobject(...)`.

## Alternatives considered

- **Paths typed in the page:** the page could ask R about any path (whether it exists, its
  size) and have the reader read any folder, unseen; a folder's size walked every file in it.
- **A folder browser in the page:** R would list folder contents to the page.
- **Detect files in GiottoLens:** a second copy of each reader's layout rules, out of step with
  Giotto as it changes.
- **The viewer's job daemon:** it holds the object shown and its vault as the artifact dump;
  an import would block pulls for minutes and leave the dump pointing at the new project.
- **Import on R's main thread, as `open` loads:** the page and console freeze for minutes and
  it cannot be cancelled.
- **Pass every field to the reader:** the R code shown would repeat each default, and the
  keywords the reader resolves itself (`"cell"`, `"nucleus"`, `"focus"`) would become fixed
  paths.

## References

`R/import.R`, `R/projects.R` (`.browse()`), `R/viewer.R` (`detect_dataset`, `import_dataset`,
`ask`, `import_pick`, `import_request`, `start_job`),
`R/jobs.R` (`.jw_call`), `inst/viewer-src/ui/import.ts`, `inst/viewer-src/ui/start.ts`;
`tests/testthat/test-import.R`, `inst/viewer-src/test/import.test.ts`. Giotto
`importXenium()`, `createGiottoXeniumObject()`; GiottoDisk `importXeniumDisk()`.
