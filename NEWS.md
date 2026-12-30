# GiottoLens (development version)

* The assistant can be a model on your own computer, through Ollama (adr/0054): no account, and
  nothing is sent anywhere. Pick Ollama (local) as the provider in the assistant's options and
  download a model there, or `lens_assistant_setup(provider = "ollama", pull = "qwen3.5:4b")`; it
  needs Ollama running. New preference `assistant_model_ollama`; options `GiottoLens.ollama_url` and
  `GiottoLens.ollama_context`.

* The assistant can be ChatGPT or Gemini as well as Claude (adr/0053). The Assistant
  section of the preferences, which the panel's "options" button opens, has the provider, the
  account signed in, the model and the data notice, and says what is missing. ChatGPT and Gemini
  are signed in from its sign in button, in a tab of the browser showing the viewer, so it works with
  R reached over SSH; the models are offered once signed in. From R:
  `lens_assistant_setup(provider = "chatgpt", sign_in = TRUE)`, or `sign_in = "link"` when R is
  on another computer. ChatGPT runs in OpenAI's Codex
  CLI and Gemini in Google's Antigravity CLI, with your own account and the viewer's tools only.
  Each company's notice is accepted separately. Choosing another provider starts a new chat;
  the last one stays saved. New preferences `assistant_provider`, `assistant_model_chatgpt`,
  `assistant_model_gemini`; options `GiottoLens.assistant_provider`, `GiottoLens.codex_bin`,
  `GiottoLens.agy_bin`.

* An assistant in the viewer (adr/0051): the tools rail's sparkles button opens the Assistant
  panel in the left tray, where Claude changes what the viewer shows and answers questions
  about the data ("colour by cluster, select the B cells and zoom to them"). It acts through
  the viewer's R methods, and each step shows the R code it ran. `viewer$chat(text)` asks
  from R in the same conversation, `viewer$chat_history()` returns it with that code, and
  `viewer$chat_reset()` starts a new one. It runs headless Claude Code (`claude -p`) with your
  own sign-in, with the viewer's tools only; it needs the `claude` CLI (or
  `options(GiottoLens.claude_bin =)`) and the processx package. What the tools return (column
  names, categories, counts, per-group expression summaries, step results, screenshots) is
  sent to Anthropic.

  The first time the Assistant panel opens, its options show what is missing (processx,
  with an install button; the `claude` CLI; the sign-in), let you pick the
  model (Opus, Sonnet or Haiku: preference `assistant_model`, or
  `options(GiottoLens.assistant_model =)`) and ask you to accept a notice that your data is
  sent to Anthropic. Nothing reaches Claude, from the panel or `viewer$chat()`, until it is
  accepted. `lens_assistant_setup()` does the same from R.

  It also builds and runs the viewer's workflow: asked to re-cluster, label cell types, or find
  spatial genes or niches, it adds the steps, sets their parameters, runs them and reads their
  results, following a guide for each analysis (`inst/assistant/skills/`). The steps are in the
  Workflow panel, to inspect, edit and rerun; their results are columns in the viewer, kept by
  `save()`, and `viewer$workflow()$gobject()` returns the updated object. It runs no other R
  code.

