# 0043. A file of shapes (GeoJSON and others) is imported as Lens annotations, which hold polygons with holes and parts

- **Status:** Proposed
- **Date:** 2026-12-16
- **Supersedes:** —
- **Superseded by:** —

## Context

Users annotate tissue in other tools (QuPath, Xenium Explorer, GIS software) and export the
regions as GeoJSON. They want them in the viewer, where shapes drawn in Lens already are:
selecting the cells inside, zooming to them, and saving them with the rest of the Lens work.

What existed:

- **Annotations are Lens work, not object data.** Shapes drawn in the page, or pushed with
  `push_polygons()`, are held by R (`viewer$annotations`, GeoJSON strings keyed by unique
  names). They are saved in the bundle's `state.json` (adr/0026). Nothing writes them into the
  giotto object.
- **An annotation holds one ring.** The page stores `coords` as a single ring. Its vertex
  editor, zoom-to and "select the cells inside" (a lasso stroke of that ring) all assume it.
  `.prep_overlay_polys()` keeps only the outer ring of each shape's first part, so
  `push_polygons()` silently drops holes and every other part.
- **R's polygon rule unions its rings.** A hole passed as a second ring would be selected,
  not left out (`.eval_rule()`, R/rules.R).
- **Annotation files come in several coordinate spaces.** QuPath exports the full-resolution
  pixels of the image annotated, with y down. Xenium Explorer and 10x files use microns with
  y down. Giotto's Xenium reader negates y: on the 400 µm Xenium field the cells span
  y = -3350 to -2950 where 10x's files have 2950 to 3350. GeoJSON from Giotto or Lens is
  already in data coordinates. The viewer places each image by its extent (row 0 at `ymax`)
  and its `@affine` (a flip, rotation or registration). An image registered in the page
  has `registration_matrix()`, from its pixels to data.
- **Giotto's GeoJSON defaults suit segmentations.** `createGiottoPolygon()` removes any
  shape spanning more than 90% of the extent (`remove_background_polygon = TRUE`), which in
  an annotation file is the largest region. It also takes the first text property as the ID.
- **GiottoClass's own GeoJSON reader loses geometry and misnames features.** Tried on
  fixtures (GiottoClass 0.8.9), `.json_read_poly_custom()`, which `createGiottoPolygon()`
  tries before `terra::vect()`:
  - it joins a polygon's holes, and a MultiPolygon's parts, into one ring;
  - a property missing from a feature takes another feature's value (recycled);
  - points and lines become zero-area polygons;
  - a bare geometry returns `NULL` without an error.

  `terra::vect()` (GDAL) reads all of these correctly. It gives QuPath's nested
  `classification` as JSON text, and drops points and lines from a mixed file with a
  warning.
- **Annotation files are small:** tens to a few thousand regions. A GeoJSON of 100k cell
  outlines is a segmentation, which belongs on the cell path (adr/0037, adr/0040).

## Decision

**An imported file of shapes becomes annotations, the same as drawn shapes.** `LensViewer$
import_annotations()` and the page's import window:

1. read the file in R with `terra::vect()`, not GiottoClass's reader. GeoJSON is the common
   case; any format GDAL reads as polygons is taken the same way (GeoPackage, Shapefile,
   KML and GML are tested), and WKT, which GDAL does not open as a file, is read one shape a
   line. The polygons are counted before the file is read whole (from the JSON, or GDAL's
   layer), so a segmentation is refused cheaply. QuPath's `classification` is parsed into
   `classification.name`. Features that are not polygons are counted and left out, and the
   window says how many;
2. map its coordinates to data space;
3. add one annotation per feature.

The window opens from the Annotations panel's "Import annotations…" with no file; the file
is chosen in R's file dialog from within it, and another can be chosen there.

Imported and drawn annotations go in one list. They are renamed, deleted, selected from,
zoomed to, saved and restored the same way. The giotto object is not changed.

**An annotation holds a polygon with holes, or several.** Its geometry is GeoJSON
`MultiPolygon` coordinates: parts, each an outer ring and its holes. A drawn shape is one part
with one ring. `state.json` and `viewer$annotations` already carry GeoJSON Features, so
`Polygon` features saved before are read as one part. `push_polygons()` keeps holes and parts.
The vertex editor edits single-ring annotations only.

**Selecting the cells inside uses the rules that exist.** The rule is a union over the parts
of the outer ring intersected with each hole negated. It is written with `lens_union()`,
`lens_intersect()` and `lens_polygon(negate = TRUE)`; a one-ring annotation is a single
polygon rule, as now. No rule kind changes.

**Coordinates:** `coords` is one of:

- `"data"`: as they are;
- `"flip_y"`: data with y negated, for microns with y down against an object whose y is
  negated;
