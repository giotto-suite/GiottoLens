# GiottoLens

Interactive viewer for GiottoDisk-backed spatial data. `launch_lens()` starts an httpuv
server and opens a deck.gl viewer in the browser, with two-way communication with the R
session over a WebSocket. The `LensViewer` R6 methods are also the agent API: anything a user
can do in the browser has an R equivalent.

## Documentation map

This file is the entry point for code work: navigation, constraints, invariants. Rationale
and direction live elsewhere:

| Doc | Role |
|---|---|
| `AGENTS.md` (this file) | Code navigation, constraints, invariants. Read first when modifying code. |
| `vignettes/articles/design.Rmd` | Architecture and rationale: serving, the cell index, selection rules, the store, tile reads, the R/agent API, measurements. |
| `vignettes/articles/roadmap.Rmd` | Direction: panels, the large-data path, data delivery, images, plugins. |
| `adr/` | Architecture Decision Records: why a choice was made, what was rejected, what it costs. Dated and immutable; read before changing a decision. Format and index in `adr/README.md`. |
| `.claude/skills/giottolens-change/` | Checklist for changing the viewer or the R API (both sides, bundle, tests, docs). |
| `NEWS.md` | User-visible changes per version. Add an entry when you change behaviour, an argument or an export. |
| `README.md` | User-facing: install, quick start, R and agent API. |
| `SECURITY.md` | What the server exposes, how it is protected, how to report problems. |

When a decision looks arbitrary and you are tempted to undo it, check `adr/` first; the
alternatives were often measured. Write a new ADR when you make a call a future reader could
reasonably reverse, especially one backed by a measurement, and add the `adr/NNNN` pointer at
the code it constrains.

## Package structure

```
R/
  viewer.R     launch_lens(), LensViewer (R API), viewer registry, IDE detection, input checks
  server.R     httpuv app: static paths, Range data handler, WebSocket token/Origin
  protocol.R   message types, parsing, selection bitmasks
  rules.R      selection rules: validation, evaluation in R, summaries/code, lens_*() builders
  export.R     export_manifest(): manifest.json + cells.parquet from tile stores or spatial locations
  marks.R      cell marks for cells without polygons: user mark, bin grid fit, neighbour spacing
  projects.R   opening projects: path check, snapshot list, default keys, recent projects,
               folder and file dialogs: RStudio's, else the OS's (.browse(); option
               GiottoLens.dialog in tests) (adr/0019, adr/0035); what a snapshot is and
               holds from its sidecars (.object_info()); the tree's parents through deleted
               snapshots (.live_parents()) and the project's disk use (.project_disk()),
               adr/0039
  import.R     adding a dataset to a project (adr/0035, adr/0038): platforms (Xenium, MERSCOPE), the
               form from Giotto's reader (.import_detect()), its values to reader arguments
               (.import_form_args()), project checks, the R code, the job (.jw_import());
               the sample's name from the run's files (.import_sample(), adr/0036)
  metadata.R   prep_meta(), .write_metadata()
  bundle.R     saves (adr/0026): the working bundle's layout, listing saves (.lens_saves()),
               finding one by name (.find_save()), copying one (.copy_bundle())
  catalog.R    what the object shown can pull (.lens_catalog()) and the plan for one
               spatValues() call over it (.pull_items(), .pull_plan()); item keys
               (.item_key(), .parse_item_key(), adr/0024)
  jobs.R       jobs: the viewer's mirai daemon holding the object shown, its helpers
               (.jw_object(), .jw_run(), .lens_progress()), adr/0025
  selections.R saved selections' names, the comparison job (.selection_de()), its
               expression source (.de_source()) and volcano spec (.de_volcano()),
               adr/0029, adr/0020
  analyses.R   analysis runs (`viewer$analyses()`, `.LensRuns`): the session's short workflows
               per analysis module, `.module_analyses()` the analyses offered
  analysis.R   LensAnalysis (step keys rooted at the snapshot, the poll loop over jobs through
               .AnalysisWorker, results to the viewer), the daemon side (.aw_*), adr/0021
  analysis-*.R the analysis steps and catalog: parameters, menu choices, run/result (adr/0022)
  workflow.R   workflows (experimental): steps, keys, the worker side (.cw_*), a tab's input and
               checkpoints; workflow-library.R the steps, operations and templates;
               workflow-set.R workflow projects: tabs, saves between them, storage (adr/0043);
               workflow-code.R code steps (`.code_step()`, `.code_report()`) and the
               accepted list
  preferences.R lens_preferences(): built-in defaults, the preferences file, broadcast to viewers
  images.R     .image_source() (the file an image is read from), .pick_images(), manifest entries,
               .tiff_info() (a TIFF's size, layout and pyramid from its header, base R)
  registration.R  registration_update parsing, registration_matrix(), write_registration(),
               Xenium Explorer CSVs, .registered_image() (giottoAffineImage)
tests/testthat/   unit, server integration (websocket client), e2e (chromote)
inst/viewer-src/  Vite source (edit here, then npm run build:dev)
  main.js            bootstrap and wiring
  core/       state.js (runtime), store.ts (config + selection), persist.ts (config saved
              through R), comms.js (protocol), remote.js (R commands), constants.js
  data/       parquet.ts (reads, transfer modes, codecs), point-decode.ts, cells.ts, meta.ts,
              catalog.ts (the object's sources, fetched once), items.ts (item keys, the
              item cache, fields: a column or an item),
              tiles.js, schedule.js, wkb.ts, tx-decode.ts + tx-worker.ts + tx-pool.js,
              images.ts (pixel sources per level), j2k.ts + img-worker.ts + img-pool.ts,
              registration.ts (affines, landmark fit, flips and turns)
  selection/  rules.ts (evaluate/combine/masks), geometry.ts, selection.ts (tools),
              live.ts (panel brush drags: bucket index, live counts, adr/0013)
  render/     render.js, schedule.js (requestRender), colors.ts, marks.ts (cell dots and marks),
              landmarks.ts (registration pairs)
  spatial/    view.ts (the spatial view panel: its DOM, Deck and camera), current.ts
              (spatialView(): the open view, or null)
  ui/         input.js (a view's tools), annotations.js (names, sync to R), rename.ts (a name edited
              in place in a list, on a double-click), flyout.ts (a panel beside the tools rail), tooltip.js,
              rules.js (rule labels), selbar.js (selection bar), release.js, dom.js, registration.ts
              (landmark tool, image pane), start.ts (start page and project dialog, through askR()),
              tree.ts (the start page's snapshot tree: lanes, lineages, hidden snapshots, sizes),
              import.ts + import-model.ts (the start page's import form), create.ts +
              create-model.ts (the new project form, adr/0036), platforms.ts (its technologies
              and their icons),
              jobs.ts (the tools bar's jobs button and popover; the page's list of jobs),
              info.ts (the tools bar's info button: the snapshot shown, from its sidecars),
              log.ts (the log: the status line's notice, the bottom bar's log button and drawer),
              preferences.ts (the tools bar's Preferences dialog), cell-hover.ts (the tooltip
              of cells drawn as marks, found on the CPU when the pointer rests, adr/0041),
              slow-notice.ts (the slow-drawing note over the spatial view)
  panels/     dock.ts (dockview: view types, placement, layout), tray.ts (the controls' tray:
              CONTROLS, rail, sections), tools.ts (the tools rail), selection.ts (the selection
              panel: AND/OR, invert, clear, the rule cards, saved selections),
              scatter.js, histogram.js,
              density.ts (2D bins as one image), table.ts (the cell table; filter.ts its
              filter button, the `meta` rule), spec.js (pushed
              Vega-Lite), controls.js (chart
              control bar and tool stack); controls: layers.ts (a section per layer: visibility,
              opacity and the layer's settings, from cells.ts (colour by, legend,
              outlines), transcripts.ts (genes), images.ts, and the annotations' names
              and outlines), selection.ts,
              data.ts (the Data panel, a flyout from the tools rail: what to pull from the object, through askR()),
              saved.ts (saved selections, the selection panel's lower section;
              saved-model.ts its helpers),
              analysis.js + analysis-model.ts (the Analysis panel, in the left tray: drawer.ts),
              analyses.ts (the analyses drawer and an analysis module's results pane),
              picker.ts (the popover a field picks a column or an item with),
              register.ts, annotations.ts (the annotations' list)
  test/       vitest (+ fixtures/)
inst/viewer/  built bundle, served at runtime: committed by CI after merge, never in PRs
inst/viewer-dev/  local build (npm run build:dev), untracked and not in the package build
adr/          decision records
```

