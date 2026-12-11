# 0036. New projects are made from a dataset on the start page, named from the run's files

- **Status:** Proposed
- **Date:** 2026-11-25
- **Supersedes:** 0035 (in part: "A project first, then its dataset")
- **Superseded by:** 0038 (in part: "Add dataset…" only for a project without snapshots)

## Context

Since adr/0035 a new project took two steps: "Start a new project…" asked for an empty
folder in a dialog and made it a GiottoDisk project, and its page then offered "Add
dataset…". The folder was named by hand before the dataset was known. A viewer without an
object showed the start page in place of the view, while a viewer with one showed the same
page as a dialog from the tools bar's project button.

Each platform's output names its sample: `region_name` in Xenium's `experiment.xenium` and
Atera's `experiment.spatial` (the name typed at run setup; `run_name` names the run), `experimentName` in MERSCOPE's
`experiment.json` with the region folder, `Run_Tissue_name` in CosMx's cell metadata
(also the files' prefix), `Sample ID` in Space Ranger's `metrics_summary.csv`, and the chip's
serial number in Stereo-seq's `.gef` file names. Users of Giotto named projects by hand.

## Decision

**One dialog.** The project dialog opens on its own when no object is loaded, without a
close button, and closes only when a snapshot opens; otherwise it opens from the tools bar's
project button. While an import runs it shows only the import's steps and does not close
(button, Escape or a click outside); a failed or cancelled import shows the form again. "Open a project" (path, Browse, Recent) folds away
under "Create new project…", whose form shows only the technologies until one is picked.

**The dataset first, then its project.** The new project form takes a technology (a row of
buttons, `ui/platforms.ts`), the dataset folder (a dialog), then the project's name,
description and folder, then the import form R detects (adr/0035). R answers `import_name`
before the form: the sample's name from the run's files (`.import_sample()`, cleaned to
letters, digits, `.`, `_`, `-`; else the dataset folder's name), MERSCOPE's
`experimentDescription`, the run's details (run name, region, start time, slide, cassette,
preparation, instrument, panel; `.import_extra()`), and the folder projects go in. The details
are recorded on the imported snapshot's `extra` beside `platform`. The name and description follow
the dataset until edited. The project's folder is the name in that folder, or in one picked
in a dialog. `import_run` with `new_project` (`parent`, `name`) imports into it; R checks the
name and that `parent` was picked or is the default, and that the folder is new or empty.
The description is saved with the snapshot.

**A default folder.** Without preference `import_dir`, new projects go in `GiottoLens` in
the home folder (`USERPROFILE` on Windows, where R's home is often the synced Documents
folder), made by the first import there. `import_dataset()` names a new project the same
way.

## Consequences

- "Start a new project…" is gone from the page; `new_project` stays an `ask` op. "Add
  dataset…" stays for a project without snapshots.
- A new reader needs a `.import_sample_*()` reader for its name, or the folder's name is used.
- A technology without an import gets `importable: false`: its button is shown, disabled.
- The snapshot is still named `imported`; the project carries the sample's name.
- Values made for tests or left at the instrument's default (`S0`, `region_01`) make weak
  names; they are shown for editing.

## Alternatives considered

- **Keep the folder dialog first:** the name is chosen before the run's files are read.
- **Name from the folder only (adr/0035's `import_dataset()` default):** Xenium and MERSCOPE
  folders carry instrument serials and dates (`output-XETG00253__0088486__Region_1__...`).
- **Read the name in `import_detect` only:** detection loads Giotto's reader and can take
  seconds; `import_name` reads one small file.
- **A typed project path:** the page could make R write any folder; adr/0035 keeps paths to
  dialogs.
- **Default folder `~/Documents/GiottoLens`:** often cloud-synced (OneDrive, iCloud), which
  imports refuse.

## References

`R/import.R` (`.import_sample()`, `.import_sample_spaceranger()`, `.default_projects_dir()`,
`.import_name_check()`),
`R/viewer.R` (`ask` `import_name`, `import_request`, `new_project_path`, `make_default_base`),
`inst/viewer-src/ui/create.ts`, `ui/create-model.ts`, `ui/platforms.ts`, `ui/start.ts`,
`ui/import.ts`; `tests/testthat/test-import.R`, `tests/testthat/test-e2e-import.R`,
`inst/viewer-src/test/ui/create.test.ts`.
