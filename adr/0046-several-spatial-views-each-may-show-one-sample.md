# 0046. Several spatial views share the cells; each has its own camera, rule and sample

- **Status:** Proposed
- **Date:** 2026-12-18
- **Supersedes:** —
- **Superseded by:** —

## Context

adr/0023 made the spatial view a dock panel with its own deck.gl Deck, and listed what
several views would still need: a selection source per view, tiles for every view's
viewport, and drawing state per view. A first build of that (2026-11-17, never merged) could
not be rebased: 21 of its 29 files had moved under it. It was ported instead.

A viewer shows one gobject at a time, and a giottoMulti counts as one (adr/0045): one cell
table in `sample::id`, its samples placed in one frame. With two sections side by side the
natural comparison is one sample per view, at its own zoom.

Some state was one per page because there was one view: the camera saved in the config, the
`spatial` rule, the stroke in progress, the keyboard handler, the button's release, the
hover targets, and the outline level and zoom speed the renderer keeps between frames.

## Decision

`spatial` is a repeatable panel kind: `spatial`, `spatial-2`, and so on.

- **Adding a view.** A pane's `+` opens another beside the pane (an empty pane takes it in
  place); `viewer$add_view(sample =)` opens one beside the main view. A new view starts from
  the camera of the view last pressed in, unless it is given another sample.
- **Each view's own state.** A camera and sample, saved as `views[id]` (config 8; the single
  `view` migrates to `views.spatial`). A selection source: `spatial` for the first view,
  `spatial:<id>` for others; a stroke replaces only its own view's rule.
- **A sample per view.** The manifest gives each sample of a giottoMulti its range of the
  cell table, its placed extent, and its index on every tile and image. A view showing one
  sample draws that range and those tiles and images only, and fits to that extent. The
  frame is the same in every view, so rules need no translation.
- **Tiles** are planned over the union of the open views' viewports from one cache, each
  view over its sample's tiles. Transcripts are sampled at the finest tier any view needs.
- **Drawing.** A stroke in progress belongs to the view it is drawn in (`state.drawView`),
  the ruler and transcript lasso to the view they were measured in (`state.measureView`).
- **Input.** The keyboard, the button's release and the mode are handled once per page
  (`initInput()`); every view's toolbar follows the mode.
- **Two views with a role:**
  - The *main* view is `spatial` if open, else the first one opened. R's commands act on it
    unless they name a view (`view =`), and an image is registered in it.
  - The *active* view is the one last pressed in. The keyboard and the zoom keys act there,
    an annotation is zoomed to there, and a new view starts from it.
- **Closing.** A view closed while others are open forgets its camera. The last view closed
  keeps its camera, stays closed after a reload (`closedPanels`) and lets go of the tiles.

## Consequences

- Each open view holds its own WebGL context and GPU buffers (adr/0023): polygon tiles shown
  in two views are uploaded twice. Not measured at scale yet.
- A zoomed-out view beside a zoomed-in one draws transcripts at the finer sampling.
- The selected cells' highlight is drawn whole in every view; in a sample's view the other
  samples' are off to the side, out of view unless zoomed far out.
- The overview map shows the whole frame in every view, not the view's sample.
- `state()` has `view` (the main one) and `views` (all of them). PROTOCOL 18.

## Alternatives considered

- **Rebasing the 2026-11 build:** too many conflicts; the design carried over, the code
  did not.
- **A sample as its own object (one view per child giotto):** two namespaces, two cell
  tables, and rules that do not cross; the multi's joint results would not be in either.
- **Strokes and measurements drawn in every view:** a lasso or ruler would appear in views
  nobody is drawing in.
- **R's commands acting on the active view:** which view that is depends on where the user
  last clicked, so an agent's call would not mean the same thing twice.

## References

`inst/viewer-src/spatial/current.ts`, `spatial/view.ts` (`setViewSample()`,
`restoreViews()`), `render/samples.ts`, `data/schedule.js` (`updateTiles()`), `ui/input.js`
(`attachInput()`, `initInput()`, `forgetView()`), `panels/dock.ts` (`openSpatialView()`),
`core/store.ts` (`views`, `migrateConfig`), `R/multi.R` (sample ranges), `R/viewer.R`
(`add_view()`, `view =`); adr/0023, adr/0045.
