# Plan: the workflow editor (analysis cards) — spine, wired values, compact tray

Branch `exp/analysis-cards` (worktree `GiottoLens-cards`), experimental. Status as of 2026-11-24.

## Where it stands

Built (R engine `R/cards.R`, library `R/cards-library.R`, page `inst/viewer-src/panels/chain.ts`,
tests `tests/testthat/test-cards.R`):

- **Chain engine** (`9f5527d`): a card is a quoted chunk with parameters; filled code is what runs
  and what `$code()` exports. Object cards (assign `g`) form the object flow; result cards pass the
  object on. Keys follow what a card reads (declared `reads`/`writes`); a card whose reads did not
  change is put on the new object (`.cw_put()`) instead of rerun. Runs as viewer jobs or in-process.
- **Cards view + kinds + methods** (`9ec38b7`): Analysis panel tab "cards (experimental)", library
  flyout, drag into gaps (since 2b, every gap takes every card; see below). Each card has a
  **kind** (Giotto verb family: filter, process, reduce, network, cluster, analyze, decide) that
  sets its viewer behaviour (filter pass column + "colour by"; cluster column coloured on run), and
  where the verb works several ways a **method** menu built from dispatch (`.cw_dispatch()`:
  offered when the generic has a method for that param class on the object's expression class,
  not the catch-all; on disk not an `ANY`-class method either). Fields come from the param class
  (`.class_fields()`). Process card holds steps (Normalize / Scale / Threshold), each with methods.
- **Variables** (`9d1a005`): value-based keys and code that names the variable; replaced in
  phase 3 by value nodes and wires (the `Set value` card, `$bind()` and the bind menus went).

Upstream that this relies on: Giotto#1364 (`processData(ANY, list)`, merged); GiottoDisk#181
(`zscoreScaleParam` / `defaultScaleParam` on disk, centred values read only as a bounded slice,
open). The system library was rebuilt from GiottoClass `gsource`, Giotto `gsource` (4.3.7),
GiottoDisk `dev`.

## Decisions

- **One spine per workflow.** Object cards snap into a single ordered spine; the order is the
  object flow. No `g` wires, no merging.
- **Tree of chains later, by parent selection per workflow** ("starts from: snapshot / workflow A
  after Clusters"), not by branching wires: each workflow stays one spine with its own auxiliary
  nodes, a shareable, modular unit. Its root key becomes the parent card's object key.
- **Wires are for auxiliary items only**: value nodes, decision tests, and outputs of spine cards,
  wired into parameter ports of spine cards. Replaces the `Set value` card and the
  "set above it" scoping of variables.
- **Wire rules**: a wire goes only to a port of a matching type; a decision node's inputs must come
  from cards above every card its output feeds (it can then run first); refused while dragging,
  with the reason.
- **Overrides keep the wire.** A port is *used* (lit wire: the card takes the source's value, waits
  for it, keys and code follow it) or *overridden* (faded wire: own value; the source does not
  count). Typing in a wired field overrides; "use wire" or clicking the port goes back; dragging
  the wire off removes it. An override that differs shows the source's value beside its own, and
  exported code keeps the literal with a comment (`dimensions_to_use = 1:10,  # pcs = 1:12
  overridden`). Decisions read as suggestions each card follows or overrides.
- **Three tray states, one model**: *expanded* (full-screen draw space over the dock), *compact*
  (one line per card), *symbolic* (a strip of kind glyphs). Order, status and wiring read the
  same in all three.
- **Own drawing layer, no graph library.** The spine is our snapped DOM list; only auxiliary nodes
  float. Needed: node drag, pan/zoom, SVG curves from node outputs to parameter rows, recomputed on
  layout. Measured for reference (min+gzip): Drawflow 9 KB, Rete core+area+connection 10 KB plus a
  renderer, litegraph 121 KB; viewer main bundle 587 KB. Rete wants to own every node, which does
  not fit a mixed layout.

## Phases

1. **Compact and symbolic tray states.**
   - Compact: per spine card one line — kind icon, label, method, status dot; wired inputs as
     small badges (`pcs`) in the source's colour, lit or faded by used/overridden; clicking opens
     the card's form inline.
   - Symbolic: vertical strip of kind glyphs on the spine line, coloured by status; wired inputs as
     dots beside a glyph; hover shows name, method, values.
   - Chosen by tray width or a toggle (saved with the config); the current full card list stays as
     the detailed state until phase 2 replaces it.
   - **Done** (`9d1a005`): store `cardsLayout` (`cards` / `compact` / `symbols`, saved with
     the config), a three-way switch in the Cards bar. Compact lines carry the variables a card
     takes as badges (all lit until phase 3 brings overrides) and open in place. Symbols put
     the Analysis panel in a 48 px strip (`ctx.setNarrow()` in `panels/drawer.ts`): back to
     lines, run all, stop, library, then glyphs whose border is the status, with a dot per
     variable taken and the details in the hover title. Clicking a glyph opens that card as a
     line. Dragging the tray's edge more than 80 px below its narrowest asks the panel for its
     narrow form (`handle.narrow()`); dragging a strip right by 80 px gives the lines back.
     The dragged width stays the wide form's. Kind glyphs also head the library groups and
     the full cards. Test: "the cards show as lines, or as glyphs…" in `test-cards.R`.
2. **Expanded draw space.** An expand arrow on the Analysis tray opens a space over the dock (as
   a module maximizes a view); the spine laid out in it; pan and zoom; the card library flyout
   drags into it. Node positions saved with the config / Lens save; R never sees them.
   - **Done (uncommitted)**: `panels/chain-space.ts`, a layer in `#dock`. The spine is one node,
     moved by its head; wheel pans, Ctrl/Cmd+wheel zooms at the pointer, a drag on the
     background or the middle button pans, fit and zoom buttons, Escape closes. Store
     `cardsSpace` (camera, spine position). While open, the tray shows the glyphs as its
     outline; a glyph brings its card into view. A drag over the space drops into the nearest
     gap within 80 px.
   - Since (2026-11-25): the **workflow editor**, a real module (`workflow` in `MODULES`,
     adr/0031) whose view is a dock view (`workflow` in `TYPES`, `module: true`: docked only
     while the module is on, not in the "+" menus; closing its tab leaves the module). The
     card library is the tray's controls, one per section (`lib_presets`, `lib_values`, one
     per kind, `lib_steps`), so the tray's rail, width, fold, dividers, leave button and
     per-module shown controls work as for any module; `viewer$set_module("workflow")` from
     R. The search is in the editor's bar. The Analysis tray keeps the glyph outline. The
     flyout library (outside the editor) keeps its own sections and rail (`cardsLibClosed`).
     Dockview marks every drag over a panel droppable in the capture phase, so the editor
     tells a gap's drop by where the pointer is, never `e.defaultPrevented`. User-facing
     name: "workflow" / "workflow editor"; the code keeps "cards" / "chain".
   - A module-only view opens in a dock group of its own (`showBuiltin()`), so the pane the
     module maximizes holds it alone; the groups' sizes are kept and given back when it goes
     (`closeView()`, after laying the dock out at its size then, since the Analysis tray
     widens again as it goes). For every module, the maximized pane's tab bar is hidden
     (`lens-module-view`, set from dockview's maximize events, which a restored layout fires
     too): registration's spatial pane shows no tab bar either.