## Workflow

```bash
cd inst/viewer-src && npm ci && npm test && npm run typecheck && npm run build:dev
```

```r
devtools::load_all(); devtools::test()   # e2e needs Chrome and NOT_CRAN=true
viewer <- launch_lens(g); viewer$push_metadata(g, dimreds = "umap")
```

- **Branches.** Feature branches open PRs against `dev` and are deleted on merge. `dev` →
  `main` is a release: bump the version in `DESCRIPTION`. Rulesets block deleting or
  force-pushing `dev` and `main`.
- **Never commit `inst/viewer/`.** Build locally with `npm run build:dev`, which writes the
  untracked `inst/viewer-dev/`; `.viewer_dir()` serves it while it is newer than
  `inst/viewer/`. `npm run build` writes `inst/viewer/` itself (CI's build); after using it,
  `git restore inst/viewer`. A PR that changes `inst/viewer/` fails CI. After a merge into
  `dev`, CI builds it and commits it there; a release PR into `main` fails if `dev`'s bundle
  does not match its source. Installs from `dev` or `main` need no Node, and no CI writes to `main`.
- The R-CMD-check CI job cannot install the suite's dependency chain yet; test locally.

## Key invariants

### Serving (`R/server.R`)

- The project folder is never served: only mounted stores, image files, the temp dir and the
  viewer's own working bundle (adr/0026). A folder or file name never carries the token.
  Everything is under `/lens/<token>/` (random
  per launch; any other path is a 404) and the viewer uses page-relative URLs (resolve against
  `document.baseURI`; the Vite `base` is `./`), so path-prefixing proxies work:
  - `/lens/<token>/`: bundle, from the package;
  - `.../ws`: the WebSocket;
  - `.../d/<secret>/`: the data, below. The secret is sent only in `grant`, to the window
    that shows the viewer (adr/0028); the page builds every data URL with `dataUrl()`
    (`core/base.ts`), never from `document.baseURI` directly;
  - `.../d/<secret>/session/`: per-viewer temp dir (manifest, `cells-<load>.parquet`, `items/`, job
    progress), removed by `close()`. A file whose name stays across loads (the manifest) is
    fetched with `cache: 'no-store'`;
  - `.../work/`: the working bundle (metadata, panel data), through `.data_response()`, which
    checks real paths on every request: it is in the project, where others may write;
  - `.../files/<layer>/`: store directories, whole files from httpuv's own thread (no R);
  - `.../data/<layer>/`: the same through `.data_response()`, Range-aware, on R's main thread;
  - `.../image/<k>`: image file k only (never its folder), through `.data_response()`.
- One window shows the viewer (adr/0028). A page says `hello` (with the key of its last
  grant) on every connect; R answers `grant` (data secret, key) or `wait` (code). R reads
  only `hello` from a window that does not show the viewer, and sends to the one that does
  from its `ready` on (`conns` holds that one socket; `pending` the one granted until its
  `ready`; `knocks` the others). `viewer$allow(code)` or the `claim` ask from the window that shows
  the viewer, both with the code the waiting window shows, moves it (the code goes to the
  waiting window alone: never print it, log it or send it elsewhere); the old window gets `released`, and a new secret ends its data paths
  (`new_secret()`). The key from a second connection while that window is connected gets it
  a `probe` (a request, answered with `reply`): answered, the newcomer waits with a code; not
  answered in `.lens_probe_wait` seconds, the newcomer is given the viewer. The window
  released gets the viewer back with its old key while no window shows it, until the new
  one's `ready` (`previous_key`). Past `.lens_knocks_max` other windows the oldest is closed.
    A waiting window whose socket closes shows no code until R sends one again (gate state
  `reconnecting`). `ready` from a window that never said `hello` warns once, naming its
  protocol when it is one number and `?` otherwise.
  `launch_lens(open = FALSE)` needs `viewer$allow()` before the URL is
  opened; the test helpers `ws_client()` and `lens_browser()` call it.
- httpuv `staticPath` ignores Range. Headers include `Content-Encoding: identity`
  (httpuv gzips otherwise, and fetch cannot opt out).
- Binds `127.0.0.1` on a random port. The token path is the access check for files and the
  WebSocket alike, since httpuv's static thread cannot check anything per request; the Origin
  check rejects non-loopback foreign pages and is off behind RStudio Server's proxy (adr/0006,
  `SECURITY.md`). Never serve anything outside `.lens_root(token)`.
- Tokens come from `.rand_id()` (`nanonext::random()`), never `sample()`. A store with a symlink
  leading out of it is not mounted statically: `files/` goes through `.data_response()`,
  which checks real paths (`.links_outside()`).
- Browser-supplied text printed in the console goes through `.console_text()`; strings in
  generated R code (`.rule_code()`) through `encodeString()`.
- `launch_lens()` opens RStudio's viewer pane via `getOption("viewer")`, Positron's via
  `browseURL()`, otherwise the browser (`.ide()`, `.open_viewer()`). With
  `options(GiottoLens.viewer = "browser")` it is the system's browser, through
  `.open_system()` in Positron, whose `browseURL()` shows the pane.

### Objects in a session (adr/0017)

- The server outlives the object: `launch_lens()` and `set_object()` both go through
  `private$load()` (`load_empty()` for none). The stores and images served are in
  `private$routes`, read per request; never capture them in a closure.
- Everything that belongs to the object shown is reset by `load()` through `clear_object()`
  (config, rules, combine, pushed panels and their files, metadata and its files, column
  types, annotations, registration, `cells_xy`, added images) or set by it (cell IDs, cell table, routes,
  the catalog).
  A new per-object field goes there, or a switch leaks it into the next object. Nothing is
  kept in memory for an object not shown; its work is in its session, on disk (below).
- A giotto object is shown from a snapshot in its project (adr/0018): `handover()` runs
  first in `load()`, so a refusal changes nothing. The project follows the object
  (`g@source`); `project` is only for an object not in one. Never let a hand-over save move
  data: check `GiottoDisk::sourceContains(src, g)` before `snapshotSave()`. Layers and
  images are worked out again from the object as saved.
- Untiled geometry stores are one tile (`.store_tiles()`); `.check_tile_store()` caps them
  (`.lens_untiled_max`, measured; update the comment when re-measuring).
- Each snapshot has its own session (adr/0044). A switch (`load()`, `load_empty()`) sets the
  working bundle with work (`lens_work()`: rules, annotations, saved selections, pushed
  panels, added images, registration, an analysis; settings alone are not counted) aside in
  the project: written before `handover()` moves the project and snapshot (`leaving()`),
  marked `aside` in `bundle.json`, its snapshot kept (`set_aside()`). After the tabs are told
  to reload, `reopen_session()` restores the R user's latest aside session on the new
  snapshot (tag, spatial unit, feature type) and removes it; `open_bundle()` passes
  `reopen = FALSE`. `check_work()` refuses only work outside a project; with `discard` it
  sets `discard_next`, which the next `leaving()` takes, and every caller resets on exit. The
  page's `open` ask follows the same rule (code `work`); never add a second rule there.

