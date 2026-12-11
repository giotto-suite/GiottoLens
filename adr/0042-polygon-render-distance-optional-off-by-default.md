# 0042. The polygon render distance is optional, off by default

- **Status:** Proposed
- **Date:** 2026-12-11
- **Supersedes:** 0040, for the render distance's default
- **Superseded by:** —

## Context

adr/0040 holds the polygons of a dataset larger than `polygons_max_cells` back until the
scale bar shows `polygon_render_distance` (default 500 µm), and also until at most
`polygons_max_cells` cells are in view. Two limits on the same thing: users asked for the
distance to be something they turn on, with the cells in view as the limit otherwise.

On 5,027,208 cells (Chrome, 64 GB Mac, `viewer$benchmark(cold = TRUE)`, two runs each) the
camera tour showed no difference between the two:

| Distance | Most polygons drawn | Peak heap | Fetched | fps |
|---|---|---|---|---|
| off | 720–743k | 3.8–4.2 GB | 880–950 MB | 56–57 |
| 500 µm | 690–729k | 3.8–4.2 GB | 970–980 MB | 57–58 |

The tour passes quickly through the zooms where they differ. Resting just inside the fitted
view, with a little under 5M cells in view, the distance off loads polygons for nearly all of
them: adr/0040 measured 4.57M cells as polygons at 5.6 GB peak heap and 1.3 GB fetched, at
60 fps once loaded.

## Decision

`polygon_render_distance` 0, the new default, is off: polygons draw wherever at most
`polygons_max_cells` cells are in view. A length turns it on, as before (`drawsPolygons()`).
The Preferences dialog shows it as one setting in its Performance section: a tick box and a
slider over the scale bar's values (20 µm to 5 mm); unticked, the slider is greyed out and the
preference is 0. 0 meaning off follows `polygons_max_cells` and `dot_density`.

## Consequences

- `polygons_max_cells` (default 5M) is the only bound by default: on a dataset of millions of
  cells, polygons for up to that many can load at once. Smaller machines may want it lower
  (adr/0040's 1M: 2.6 GB, 83 MB) or the distance on.
- A value saved before stays on: a preferences file with 500 keeps the old behaviour.
- R's `.polygons_drawn()` (`describe()`) is unchanged: it never read the distance.

## Alternatives considered

- **A separate on/off preference beside the distance:** tried; two rows for one setting, and
  two things to set from R.
- **Keep 500 µm as the default:** bounds what loads in large datasets, but holds polygons back
  where the cells in view are well within the limit.

## References

`render/marks.ts` (`drawsPolygons()`), `ui/preferences.ts` (kind `steps`, `optional`),
`core/prefs.ts`, `main.js`; R `.lens_pref_spec()`, `lens_preferences()` docs.