- the name of an image: its full-resolution pixels, mapped through the image's extent and
  `@affine`, or through the page's registration while that image is registered.

`inspect_annotations()` scores each space by how much of the shapes' area lies on the data,
and the window starts on the space with the most. The data is where the cells are: the
squares of a grid over the centroids that hold a cell, about two cells across, grown by one
square so the gaps between cells count. Each shape is sampled on a 24 x 24 grid over its box
(holes left out) and weighed by its area. An earlier score, the share of the file's bounding
box inside the data's bounding box, was misleading: with a tissue outline in the file, a
corner of the box overlapped the data in a space where no shape touched a cell (4% on the
data). The best space is not marked as a suggestion: the preview shows whether it is right.
At 0% the window and `import_annotations()` warn ("Annotations do not overlap any cells;
check the coordinate space.") but do not refuse: an outline drawn over a fold or tear can
lie off the cells. Under 1% but not none reads "<1%".

On the Xenium breast section, the DAPI image (53,994 x 27,420 px) has extent 0 to 11,473.73
by -5,826.75 to 0: 0.2125 µm per pixel, as `experiment.xenium` says. Pixel (24000, 15000)
maps to (5100, -3187.5), 10x's microns with y negated.

**Lens's defaults, passed explicitly:**

- background removal is off;
- the name column is chosen by the user (guess: `name`, then `classification`'s name, then
  the first text property);
- invalid shapes are repaired;
- an import whose names are taken needs `overwrite = TRUE`, which replaces those
  annotations; the page asks for a tick first;
- an import of more than `GiottoLens.annotation_max` features (default 5,000) is refused.

**Annotations are exported the same way, reversed.** `LensViewer$export_annotations()` and
the export window (from the Annotations panel's footer, beside import) write all
annotations or the selected one to GeoJSON (written by Lens, exactly), WKT, or a format
terra writes (GeoPackage, Shapefile, KML, GML), each feature named in `name`. The
coordinates are written in one of the import's spaces through the inverse of its matrix, so
a file exported in an image's pixels, edited in QuPath and imported in the same space lands
where it was. The page has R's save dialog pick the file (only R touches files). A file
there already is replaced only after a tick, unless the dialog asked itself (the macOS,
Windows and Linux dialogs do; RStudio's may not).

## Consequences

- **Giotto does not see imported regions, as it does not see drawn ones.**
  `viewer$annotations` hands them to R as GeoJSON. Writing annotations into the object as a
  polygon layer, and labelling cells by region, are follow-ups and would serve drawn and
  imported shapes alike.
- **Every reader of annotations must handle holes and parts:** the page's render, list,
  zoom-to and selection, and R's `.annotations_from_rows()`. Code that assumed `coords` is
  one ring changes.
- **Overwriting by name supports iterating on one file:** importing it again replaces the
  shapes it added before.
- **The coordinate spaces are a closed list.** A file in another space (a cropped image, a
  downsampled level) needs its transform applied in R first, then `push_polygons()`.
- **Polygon layers in the object other than the cell layer are still not drawn.**

## Alternatives considered

- **Import into the object as a polygon layer, in a new snapshot:** proposed first. It was
  dropped for consistency with drawn annotations, which stay Lens work, and to avoid a
  snapshot per import.
- **Split holes and parts into separate one-ring annotations:** a hole would become a shape
  whose cells are selected, and one region would become many names.
- **Make the polygon rule even-odd over its rings:** it changes what existing saved rules
  select, on both sides. The combinators already express holes.
- **Keep Giotto's defaults:** silently loses the largest region, and names regions after
  whichever text property comes first.
- **Read the GeoJSON in the browser:** the R API is the agent API (AGENTS.md), and R already
  has GDAL's reader through terra. The page only previews what R read.
- **GeoJSON only:** GDAL already reads the other vector formats through the same call, so
  limiting it saves nothing. A table of vertices (CSV: an ID, `x`, `y`, as Giotto's
  `createGiottoPolygonsFromDfr()` takes) and label masks (`createGiottoPolygonsFromMask()`)
  need their own reading and preview and are left for later.
- **Read with `createGiottoPolygon()`, as Giotto users do:** loses holes and parts, and
  misnames features (Context). Fixing GiottoClass's reader is for GiottoClass.

## References

GiottoClass 0.8.9: `createGiottoPolygon()` (`character` method), `.json_try_read_poly()`,
`.evaluate_gpoly_spatvector()`, `.remove_background_polygon()`. GiottoLens:
`.prep_overlay_polys()` (R/viewer.R), `.annotations_from_rows()` (R/protocol.R),
`.image_entries()` and `.image_affine()` (R/images.R), `registration_matrix()`,
`panels/annotations.ts`, `ui/annot-edit.ts`, `lassoSpatial()` (selection/selection.ts).
adr/0026, adr/0037.