### Saves (adr/0026)

- The viewer's work lives in its working bundle, `private$work`: `lens/session-<work id>/`
  (`work_id`, new per load; `bundle.json` `work`) in the project of the object shown
  (`set_work()`, after each load), else `session/work/` in the temp dir. Metadata
  (`meta_dir()`) and panel files go there and are served as `work/...`; items stay in
  `session/items/`. `clear_object()` sets it aside or deletes it (above). An `aside` bundle is
  never live (`.session_live()`). Deleting a snapshot deletes its sessions no viewer holds.
- `write_state()` writes `state.json` (`state_list()`), `config.json` and `bundle.json` when
  they changed; `autosave()` calls it every second (`GiottoLens.autosave_interval`). New work
  that should survive a save goes into `state_list()` and back in `restore_state()`.
- Saved selections (adr/0029) are rule sets with their combine mode (`private$saved_sel`),
  never cell IDs: their cells are evaluated when asked, and `restore_selection()` sends the
  rules back under their own sources through `apply_rule_set()`. On `open_save()` their
  rules go through the same checks as the selection's (`keep_rules()`).
- `save()` copies the working bundle (`.copy_bundle()`: only the files `state.json` points
  to) to `lens/<name>.<id>/` and sets `keep = TRUE` on the snapshot. `open_save()` shows the
  save's snapshot (`open_snapshot()`), then restores its work; cell-ordered parts (metadata,
  `ids` rules, panels with `_idx`) only when the cell fingerprint matches.
- `close()` keeps work not saved in the project (a working bundle of an ended viewer, listed
  by `saves(sessions = TRUE)`, opened by `open_save()` and then removed); `close(discard =
  TRUE)` deletes it. A bundle is opened or deleted only by a name `.lens_saves()` lists, never
  a path; `.lens_saves()` skips links. The start page deletes through `ask` `delete_save`
  (`delete_save_in()`), refused for the work of a viewer still running (`find_bundle()`).
- `bundle.json` of a working bundle names its `user`, `host` and `pid`; `heartbeat()`
  rewrites it every `.heartbeat_s` from the autosave loop, and `.session_live()` takes a
  bundle from another machine as live while its file is fresh (adr/0033). `updated` is when
  the work was last written (`written_at`), not the beat.
- Bundles are JSON and parquet; never `saveRDS()`/`qs2` into one. Read a bundle's files only
  through `.bundle_file()` (a regular file inside it, no link): copies land in the project.
- Workflows are not part of the Lens work (adr/0043): not in `state.json`, `lens_work()` or
  the unsaved-work check. A save made before that holds `workflow` version 1 in `state.json`;
  `restore_state()` moves it once into a new workflow project (`move_workflow()`, id from the
  bundle's name).

### Workflows (adr/0043)

- The viewer's workflow project (`private$lens_workflows`, `.LensWorkflowSet` in
  R/workflow-set.R) is the workflow pane's tabs over the lineage shown (`objUID()`), set up by
  `workflow_open` or `viewer$workflows()` (`start_workflow()`: the user's most recently
  updated one of the lineage, else a new one) and closed by `clear_object()` and `close()`. It
  lives in `<project>/lens/workflows/<id>/`: `workflow.json` (version 4, `$snapshot()`),
  `workflow/<key hash>-<table>.parquet` result tables written once, `selections/<hash>.parquet`
  and `lock.json`. JSON and parquet only. `write()` (from `autosave()`) writes it when it
  changed, the first time once it has work; `heartbeat()` beats the lock. Read a file of it
  through `.bundle_file()`.
- Only its owner (`Sys.info()[["user"]]`) changes or runs it, from one session at a time
  (`.wp_holder()`); else `readonly()` gives why, and every changing method of the set and its
  workflows stops with it (`writable()`, given to each `.LensWorkflow`). Never add a changing
  method without calling it.
- A tab (`.LensWorkflow`) continues from a snapshot by name (`input`); its root key is
  `snapshot:<the name's live tag>` (`root_key()`, through the set's cached `resolve()`), so a
  new snapshot of the name makes every step stale. A name with no snapshot blocks every step.
  The worker is set up again when the root moves (`moved()`: async from `state()`, else before
  the next step). Nothing else passes between tabs: no tab reads another's objects or items.
- The Save step (kind `save`, `.steplib_save`) is a result step with undeclared reads: its key
  follows the object above. Its plan is blocked when its name's live tag is not the one its
  last result wrote (`res$tag`), unless `replace` is `any`; the worker checks the tag again
  just before saving (`.cw_save_problem()`), and refuses objects with terra objects in memory
  (`.cw_in_memory()`). A new tag calls `on_saved`, and the set starts the tabs that continue
  from that name (queued after a waiting `$run()`). `check_save` and `set_input()` refuse a
  cycle through saves (`check_cycle()`), and a Save step writing its own tab's input.
- Snapshots load by name (one live per name): `.cw_load()` checks the tag it got.
- The worker (`.lens_c`) keeps root objects in its cache by root key (`.cw_base()`: the job's
  `g` when it is that snapshot, else loaded) and starts over for another object (`w$of`).
- A selection parameter's value is `sel:<hash>`, the cells taken when it was set
  (`take_selection()`, the set's `freeze()` from the viewer's `saved_ids()`); a name given is
  taken then. The step is keyed by the hash and the code shown names `sel_<name>`. Steps never
  read the viewer's live selections.
- After an object step runs, the worker saves its object as checkpoint
  `wfc_<project>_<tab>_<step>` (`keep = FALSE`, overwrite), unless option
  `GiottoLens.workflow_checkpoints` is FALSE or it holds terra objects in memory. The tab keeps
  okey → tag (`cps`, in `$snapshot()`); a done step whose object is checkpointed counts as held,
  and `.cw_get()` loads it for the step reading it.
- A step may have a `note` (why it is there, with `note_at`): `add(note =)`, `note()`, the
  page's `workflow_note`. It is text only (`.note_text()`: control characters dropped, at most
  `.note_max`), kept in `$snapshot()` (version 2), copies and `$code()` (comment lines under
  the step's label), never in a key. The page holds R's redraws while one is edited
  (`workflowHeld()`), as during a drag.
- A code step (step `code`, kind `code`, R/workflow-code.R) carries its code, label, `writes`
  and `results` on the instance, never in a parameter: parameters are set from the page, and
  the page never sends code (SECURITY.md). It comes only from `add_code()` / `set_code()`;
  `add("code")` and the page's library refuse it (`offered_steps()`). Read a step's definition
  through `step_of(inst)`, which puts a code step's own on the library's, never
  `private$lib[[inst$step]]` where the label, chunk, writes or results matter. It runs only
  while the hash of its text is in the R user's accepted list (`.code_accepted()`, option
  `GiottoLens.accepted_code` for the file); `add_code()`, `set_code()` and `accept()` add to
  it; nothing read from a project does.
- The analyses drawer (`DRAWERS.analyses`, panels/analyses.ts) is swapped with the
  Analysis panel's from the tools rail. It shows `analyses_state` (R's `$state()`, sent after
  a run's columns, on `ready` and on `analyses_open`) and sends `analyses_add`, `_set`,
  `_run`, `_rename`, `_remove`; the page keeps only store `analysis` and `analysisRuns`.
  Picking an analysis enters module `analyses` and colours by the run's first group column
  (`<run name>_<column>`) once the viewer has it.
