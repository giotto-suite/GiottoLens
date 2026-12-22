# Plan: workflows and the workflow editor — spine, wired values, compact tray

Branch `exp/analysis-cards` (worktree `GiottoLens-cards`), experimental. Status as of 2026-11-24.


## Terms (2026-11-25)

- **Module**: a mode of the viewer that takes over how it presents data and works
  (registration, the workflow editor).
- **Workflow**: one spine of steps over an object (later over another workflow's output), with
  its nodes and wires; the unit you run, save and share.
- **Workflow editor**: the module where workflows are built.
- **Step**: an item on the spine; runs Giotto code in order. Its **kind** is the verb family
  (filter, process, reduce, network, cluster, analyze), its **method** the param class. A step
  changes the object or reads it and returns a result (a result step).
- **Operation**: an entry inside a Process step (Normalize, Scale, Threshold).
- **Node**: an item off the spine, wired into steps' parameters or fed by steps' outputs. Ports:
  a **value node** has an output only; a **view node** an input only (a step's result, drawn); a
  view with an output too is the labels node and a decision node (slice 3 of the port).
- **Wire** (used / overridden) from a node's output to a **port** (a parameter that takes one).
- **Library**: what is dragged from: steps by kind, nodes, templates. **Template**: a ready-made
  run of steps (was "preset"). **Inputs**: the head of the spine.
- **Block**: steps and nodes together, where code or docs need one word.

Code: `viewer$workflow()` (`.LensWorkflow`, `R/workflow.R`, `R/workflow-library.R`:
`.steplib_*`, `.template_*`, `.oplib_*`), `panels/workflow.ts`, `panels/workflow-editor.ts`,
messages `workflow_*`, CSS `wf-*`. What follows was written with the old names (cards, chain,
presets, sub-cards / process steps) and is updated to these.

## Where it stands

Built (R engine `R/workflow.R`, library `R/workflow-library.R`, page `inst/viewer-src/panels/workflow.ts`,
tests `tests/testthat/test-workflow.R`):

- **Chain engine** (`9f5527d`): a step is a quoted chunk with parameters; filled code is what runs
  and what `$code()` exports. Object steps (assign `g`) form the object flow; result steps pass the
  object on. Keys follow what a step reads (declared `reads`/`writes`); a step whose reads did not
  change is put on the new object (`.cw_put()`) instead of rerun. Runs as viewer jobs or in-process.
- **workflow view + kinds + methods** (`9ec38b7`): Analysis panel tab "steps (experimental)", library
  flyout, drag into gaps (since 2b, every gap takes every step; see below). Each step has a
  **kind** (Giotto verb family: filter, process, reduce, network, cluster, analyze, decide) that
  sets its viewer behaviour (filter pass column + "colour by"; cluster column coloured on run), and
  where the verb works several ways a **method** menu built from dispatch (`.cw_dispatch()`:
  offered when the generic has a method for that param class on the object's expression class,
  not the catch-all; on disk not an `ANY`-class method either). Fields come from the param class
  (`.class_fields()`). Process step holds steps (Normalize / Scale / Threshold), each with methods.
- **Variables** (`9d1a005`): value-based keys and code that names the variable; replaced in
  phase 3 by value nodes and wires (the `Set value` step, `$bind()` and the bind menus went).

Upstream that this relies on: Giotto#1364 (`processData(ANY, list)`, merged); GiottoDisk#181
(`zscoreScaleParam` / `defaultScaleParam` on disk, centred values read only as a bounded slice,
open). The system library was rebuilt from GiottoClass `gsource`, Giotto `gsource` (4.3.7),
GiottoDisk `dev`.

## Decisions

- **One spine per workflow.** Object steps snap into a single ordered spine; the order is the
  object flow. No `g` wires, no merging.
- **Tree of workflows later, by parent selection per workflow** ("starts from: snapshot / workflow A
  after Clusters"), not by branching wires: each workflow stays one spine with its own auxiliary
  nodes, a shareable, modular unit. Its root key becomes the parent step's object key.
- **Wires are for auxiliary items only**: value nodes, decision tests, and outputs of spine steps,
  wired into parameter ports of spine steps. Replaces the `Set value` step and the
  "set above it" scoping of variables.
- **Wire rules**: a wire goes only to a port of a matching type; a decision node's inputs must come
  from steps above every step its output feeds (it can then run first); refused while dragging,
  with the reason.
- **Overrides keep the wire.** A port is *used* (lit wire: the step takes the source's value, waits
  for it, keys and code follow it) or *overridden* (faded wire: own value; the source does not
  count). Typing in a wired field overrides; "use wire" or clicking the port goes back; dragging
  the wire off removes it. An override that differs shows the source's value beside its own, and
  exported code keeps the literal with a comment (`dimensions_to_use = 1:10,  # pcs = 1:12
  overridden`). Decisions read as suggestions each step follows or overrides.
- **Three tray states, one model**: *expanded* (full-screen draw space over the dock), *compact*
  (one line per step), *symbolic* (a strip of kind glyphs). Order, status and wiring read the
  same in all three.
- **Own drawing layer, no graph library.** The spine is our snapped DOM list; only auxiliary nodes
  float. Needed: node drag, pan/zoom, SVG curves from node outputs to parameter rows, recomputed on
  layout. Measured for reference (min+gzip): Drawflow 9 KB, Rete core+area+connection 10 KB plus a
  renderer, litegraph 121 KB; viewer main bundle 587 KB. Rete wants to own every node, which does
  not fit a mixed layout.

## Phases

1. **Compact and symbolic tray states.**
   - Compact: per spine step one line — kind icon, label, method, status dot; wired inputs as
     small badges (`pcs`) in the source's colour, lit or faded by used/overridden; clicking opens
     the step's form inline.
   - Symbolic: vertical strip of kind glyphs on the spine line, coloured by status; wired inputs as
     dots beside a glyph; hover shows name, method, values.
   - Chosen by tray width or a toggle (saved with the config); the current full step list stays as
     the detailed state until phase 2 replaces it.
   - **Done** (`9d1a005`): store `workflowLayout` (`steps` / `compact` / `symbols`, saved with
     the config), a three-way switch in the Steps bar. Compact lines carry the variables a step
     takes as badges (all lit until phase 3 brings overrides) and open in place. Symbols put
     the Analysis panel in a 48 px strip (`ctx.setNarrow()` in `panels/drawer.ts`): back to
     lines, run all, stop, library, then glyphs whose border is the status, with a dot per
     variable taken and the details in the hover title. Clicking a glyph opens that step as a
     line. Dragging the tray's edge more than 80 px below its narrowest asks the panel for its
     narrow form (`handle.narrow()`); dragging a strip right by 80 px gives the lines back.
     The dragged width stays the wide form's. Kind glyphs also head the library groups and
     the full steps. Test: "the steps show as lines, or as glyphs…" in `test-workflow.R`.
2. **Expanded draw space.** An expand arrow on the Analysis tray opens a space over the dock (as
   a module maximizes a view); the spine laid out in it; pan and zoom; the library flyout
   drags into it. Node positions saved with the config / Lens save; R never sees them.
   - **Done (uncommitted)**: `panels/workflow-editor.ts`, a layer in `#dock`. The spine is one node,
     moved by its head; wheel pans, Ctrl/Cmd+wheel zooms at the pointer, a drag on the
     background or the middle button pans, fit and zoom buttons, Escape closes. Store
     `workflowSpace` (camera, spine position). While open, the tray shows the glyphs as its
     outline; a glyph brings its step into view. A drag over the space drops into the nearest
     gap within 80 px.
   - Since (2026-11-25): the **workflow editor**, a real module (`workflow` in `MODULES`,
     adr/0031) whose view is a dock view (`workflow` in `TYPES`, `module: true`: docked only
     while the module is on, not in the "+" menus; closing its tab leaves the module). The
     library is one tray control, `library`: one page with a header per section, no
     collapsing; the tray's rail lists the headers in its place (a control's `anchors`),
     each scrolling the page to its header, and marks the one at the top. The tray's width,
     fold and leave button work as for any module; `viewer$set_module("workflow")` from R.
     The search is in the editor's bar. The Analysis tray keeps the glyph outline. The
     flyout library (outside the editor) keeps its own sections and rail (`libraryClosed`).
     Dockview marks every drag over a panel droppable in the capture phase, so the editor
     tells a gap's drop by where the pointer is, never `e.defaultPrevented`. User-facing
     name: "workflow" / "workflow editor" (see Terms).
   - A module-only view opens in a dock group of its own (`showBuiltin()`), so the pane the
     module maximizes holds it alone; the groups' sizes are kept and given back when it goes
     (`closeView()`, after laying the dock out at its size then, since the Analysis tray
     widens again as it goes). For every module, the maximized pane's tab bar is hidden
     (`lens-module-view`, set from dockview's maximize events, which a restored layout fires
     too): registration's spatial pane shows no tab bar either.
2b. **Soft placement and the Inputs head** (2026-11-24, done, uncommitted). Strict refusal did
   not fit objects already partly worked, templates, or workflows continuing from another.
   - Every gap takes every step. During a drag, gaps where the step has what it reads light
     up; over the others, faded outlines name the steps it would need above it ("after
     Nearest network"), as does the drag image. A step placed without what it reads waits
     (blocked) and offers "add Nearest network above", or "move under Spatial network" when a
     step below makes it (`needs`, with `below`, per step in `state()`).
   - The Inputs head heads the spine: what the workflow reads from the object, and what its
     steps need that nothing makes and the object does not have (`$inputs()`, `inputs` in
     `state()`), worked out from the steps. A step under a blocked step does not list what
     that step would make. In phase 6 a continued workflow fills it from its parent's outputs.
   - PCA defaults to all features at or below 2,000 (`.pca_hvf_above`, the HVF step's
     `n_top_feats`), HVFs above: a step's `defaults(info)` sets values from the object
     (`info$n_feats` from `.cw_init()`). Steps mode still defaults to HVFs.
3. **Value nodes, wires, used/overridden.** Engine: a wire is an edge
   `(node output) -> (step, param)` with an `override` flag; a value node's type is taken from
   the first port it is wired to. Page: ports on parameter rows (and gathered on a collapsed
   step's header), wire drag with type checking, lit/faded wires, "hide overridden wires" toggle.
   R API: `add_node()`, `connect()`, `override()`. Removes `Set value`, `$bind()` and the bind
   menus; the variables strip becomes the list of value nodes.
   - **Done (uncommitted)**: engine `value_nodes` / `wire_list`; R API `add_node()`,
     `set_node()`, `rename_node()`, `remove_node()`, `connect()`, `disconnect()`,
     `override()`, `nodes()`, `wires()`. A node is untyped until its first wire (it takes the
     port's type and, without a value, the step's). Exported code assigns the nodes under
     `# Values` and puts `# <param>: its own value, over <node>` above a step that overrides.
     `set()` on a wired parameter overrides. Page: ports on parameter rows (the tray shows only
     wired ones; a closed step's header carries a dot), the strip lists nodes with
     "+ value", a used wire shows the node's value with "override", an overridden one the
     step's control with "use". In the space: value nodes left of the spine (move by the head,
     rename by double-click, value typed in), wires drawn on an SVG under the steps, dragged
     from a node's port (the ports that take its type light up), a wire's end dragged off to
     another port or off entirely, a click on an overridden port uses it again, "hide
     overridden" in the bar, "fit" frames the nodes too. The library's Value item drops into
     the space where it falls. Node positions and the hide flag are in `workflowSpace`. Kind
     `decide`, the `local` and `variables` step fields went with Set value. Not done: an
     override that differs showing the node's value inline in exported code (it is a comment
     line above the step instead), wires into a Process step's step fields.
4. **Decision nodes.** A view node (slice 3 of the port) with an output port too; a node with
   inputs (wired from spine steps' outputs) and a computed output;
   bound steps wait until it has a value. First: elbow pick for PCs (click the PCA elbow chart,
   or an automatic method). Then resolution sweep, number of HVFs.
5. **Step outputs as wire sources**: e.g. a result step's marker list into enrichment's gene sets.
   The output ports come with slice 3 of the port; wiring them into step parameters is this phase.
6. **Tree of workflows**: per-workflow parent selection; several workflows in one viewer.

## Porting the catalog (2026-11-25)

The catalog's analyses (LensAnalysis, the Analysis panel's first tab) become templates of
workflows, then the tab retires. Their interactions map as agreed: a region becomes a **saved
selection** read from the viewer (regions are no longer a thing; a selection set under that name
would be the only "region"), typed cell-type labels a **labels node**, a click on a curve that
sets a parameter a **decision node** (phase 4), a click on a result that drives the view a step's
viewer effect.

Slices:

1. **Selections as inputs.** A parameter type `selection` (a saved selection's name), keyed by
   its rule set; the worker gets its cell IDs, the code shown reads them from the viewer
   (`viewer$selections("name")`). Steps: *Subset to a selection* (filter kind, drops cells), and
   selection vs selection markers (DE between two saved selections, or one and the rest).
2. **The remaining analyses as steps, with templates**: spatial genes (binSpect), spatial
   co-expression (autocorrelation genes, modules), niches (neighborhood composition, niche
   clusters), interaction-changed genes, group vs group markers. Groups are a cell-group item;
   restricting them to some cells is a Subset step above.
3. **View nodes: a step's results drawn, and what a click on them does** (decided 2026-11-30, see
   below). In order, each part usable on its own:
   1. *Results as tables with column roles, and output ports.* Every result is a long table; the
      report marks the columns that play a role: `cell` (a cell ID), `feat` (a gene or feature
      ID), `group` (a category: cluster, selection, niche); the rest are measures. A matrix is a
      long table (row, column, value); cell columns are a table with a `cell` column. Whatever a
      plot needs computed (-log10 p, cumulative variance) the report adds as a column: views
      never transform. Each result is an output port on the step. A step may give **presets**:
      its default view and column mapping (selection vs selection markers: scatter, x = logFC,
      y = -log10 FDR, colour = direction). R only.
   2. *View nodes, the table first.* A view node takes a result port; it is greyed while its
      step is stale and redrawn when it runs. A step with results comes from the library with
      its default view attached (templates say which); the step keeps its one-line summary and
      the inline table moves to a table view. A click on a gene row colours the cells by it
      (what Markers between groups had).
   3. *Generic chart views*: bar (x, y), scatter (x, y, colour), heatmap (row, column, value),
      each a chart type plus a mapping of result columns, drawn as Vega-Lite and dockable as a
      chart panel (`push_panel()`'s). A view states what it needs in roles and measures (bar:
      a category or ordinal and a number; scatter: two numbers; heatmap: two categories and a
      number; table: anything), checked when wiring as ports' types are. The catalog's plots become preset mappings: scree and top
      spatial genes and k scores as bars, HVF and the volcano as scatters, proximity,
      co-expression and niche composition as heatmaps. They retire the per-analysis spec
      functions (`.elbow_spec()`, `.de_volcano()`, ...) rather than port them. What a click does
      comes from the roles, not the view: a row's `feat` colours the cells by it, `cell`
      selects those cells, `group` highlights the group. Recovers the volcano and its gene click.
   4. *Cell-column results in the existing panels.* A port carrying a per-cell column (QC
      metrics, module scores) opens the histogram, density or scatter panel on that column,
      with their brushing and cross-filter (a QC histogram's brush could set the threshold).

   Decisions behind it:
   - **Views are of results, not panel types.** A volcano means nothing without a comparison;
     the dock's panel types show what the viewer always has (the cells). The chart panel
     `push_panel()` fills is the one container; views are kinds drawn in it. A view tied to its
     step follows reruns (the `compare_selections()` volcano is a frozen snapshot). DE tables
     made outside a workflow: `push_panel()` already, later the Inputs node's ports.
   - **What a row is decides where it is drawn.** Rows that are cells go to the existing
     histogram/density/scatter panels; rows that are not (PCs, genes, groups, pairs) to the
     chart views. The histogram panel counts cells per bin and brushes cell rules, so it cannot
     draw a scree plot (bars already computed, no cells).
   - **Results are typed by shape, not by analysis** (2026-11-30). Tags per analysis (`markers`,
     `de`) would grow with analyses times views. With roles, a new method of a family costs
     nothing or a line in the family's normalizer (Giotto's columns differ by method, as
     `.markers_table()` handles for scran and Gini), a new family one normalizer, a new view
     one renderer that then fits every result it can draw. Meaning specific to a plot lives in
     presets, never in roles: the roles are only what decides a click or a fit, kept small.
   - **Bespoke nodes stay few and generic in their input**: the labels node is a text field per
     row of a table with a `group` column; the elbow pick is "pick a value on a bar or line
     view" with an output port; decision nodes needing their own computation still draw through
     the views.
   - **Few generic views over one spec per analysis.** A view is a chart type plus column
     mappings, which is what GiottoVisuals' `plotSpec()` describes (`feat/plot-spec`, unmerged):
     moving the views there later swaps the renderer, not the plots. Until then no new
     Lens-only spec functions. The scree plot has no cumulative line now; a cumulative column
     in the PCA result or a second layer adds it.
   - **Layout**: value nodes to the left of the spine feeding in, view nodes to the right taking
     outputs, so wires do not cross it. In the tray's compact layout a step with views has a
     badge that opens them. Open: whether docked views stay in the normal layout on leaving
     the editor (as the old volcano did) or open only from the badge.
4. **The labels node**: a view node with an output port, taking any result with a `group`
   column (markers, each group vs rest): one row per group with a typed label, a suggestion from a marker list (as the old Automatic
   types gave) and the top genes inline; labels out to a step that writes `cell_type`
   (`annotateGiotto()`), as the Preprocessing tab's labels block and Cell types step did.
   - **The grouping is the step's own, a node overrides it (2026-12-02, user):** a `labels`
     parameter's value is a grouping (`.groups_key()`), edited in the step under its row, over
     the values of the column its `of` parameter names (from the result of the step that made
     it, or the object's, `info$levels`), without genes: a step reads only what it is wired to
     (user), so genes come through a groups node taking Markers. Opened in a popover (solid,
     wider than the tray). A groups node wired in takes over as a value node does; editing the
     step's grouping overrides the wire. The grouping methods take a node name or
     "<step>$<parameter>". Preprocessing has no groups node.
   - **Replaced (2026-12-02) by the groups node** (user): inputs (a result's groups, each with
     its first genes) dragged onto named outputs, several merged into one, some left out; an
     "assign all" button; `overlap` lets an input go to several outputs (for set-taking steps
     such as scran's group comparisons; a step writing one value per cell is blocked naming
     the overlaps, and turning overlap off keeps each input's first output); unassigned
     inputs become NA (default), keep their names, or "other". The value is the outputs and
     options (`.groups_value()`); a `labels` parameter takes its output name per input
     (`node_out()`). Closed on the canvas it is a summary; opened, two columns. Message
     `workflow_groups` (op). Next consumer: a groups parameter on Markers (group vs group
     from outputs).
   - **Done, part 1 (2026-12-01):** a value node of type `labels` rather than a view with an
     output: value nodes already have output ports, wires, keys and the `# Values` code, so
     what is new is its input (`label_from(name, id, result)`, a result with a `group` role)
     and the page drawing it as rows (group, label, first 5 genes). A group left unlabelled
     keeps its own name (`node_out()`). The Cell types step (`annotateGiotto()`, kind cluster)
     takes it through a `labels` parameter; Preprocessing ends with it, a labels node fed by
     Markers. Messages `workflow_label`, `workflow_label_from`; protocol 16. Decision nodes
     (phase 4) can be value nodes with an input the same way. Not yet: suggestions from a
     marker list (an Automatic types step, PAGE or hypergeometric, whose result the labels
     node reads as a second input), and carrying labels over when clusters change.
5. **Rename the old tab "analyses"**, then retire it once the templates cover it.

Status (2026-11-25; committed in 6d6d101 and d231eeb):
- Slice 1 done: `.selection_param()` (value = a saved selection's name, `<id>_name` derived; key =
  the viewer's hash of its rules; the worker gets the cells as a dot-named variable, evaluated when
  the step runs; the code shown has `viewer$selections("name")`, also through `prepare()`).
  LensWorkflow takes `selections = function()`; the viewer gives `workflow_selections()` and tells
  the page when they change. Steps: Subset to a selection; selection vs selection markers (one
  findMarkers() call grouping by the two, or one and the rest). The Inputs head lists selections read.
- Slice 2 done: Spatial genes (object step: `analyzeData(spatAutoCorParam)` writes
  `<method>.z/.p/.padj`; methods Moran's I, Geary's C, binSpect; none on disk), Co-expression
  modules (`spatialCoexpression()`, genes from a Spatial genes step's scores, module scores as cell
  columns), Neighborhood composition (`calculateLabelProportions()`, a new item kind `spat_enrich`),
  Niche clusters (k-means; k set by hand until decision nodes), Interaction-changed genes (waits
  without the edgeicg package), group vs group markers. Templates: spatial_genes, coexpression,
  niches, icf. Not ported: silhouetteRank (no param class), the catalog's auto-k and its
  view-only filters (ICF), groups restricted to a region (a Subset step above does it).
- Markers is one step with a `compare` toggle: each group vs rest (`findMarkers_one_vs_all()`),
  group vs group, or selection vs selection (`findMarkers()`, the second side else the rest).
  An item or selection parameter a toggle hides is neither read nor needed.
- Slice 5 started: the old tab reads "analyses".
- Slice 3 part 1 done (2026-11-30, uncommitted): `.result()` (id, label, `cell`/`feat`/`group`
  columns, `preset`), `.preset()` (`.views`: table, bar, scatter, heatmap, with required and
  optional channels), a step's `results` (list or function(p)); a report giving a table it does
  not declare, or without a column it declares, is an error of the step. `state()` gives each
  step's `outputs` and the roles on its tables; `$outputs()` lists them. Presets: PCA elbow bar
  (with a `cumulative` column), proximity and niche composition heatmaps, spatial genes bar,
  scran pair markers a volcano scatter (the report adds `neg_log10_FDR`, `direction`); each vs
  rest markers name their column `group`. Proximity's pairs are one way round: a heatmap of
  them is half filled until the report mirrors them (part 3).
- Clusters: Louvain is `louvain_igraph` (Giotto dropped `louvain_community`, 2026-11-30).
- Slice 3 part 2 done (2026-11-30, uncommitted): view nodes (`add_view(id, result, view)`,
  `remove_view()`, `views()`; `add(views = TRUE)` gives a step a table view of each result,
  templates too; copied and pasted with their steps, removed with them). Only `table` views so
  far. In the editor a step shows a port per result on its right edge, wired to its views (to
  the right of the spine, level with the step, unless moved; positions in
  `workflowSpace.views`); a result's port dragged onto the space adds a view where it fell. A
  view shows its table once the step has run (faded wire and a note until then); in the editor
  a result with a view is not drawn in its step. A click on a gene row (`feat` role) colours
  the cells by it as the step read it: `feature_item()` keys an item `workflow:<hash of the
  object the step read>` with the step's expression values (else normalized, else the last
  made); the viewer reads it through `item_job()` (`.cw_item()` in the worker), as the old
  tab's `analysis:` items. Messages `workflow_view_add`, `workflow_view_remove`,
  `workflow_pick`; protocol 12. The tray keeps its steps' tables inline (no nodes there), so
  no badge yet; a `group` row click does nothing yet.
- Slice 3 part 3 done (2026-11-30, uncommitted): views are table, bar, scatter or heatmap
  (`set_view(view, kind, columns)`; R keeps the kind and the columns set by channel, a new
  step's views take its presets). The page (`panels/views.ts`) offers the kinds a table fits
  (by column types: bar a column and a number, scatter two numbers, heatmap two text columns
  and a number), picks the channels not set (columns with a role first; a colour only from
  12 categories or fewer, never the gene), and draws Vega-Lite (SVG, so clicks hold under the
  editor's zoom) from the step's table: a bar of text labels shows its 50 highest. A view node
  has a kind menu and a menu per channel (`workflow_view_set`, protocol 13). A click on a mark
  with a `feat` column picks the gene, as a table row does. Charts are kept while their kind,
  columns and rows stay. Proximity gives each pair both ways round. The per-analysis spec
  functions stay for the old tab until it retires (slice 5).
- The library's Views section (committed fe04737): Table, Bar, Scatter, Heatmap. `add_view()`
  without a kind, as a port dragged onto the space, gives the result's preset.
- Views are placeable (2026-11-30, uncommitted): a kind dropped on the space is a view wired to
  nothing (`add_view()` without a step); dropped on a step or near a result's port it fits, a
  view of that result. Wired from either end: a result's port dragged to a view, or a view's
  port to a result (`connect_view()`); a view's wire dragged off its port unwires it
  (`disconnect_view()`), the view kept. Result and view ports are hollow until wired. While a
  kind or a wire is dragged the ports it fits are lit and the others dim; a drop goes to the
  nearest within 56 px on screen, or the node under the pointer, shown by a glow on the port
  and an outline on its node. A view wired to nothing or to a step not yet run offers every
  kind; the fit is checked on the page only (an agent wiring from R sees it at the view).
  Messages `workflow_view_connect`, `workflow_view_disconnect`; protocol 14.
- Templates may give value nodes wired into their steps (`nodes`): Preprocessing's `pcs` feeds
  the nearest network's and UMAP's `dimensions_to_use` (another template's takes `pcs_2`).
- Not yet: docking a view as a panel (open question above), a `group` click, a second Markers
  table (expression by group) for dot plots and the labels node.
- Next: slice 4 part 2 (suggestions from a marker list), or docking.

## Detached steps, selection, copy and paste (2026-11-25, uncommitted)

- **Detached groups** (engine `private$loose`, by step id with its `group`): steps off the
  spine keep their values and wires but do not run, key or export; their menus offer what
  the spine's end has. R API `detach(ids, group)`, `attach(ids, at)` (before the step now
  at `at`, in workflow order; moves runs of spine steps too), `detached()`; `add()` and
  `add_template()` take `group`. `state()` sends `loose` (status `detached`).
- **Editor**: a step dragged away from the spine (no gap within SNAP, pointer off the
  spine node) is detached where it fell, as is a library step or template; all of one
  group's steps dropped apart move that group. Groups sit right of the spine until moved by
  their head (`workflowSpace.groups`). Wires into detached steps are dotted.
- **Selection** (page only), mostly runs of steps (user, 2026-11-26): a marquee on the
  background (the bar's select tool, `workflowSpace.tool`, or Shift-drag with the pan tool);
  Shift-click on a step header selects the run from the last one clicked in the same list,
  Cmd/Ctrl-click adds or takes out one (also on node and group heads). A drag of a
  selected step takes the selected steps (`selectedFor()`); a drag of a selected node or
  group moves the selected nodes and groups. A click on the background or Escape clears;
  Delete removes.
- **Copy and paste** go through R: `copy(ids, nodes)` snapshots the steps' values, the nodes
  and the wires into the steps; `paste(group, rename)` makes a new group with new ids, the
  nodes under new names, wires among copies joined and from other nodes kept. Cmd/Ctrl C,
  X, V in the editor, also taken as `copy` / `cut` / `paste` events: Positron's viewer pane
  (Electron) takes the shortcuts for its menu and the page gets only those. Paste lands at
  the pointer, laid out as copied, and is selected.
- Messages `workflow_detach`, `workflow_attach`, `workflow_copy`, `workflow_paste`;
  `workflow_remove` takes `ids`. Protocol 11.
- Not done: dropping steps into a detached group (groups only split and join the spine),
  undo.

## Still open from earlier work

- Per-step progress (clicking a gene in a result table is slice 3 of the port); cancel-on-change for a
  running step; workflow not yet in Lens saves or unsaved-work checks; Bluster clustering (input
  depends on method); UMAP has no param class; PC ranges in steps have no upper bound against the
  PCA's components.

## Workflow projects and saves (2026-12-14)

Decided with George on 2026-12-14, replacing the per-item links of the first tabs
(GiottoLens#109) and their planning memo (#110). The decision and what it rejected is
adr/0043; this is how it is built.

### The model

- **Tab = one workflow, isolated.** Its input is a snapshot of the lineage, by name; its
  outputs are the snapshots its Save steps write. Nothing else crosses between tabs. Side
  outputs (result tables, colours, metadata columns) stay in the tab or go to the viewer.
- **Input.** `input = list(name, tag)`: the name it follows, and the tag its results were made
  from. The root key is `snapshot:<live tag of name>`, looked up in the project's snapshots
  (cached; refreshed when the project's `giottosave/` changes or after a few seconds). A new
  tag of the name changes the root key, so every step below is stale: the stale check needs
  no code of its own. A name with no live tag blocks the tab ("its input 'x' was deleted").
- **New tab.** Asks what to continue from: the lineage's snapshots, newest first, the
  viewer's shown first and picked. A snapshot a tab's Save step writes is labelled with the tab.
- **Save step** (kind `save`, `.steplib_save`). Parameters `name` and `replace` ("mine", the
  default, or "any"). A result step with undeclared reads, so its key is its values and the
  object above it: it saves again exactly when something above changed. Its code is the
  `GiottoDisk::snapshotSave()` call (`keep = TRUE`, `creator = "GiottoLens"`, qs2 when
  installed, `extra$lens_workflow` = project, tab, step). Its report gives `name` and `tag`,
  kept with its result (scalar fields survive `$snapshot()`): that tag is "the one it wrote".
  - Ownership: the plan blocks it when the name's live tag is not the one it wrote, unless
    `replace` is "any"; the worker checks the same just before saving (`expect`), since
    another writer may come between.
  - A done Save step whose name now has another tag says so ("replaced by another save").
  - In-memory polygons or points in the object stop it with that reason.
- **Trigger.** The set keeps edges name → tabs taking it. When a Save step applies a new tag,
  the set starts (as jobs) each tab of the project that takes that name; a busy one picks the
  change up at its next step, since its root moved. Sync `$run()` runs them after, in order.
- **Cycles.** Setting a tab's input or a Save step's name is refused when a tab would, through
  saves, take its own output (including a Save step writing its own tab's input).
- **Frozen selections.** Setting a selection parameter takes the viewer's cells for it at once
  (`saved_ids()`), writes them as `selections/<hash>.parquet` in the workflow project, and
  stores `<hash>` as the value; the menu shows the name and cell count. The step is keyed by
  the hash; the worker gets the IDs read from the file. Picking the same name again freezes
  again. A step never reads the viewer's live selections.
- **Checkpoints.** After an object step runs (not rebased), the worker saves its object as
  `wfc_<project>_<tab>_<step>` (`keep = FALSE`, overwrite: one per step, tombstoning the last;
  `session` the viewer's; `extra$lens_workflow$okey`). The workflow keeps okey → tag. A step
  whose input object the worker no longer holds loads its checkpoint (`.cw_card(checkpoint =)`)
  instead of running the steps above; `next_entry()` takes a done object step with a
  checkpoint at its object key as held. Objects with in-memory polygons or points are not
  checkpointed. Option `GiottoLens.workflow_checkpoints` (default TRUE).
- **Worker.** `.lens_c` holds base objects by root key (the viewer's snapshot is the job's
  `g`; another tag is loaded with `loadGiotto(path, name = tag)`), in the cache under the cap,
  with each tab's root in `keep`. `info` (items, disk, dispatch) is per tab and set up again
  when its root changes (async; the old items serve the menus meanwhile).

### Workflow projects

- **Storage.** `<project>/lens/workflows/<id>/`: `workflow.json` (version 4: id, label, owner
  `user`/`host`, `object` (the lineage uid), `created`, `updated`, the tabs in order with each
  tab's `input` and `$snapshot()`, the active tab, checkpoints), `results/<key hash>-<table>
  .parquet`, `selections/<hash>.parquet`, and `lock.json` (user, host, pid, session, beat).
  JSON and parquet only.
- **Lifecycle.** Set up when the workflow pane opens (`workflow_open`) or `viewer$workflows()`
  is called: the owner's most recently updated workflow project of the shown lineage, else a
  new one in memory. Written on its first change (`has_work()`), then whenever it changed
  (the viewer's autosave tick). Unloaded by `set_object()`, `close()`.
- **Ownership.** `owner == Sys.info()[["user"]]`, as `bundle.json`'s `user`. Another's opens
  read only: changes and runs are refused with the reason; "copy to mine" makes a new one
  (same tabs, values and results; frozen selections copied, checkpoints not). The owner's own
  project, held by a live other session (`lock.json` beat fresher than `.heartbeat_s` × 3),
  opens read only too.
- **Switching.** `workflow_project` messages: `list`, `open <id>`, `new`, `copy`, `rename`,
  `delete` (own only; tabs' saves stay). The pane's header names the project with a menu of the
  lineage's projects (mine first, others' marked read only).
- **Viewer.** Workflows leave `state.json`, `lens_work()` and the unsaved-work check. A save
  made before, with `workflow` version 1 in `state.json`, is moved into a new workflow project
  (first tab, input = the save's snapshot) when opened, once.

### Order

1. Engine: drop per-item links (`sources`, `offers`, `ext`, `.cw_take_items`, `run_source`,
   `forget_source`, defaults by kind); tab input and root per tab; worker roots.
2. Save step, ownership, trigger, cycle check.
3. Frozen selections.
4. Workflow projects: storage, lifecycle, ownership, the viewer's side, migration.
5. Checkpoints.
6. Page: new-tab picker, the tab's input line, project menu, read-only, protocol bump.
7. Tests, AGENTS.md, NEWS.

### Status (2026-12-14)

Built on `feat/workflow-projects` (worktree `GiottoLens-wfproj`, #109 rebased under it): all of
the order above. Not done: buttons to show a workflow's input or a Save step's snapshot in the
viewer; a removed step's checkpoint stays until its workflow or project is deleted; the
editor's header has the project bar but no menu of its own.

## The record: code steps and step notes (2026-12-14)

Agreed with George on 2026-12-14: the workflow's main use is a glanceable record of what was
done to the data and why, mostly written by agents through R; editing by hand in the editor
is secondary. Over a chat with inline plots it gives what is true now (the chat keeps how we
got there; the snapshot tree the long history). A record is worth having only if it is
complete, since it looks authoritative: today anything an agent runs outside the library's
steps is missing from it, and the reasons for a step stay in the chat. Code steps close the
first gap, step notes the second. Later, not here: marks for what changed since you last
looked and who changed it.

### Code steps

- **What.** A step whose chunk is code given to it rather than taken from the library: the
  agent's fallback (and the R user's) for whatever no library step does. Kind `code`
  (`.step_kinds`), no viewer effect, a glyph of its own. Not in the library or templates.
- **Written from R only.** `wf$add_code(code, label, at = NULL, note = NULL, writes = NULL,
  results = NULL)`, `wf$set_code(id, code)`. The page shows the code read-only and never sends
  code: SECURITY.md's "the server cannot run R code sent from the browser" stays true. Copy and
  paste of a code step already go through R (`$copy()`, `$paste()`), which holds the code; no
  code crosses the socket.
- **The code.** Text, kept as given (comments are part of the record). It must parse, and
  must not call `library()` or `require()` (jobs rule); nothing else can be checked, and a
  failure is the step's error. It runs in the daemon as any chunk does, so it calls packages
  with `::`. Keyed by the deparsed parse, so comments and spacing do not rerun it.
- **Always an object step.** Whether code changes `g` cannot be read from its text, so the
  instance is an object step whatever it does; code that leaves `g` alone passes the same
  object on (no copy). `g` left as something else is the existing error.
- **Reads: undeclared.** Its key is its code and the object key above it: anything above that
  changes reruns it, and the steps below that read its object. That is the honest cost of code
  that says nothing about what it reads; declared `reads` for code steps can come later.
- **Writes.** `writes` (items, as `.item()` takes them) lists what it adds, so menus below
  offer them before it runs. Besides, what its report finds it made (items, categorical
  cell columns, feature columns; `.code_report()`, `made`) is offered to the steps below from
  then on, kept with its result. (`.cw_take()` runs only for steps that declare their reads.)
- **Results and summary.** `results` names the data frames the code assigns that are its
  results, an output each, with their roles (`list(markers = list(feat = "gene", group =
  "cluster"))`; a character vector for none). Declared before it runs, as a library step's
  are; other data frames stay in the worker. Its one-line summary is what it changed, from its
  report ("600 of 640 cells; cell columns: a, b; made: pca pca_2"), so a code step reads as
  well at a glance as a library step. The cell columns it added or changed show in the viewer.
- **Export.** `$code()` gives its code verbatim under its label, so the exported script reruns.

### Trust: code read back from the project

Library steps' code is the package's, and `restore()` checks only values. A code step's code
*is* its value, read back from `lens/workflows/<id>/workflow.json` (and old `state.json`
saves), where others may write.

- Code is run only when its hash is in the R user's accepted list:
  `tools::R_user_dir("GiottoLens", "data")/accepted_code.json`, outside every project. A file
  in the project could claim anything, so nothing there marks code accepted (`owner` in
  `workflow.json` is in the same file).
- `add_code()` and `set_code()` add the hash: your own code reads back with no question, in any
  session.
- Other code is blocked ("code from the project, not accepted yet") and the steps below wait,
  as under any blocked step. Its saved results still show: they are tables read as data.
  `wf$accept(id)` prints the code and accepts it; `wf$accept()` does so for each.
- The page shows the code and the reason but has no accept button: an accept from the page
  would let a page run code from the project.

### Step notes

- **What.** Any step has a `note`: why it is there, or why its values ("resolution 0.4: at 1
  the T-cell subsets merged"). Set by `add(note =)`, `add_code(note =)`, `wf$note(id, text)`,
  or typed on the page (text only, so the page may edit it). Kept with the time it was set.
- **Not in the key.** A note changes no result.
- **Saved** in `$snapshot()` with the step, read back as a string (capped at 2,000 characters,
  control characters dropped) and drawn as text, never HTML.
- **Shown** under the step's line in the tray's compact layout and in the editor's step;
  `$code()` puts it as comment lines under the label; `steps()` and `describe()` list it.

### Formats

`$snapshot()` version 2 (steps carry `note`, code steps `code`, `writes`, `results`); version 1
still reads. An older GiottoLens refuses version 2 whole ("saved by another version") rather
than dropping its code steps, which would leave a record with gaps.

### Order

1. Notes: engine field, snapshot version 2, `note()`, `$code()`, page line and editing.
2. Code steps: kind, code carried by the instance, `add_code()` / `set_code()`, key, summary
   from its report, declared results, export.
3. Trust: the accepted list, blocked on restore, `accept()`.
4. Page: code shown read-only, the kind's glyph.
5. Tests; AGENTS.md (no code from the page; code steps' trust), SECURITY.md (code read from a
   project runs only once accepted), NEWS; an ADR for code steps and their trust.

Status (2026-12-15): 1 built (`note()`, `add(note =)`, `workflow_note`, protocol 20); 2-4
built (R/workflow-code.R: `add_code()`, `set_code()`, `accept()`, `step_of()`; the page shows
the code read only).

### Decided (2026-12-15)

- Code steps, their trust and step notes as above: agreed.
- Code is accepted in R only; the page has no accept.
- The accepted list is kept across sessions, outside every project.

### Open

- Value nodes wired into code steps (`.(name)` in their code): later.

## Sessions, analysis modules and keeping results (2026-12-15)

Agreed with George on 2026-12-15. Workflows stay what adr/0043 made them: projects on the
lineage, ordered, the record. Analyses that ask a question of one state move out of them
into analysis modules, in a session on one snapshot.

### The split

- **Workflows** hold what later work builds on: preprocessing, and anything kept from a
  module. Ordered, keyed, recorded, on the lineage.
- **Analysis modules** hold exploration of one snapshot: niches, spatial interactions,
  spatial genes, co-expression. Tried, looked at beside the tissue, tried again; most of it
  never belongs in the lineage's record.
- The line is whether later work builds on a result, not preprocessing against analysis. An
  analysis whose output is built on (niche labels for markers per niche) is kept from its
  module (below); exploratory work inside preprocessing (labelling cell types) stays a
  workflow step, its editor possibly a module.

### Sessions (adr/0044)

- A viewer shows one session: the work on one snapshot (its tag, spatial unit, feature type),
  in one working bundle. Moving to another snapshot sets the session aside in the project
  and reopens the target's (the owner's latest that no running viewer holds), else starts
  one. A switch loses nothing and refuses nothing.
- **Explore** on a workflow step moves the viewer to that step's snapshot: a Save step's, or
  its checkpoint kept as a snapshot of its own (`<step>_explored`, `keep = TRUE`), since a
  rerun overwrites the checkpoint's name; the session stays on the copy it explored.
- A session's tag never changes, so its module results never go stale. A newer run of the
  workflow is another snapshot, explored in its own session.
- A session goes with its snapshot (adr/0039's delete names it); the start page lists
  sessions by snapshot.

### Analysis modules

- **Same engine as workflows.** A module analysis is a short workflow (spatial network,
  composition, niches) owned by the session and rooted at `snapshot:<tag>`, shown in a
  module's layout rather than the editor. Keys, jobs, results, views and `$code()` come with
  it; no second runner (LensAnalysis is being retired).
- **Results in the session.** Per-cell results go to the viewer's metadata
  (`own_columns()`); tables (genes, groups, pairs) are parquet in the working bundle, as
  workflow result tables are (`<key hash>-<table>.parquet`).
- **Live selections.** A module reads the viewer's selections as they are (exploration:
  "again on what I just drew"), keyed by their rules; a workflow freezes them. Kept to the
  lineage, they are frozen then.
- **Modules by result kind**, not one per analysis: group assignment with composition
  (niches; clusters and cell types too), pair enrichment (proximity; ligand-receptor
  later), feature list (spatial genes, co-expression).
- **Two panes.** adr/0031 maximizes one pane; an analysis module needs the spatial view and
  its result charts together. Settle the layout (a module creating the views it needs, as
  0031 foresaw) before the first one.

### The analyses drawer (2026-12-15)

- **A second drawer.** Analyses are an entry in `DRAWERS` beside the workflow; the tools
  rail swaps between them, one shown at a time (adr/0032). The two are on different levels,
  the workflow the lineage's and the analyses the viewer session's, and the swap shows it.
  Narrow, the drawer is a rail of icons; dragged wider, it expands, as the workflow's does.
- **Icons are the analyses offered**, one per analysis (niches, spatial interactions,
  spatial genes, co-expression, later DE and gene ontology), each with a count of its runs
  in this session. An icon enters its module. Their layouts are by result kind (above), so
  analyses of the same kind share views.
- **Left computes, right displays.** Expanded, the drawer shows the selected run's steps and
  parameters in the workflow's compact step lines; the module's views take the main area;
  the right tray holds its display controls only (colour by, legend, layers).
- **Task modules stay apart.** Registration and the workflow editor stay under the tools
  rail's modules button (`MODULES`); the drawer holds analysis modules only. Keep the two
  lists apart in code.

### Runs and their outputs

- **A run** is one session-owned short workflow of an analysis. It has a label made from its
  analysis and key parameters ("Niches k = 8"), renamed at will; its outputs are named from
  it.
- **Runs live under their analysis**, not in one pile: a module shows a run switcher at its
  top, and its views show the selected run. Opening an analysis with none starts one.
- **Columns are the viewer's metadata.** Per-cell outputs (clusterings, niche labels, module
  scores) are metadata columns as now (colour by, picker, table, rules): two clusterings are
  two columns, with no list of their own. A column made by a run names it in its info, with
  "open in its module". `own_columns()` is per run, so removing a run removes its columns
  with its tables.
- **Reports are what the switcher is for**: DE with its volcano and tables, gene ontology,
  curated sets of plots.
- **Side by side by pinning.** "Pin to dock" docks a run's view as a tab, as pushed panels
  are, still tied to its run: results of different analyses can be compared without
  switching modules. Nothing is docked unless pinned; runs do not pile up as tabs on their
  own.
- **R:** `viewer$analyses()` lists runs by analysis with label, outputs and status, and
  starts, runs, enters and removes them; a run an agent starts shows on the rail like any.
- **A run whose outputs were saved** to the lineage (a child snapshot) stays listed, marked
  with the snapshot it went to (agreed 2026-12-15).

### Runs read session columns (2026-12-15)

- **Placement.** An analysis whose output later object-building work needs (the clustering
  markers, cell types and niches start from) is a workflow step: preprocessing already has
  it. Exploration of the same verb (a resolution sweep, subclustering a selection) is a
  session run, and its output a metadata column.
- **A session is the snapshot plus columns and tables.** Session runs only add those; never
  a chain of changed objects. What a run builds inside its short workflow (a spatial network,
  a PCA of a subset) stays in that run; the worker's network cache (`.lens_network()`, keyed
  by settings) already shares networks between runs. A follow-up that needs a changed object
  (cells filtered, a new expression, an embedding later work builds on) is object-building:
  it goes to the workflow, or is kept as a child snapshot and explored there.
- **No snapshot per run.** Saving and reloading would make a snapshot, so a session, per run,
  filling the lineage with snapshots nobody kept. Saving happens on keep only.
- **Columns into the worker.** A run's group (or value) parameter may name a session column,
  with its source: the run that made it, or pushed, pulled or named from a selection. Before
  the chunk, the worker puts the column on the session's object (`addCellMetadata()`, joined
  by cell ID, never row order), as frozen selections are passed in now (`.cw_card()`
  `inputs`); only the metadata is new, the rest is shared. Read from the session's parquet,
  which is the lasting copy, when the worker no longer holds it: never recomputed for that.
- **Keys and staleness.** A run reading a run's column includes that run's key, so it goes
  stale when that run reruns; a pushed or pulled column is keyed by its content hash.
  Removing a run that others read blocks them, naming it.
- "Label these cells, then DE by that label" needs nothing more: a selection named into a
  column is a session column like any.

### Keeping results

- **To the lineage: a child snapshot.** A job in the viewer's worker, which holds the
  session's object, puts the session's results on it and calls `snapshotSave()` under a new
  name with the session's snapshot as parent (`sourceContains()` first, as for any
  hand-over). A snapshot serializes the object's in-memory part and pins the vault's stores,
  so it costs about the new columns. Where results go on the object:
  - per cell: cell metadata;
  - per feature: feature metadata;
  - composition: a spatial enrichment (`spatEnrObj`);
  - tables that fit no slot by what they are (pair tables): `@misc$lens[[<result id>]]`,
    the table and its column roles, when those results are specified for export. Later.
- **As a module's steps: a workflow tab.** Its short workflow moved into the workflow project
  as a tab continuing from the session's snapshot, ending with a Save step: the same child
  snapshot, with the steps on the record.
- **As session work: a named save** (adr/0026), a frozen copy of the session.
- **As a file for the user:** written to a path they pick, outside the project, in any
  format.
- Never RDS or qs2 inside `lens/`: bundles are JSON and parquet.

### Order

1. Sessions: `load()` sets aside instead of deleting; reopening by tag; `keep` on the
   snapshot; delete with the snapshot; start page lists by snapshot; `set_object()` stops
   refusing. **Built (2026-12-15)**, but for listing by snapshot on the start page (its
   Recovered tab lists them as before).
2. Explore on a workflow step (Save step's snapshot or checkpoint). **Built (2026-12-15)**: a
   checkpoint is not pinned in place (reruns overwrite its name) but kept as a snapshot of its
   own, `<step>_explored`, reused when explored again (`viewer$explore()`, `explored()`).
3. Session-owned workflows (the module's engine), results to metadata and tables. **Built
   (2026-12-22)**: R/analyses.R, `viewer$analyses()`; runs read session columns (the
   workflow engine's `session` hook). A stale run shows no columns.
4. The analyses drawer (icons, counts, swap with the workflow), runs and their switcher,
   `viewer$analyses()`; the two-pane module layout; niches first. Runs reading session
   columns with it. **Built (2026-12-22)**: adr/0045, panels/analyses.ts. One `analyses`
   module for every analysis, its results drawn by result shape through `views.ts`; no pin
   to dock yet.
5. Keep: child snapshot from a session; module steps to a workflow tab. **Built
   (2026-12-22)**, differently from "Keeping results" above: the kept snapshot is the run's
   own object after its last object step, saved in the worker (`.cw_keep()`), so it holds
   what the run made (its group column under its own name, networks, enrichments) without
   copying the session's columns onto the snapshot shown. Pair tables in `@misc`: later.
6. Then the pair-enrichment and feature-list modules; pair tables into `@misc`.

### Decided (2026-12-15)

- Module analyses on the workflow engine, sessions kept across switches (adr/0044), runs
  under their analysis with pinning to compare, runs reading session columns, and session
  runs adding only columns and tables: agreed.
- A kept child snapshot is offered to open, not opened on its own.
- A module's short workflow holds no code steps at first. Custom code belongs in the
  workflow; custom analysis is a custom module, later. If a module ever holds code, the
  trust rule above applies, since session bundles are in the project.
- The two-pane layout for analysis modules is needed: settle it before the first module.