* Conversations with the assistant are saved (adr/0052). Each chat is written as it goes to
  `lens/chats/<id>.json` in the project shown (for an object not in a project, to
  `tools::R_user_dir("GiottoLens", "data")`'s `chats/` folder, or `options(GiottoLens.chat_dir =)`).
  The Assistant panel's "chats" button lists them, opens one read-only with its R code, and
  deletes one. From R: `viewer$chats()` lists them, `viewer$chat_history(id)` reads one and
  `viewer$chat_delete(id)` deletes one. They stay on this machine unless the project folder
  is synced. An old chat is shown, not continued: Claude does not remember it.

* The protocol is 21.

* `viewer$columns()` lists the metadata columns the viewer holds with their kind and number
  of categories; `viewer$columns(name)` returns one column's values by cell.
* The spatial view's camera button and `viewer$screenshot()` paint the pane's background under
  the cells, so the PNG is no longer transparent (blank in most image viewers).
* The Analysis panel is removed, with `viewer$analysis()` and `LensAnalysis`: analyses are run
  as workflows, which are no longer experimental. The tools rail's button opens the workflow
  panel, `viewer$workflow()` does from R, and the old analyses are templates of its library.
  "Run Preprocessing" on an import (`import_dataset(analyze = TRUE)`) adds the Preprocessing
  template to the workflow and runs it. Not in workflows: Automatic types (PAGE or
  hypergeometric labels from a marker list), the number of niches or co-expression modules
  chosen by silhouette width, History, settings files, running on a region without a saved
  selection, coloring clusters as their cell type, QC and feature defaults by platform and
  number of features, and spatial networks kept between sessions. The preferences `history`
  and `network_dir` go too; `threads` is for imports.
* A workflow asked for from R before a page is connected, or while it reloads, opens its panel
  once the page is ready.
* A giottoMulti opens like a giotto object: its samples are drawn side by side (or where its
  one `combinedSpace` puts them), with the multi's joint metadata, expression and dim
  reductions to colour by and pull. Its cells are `sample::id`.
* Spatial views can be opened more than once: a pane's `+` adds another beside it, and
  `viewer$add_view()` does from R. Each view has its own camera and its own selection rule
  (`spatial:<id>`); with a giottoMulti each can show one sample, picked at its top right or
  with `viewer$set_view(sample =, view =)`. `screenshot()`, `view_bounds()` and `zoom_to()`
  take `view =`, and `state()$views` lists them.
* Opening an object whose transcript tiles are each written as several parquet files (Atera
  v1 from its zarr) no longer opens every file to count its rows: on a 60k-file store that
  was more than a minute of the open.
* The spatial view has zoom out and zoom in buttons (- and +, side by side) in its bottom
  right corner, and the - and + keys do the same: each step halves or doubles the scale
  about the centre of the view, within the view's zoom limits. From R,
  `viewer$set_view(zoom =)`. The screenshot button beside them now has a box of its own
  and is no longer faded.
* The spatial view has an overview map at the bottom right: the whole dataset, shaded by
  cell density, with a box for the part in view. Click or drag on it to move the view
  there. Preference `overview` ("Overview map", in the Preferences dialog's Appearance
  section) turns it off.
* The tray's rail marks the controls shown with a 2 px accent bar on its outer edge. Every
  icon on the rail now looks the same, shown or hidden (hidden ones are no longer faded), so
  the bar alone says which are open. While the tray is folded the bars turn grey, marking
  what opens with it.
* The tools rail at the left does the same: a button whose panel, popover, dialog or drawer
  is open (Analysis, Data, info, save, jobs, Project, Preferences, a module) has the 2 px bar on
  the page's edge in place of the blue tile, and its icon keeps its usual colour.
* One popup beside the tools rail at a time: opening info, jobs, save, the modules menu or
  the Data panel closes whichever of them was open, so they no longer pile up at the same
  spot. The save form, which only its own button used to close, closes this way too. The
  Data panel keeps its queue and its pull while closed, as before.
* The Preferences and Project dialogs open above every popup and flyout, and close the tools
  rail's popup as they open. The Data panel used to stay on top of Preferences, and clickable
  through its dimmed background. While one is up the page behind it is out of reach: Tab
  stays in the dialog instead of opening the rail's popups behind it.
* Escape closes the popup opened last, and does nothing else: the spatial tool no longer
  drops back to pan when Escape closes the colour-by picker while you lasso. With nothing
  open, Escape returns the tool to pan as before. Every popup, flyout, drawer and dialog
  that closed on Escape now closes one press at a time, newest first. The save form, the
  modules menu and the transcript lasso's results close on Escape too. Escape in a colour
  swatch closes the browser's colour picker and nothing else.
* The panels toggle hides the Analysis drawer's whole footprint: its tools rail button goes
  dark while the drawer is hidden, and the workflow library flyout hides with it, where it
  used to float alone over the spatial view. Both come back with the panels, and a click on
  the dark button brings the drawer back.
* The transcript lasso's results panel opens above the overview map, where it used to cover
  it, and stays inside the spatial view when that is short. Its line to the lasso follows it
  when the map is turned off or the window resized.
* The spatial toolbar's submenus (measure, draw, select) close on a tool picked from them, a
  click anywhere outside them and Escape; they used to stay open over the view.
* The Data panel closes on a click anywhere outside it, as info and jobs do: clicking
  Analysis, the view or a tray control with it open used to leave it over the drawer. With
  the Analysis drawer already open under a tools rail popup, clicking Analysis closes the
  popup and leaves the drawer showing; a second click closes the drawer. Its
  queue and a pull under way carry on while it is closed.
* The workflow library closes on a click anywhere outside it and the Analysis drawer, whose
  workflow it feeds, and on Escape. A step dragged from it into the workflow still drops
  there, and hiding the panels hides it with the drawer; they come back together.

* Panning stays smooth with millions of cells. Zoomed out, dots are thinned to an even sample
  of at most `dot_density` per square pixel of the data on screen ("Dot density", default 1;
  0 draws every cell); the sample is the same in every view and fills in as you zoom in, and
  selected cells always draw. The tooltip of a cell drawn as a dot or mark shows once the
  pointer rests. On 5 million cells, dragging at the fitted view went from about 16 to 60
  frames a second (adr/0041).

* The Preferences dialog has a Performance section: Draw cell polygons, Max cell polygons,
  Polygon render distance, Dot density and Slow drawing warning. On/off preferences are tick
  boxes.

* A note at the bottom right of the spatial view points to the Performance preferences when
  panning or zooming runs well under 60 frames a second; once a page, and never with
  preference `slow_warning` off.

* Two preferences set where cells with polygons switch from their mark to their polygons, in
  the Preferences dialog's Performance section and `lens_preferences()`.
  `polygons_max_cells` ("Max cell polygons", default 5,000,000) is the most cells on screen
  drawn as polygons; a dataset within it draws polygons at every zoom.
  `polygon_render_distance` ("Polygon render distance"), a tick box and a slider in the
  dialog, is the scale bar length from which a larger dataset draws them; 0, the default, is
  off, and polygons draw wherever the cells on screen are within the max (adr/0042). They
  replace `polygons_every_zoom` and the fixed 2 px a cell.

* The Preferences dialog is wider and shows each preference's full name, with a short
  description under its control; hovering a name shows its `lens_preferences()` argument.

* The start page draws a project's objects as a tree, each joined to the objects it was made
  from, one foldable tree per object, with the disk space each uses. Objects can be deleted from it, except the one shown,
  and the project pruned of what no object holds. See adr/0039.

* The Interaction-changed genes analysis, workflow step and template are removed.

* The Spatial genes step runs Moran's I, Geary's C and binSpect on disk-backed
  objects. Its methods are looked up on the giotto object.

* A project takes several datasets: "Add dataset…" is on every project's page, and each import
  saves a snapshot of its own, by default `imported`, then `imported_2`, `imported_3`... An import
  opens the project it goes into (`gDirSource()`) and makes one (`sourceCreate()`) only for a new
  folder; the reader writes into the project's vault, runs with preference `threads` workers,
  and the import ends with `saveGiotto()`. A failed or cancelled import is not undone;
  `GiottoDisk::sourcePrune()` removes what it wrote. See adr/0038.

* The Spatial genes step writes its code as `Giotto::spatialAutoCor(g, param = ...)`, the
  wrapper that adds the results to the feature metadata. The verb `analyzeData()` on a
  giotto object returns the table only and no longer takes `return_gobject`.

* Cells with polygons are drawn as polygons at every zoom, simplified when zoomed out. In large
  datasets cells draw as their mark when zoomed out (preferences `polygons_max_cells` and
  `polygon_render_distance`); outlines fade in as cells grow.

* `set_mark()` takes `shape = "dot"` in place of `show = FALSE`, and `polygons = FALSE` (or
  preference `draw_polygons`) to draw cells with polygons as their mark at every zoom; `show`
  is gone.

* A performance monitor over the spatial view (preference `perf_monitor`, `viewer$perf()`), with
  `viewer$benchmark()` to record frames along a fixed camera path and `viewer$draw_mode()` to
  compare drawing methods.

* Workflows group clusters into cell types. The new Cell types step puts the groups of a
  column (the clusters) into named outputs, in a popover from its row: dragged one or several
  at a time, merged or left out ("assign all" gives each its own). It writes the output names
  as a column with `annotateGiotto()`; the Preprocessing template ends with it. A groups node
  does the same for the groups of a result it is wired to, each shown with its first genes
  (Markers'), and wired into Cell types takes over from its own grouping until overridden. With "overlap" on a
  group may go to several outputs, for steps comparing sets of groups; Cell types then waits,
  naming the groups to move. A group in no output becomes NA, keeps its own name, or "other".
  From R: `assign()`, `assign_all()`, `take_out()`, `add_output()`, `rename_output()`,
  `remove_output()`, `set_overlap()`, `set_unassigned()` and `group_map()` on the workflow,
  for a groups node by name or a step's grouping as `"cell_types$labels"`;
  `add_node(type = "groups")` and `group_from()` for a node.
* In the workflow editor a wire being dragged has its kind's colour: amber from a value,
  blue from a result.
* A workflow no longer stops updating, showing a step running that has finished, after a
  drag in the workflow the browser never ended: the next click ends it.

* A workflow is part of the viewer's work: `save()` keeps its steps, values, value nodes,
  wires and views, and each step's last result, and `open_save()` brings them back with the
  results shown. The objects the steps made are not saved: a step that needs one runs the
  steps above it again. Showing another object or closing warns about a workflow not saved,
  as for other work.

* Six more themes beside dark and light, in Preferences or with `set_theme()`: graphite
  (neutral greys), microscope (near black, with a black canvas), stone (warm greys), dim
  (lighter and softer), paper (warm off-white) and contrast (black on white with strong
  borders, for projectors). The canvas behind the cells follows the theme unless the background
  preference is set. In the light theme, error and progress text that was pale is readable,
  and the save form and the table's filter are light.

* When the viewer's background R worker exits, its jobs end with an error instead of waiting
  forever, and the next job starts a new worker. What the worker printed is kept in a log in
  the session folder, named in the error. If the new worker exits too before finishing a job,
  jobs fail at once until it is restarted: the jobs button shows `!`, and its list has a
  Restart worker button that does what `viewer$restart_worker()` does.

* The project dialog opens on its own when the viewer has no object, and stays open until a
  snapshot opens. While an import runs the dialog shows only its steps and cannot be closed;
  a failed or cancelled import shows the form again. "Open a project" folds away under
  "Create new project…", which
  takes a technology (Xenium, Atera, CosMx, MERSCOPE, Visium, Visium HD or Stereo-seq), the
  dataset folder, the project's name, description and folder, then
  the import form, and imports into a new folder named for the project. The name is read from
  the run's files: `region_name` (else `run_name`) of `experiment.xenium` or
  `experiment.spatial`, `experimentName` and the region of MERSCOPE's `experiment.json`,
  `Run_Tissue_name` of CosMx's cell metadata, `Sample ID` of Space Ranger's
  `metrics_summary.csv` (Visium, Visium HD), the chip's serial number for Stereo-seq; else the
  dataset folder's
  name. MERSCOPE's `experimentDescription` fills the description, saved with the snapshot.
  Both stay as edited. A Visium HD dataset can be the `outs` folder or the Space Ranger output
  folder holding it; its `binned_outputs` folder is read. The project folder's dialog starts in the folder shown. The run's details (run name, region, start time, slide, cassette,
  preparation, instrument and panel, as each platform has them) show under the name and are
  recorded on the imported snapshot's `extra`, shown by the info button. Without preference
  `import_dir`, new projects go in a folder
  `GiottoLens` in the home folder (`USERPROFILE` on Windows), made when first used.
  `viewer$detect_dataset()` returns `name`, `name_source`, `description` and `details`, and
  `viewer$import_dataset()` names a new project the same way. See adr/0036.
* Start a new project: the start page's "Start a new project…" makes a GiottoDisk project in
  a new or empty folder picked in a dialog and opens its page, where "Add dataset…" takes a
  Xenium output folder, fills a form from Giotto's reader (file paths with their status, the
  run's details, images, aligned images, feature types, QV threshold, what to load, the
  snapshot name), and imports it into the project with `createGiottoXeniumObject(backend = )`
  as a job, then opens the snapshot. The form shows the
  R code of the import. `viewer$detect_dataset()` and `viewer$import_dataset()` do the same
  from R. Preference `import_dir` sets where the new-project dialog starts and where
  `import_dataset()` puts a project when none is given. See adr/0035.
  "Run Preprocessing" (on by default; `import_dataset(analyze = TRUE)`) starts the Analysis
  panel's Preprocessing when the imported snapshot opens.
  Every path in the form (the dataset folder and its files) is picked in a dialog R opens:
  RStudio's, else the operating system's (osascript on macOS, PowerShell on Windows, zenity
  or kdialog on Linux). The page sends R only paths picked there or found in the dataset
  folder. In an R session without a screen, import with `viewer$import_dataset()`.
* "Add dataset…" also takes a MERSCOPE region folder (the one holding
  `detected_transcripts.*`), imported with `createGiottoMerscopeObject(backend = )`: the
  transcripts, cell boundaries (a parquet file, or a folder of per-FOV HDF5 files), cell by
  gene matrix, cell metadata, mosaic images, score threshold and negative control keywords,
  with the run's details from `experiment.json`. Choosing the experiment folder asks for a
  region folder. `import_dataset(platform = "merscope")` does the same from R.
* "Add dataset…" also takes a Visium Space Ranger `outs` folder (`platform = "visium"`),
  imported with `importVisium(backend = )` and `create_gobject()`: raw or filtered expression and
  gene symbols or Ensembl IDs (rows of buttons), spot metadata, the hires image and spot polygons, with the
  run's details from `metrics_summary.csv`. Choosing the folder above `outs` reads `outs`.
* Bins with `array_row` / `array_col` on a hexagonal grid (Visium spots: columns of even rows
  even) are drawn as hexagons the spot spacing across, turned with the grid, where they were
  circles; bins on a square grid stay squares.
* A folder holding only `.DS_Store`, `Thumbs.db` or `desktop.ini` counts as empty for a new
  project.
* Bin points (Visium HD `load_transcripts`, Stereo-seq `load_binpoints` from R) are not shown
  in the viewer: a snapshot with them opens without points, with a message, where it stopped
  with "points must be a giottoPoints, not giottoBinPoints". The Visium HD import form says
  so; the Stereo-seq form does not offer bin points.
* A snapshot opens on the spatial unit with expression: "cell" if it has expression, else
  the first unit that has (`bin100` of a Stereo-seq bin import, whose `cell` polygons are
  the tissue mask), then "cell". Preprocessing stopped with "Requested expression info not
  found" on a unit without expression. The start page's spatial unit picker opens on the same unit.
* Points and polygon stores whose tiles are written as several parquet files, or as
  files other than `part-0.parquet` (Atera v1 and CosMx transcripts), open in the viewer:
  each file is read as a tile of its own. They stopped with "no tile parquet found".
* "Add dataset…" also takes Atera, CosMx, Visium HD and Stereo-seq output folders
  (`platform = "atera"`, `"cosmx"`, `"visiumhd"`, `"stereoseq"`). Atera and CosMx import with
  `createGiottoAteraObject(backend = )` and `createGiottoCosMxObject(backend = )`; Visium HD
  and Stereo-seq with `importVisiumHD(backend = )` and `importStereoSeq(backend = )`, then
  `create_gobject()`. Atera's form is the Xenium one (no gene panel), with the run's details
  from `experiment.spatial`. CosMx's form loads the expression matrix (`load_expression =
  TRUE`), sets the feature types from the control probe names in it (`Negative`,
  `SystemControl`) and has the export's `version` (buttons: Default, v6, Legacy). Its
  cell metadata path shows as needed while "Load cell metadata" is on.
  Visium HD's form takes the `outs` folder and has the bin size (a row of buttons, one per
  `square_<size>um` folder: 2 µm, 8 µm, 16 µm), raw or filtered expression (buttons),
  tissue only and hexagon polygons; Stereo-seq's has the .gef, image and mask, the type
  (buttons: "Square bins" of the binned .gef or "Cell bins" of the cell bin .gef, for the
  .gef files in the folder; picking one detects the folder again for that type, so the form
  shows that type's .gef and fields), the bin size (square bins: a row of buttons, one per bin
  level in the .gef, `bin1` to `bin200`, with the bin's side in µm) and "Load transcripts", on by default: the bin1 spots as points, one per
  spot and gene with its count, shown in the viewer like other transcripts. It needs a Giotto
  and GiottoDisk whose Stereo-seq readers take `load_transcripts`; without them the form
  does not show it.
  These imports show no checklist of steps. A row of buttons wraps when the form is narrower
  than it. `detect_dataset()` takes the form's `options` (`list(type = "cell")` for
  Stereo-seq).
* Preprocessing's QC filter has "min counts per cell": cells with fewer raw counts over all
  features are removed before `filterGiotto()`, and the QC: counts panel shows the cutoff.
  Its default is 10 for a snapshot imported from MERSCOPE, 5 for one imported from Xenium,
  and 10 otherwise. "feature in min cells" and "min features per cell" now default to 1.
  An import records its platform on the snapshot (`extra = list(platform = )`), and
  snapshots made from it inherit it.
* Preprocessing defaults follow the number of features of the object: with 1,000 or fewer,
  PCA uses all features; with more than 10,000, highly variable features use `var_p_resid`
  and keep up to 3,000. With `var_p_resid`, `calculateHVF()` is called without
  `expression_values`.
* An import shows a checklist of what it loads (create the project, transcripts, each
  polygon set, expression, gene panel, cell metadata, each image, save the snapshot), each
  step with a timer, a tick when done or a cross when it fails, and a bar with tiles done
  of total while tiles are written. The reader's messages are under "Messages". Steps come
  from GiottoDisk's `giottodisk_step` conditions (`?GiottoDisk::importSteps`) and tile
  counts from tilework's progressr updates; with a GiottoDisk that reports no steps, the
  steps are ticked when the import ends.
* The start page's Browse opens the operating system's folder dialog where RStudio's is
  missing, as in Positron. A dialog opens in the folder last picked from, else the home
  folder, instead of the system's last folder, which made it slow to appear.
* A points or polygons store whose tile plan holds a tile without records (no file, as in
  MERSCOPE transcripts) opens; before, the viewer stopped with "[.tile_file] no tile parquet
  found".
* Jobs (analysis, pulls, imports) load packages from the session's library paths
  (`.libPaths()`), not only R's default ones.
* The QC filter of Preprocessing keeps cells with at least 10 features by default
  (`min_det_feats_per_cell`), instead of 100.
* The Analysis panel's Preprocessing tab shows "has not started" with a Run button until the
  analysis starts; "whole tissue" and "analyze selection" start it too, and its header reads
  "not started" instead of "queued". An analysis made while no page is connected opens its
  panel when one connects.
* Errors, warnings and messages from what you do in the viewer show in the viewer instead
  of the R console: the latest on the status line, and all of them in a log that slides up
  from the bottom bar's log button. Calls from R still report in the console (adr/0034).
* The left rail's modules button closes its list when clicked again.
* The tray's selection button shows how many selection rules are on, as the jobs button shows
  running jobs; its tooltip gives the cells they select.
* The table's cell_ID column has a divider, and a shadow while the table is scrolled sideways.
* In the light theme, the spatial view's toolbar, cursor readout and cell tooltip and the
  scatter's tools are light; the views themselves stay dark.
* The start page, shown before an object opens, follows the theme preference; it was always
  dark.
* A new viewer opens with the spatial view, the scatter and, below it, the table; the
  histogram and density charts are added from a pane's `+`. A layout already saved keeps its
  panels.
* A project's start page has three tabs: Objects (its snapshots), Saves, and Recovered (work
  not saved that viewers left), each with its count. It opens on Saves when the project has
  any.
* The start page deletes saves (Delete) and work not saved that a viewer left (Discard),
  after asking, one at a time or ticked and deleted together; `viewer$delete_save()` takes
  several names. Work another user's viewer left says whose it is and is listed only when
  asked; work of a viewer still running on another machine can no longer be opened or
  deleted (adr/0033).
* Cells colored by a continuous column take the `fill_opacity` preference, as categories do;
  before, they were drawn at a fixed lower opacity no control changed.
* The Analysis panel opens in a left tray beside the tools rail, from its analysis button,
  instead of as a dock pane; its width drags from its right edge and is kept. `panels()` lists
  it with group `"drawer"`, and `remove_panel("analysis")` closes it (adr/0032).

* The left rail has no `+`: panels are added from a pane's `+` or an empty pane's list.
* The Data panel opens from a button on the left rail, beside the page's other actions, as a
  flyout that stays open until closed; it left the tray.
* Modules: modes for one task, entered from the left rail's modules button or with
  `viewer$set_module()`. Registration is the first: while it is on, the tray offers only the
  register control and the data area shows only the spatial view; leaving puts the tray and
  the panes back as they were. Starting a registration enters it (adr/0031).
* Annotations and saved selections are renamed by double-clicking their name in the
  annotations panel or the saved selections list; the name box over the spatial view is
  gone. `viewer$rename_selection()` renames a saved selection from R.
* The tray shows several controls at once: each rail button shows or hides its control,
  and the ones shown stack in the tray (adr/0030).
* The divider between the tray's rail and its controls, and those between its controls, drag to resize them, and the
  sizes are kept. Every divider between panes lights up as soon as the pointer is on it.
* The tray's rail of icons is on the tray's left side, next to the dock, instead of at the
  page's right edge.
* The light theme is a preference, `theme`, set in the Preferences dialog or with
  `lens_preferences(theme = "light")`. `viewer$set_theme()` still sets one object's, and
  `set_theme()` with no argument goes back to the preference.
* With a giotto object shown, panels waiting for metadata point to the Data panel, which
  their note opens, as well as to `viewer$push_metadata()`.

* Each panel group's tab bar has buttons that split it to the right or below. The new pane
  lists the views it can show; picking one already open, such as the spatial view, moves it
  there.

* The tools bar's info button shows the snapshot on view: its description, labels, owner,
  who saved it and from which snapshot, and what the object holds (cells and features per
  spatial unit and feature type, expression, polygons, points, metadata columns, dim
  reductions, networks, images). It reads the files saved beside the snapshot, so nothing
  is loaded. `viewer$object_info()` returns the same. An owner shows when it is set in
  `extra` with `GiottoDisk::snapshotMetadata()`.

* The cell table loads metadata columns as they scroll into view, and loaded columns stay
  within 256 MB: above it, the least recently used are dropped, never one that colours the
  cells, a rule uses or a chart shows. Before, opening the table loaded every column.

* The scatter and density panels' view tools (pan, lasso or select, zoom to fit) are a
  column over the chart's lower right; the bar along the top holds only the fields.

* An image's default contrast and slider range come from a few full-resolution tiles where
  there is tissue, not from the smallest overview, whose averaging dimmed the bright end to
  under half; images opened saturated. Opening an image reads 8 more tiles.

* The controls are in a tray at the right edge instead of the dock, one at a time: a rail of
  icons picks which, a click on the one shown or the arrow folds the tray to its rail, and
  the dock's `+` menu offers views only. `panels()` lists the control shown with group
  `"tray"`. See adr/0027.
* The tools bar is a fixed rail at the left edge, like the tray's, instead of a dock panel
  that could be moved and widened; `panels()` no longer lists it.
* One layers panel holds how cells, transcripts, images and annotations are drawn, a
  collapsible section each, with the layer's visibility and opacity in its header. It
  replaces the cells, transcripts, images and layers panels.
* Annotations can show their names on the view, and their outline color, width and opacity
  can be set, from the layers panel or with `viewer$set_annotation_style()`.
* The actions on the selection (and/or, invert, clear) moved from the tools bar to a
  selection panel in the tray, which also lists the selection's rules as cards (no longer
  in the bottom bar) and the saved selections. Comparing saved selections is
  `viewer$compare_selections()` only for now.
* Select by metadata is the cell table's filter button: "replace" filters by one condition,
  "add" adds a condition that cells must also meet. The filter is a rule of its own, apart
  from rows picked in the table.
* In the spatial view the cursor is a hand only for the pan tool, and a crosshair for every
  other tool. The draw tools' button has the annotations panel's icon.
* Requires GiottoClass 0.8.0, which stores image affines in the standard
  column-vector convention that the viewer already uses.
* One browser window shows the viewer at a time. The window `launch_lens()` opens gets it.
  Any other window that opens the viewer URL shows a four-digit code and waits: type that
  code in the window that shows the viewer, or run `viewer$allow(code)`. The code is shown
  in the waiting window only. `viewer$allow()` without the code of a waiting window warns
  and changes nothing. After `launch_lens(open = FALSE)` in a script, call `viewer$allow()`
  before opening the URL. The data
  (tiles, cell table, metadata, images) is served under a path sent only to that window, so
  the viewer URL alone reads none of it. `viewer$describe()` lists waiting windows. Protocol
  8. See adr/0028 and `SECURITY.md`.
* When `launch_lens()` opens the browser with a command (from a terminal, or with
  `options(GiottoLens.viewer = "browser")` in Positron), the command gets a page in R's
  temporary folder instead of the viewer URL, and only the window that page opens gets the
  viewer. A window opened from the viewer URL by hand shows a code: run `viewer$allow(code)`.
* Past 8 windows waiting with a code, the one that waited longest is closed and the new one
  waits.
* `options(GiottoLens.viewer = "browser")` opens the viewer in the system's default browser
  from Positron too, where it opened the Viewer pane, when R runs on your machine.
* On Windows, the viewer's token comes from a cryptographic random source, as on macOS and
  Linux; before, it came from R's random numbers reseeded from the clock, which a local user
  could narrow down. See `SECURITY.md`.
* Opening a snapshot shows `cell` and `rna` by default when it has them, from the start page
  (its pickers list them first) and from `checkout()` / `open_project(name =)`.
* Annotations have unique names: a new shape is named `annotation_<n>`, and a rename to an
  empty or taken name reverts. `viewer$annotations` is a list of GeoJSON strings named by
  them (it was a list of id, name, type and geojson), and `push_polygons()` refuses taken
  names. The panel no longer tags shapes as polygon, rectangle or freehand.
* The selected annotation's vertices can be edited in pan mode or a drawing tool, so shapes
  can be drawn and fixed without changing tools: drag one to move it, drag a side's midpoint
  to add one, double-click one to remove it (Escape cancels a drag). A press anywhere else
  draws as usual; while a polygon is being drawn, its clicks are its own.
* An annotation's select button selects the cells inside it (Shift adds, Alt or Ctrl/Cmd
  subtracts).
* Annotations come back on the page after a reload and when a save is opened; before, R
  kept them but the page showed none, and the next one drawn replaced them.
* Saves: `viewer$save(name)` keeps the work done in the viewer (rules, annotations, saved selections,
  pushed panels and metadata, column types, added images, an image registration, comparisons
  and the viewer's settings) with the snapshot shown, in the project's `lens/` folder.
  `saves()` lists them, `open_save()` opens one, `delete_save()` deletes one. The tools bar's
  save button and the start page do the same. An analysis is not saved yet. See adr/0026.
* The viewer's work is written as it happens to a working bundle in the project, and
  `close()` keeps work not saved there, to open again with `open_save()`;
  `close(discard = TRUE)` deletes it. `set_object()`, `checkout()` and `open_project()`
  refuse only work not saved.
* Work the viewer does for the page can run as jobs in a background R process that keeps the
  object shown loaded, so R and the page stay free. The jobs button in the tools bar shows how
  many are running; its popover lists them with their progress, cancels one, and keeps the
  last few finished. `viewer$jobs()` and `viewer$cancel_job()` do the same from R. The
  protocol is 7. See adr/0025.
* Hand-over snapshots are written with qs2 when it is installed, which saves several seconds
  on large objects.
* A power button next to R's connection stops the viewer, as `viewer$close()` does (click it
  twice). A page whose viewer was stopped says so and no longer tries to reconnect.
* Cross-filter mode is on by default: the selection is the cells every source selects.
  `set_selection()` still turns it off.
* The spatial view is a panel: move, split, or close it, and add it back from a `+` menu.
  The page's controls (project, the panels toggle, cross-filter, select by metadata, invert,
  clear) are in a tools bar at the left edge. R's connection, the selected count and the
  rules are in a bar along the bottom. The view no longer shows a "GiottoLens" label. With
  no spatial view open, `set_view()`, `zoom_to()`, `screenshot()` and `view_bounds()` stop
  with an error. `panels()` lists `tools` and `spatial`. See adr/0023.
* A Data panel lists what the object shown holds beyond the metadata already pushed
  (cell metadata, expression, spatial enrichments, dim reductions) and pulls the items
  queued, all at once, adding them to the metadata. `viewer$catalog()` and `viewer$pull()`
  do the same from R. Pulls run as jobs, which the panel can cancel, and add columns to the
  viewer, not the object; `pull(wait = FALSE)` returns at once with the job's id.
* Saved selections: `viewer$save_selection()` keeps the selection's rules and their and/or
  mode under a name, and `restore_selection()` brings the same rules back, editable as
  before; `selections()` lists them and `remove_selection()` removes one. The selection
  panel does the same. `viewer$compare_selections(a, b)` tests the cells of two, or one and
  every other cell, with `Giotto::findScranMarkers()` as a job, and docks the result as a
  volcano plot (`de_results()` returns the tables). Clicking a gene in it colors the cells
  by that gene. They count as Lens work for `set_object()`. See adr/0029, adr/0020.
* Color cells by one gene, enrichment or dim reduction axis without adding it to the
  metadata: the button next to "color by" opens a searchable picker, and picked items stay
  in the menu's "recent" group. `viewer$color_by()` takes a row of `catalog()` or its `key`.
  Genes share one color scale. See adr/0024.
* A cell table panel, a tab behind the histogram: one row per cell in the other sources'
  selection (all cells when there is none), one column per metadata column, with the cell
  IDs from R. Only the rows in view are drawn, so large tables scroll smoothly. Rows picked
  in it (click, ⌘/Ctrl-click to toggle, Shift-click for a range) are the `table` source's
  rule: they add to the selection, or narrow it in cross-filter mode.
  `viewer$select(lens_cells(ids), source = "table")` picks rows from R.
* A text column whose values are all numbers can be shown as a continuous scale
  (`set_column_type()` and the "treat as" menu).
* `viewer$analysis()` opens an Analysis panel for the object shown, also offered in the "+"
  menu. Its Preprocessing tab runs Giotto's first steps (QC filter to cell-type labels) and
  reruns only the steps a change affects; further analyses (spatial interactions, spatial
  genes, co-expression modules, niches, interaction-changed genes, markers between groups)
  are added from a dialog. Steps run as jobs and nothing runs until asked. Results come back
  as metadata columns beside pulled ones, docked charts and tables; a gene clicked in a table
  colors the cells. Finished runs are kept under History. See adr/0021 and adr/0022.
* Pushed charts: an interval param named `range` sends its extent to R (`panel_pick`).
* Preferences: `lens_preferences()` and the viewer's Preferences dialog (the gear in the tools bar)
  set defaults for every viewer: sequential and divergent palettes, the scale style and the
  expression scale's style, category and transcript palettes, the background, cell outlines and fill, the
  expression values the picker opens on and selection comparisons read, the column cells are
  colored by at launch, and an analysis's threads, history length and network folder. Only
  preferences that are set are saved, so the others follow the installed defaults; launch
  arguments, R options and changes made in a viewer take precedence.
* Continuous color scales take Giotto's options: `viewer$set_color_scale(style =)`
  `"divergent"` (the default, as in Giotto's plots: centered on `midpoint`, default the
  median) or `"sequential"`, `midpoint =` and `limits =` (values beyond take the end colors;
  `NA` for automatic). The default colors are Giotto's: divergent blue, white, red;
  sequential viridis. Divergent presets `RdBu`, `PuOr` and `PRGn` are added; the 7-color
  scale that was `blue-white-red` is `RdBu`, and `blue-white-red` is Giotto's three colors.
  The legend has a style menu and low, mid and high handles on the bar (double-click: back
  to automatic). Scales saved before keep their look.
* `viewer$add_image(file, type = )` adds a TIFF after launch: shown, listed in the images and
  register panels, and opened again by reloads and new tabs. `type = "if"` or `"he"` places
  it inside the data's extent, to register by landmarks; `"xenium"` reads a 10x Xenium
  morphology image with Giotto's Xenium reader and places it in microns. The images panel
  has an "add image" button: a choice of type, then a file dialog R opens (option
  `GiottoLens.choose_file` replaces it). Added images belong to the object shown and count
  as Lens work for `set_object()`.
* `viewer$set_object(g)` shows another object in the same viewer: the URL stays and open tabs
  reload. The new object starts from a clean slate. If the current object has rules,
  annotations or pushed panels, it stops and names them unless `discard = TRUE`. See
  adr/0017.
* `launch_lens()` without an object starts an empty viewer, to be filled with `set_object()`.
* A giotto object is shown from a GiottoDisk snapshot in its project: the one it matches, or
  a new `lens_<date>_<time>` snapshot (`keep = FALSE`). An object not in a project needs
  `launch_lens(g, project = <dir>)`, which writes it into one. An object with disk data not
  saved in its project is refused until saved with `g <- saveGiotto(g)`. See adr/0018.
* `viewer$gobject()` returns the object shown, and `viewer$checkout(name)` shows another
  snapshot of the project as it was saved, without a new save.
* A start page on a viewer without an object: open a GiottoDisk project from the recent
  ones, a path or (in RStudio) a folder dialog, and open one of its snapshots. The
  tools bar's project button shows it over the page. Unkept automatic saves are hidden
  behind a toggle. `viewer$open_project(path)` and `launch_lens(project = path)` start on
  it; switching asks before dropping Lens work. See adr/0019.
* Untiled point and polygon stores are read as one tile, up to 50,000 polygons and 2,000,000
  points (`options(GiottoLens.untiled_max = )`).
* The camera is kept across reloads (`state()$config$view`), and selected genes are saved by
  name (`state()$config$genes`, was positions).
* Launching from giottoPoints / giottoPolygon layers instead of a giotto object is deprecated.
* Protocol 6: `ready` carries the page's load, R sends `reload`, and the page asks R with
  `ask`, answered with `answer`.

* The selection color can be set: `viewer$set_selection_color("#00e5ff")`, or the
  `selection_color` preference for every viewer; `NULL` goes back to the preference (yellow
  unless set). It is part of the saved config (`state()$config$selectionColor`).
* A light theme for the panels and controls: `viewer$set_theme("light")`. The spatial view
  and scatter plots stay dark. The theme is part of the saved config (`state()$config$theme`).
* Opening a panel group's "+" menu closes any other one that is open.
* After `select()`, a selection the page sent before it had R's rules no longer replaces
  them in R for a moment: `rules()` and `selection` right after `select()` are R's. New
  fields `seq` (`set_rule`) and `r_seq` (`cell_selection`), and outbound type `rule_seq`.
* Cell outline color, width and opacity can be set: `viewer$set_outline(color =, width =,
  alpha =)` from R, or the "outlines" section of the cells panel (color picker, hex field,
  preset colors, width slider and number box, opacity slider, reset). Selected cells draw in
  the selection color, 1 px wider than the outline width. The width ranges from 0.01 to
  20 px; the width slider is on a log scale. The settings are part of the saved config
  (`state()$config$outline`).
* Cells colored by a categorical column fill at 90% opacity by default (was 43%), and cell
  outlines are black at 80% opacity by default (was white at 78%).
* The legend of a categorical color-by column in the cells panel is editable: per category,
  a checkbox turns its color on or off, the swatch opens a color picker, and a slider sets its
  fill opacity. Double-clicking a label draws that category at full opacity and the others at
  20%; "all on", "all off" and "reset" act on every category.
  `viewer$style_categories(column =, colors =, show =, alpha =, reset =)` sets the same from
  R; `alpha = c(0.2, Myeloid = 1)` sets every category to 0.2 and Myeloid to 1. Centroids
  draw at twice the fill opacity, capped at 1. Styles are kept per column and are part of the
  saved config (`state()$config$categoryStyles`).
* Integer metadata columns are continuous by default (before, categorical), like double
  columns; factor, character and logical columns stay categorical. Any numeric column can be
  shown as categories, one per distinct value (at most 1000), with the "treat as" menu in the
  cells panel or `viewer$set_column_type(column, "categorical")`, and back with
  `"continuous"`. Rules on the column are dropped when its type changes; the setting is kept
  for later `push_metadata()` calls unless `cols` sets the column's type. A kept setting on a
  column with more than 1000 distinct values is dropped with a warning. New inbound message
  type `set_column_type`.
* `push_metadata()` keeps no copy of the metadata in R: R reads columns from the viewer's
  metadata files when it needs them.
* Metadata is one file per column. The viewer loads a column when it is used, and the rest
  in the background while all columns fit 256 MB; above that the tooltip shows the loaded
  columns. A type change rewrites one column, and columns that did not change stay loaded
  after a new push. The message format changed (protocol 4).
* Continuous color-by columns can use other color scales: presets (blue-red, the default;
  viridis, magma, inferno, plasma, cividis, turbo, gray, blue-white-red),
  reversed, or a custom scale of 2 to 9 colors edited in the cells panel legend.
  `viewer$set_color_scale(column =, preset =, colors =, reverse =, reset =)` sets the same
  from R. Scales are kept per column and are part of the saved config
  (`state()$config$colorScales`).
* The scatter panel releases its WebGL context when it is rebuilt.
* `push_metadata()` keeps the previous push's metadata files and deletes older ones.
* The side panel is gone: its sections dock as panels in a column beside the charts (cells,
  transcripts, images, register, annotations and layers, the old opacity section). They can be
  moved, tabbed, closed and added back from the `+` menu, and `push_panel(ref = "cells")`
  places a chart next to them. A closed control stays closed after a reload.
* `viewer$panels()` lists panels in layout order, and a chart pushed without `ref` goes next to
  the charts.
* An annotation's zoom button no longer zooms the view far out after the view was moved by
  hand.

# GiottoLens 0.1.5

* Panels dock beside the spatial view as tabs and splits that can be dragged around, closed,
  and added back from the `+` menu.
* `viewer$push_panel()` takes `id`, `where` (`"tab"`, `"right"`, `"below"`) and `ref`, and
  returns the panel's id; pushing to an existing id replaces that chart. The `pane` argument
  is gone. `viewer$remove_panel()` and `viewer$panels()` are new.
* Reloading the page keeps the panels, layers, images, colouring, genes and annotations, and
  a restored or R-set brush can still be dragged.
* Cells without polygons (Visium spots, VisiumHD bins, centroid-only cells) launch with
  `launch_lens(g, spat_unit =)` and get metadata, selection and panels without a GiottoDisk
  store.
* Such cells are drawn as dots zoomed out and as marks at their true size zoomed in: squares
  fitted to the bin grid, otherwise circles. `launch_lens(mark =)` and `viewer$set_mark()` set
  the shape, size or angle; segmented cells can show a mark before their outlines load.
* A density panel (from the `+` menu) bins two metadata columns and selects with a draggable
  rectangle, which R sets with `lens_intersect(lens_range(), lens_range())` and source
  `"density"`.
* Dragging a density rectangle or a histogram range stays smooth at millions of cells; the
  selection is set and sent to R on release.
* Holding Space or dragging with the middle button pans the spatial view and the scatter
  panel with any tool, without interrupting a ruler or polygon in progress. Histogram ranges
  and the density rectangle take the left button only.
* Image registration by landmarks: `viewer$register_image(image, reference)` (or Register in
  the side panel) shows the image in its own pane beside the reference. Matching points fit a
  least-squares affine from three pairs, with each pair's residual and the RMSE.
* `viewer$registration` holds the result: `registration_matrix()` and `write_registration()`
  (Xenium Explorer `imagealignment.csv` and `keypoints.csv`) export it,
  `viewer$register_image(alignment =, keypoints =)` loads one, and
  `viewer$add_registered_image(g)` adds the image to a giotto object as a `giottoAffineImage`.
* `launch_lens(image_files =)` shows image files that are not in the object yet, drawn inside
  the data's extent until registered.
* `viewer$set_view(zoom =)`, `viewer$set_view(bounds =)`, `viewer$zoom_to()` and an
  annotation's zoom button now apply after the view was zoomed by hand.

# GiottoLens 0.1.4

* Image support added:
  * Compatibility for pyramidal OME-TIFF (Xenium's JPEG-2000 files) and COG.
  * Affine transformed images are supported.
  * `launch_lens(images =)` picks which images to include, and `viewer$set_image()` shows,
    hides, colours or sets the contrast of one from R.
  * An image that cannot be read by tile (not a TIFF, or large and stored without tiles or a
    pyramid) is skipped with a message rather than loaded whole.

# GiottoLens 0.1.3

* Lasso and brush strokes work the same in both combine modes: a plain stroke replaces the
  view's selection, Shift adds to it, and Alt (Option) or Ctrl/Cmd subtracts from it. Before,
  strokes added in "or" mode while the lassos replaced in cross-filter mode.
* `lens_intersect()` combines rules by intersection; `rules(code = TRUE)` uses it for
  subtracted regions.
* Brushing a histogram updates the selection as the brush moves; before, it only updated
  once the brush stopped.
* The status line shows "ready" again once the viewer has loaded; since 0.1.2 it showed a
  tile count instead.

# GiottoLens 0.1.2

* The viewer is served under a random path that changes every launch (`viewer$url`), and the
  server answers nothing outside it. Other users of a shared machine can no longer read the
  data being shown through the viewer's port. The path's token comes from the operating
  system's random source, so `set.seed()` no longer makes it predictable, and launching no
  longer changes your random number stream. See `SECURITY.md`.
* `viewer$rules(code = TRUE)` quotes and escapes column names and labels, so the code it
  prints cannot run anything else when labels contain quotes.
* Tiles that leave the view while loading stop downloading, so panning quickly fills the new
  view sooner, most noticeably over a slow connection (#1).

# GiottoLens 0.1.1

* Tiles written with ZSTD, GZIP or LZ4 compression now load; before, only SNAPPY did
  (GiottoDisk's Xenium zarr converter writes ZSTD). SNAPPY decoding is faster (#2).
* Charts pushed with `viewer$push_panel()` fit their pane, axis labels and titles included (#3).

# GiottoLens 0.1.0

## Breaking changes

* `launch_lens()` serves on `127.0.0.1` and a random port by default (`host`, `port`); the
  `clean` argument is gone. Open the viewer with `viewer$url`, which carries a session token.
* `export_manifest()` no longer takes `serve_root` or `url_prefix`; tile URLs are relative.
* The density overview is not shown until R writes overview data again.

## New features

* Selections are rules that cover all cells, evaluated the same way in the browser and in R:
  `viewer$select()`, `viewer$rules()`, and the `lens_*()` builders.
* An R API for driving and reading the viewer, including from an agent: `state()`,
  `describe()`, `wait_for_selection()`, `subset()`, `set_view()`, `zoom_to()`, `color_by()`,
  `screenshot()`, `log()`.
* `viewer$push_panel()` shows a Vega-Lite spec linked to the selection.
* Faster loading: all cells on screen at once, tiles decoded in background workers, and no
  DuckDB-WASM (bundle 43 MB to 2.3 MB). Opens in RStudio's viewer pane.