- Analysis runs (`private$lens_runs`, `.LensRuns` in R/analyses.R) are the session's, not
  a workflow project's: each a `.LensWorkflow` from `workflow_maker()`, rooted at
  `snapshot:<tag>` of the snapshot shown, seeded from its analysis's template. They only
  add columns and tables: `meta()` names a run's columns `<run name>_<column>`, shown as
  owner `"analyses"`; a stale run shows none. They go in `state.json` (`analyses`, tables in
  `workflow/` of the working bundle, listed by `.bundle_files()`), count in `lens_work()`,
  are restored by `restore_state()` and closed by `clear_object()`. A run's steps may read
  the viewer's categorical columns (`session_columns()`: items `src = "session:<file>"`,
  keyed by content); `.cw_card(columns =)` puts them on the object by cell ID first.
  Workflows never get that hook: they never read viewer state.
- Keeping a run (`$keep()`, page `analyses_keep`) saves the object after its last object step
  as a kept child snapshot, in the worker that holds it (`.cw_keep()`; `extra$lens_kept` =
  analysis, run, the snapshot it came from); the run is marked `kept`. `$to_workflow()`
  (`analyses_to_workflow`) adds a tab of the workflow project continuing from the snapshot
  shown, restores the run's steps into it and ends it with a Save step.
- `explore(step, wf)` (page: `workflow_explore`) switches the viewer to the snapshot a done
  step made (`snapshot_of()`): a Save step's by name, or its checkpoint kept as a snapshot of
  its own (`explored()`: `<step>_explored`, `keep = TRUE`, `extra$lens_explore` = the
  checkpoint's tag, reused), since checkpoints are overwritten by reruns. The step state's
  `explorable` says whether there is one. The switch sets the work aside (adr/0044).
- Page messages carry `wf` (the tab). `workflow_tab` adds (with `input`), renames, removes,
  activates and sets a tab's `input`; `workflow_project` opens, makes, copies, renames and
  deletes workflow projects; the ask `workflow_projects` lists the lineage's for the pane's
  menu.

### Cells and selection (adr/0001, adr/0002, adr/0010)

- Cell index `i` = the cell layer's tiles concatenated in manifest order; tile rows are cells
  `offset .. offset + n - 1`. The tiles are the polygon store's, or, for a spatial unit
  without polygons, grid chunks of its spatial locations (`.build_cells_xy()`), which have no
  file. The browser holds centroids and metadata as typed arrays by index and no string IDs;
  R holds the IDs (`private$cell_ids`) and translates.
- Manifest `layers.cells`: `cells` (the table), `tiles`, `geometry` (whether tiles hold
  polygons; outlines are fetched only then), `mark` (`shape`, `size` in data units, `angle`
  in degrees: the launch mark, inferred or from `launch_lens(mark =)`). The polygon store
  stays mounted as `data/polygons/`.
- The drawn mark is the launch mark with the config's `cellMark` shape, size and angle on
  top (`drawnMark()` in `render/marks.ts`, `.drawn_mark()` in R; keep them the same); shape
  `dot` draws dots. `cellMark` is set by `set_mark()` (R only: there is no browser control)
  and saved with the config.
- Cells are drawn by `cellMarkLayer()` (`render/marks.ts`): dots, circles sized in data units
  with a pixel minimum, or squares and hexagons (`ColumnLayer`, no pixel minimum, so dots
  until a mark is as wide as a dot). Selection is centroid membership whatever the mark.
- Cell mark layers are never `pickable` (adr/0041): deck.gl's hover pick draws every instance
  and waits on `readPixels` each frame the mouse moves. Their tooltip is `ui/cell-hover.ts`,
  fed each frame by `render/render.js` (`setHoverTargets()`); a new mark layer must report
  its cells there. Zoomed out they are thinned by a per-cell rank (`cellRanks()`) under the
  `dotShare()` for the zoom, a `DataFilterExtension` range: keep the thinning a filter range,
  never a buffer that changes with the zoom.
- Cells with polygons draw them where `polygonsOn()` (`cellMark.polygons`, else preference
  `draw_polygons`): never with more than `polygons_max_cells` (0: no limit) in the tiles in
  view (`cellsInView()`); else at every zoom when the layer is within it, and for a larger
  layer where at most that many are in view, and with `polygon_render_distance` set (0, the
  default, is off) once the scale bar (`scaleBarMicrons()`, `ui/scalebar.ts`) shows it or
  less (`drawsPolygons()`, adr/0037, adr/0040, adr/0042); the mark elsewhere. R's `.polygons_on()` and
  `.polygons_drawn()` (`describe()`) follow the same rules; change both together. Outlines fade by `outlineScale()` through `widthScale`: never make a per-cell
  accessor depend on the zoom, which rebuilds every tile's buffers each frame.
- A selection is one rule per source (`spatial`, `scatter`, `hist:<col>`, `meta`, `panel:*`,
  `r`), combined with AND (cross-filter, the default in both `store.ts` and R), or OR. Rules evaluate to `Uint8Array` masks
  over all cells, never only loaded tiles; masks are a cache keyed by rule object (rules are
  never mutated). Selections cross the socket as base64 bitmasks (LSB first).
- The cell table's rows are the other sources' selection (`maskExcept()`), never its own
  rule, so picking rows does not change them; its picks are an `ids` rule (source `table`,
  or `table:<id>`). It asks R for the IDs of the rows in view only (`cell_ids`, at most
  5000): the page keeps them for display, bounded, and keys nothing by them.
- `R/rules.R` and `selection/rules.ts` implement the same evaluation; change both together
  (the e2e tests compare them). `lens_cells()` is R-only and resolves to an `ids` rule.
- Metadata is written in cell order; categorical columns as 0-based codes (-1 = NA) with levels.
  One parquet file per column (`session/metadata/<column>-<md5>.parquet`, column `value`),
  named by content; the payload gives each column its `url`. The files are the only copy: R
  keeps the payload (`cached_meta`) and reads columns through `private$meta_column()`; never
  hold the pushed data.frame. Files of the current and the previous payload are kept.
- Pulled columns (`pull()`, the Data panel) and items come from one `spatValues()` call
  (`.plan_values()`) run as a job over the daemon's object, never `gobject()` on the main
  thread. The `item` and `pull` asks answer when their job ends (`ask()` returns NULL and
  calls `reply`); asks for an item being read share its job (`need_item()`). Pulled columns
  are added to the payload (`.merge_meta()`); `push_metadata()` replaces it. A pull names a dim reduction axis
  `<reduction>_<axis>`, as `prep_meta()` does; `columnFor()` in `data/catalog.ts` names
  columns the same way, so change both together. Payload entries are read with `$`, which
  partial-matches: no new field may start with an existing one's name (`number_text`, not
  `numeric_text`).
- A field that shows one value (store `colorBy`) holds a metadata column name or an item
  key (adr/0024): `@` and slot, feature type, source name, method and item, percent-encoded
  and joined by `/`. `.item_key()` (R) and `itemKey()` (`data/items.ts`) write the same
  string; change both together (the tests check one key on each side). Items never enter
  the metadata: R reads one into `session/items/` once per object (`read_item()`, cleared by
  `clear_object()`), and the page keeps them in its item cache (128 MB, least recently used
  out, the colour-by item pinned). Read a field's values with `fieldColumn()` /
  `needFields()`, which take either. Expression items share one colour scale
  (`scaleKey()`). `color_by()` reads an item before its request, so the page does not ask
  back while R waits.
- In the browser `state.metaInfo` lists every column and `state.meta` holds the loaded ones.
  Code that needs a column's values asks for it (`needColumns()`, `metaColumn()` in
  `data/meta.ts`) and works once it has loaded; lists of columns (menus, kinds) read
  `state.metaInfo`. Rules wait for their columns before evaluating (`recompute()`).