2b. **Soft placement and the Inputs card** (2026-11-24, done, uncommitted). Strict refusal did
   not fit objects already partly worked, templates, or workflows continuing from another.
   - Every gap takes every card. During a drag, gaps where the card has what it reads light
     up; over the others, faded outlines name the cards it would need above it ("after
     Nearest network"), as does the drag image. A card placed without what it reads waits
     (blocked) and offers "add Nearest network above", or "move under Spatial network" when a
     card below makes it (`needs`, with `below`, per card in `state()`).
   - The Inputs card heads the spine: what the workflow reads from the object, and what its
     cards need that nothing makes and the object does not have (`$inputs()`, `inputs` in
     `state()`), worked out from the cards. A card under a blocked card does not list what
     that card would make. In phase 6 a continued workflow fills it from its parent's outputs.
   - PCA defaults to all features at or below 2,000 (`.pca_hvf_above`, the HVF card's
     `n_top_feats`), HVFs above: a card's `defaults(info)` sets values from the object
     (`info$n_feats` from `.cw_init()`). Steps mode still defaults to HVFs.
3. **Value nodes, wires, used/overridden.** Engine: a wire is an edge
   `(node output) -> (card, param)` with an `override` flag; a value node's type is taken from
   the first port it is wired to. Page: ports on parameter rows (and gathered on a collapsed
   card's header), wire drag with type checking, lit/faded wires, "hide overridden wires" toggle.
   R API: `add_node()`, `connect()`, `override()`. Removes `Set value`, `$bind()` and the bind
   menus; the variables strip becomes the list of value nodes.
   - **Done (uncommitted)**: engine `value_nodes` / `wire_list`; R API `add_node()`,
     `set_node()`, `rename_node()`, `remove_node()`, `connect()`, `disconnect()`,
     `override()`, `nodes()`, `wires()`. A node is untyped until its first wire (it takes the
     port's type and, without a value, the card's). Exported code assigns the nodes under
     `# Values` and puts `# <param>: its own value, over <node>` above a card that overrides.
     `set()` on a wired parameter overrides. Page: ports on parameter rows (the tray shows only
     wired ones; a closed card's header carries a dot), the strip lists nodes with
     "+ value", a used wire shows the node's value with "override", an overridden one the
     card's control with "use". In the space: value nodes left of the spine (move by the head,
     rename by double-click, value typed in), wires drawn on an SVG under the cards, dragged
     from a node's port (the ports that take its type light up), a wire's end dragged off to
     another port or off entirely, a click on an overridden port uses it again, "hide
     overridden" in the bar, "fit" frames the nodes too. The library's Value item drops into
     the space where it falls. Node positions and the hide flag are in `cardsSpace`. Kind
     `decide`, the `local` and `variables` card fields went with Set value. Not done: an
     override that differs showing the node's value inline in exported code (it is a comment
     line above the card instead), wires into a Process card's step fields.
4. **Decision nodes.** A node with inputs (wired from spine cards' outputs) and a computed output;
   bound cards wait until it has a value. First: elbow pick for PCs (click the PCA elbow chart,
   or an automatic method). Then resolution sweep, number of HVFs.
5. **Card outputs as wire sources**: e.g. a result card's marker list into enrichment's gene sets.
6. **Tree of chains**: per-workflow parent selection; several workflows in one viewer.

## Still open from earlier work

- Clicking a gene in a result table to colour cells by it; per-card progress; cancel-on-change for a
  running card; chain not yet in Lens saves or unsaved-work checks; Bluster clustering (input
  depends on method); UMAP has no param class; PC ranges in cards have no upper bound against the
  PCA's components.