- Over the budget (`META_CACHE_BYTES`) loaded columns are dropped least recently used first.
  Code that keeps reading a column from `state.meta` pins it with `pinColumns()` (colour-by,
  rules, chart axes, the table's columns in view) and unpins when it stops showing it.

### Data model (adr/0003)

- There is no browser-side data model or SQL: no DuckDB-WASM, no Mosaic. R prepares what the
  browser draws; queries beyond typed-array scans run in R (GiottoDisk picks the engine). A
  viewer with no R session is not a goal.

### Browser state

- Config and selection live in the zustand store and change only through `actions`. Renders
  follow store subscriptions through `requestRender()` (one per frame). `core/state.js` holds
  runtime data only (manifest, caches, loaded tables, in-progress drawing).
- The spatial view is a panel that can be closed (adr/0023): its Deck, camera, canvas and
  overlays are on the view `spatialView()` returns (`spatial/current.ts`), never on `state`
  and never found by id. Code that draws, moves the camera or reads the view does nothing
  without one; R commands that need one call `needView()`, which throws.
- Camera moves go through `setViewState()` so tiles load. Viewport size comes from the view's
  pane (`viewportSize(view)`, 0 x 0 until it is laid out), never `window` or the canvas before
  deck sizes it. A view starts (fits or takes the saved camera) at its first size.
- deck.gl compares `data` by reference: build binary data objects once per array (`once()` in
  `render.js`). A new object per render re-triangulates polygons and re-uploads buffers.
- Selected genes are saved by name and the camera (`view`) in data coordinates; a saved view
  replaces the fitted one when the config is restored (a reload of the same object).
- The config except rules and combine mode is saved through R (`core/persist.ts`, adr/0009):
  sent on change as JSON text, kept verbatim in `private$config_json`, returned in `restore`.
  Nothing is sent before the restore, so defaults never overwrite it. Bump `CONFIG_VERSION`
  in `store.ts` and extend `migrate` when a saved field changes meaning.
- A button released outside the page (outside an IDE viewer pane) never reaches it;
  `ui/release.js` sends the missed `pointerup`/`mouseup`. Tools listen for `mouseup` on `window`.

### Imports (adr/0035)

- The form comes from Giotto's reader (`importXenium(dir)`: `@paths`, `@micron`,
  `create_gobject` formals); GiottoLens finds no files of its own beyond the focus image
  names and aligned images. A field's `default` is the reader's; `.import_form_args()` passes
  only arguments that differ, keeping the keywords the reader resolves (`"cell"`,
  `"nucleus"`, `"focus"`). A new platform is an entry in `.import_platforms()` with its
  `form` and `args`; the page draws any form.
- Import is the one page action that creates a project: new or empty folder, parent there,
  not cloud-synced (`.import_project_check()`); it also imports into any GiottoDisk project,
  as many times as asked (adr/0038). It opens a project (`gDirSource()`; `sourceCreate()`
  only for a new or empty folder), sets the artifact dump to its vault
  (`setArtifactDumpDir(src)`), runs the reader with `backend = src`, then `saveGiotto()`, as a
  job with `own = TRUE`: a daemon of its own, no object, stopped when it
  ends, not cancelled by `load()`, with preference `threads` workers in future's plan for the
  reader's tiles. One import at a time (`private$import_job`). An import writes into a
  project only through GiottoDisk and is never undone: a failed or cancelled one leaves what
  it wrote for `sourcePrune()`. Its snapshot name must be free in the project
  (`.import_snapshot_check()`), by default `imported`, else `imported_2`...
  (`.import_snapshot_default()`). The page opens the result with `open`; with `analyze`,
  `private$analyze_next` makes `open_snapshot()` of that snapshot start Preprocessing.
- An import records its platform on the snapshot it saves (`extra$platform`, `.jw_import()`).
  `.snapshot_platform()` reads it from a snapshot or the nearest snapshot it was made from;
  nothing else sets or guesses a platform.

### Jobs (adr/0025)

- Work R does for the page that takes more than a moment runs as a job: private
  `start_job(label, fun, args, apply, ref, on_end, progress)` (or `run_job()` to wait),
  never on the main thread. `fun(g, ...)` runs in the viewer's mirai daemon over the object
  shown, which the daemon loads from the project path and snapshot name once and keeps
  (`cleanup = FALSE`); `apply()` runs on the main thread, and only if the object shown has not
  changed (`load_seq`). `load()` cancels running jobs; `close()` stops the daemon.
- The daemon runs installed packages only: `fun` and the helpers run there as plain functions
  (`.job_fun()`), calling packages by `pkg::`. arrow loads first (`.job_packages`). Never
  `library()` in a job.
- A job writes to the project's vault (the daemon's artifact dump); never a temp source.
- Cancelling interrupts (`stop_mirai()`, dispatcher on); a cancel rejects the job's promise
  like an error, so it is told apart by the job's own flag.
- A daemon that exits is noticed while jobs run and before each starts (`.job_daemon_lost()`):
  its jobs end with an error and the next job starts another. A second exit before a job
  ends stops jobs (`worker_lost`) until `restart_worker()`; R tells the page with a `worker`
  message, and the jobs popover's Restart worker sends the `restart_worker` ask. Never
  restart one on a timer: the page asks again for items it lacks. All of this is for the
  jobs in the viewer's worker (`in_worker()`, by `job$profile`, the worker a job runs in):
  a job given a worker of its own (`own`, an import) is left to it, has its own log
  (`jobs/<id>.log`), and ends alone when that worker exits.

### Analysis (adr/0021, adr/0022)

- `viewer$analysis()` makes the `LensAnalysis` of the object shown (`private$lens_analysis`),
  or the page does with `analysis_open` when the Analysis panel opens. Nothing runs until a
  step is run, a parameter set or a region button pressed (`started`, sent in
  `analysis_status`; the Preprocessing tab shows a Run button until then). `announce(open =
  TRUE)` opens the panel on pages showing the current load (`host$current_tabs()`); with none
  (a page still reloading after a load), on the next `ready` (`open_on_ready`). `clear_object()` closes it; `lens_work()` counts
  it once a step has run.
- Steps run as jobs: `.AnalysisWorker` gives the poll loop (`tick()`) `call()`/`read()` over
  `start_job()`. Daemon-side functions (`.aw_*`) take the held object first and keep the
  analysis in the daemon's `.lens_a`: the base object (the snapshot with the analysis's unit
  and type active), the step cache by key (capped by `GiottoLens.analysis_cache_mb`) and
  spatial networks. `.aw_init()` sets it up before the first job, and again when a step finds
  it gone (`lens_missing_input`).
- Step keys are a step's parameters and its input's key, rooted at `snapshot:<tag>`
  (`step_keys()`). A gene from a result table is an item key whose `method` is
  `analysis:<hash of the step key>`; `need_item()` asks the analysis for its job
  (`item_job()`, `.aw_item()`), so its values never change under its key.
- The analysis's metadata columns go through `own_columns("analysis", df)`: they replace its
  previous columns beside pushed and pulled ones, and rules on dropped columns go.
- Step `run()`/`result()` run in the daemon with globalenv as their environment: they call
  packages with `::` and the `.lens_*` helpers `.aw_init()` assigns (`.aw_helpers()`), never
  package internals. `view()` and `pick()` run on the main thread. Progress is the job's
  (`.lens_progress()`, and a progressr handler for Giotto's `with_pbar()`).
- Spatial networks: `.lens_network()` keys a network by an md5 of the sorted cell IDs, their
  coordinates and the network settings, keeps it in the daemon and writes it to
  `network_dir`. A step using another step's network includes that step's key and waits for
  it (`network_dep()`).
- The analysis's spatial unit and feature type are active on its base object; steps call
  Giotto without `spat_unit`/`feat_type`.
- Parameter types `values` and `spatial_network` are menus `LensAnalysis` fills
  (`values_schema()`, `network_schema()`; sent as `type = "choice"`). Steps read them with
  `.lens_values(p)` (`.values_of()`) and `.lens_net(p)` (`.network_of()`), which also take
  the value from the nearest step above. Result names of the Preprocessing steps come from
  `.lens_names()` (`.pre_names()`); the viewer gets the cluster and cell type column names
  in `analysis_markers` (`columns`).
- Defaults that depend on the data come from `.data_defaults(platform, n_feats)`, applied
  by `default_values()` over the catalog's fixed defaults: the QC filter's min counts per
  cell by platform (host's `platform`, from `.snapshot_platform()`), and PCA features and
  HVF method by the number of features. The schema's `default` of a parameter is the same.

### Preferences

- `R/preferences.R` holds the built-in defaults (`.lens_pref_spec()`); the file saves only
  preferences that were set, and `.lens_pref(k)` reads one. `core/prefs.ts` `BUILTIN` must
  match `.lens_pref_spec()` (a test checks). R sends `preferences` (`defaults`, `set`) before
  `restore` and to every open viewer after a change; the Preferences dialog (the tools bar's
  gear, over the page like the project dialog; not a dock panel) sends `preferences_set`.
- Colors read `prefs()` when they draw (`render/colors.ts`: `defaultPreset()`,
  `categoryPalette()`, fill opacity). Config fields that start from a preference
  (`outline`, `txPalette`) take a new preference only while they hold the old one (`onPrefs`
  in `main.js`). The background applies only when set. The config's `theme` is `null` while
  it follows the `theme` preference, and set only by `set_theme()`: a saved value would
  otherwise win over the preference on every reload.
- Page colours are tokens in `index.html`, named for what they mean (`--err-text`, `--wire`,
  `--sel`), never a literal in a rule. A theme is a `data-theme` block setting only the tokens
  it changes; `THEMES` in `ui/theme.ts` and `.lens_themes` in R list them. A bright theme
  also gets `data-tone="light"` and builds on the light theme's tokens. The spatial view
  and scatter are dark in every theme (a bright theme gives them the default dark tokens);
  what is drawn on them reads `--canvas-*` through `canvasColor()`, and the background is
  `--canvas-bg` unless the preference is set. Data colours (palettes, NA, image channels)
  are not themed.

### Continuous color scales

- `render/colors.ts` follows GiottoVisuals' continuous options: `style` divergent (default;
  centered on `midpoint`, default the median, stretched by the larger side as ggplot2's
  `rescale_mid`) or sequential (low limit to high), `preset` or custom colors, `reverse`,
  `limits` (clamped). Default colors per style are Giotto's (`DEFAULT_PRESET`), or the
  `seq_palette` / `div_palette` preferences; `scale_style` and `gene_style` set the style of
  a scale that names none (`scaleStyle()`, `columnScale()`). The legend (`panels/cells.ts`),
  `set_color_scale` in `core/remote.js` and R's `set_color_scale()` take the same fields.
  The legend's bar spans the data range (`barColors()`, `SLIDER_STEPS`) with low, mid and
  high handles on it; `dragHandle()` / `autoHandle()` turn a drag or double-click into a
  scale change, and drags recolor at most once a frame. Config version 3 gives scales saved
  before a style (`migrateConfig()`): sequential, `blue-red` when they named no preset, and
  the 7-color `blue-white-red` as `RdBu`.

### Protocol (`core/comms.js` ↔ `R/protocol.R`, PROTOCOL = 23)

- `{type, id?, data}`. Messages from R with an `id` are requests; the handler's return value
  comes back as `{type: 'reply', id, data | error}`; `LensViewer` private `request()` waits.
- The other way, the page asks R with `askR(op, args)`: `{type: 'ask', id, data: {op, ...}}`,
  answered to that page only as `{type: 'answer', data: {id, data | error, code}}` (private
  `answer()` / `ask()`). The start page's ops: `projects`, `browse`, `snapshots`, `open`
  (adr/0019), `open_save` (adr/0026), `delete_snapshot` and `prune` (adr/0039); the Data panel's `catalog`, `pull`, the item cache's
  `item` and the tools bar's `save`, answered only to a page showing the current load
  (`.lens_object_ops`). The start page's `new_project` (a new or empty folder from a dialog,
  made a GiottoDisk project; not on the page since adr/0036). The import forms: `browse`
  (purpose `dataset`, `file` or `folder`; the path picked joins private `picked`),
  `import_name` (the sample's name and the default folder, adr/0036), `import_detect`,
  `import_code`, `import_run` (answered when its job ends; adr/0035). Their paths are picked
  or in the detected form (private `import_picked()`, `import_request()`); they import into a
  project (`project`, which `import_detect` also takes, for a snapshot name not taken), or into a new folder `new_project` (`name`, checked,
  in `parent`, picked or the default folder; private `new_project_path()`). An import's `job` messages carry `steps` and `log` (`.lens_step_tracker()` in
  jobs.R, the plan from `.import_<platform>_steps()`), and `now` (R's clock) for timers. The cell table's: `cell_ids` (also refused to a page on an
  earlier load). The saved selections' `selection` (save, remove, rename, restore; compare, answered
  when its job ends, has no page control at present) is too. An ask is never queued while disconnected.
- A tab sends `ready` once its handlers are registered; R then sends the saved config
  (`restore`, always, `null` the first time), metadata, rules and pushed panels, in that order.
- `ready` carries the load the page's manifest came from (`setHello()`). R tells a tab with an
  older load to `reload`, and drops `.lens_object_types` messages from a tab that has not
  reloaded since the last `set_object()` (adr/0017).
- Browser errors are forwarded as `client_error`, printed in the R console and kept in `log()`.
- What the page asks R to do reports to the page, never the console (adr/0034): the WebSocket
  handler runs each message in `for_page(where, ...)`, which logs the action's warnings,
  messages and error as one entry (`error`, `warning` or `message`, with `items`). A job
  started inside it reports to the page when it ends; work deferred with `later::later()`
  needs its own `for_page()`. Raise plain conditions; a handler that goes on after an error
  calls `report()`; a message for the R user about what the page did (the object or window
  changed) is `.console_message()`, which stays in the console. Never add a `tryCatch()` that warns to the console. R sends every log entry
  as `log_entry` and the log on `ready` (`log_entries`); `ui/log.ts` shows the newest notice
  in place of the status line and the log in a drawer above the bottom bar.
- Jobs: R broadcasts `job` `{id, label, ref, state, message?, progress?}` as each starts, reports
  progress and ends (`running`, `done`, `error`, `cancelled`), and sends the running ones to a
  tab on `ready`; the page cancels one with the `cancel_job` ask. The page keeps the running
  jobs and the last few finished ones (`ui/jobs.ts`), shown in the tools bar's jobs popover
  only, never the status line.
- `close()` sends `closed` to every tab before stopping; a page that has it stops
  reconnecting (status `closed`). The page's stop button sends `close`, which R handles on
  the next `later` turn, never inside the server's own callback.
- Bump `PROTOCOL` and `.lens_protocol` together when the message format changes.
- R numbers its rule changes: `set_rule` carries `seq` (`rule_message()`; a re-send keeps
  the number), and a connecting tab with no rules to re-send gets `rule_seq`. A
  `cell_selection` reports the latest `seq` its selection was computed with (`r_seq`); R
  drops one older than its count, which would otherwise undo `select()`. Never send a
  clearing `set_rule` on connect: the page may hold rules R has not heard of yet.

### Tiles (adr/0004, adr/0005)

- Tile reads go through `readTileColumns()` / `tileSource()` (`data/parquet.ts`) in one of two
  modes (`launch_lens(transfer =)`, manifest `transfer`): `whole` fetches `files/` in one
  request; `columns` reads the footer (64 KB first read) and the needed column blocks, merged
  when < 1 MB apart, from `data/`. `auto` starts `whole` on a localhost URL and switches
  after two whole fetches under 150 MB/s (an SSH port forward also looks like localhost).
- Transcript tiles decode in a worker pool with `data/point-decode.ts`, keeping every
  `stride`-th row (16/4/1 by zoom tier, `txStride()`) and reading only the kept dictionary
  indices. Layouts it does not cover throw `UnsupportedLayout` and fall back to hyparquet. A
  tile cached at a coarser stride is refetched on zoom-in; the transcript lasso decodes stride 1.
- A tile that leaves the view while loading is aborted (`abortTiles()`): `state.pending` maps
  each key to its `AbortController`, whose signal reaches the worker (an `abort` message),
  the request queue and `fetch`. Pass the signal through any new read on the tile path.
- Codecs: `compressors` in `data/parquet.ts` (hyparquet-compressors + hysnappy WASM): SNAPPY,
  ZSTD, GZIP, LZ4_RAW, Hadoop LZ4. BROTLI is left out (size; R's arrow cannot write it).
- `data/point-decode.ts` imports hyparquet internals (`hyparquet/src/thrift.js`,
  `encoding.js`); recheck it when bumping hyparquet.
- Polygon tiles: `geom` only, WKB to flat arrays, loaded where polygons are drawn
  (`drawsPolygons()`, half a zoom level early), with half a view around it, and kept out of
  view up to 256 MB (`data/poly-cache.ts`). Simplified levels and their triangles are built in
  workers (`data/poly-levels.ts`). One deck layer per tile. Every Range slice must be a 206; at most 6
  requests in flight per context.

### Images (adr/0008)

- The viewer reads `.image_source(img)` (today `@file_path`), page 1, and nothing else
  decides the file. Non-TIFF sources (a VRT, a PNG, in memory) are skipped with a message.
- Levels come from the TIFF itself (SubIFDs or COG overview IFDs), not OME-XML; Viv's
  `loadOmeTiff()` misreads Xenium's per-channel files. Levels must halve and share a tile size.
  Above 4096 px a side, a file in strips or without a pyramid is refused (`layoutProblem()`):
  Viv would read it as one tile at every zoom.
- A giottoAffineImage's `@affine` (a column-vector matrix applied to the raster's extent
  coordinates) goes to the manifest as `affine` (`.image_affine()`) and is multiplied onto
  the model matrix; the file and extent stay untransformed.
- RGB is decided from the TIFF tags (`imageKind()`: 3 or 4 samples, 8-bit, RGB or YCbCr), not
  in R. RGB images draw first with normal blending and have no colour or contrast.
- One `MultiscaleImageLayer` per shown single-channel image, additive blending, `excludeBackground` and
  `no-overlap` (overlaps would double brightness). Hidden images are left out of the layer
  list so their tiles stop loading.
- Decoding goes through `ImagePool` (`decode(fileDirectory, buffer)`); a decoder must be
  registered in `img-worker.ts`, not on the main thread. Workers are ES modules
  (`worker.format` in `vite.config.js`).
- `.image_entries()` returns `sources` (the image's own file, used for `registered_image()`)
  beside the served `files`.
- `launch_lens(image_files =)` entries have `place: 'fit'`: drawn inside the manifest extent
  (`fitPlacement()`), not at their extent.
- `add_image()` serves the file under the next key of `private$routes$images`, sends
  `add_image` to the tabs, and lists the entry in `session/images_added.json`, which the page
  opens after the manifest's images. A `"xenium"` image goes through
  `Giotto::importXenium()$load_image()` (`.xenium_image_file()`) and is placed at its
  extent; `"if"` and `"he"` are placed with `place: 'fit'`. The images panel's button sends
  `choose_image`; R opens the dialog (`.choose_image_file()`, option
  `GiottoLens.choose_file`) and answers `add_image_result`.
- Image state is `config.images` by name (`show`, and `color` and `contrast`, or `rgb`) plus `layers.img`;
  R's `set_image()` and `set_layer("img")` map onto it.

### Image registration (adr/0014)

- `config.registration` (saved with the config): `image`, `reference`, `base` (pixels to data
  before a fit), `landmarks` (`moving` in image pixels, `fixed` in data coordinates), `orient`
  (pixels to the image's pane: flips and quarter turns, display only), `preview`, `link`. The
  image draws with `currentTransform()`: the least-squares affine from three complete pairs,
  else `base`.
- In mode `landmark` the spatial pane has class `registering`: a second Deck (the view's
  `regDeck`, on `el.regCanvas`, finalized with the view) on the left half draws only the image, in `orient` coordinates; the main
  canvas takes the right half and `viewportSize()` halves its width. The main view leaves the
  image out unless `preview`. `render/landmarks.ts` draws each pane's own points (draggable)
  and, with a fit, the other pane's points mapped through it. `link` moves either pane with
  the other through the fit (`onMainView()`, `paneViewChange()`).
- Affines are `[a, b, c, d, e, f]` (x' = a x + b y + c) in the browser and 3 x 3 matrices on
  column vectors in R, as GiottoClass stores an image's `@affine`, so `.registered_image()`
  and `.image_affine()` pass them through unchanged.
- Every registration change is sent as `registration_update` (debounced) and kept as
  `LensViewer$registration`; `set_registration` (R to viewer) starts, loads (`fixed_ref` and
  `alignment` in reference pixels) or resets it.
- A click in one pane places that side of a pair, a click in the other its partner, in either
  order; a click that ends a pan or a drag places nothing. A pane does not pan while the
  pointer is over one of its points; a drag starts after 4 px. Delete removes the open or last
  pair, Escape the open one.

### Panels (adr/0009, adr/0016, adr/0023, adr/0027, adr/0030, adr/0031, adr/0032)

- Views dock (`panels/dock.ts`, dockview-core 4.13.1, pinned); the controls are in the tray
  (`panels/tray.ts`), and the selection bar is outside both. Docked kinds are listed once in
  `TYPES` and are what the `+` menus offer: charts (`meta`) need metadata and can repeat;
  `single` panels are one per viewer with their kind as id and are left closed after a reload
  once closed (`closedPanels`). `spatial` is single and closable.
  `placeFixed()` adds the view to a layout without it. Keep `.lens_builtin_panels` in R in step with `TYPES`, `CONTROLS` and `DRAWERS`. A
  pushed panel without `ref` goes next to the charts, never beside a single panel.
- The left tray (`panels/drawer.ts`, `#drawer`, adr/0032) holds one workbench panel at a time
  (`DRAWERS`: the Analysis panel), between the tools rail and the dock. The rail's analysis
  button, R's `analysis()` (`showDrawer()`) and `remove_panel()` (`closeDrawer()`) open and
  close it; its right edge drags (`sash()` from `tray.ts`). Store `drawer`, `drawerWidth`;
  `panels()` lists it with group `"drawer"`. The panels toggle hides it with the right tray
  (`setDrawerHidden()`); modules leave it.
- A group's tab bar splits it (`splitGroup()`): the new pane is a group with no panels, kept
  in the saved layout, whose watermark (`Empty`) lists the `+` menu's kinds and closes it.
  Picked there, a single panel open elsewhere moves in (`showIn()`). A group emptied by a
  close or a drag is removed, as dockview does.
- The tray is a column beside the dock (`TRAY_WIDTH` until the divider right of the rail is dragged: `trayWidth`), with a rail of icons on
  its left side, between it and the dock; folded, the rail is at the page's edge. Controls are listed once in `CONTROLS`, in rail order; never let one be
  docked or dragged. Each rail button shows or hides its control; those shown (`trayShown`,
  null until one is picked: the first this launch has; `shownControls()`) stack in rail order and share the
  height (`traySizes` once a divider between them is dragged; `sash()`). One built keeps its DOM while hidden and catches up in `show()`. With every one
  hidden the tray stays open with a note; the rail's arrow folds it (`trayCollapsed`). A layer's settings go in its section of the layers panel (`SECTIONS` in
  `panels/layers.ts`), not a control of their own; collapsed sections keep their DOM, and
  which are open is `layerSections`. `remove_panel()` of a control hides it
  (`hideControl()`); R's asks to bring one forward go
  through `showControl()`, which adds it to those shown. `panels()` lists the controls
  shown, with group `"tray"`, while the tray is open.
- The tools rail (`panels/tools.ts`, `#tools-rail`, 36 px) is the page's own actions, fixed at
  the left edge outside the dock. The Data panel is a flyout from it (`ui/flyout.ts`
  `railFlyout()`, `showData()`), not a tray control: it stays open until its button, × or
  Escape, and keeps its contents while closed, so a queue or a pull outlasts it; it keeps
  `data-panel="tools"` for the tests, and is not listed by `panels()`. A saved layout with the
  old tools panel loses it on restore (`dropUnavailable()`).
- Modules (`panels/modules.ts`, adr/0031) are modes for one task, each one entry in `MODULES`
  (controls, view, `available`, `enter`/`exit`); keep `.lens_modules` in R in step. One is on
  at a time (store `module`): the tray's rail offers its controls only (`offered()`), the
  controls shown are kept per module (`trayShown[module]`, `''` without one), and its view's
  pane is maximized (`focusView()`, which gives the pane its width back on leaving).
  `applyModule()` applies the store's module, also once images open. A module with `views`
  (the analyses module, adr/0045) shows them side by side instead: `showViews()` docks the
  others right of the first and hides every other group (`setVisible(false)`);
  `releaseViews()` unhides them, and runs for any module without `views`. The tools rail's
  modules button, the tray's leave button and R's `set_module()` enter and leave one; landmark
  mode enters registration. The panels toggle (the bottom bar's right end, `initPanelsToggle()`) is `focusView('spatial')` with the tray hidden:
  focus before the dock widens, let go after it narrows.
- The selection bar (`ui/selbar.js`, static markup with ids in `index.html`, outside the
  dock) shows R's connection with the stop button (`close`; also on the start page,
  `initRStatus()`), the combine mode's symbol (`#sel-mode`), the page's selection count (a
  fixed minimum width), the status line (or a notice in its place, `#notice`) and, at its
  right end, the log button (`#btn-log`).
  Keep buttons out of it after the count, since they would move as the count changes. The
  actions on the selection (combine mode, invert, clear), its rules as cards and the saved
  selections are the selection panel's, a control in the tray (`panels/selection.ts`,
  adr/0027). The metadata filter is the table's filter button (`panels/filter.ts`): the
  `meta` rule, apart from the table's picks, shared by every table; "add" intersects a
  condition with it. Tools that act in a view stay in the view.
- A control builds its own DOM and keeps references to it: no `getElementById`, no ids, no
  markup in `index.html`, styles by class; e2e tests select `[data-panel=<id>] .class`. A
  control is mounted when first shown (`tray_show()` in the tests), a docked panel
  when its tab is first shown (`dock_tab()`), and either leaves the document when closed, so
  nothing may look it up from outside.
- A panel's id names its slot, its selection source (`scatter` or
  `scatter:<id>`, `density` or `density:<id>`, `panel:<id>`) and its data file; never derive anything from its DOM position.
- A panel is `create(body, ctx) → { destroy, show?, view? }`. Hidden tabs keep their DOM; skip
  work while `ctx.visible()` is false (`whenVisible()` in `controls.js`) and catch up in `show()`.
- R keeps every pushed payload (`private$pushed`) until `remove_panel()` or `panel_closed`,
  and re-sends it on `ready`. Built-in panels rebuild from metadata (`refreshBuiltins()`).
- A panel's brush is drawn from its rule, not kept in the chart: the histogram redraws when
  its rule changes elsewhere, and a pushed chart's `ids` rule keeps `params.brush` (the
  extent by field) so a rebuilt chart can draw it again.
- A pushed spec's point param named `pick` sends the clicked row's fields to R
  (`panel_pick`, not the click that ends a drag). R acts on picks of a panel it knows: a
  comparison's volcano plot colours that page's cells by the gene's item key.
- A range or rectangle brush drag is live (adr/0013): `beginLive`/`moveLive` while the
  button is down, the rule set once on release. Panels that show counts register with
  `addLiveConsumer()` (a bin per cell) and cache their totals over all cells; never set a
  rule per frame of a drag. The spatial view draws the drag as one GPU-filtered layer.

### R API (the agent API)

`LensViewer` public methods: `select()`, `set_selection()`, `rules()`, `state()`, `describe()`,
`wait_for_selection()`, `subset()`, `view_bounds()`, `set_view()`, `zoom_to()`, `color_by()`,
`set_layer()`, `set_mark()`, `set_outline()`, `set_annotation_style()`, `set_selection_color()`, `set_theme()`, `set_module()`, `set_image()`, `add_image()`,
`register_image()`, `clear_registration()`,
`registered_image()`, `add_registered_image()`, `show_genes()`, `push_metadata()`, `catalog()`, `pull()`,
`push_panel()`, `remove_panel()`, `jobs()`, `cancel_job()`, `restart_worker()`, `save()`, `saves()`, `open_save()`,
`delete_save()`, `detect_dataset()`, `import_dataset()`, `save_selection()`, `selections()`,
`restore_selection()`, `rename_selection()`, `remove_selection()`, `compare_selections()`, `de_results()`,
`panels()`, `push_polygons()`,
`analysis()`, `analyses()`, `workflow()`, `workflows()`, `workflow_projects()`, `delete_workflow_project()`, `explore()`,
`screenshot()`, `log()`, `on()`, `send()`, `close()`. Rule builders: `lens_polygon()`,
`lens_bbox()`, `lens_range()`, `lens_categories()`, `lens_compare()`, `lens_cells()`,
`lens_union()`, `lens_intersect()`. New user-facing capability gets an R method; agent-facing helpers count as
having a consumer.

## Conventions

- R internals: `.` prefix, snake_case. Errors: `stop("[site] message", call. = FALSE)`.
- R6: a public and a private member cannot share a name.
- No `...` forwarding into GiottoClass functions that record their call with `match.call()`
  (`subsetGiotto()`); pass named arguments.
- Non-ASCII in R code fails `R CMD check`; use `\uxxxx` escapes outside comments.
- JS/TS: new modules in TypeScript; plain JS modules imported from TS need JSDoc types.
- Vitest fixtures in `inst/viewer-src/test/fixtures/` are small parquet files written by R
  (arrow or duckdb); keep them under ~500 KB.

## Common mistakes to avoid

- Opening anything but `viewer$url` (`/lens/<token>/`).
- Building absolute URLs from `location.origin`.
- Writing store state directly or calling `renderLayers()` by hand.
- Keying per-cell data by cell ID in the browser instead of the cell index.
- `getFillColor` as a binary attribute on `SolidPolygonLayer` is per vertex; use a function
  accessor for per-polygon colour.
- Waiting on status text in e2e tests; wait on state (`window.__giottolens`).
