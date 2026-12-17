# Files of shapes imported as annotations (adr/0043): reading, names, coordinate
# spaces, the rule for the cells inside. The page: test-e2e-annotations.R.

geojson_file <- function(features) {
    f <- tempfile(fileext = ".geojson")
    writeLines(jsonlite::toJSON(list(type = "FeatureCollection", features = features),
        auto_unbox = TRUE, null = "null", digits = NA), f)
    f
}
feature <- function(type, coordinates, properties = setNames(list(), character())) {
    list(type = "Feature", geometry = list(type = type, coordinates = coordinates),
        properties = properties)
}
sq <- function(x0, y0, x1, y1) list(c(x0, y0), c(x1, y0), c(x1, y1), c(x0, y1), c(x0, y0))
no_spaces <- function() .annotation_spaces()

test_that("holes and parts are kept, where GiottoClass's reader joins them", {
    skip_if_not_installed("terra")
    f <- geojson_file(list(
        feature("Polygon", list(sq(0, 0, 10, 10), sq(2, 2, 5, 5)), list(name = "holed")),
        feature("MultiPolygon", list(list(sq(20, 0, 22, 2)), list(list(c(30, 0), c(32, 0), c(32, 2), c(30, 0)))),
            list(name = "two"))))
    i <- .annotation_inspect(f, no_spaces())
    expect_null(i$problem)
    expect_identical(i$n, 2L)
    expect_identical(lengths(i$features[[1]]$polys), 2L)        # one part, outer and hole
    expect_identical(lengths(i$features[[2]]$polys), c(1L, 1L)) # two parts
    expect_identical(vapply(i$features, `[[`, "", "name"), c("holed", "two"))
})

test_that("a missing property stays missing, not another feature's value", {
    skip_if_not_installed("terra")
    f <- geojson_file(list(
        feature("Polygon", list(sq(0, 0, 1, 1)), list(name = "a")),
        feature("Polygon", list(sq(2, 2, 3, 3)), list(other = "x"))))
    i <- .annotation_inspect(f, no_spaces(), name_col = "name")
    expect_identical(vapply(i$features, `[[`, "", "name"), c("a", "annotation_1"))
})

test_that("QuPath's classification is a column, and the guess takes the fullest", {
    skip_if_not_installed("terra")
    f <- geojson_file(list(
        feature("Polygon", list(sq(0, 0, 1, 1)), list(objectType = "annotation", name = "core",
            classification = list(name = "Tumor", color = c(200, 0, 0)))),
        feature("Polygon", list(sq(2, 2, 3, 3)), list(objectType = "annotation",
            classification = list(name = "Tumor", color = c(200, 0, 0))))))
    i <- .annotation_inspect(f, no_spaces())
    props <- vapply(i$properties, `[[`, "", "name")
    expect_true("classification.name" %in% props)
    expect_false("classification" %in% props)
    # name has 1 value, classification.name 2: repeated names get _2
    expect_identical(i$name_col, "classification.name")
    expect_identical(vapply(i$features, `[[`, "", "name"), c("Tumor", "Tumor_2"))
    # "" is none
    i <- .annotation_inspect(f, no_spaces(), name_col = "")
    expect_identical(vapply(i$features, `[[`, "", "name"), c("annotation_1", "annotation_2"))
    expect_error(.annotation_inspect(f, no_spaces(), name_col = "nope"), "has no property 'nope'")
})

test_that("points and lines are left out and counted; a file of none is refused", {
    skip_if_not_installed("terra")
    f <- geojson_file(list(
        feature("Polygon", list(sq(0, 0, 1, 1))),
        feature("Point", c(5, 5)),
        feature("LineString", list(c(0, 0), c(5, 5)))))
    i <- .annotation_inspect(f, no_spaces())
    expect_identical(c(i$n, i$dropped), c(1L, 2L))
    expect_length(i$features, 1L)
    pts <- geojson_file(list(feature("Point", c(5, 5))))
    expect_match(.annotation_inspect(pts, no_spaces())$problem, "no polygons")
    expect_error(.annotation_import(pts, no_spaces()), "no polygons")
    bad <- tempfile(fileext = ".geojson"); writeLines("not json", bad)
    expect_match(.annotation_inspect(bad, no_spaces())$problem, "not GeoJSON")
})

test_that("a bare geometry is read", {
    skip_if_not_installed("terra")
    f <- tempfile(fileext = ".geojson")
    writeLines('{"type":"Polygon","coordinates":[[[0,0],[10,0],[10,10],[0,10],[0,0]]]}', f)
    i <- .annotation_inspect(f, no_spaces())
    expect_identical(i$n, 1L)
    expect_identical(i$features[[1]]$name, "annotation_1")
})

test_that("more polygons than the option allows are refused", {
    skip_if_not_installed("terra")
    withr::local_options(GiottoLens.annotation_max = 2L)
    f <- geojson_file(lapply(0:2, function(k) feature("Polygon", list(sq(k, 0, k + 0.5, 1)))))
    expect_match(.annotation_inspect(f, no_spaces())$problem, "3 polygons; an import takes up to 2")
})

test_that("GeoPackage, Shapefile, KML and GML read as GeoJSON does, holes and parts kept", {
    skip_if_not_installed("terra")
    gj <- geojson_file(list(
        feature("Polygon", list(sq(0, 0, 10, 10), sq(2, 2, 5, 5)), list(name = "holed")),
        feature("MultiPolygon", list(list(sq(20, 0, 22, 2)), list(sq(30, 0, 32, 2))),
            list(name = "two"))))
    sv <- terra::vect(gj)
    for (ext in c("gpkg", "shp", "kml", "gml")) {
        f <- tempfile(fileext = paste0(".", ext))
        suppressWarnings(terra::writeVector(sv, f))
        i <- suppressWarnings(.annotation_inspect(f, no_spaces()))
        expect_null(i$problem, label = ext)
        expect_identical(i$n, 2L, label = ext)
        expect_identical(lengths(i$features[[1]]$polys), 2L, label = ext)
        expect_identical(lengths(i$features[[2]]$polys), c(1L, 1L), label = ext)
        # KML names its column `Name`; the guess finds it
        expect_identical(vapply(i$features, `[[`, "", "name"), c("holed", "two"), label = ext)
    }
    # A layer of points is no polygons; above the cap, refused before a full read
    pts <- tempfile(fileext = ".gpkg")
    terra::writeVector(terra::vect(cbind(1:3, 1:3)), pts)
    expect_match(.annotation_inspect(pts, no_spaces())$problem, "no polygons")
    withr::local_options(GiottoLens.annotation_max = 1L)
    big <- tempfile(fileext = ".gpkg"); terra::writeVector(sv, big)
    expect_match(.annotation_inspect(big, no_spaces())$problem, "2 polygons; an import takes up to 1")
})

test_that("WKT is read a shape a line, other lines counted; other files are refused", {
    skip_if_not_installed("terra")
    f <- tempfile(fileext = ".wkt")
    writeLines(c("POLYGON ((0 0, 10 0, 10 10, 0 10, 0 0), (2 2, 5 2, 5 5, 2 5, 2 2))", "",
        "MULTIPOLYGON (((20 0, 22 0, 22 2, 20 0)), ((30 0, 32 0, 32 2, 30 0)))",
        "POINT (1 1)"), f)
    i <- .annotation_inspect(f, no_spaces())
    expect_null(i$problem)
    expect_identical(c(i$n, i$dropped), c(2L, 1L))
    expect_identical(lengths(i$features[[1]]$polys), 2L)
    expect_identical(lengths(i$features[[2]]$polys), c(1L, 1L))
    expect_identical(vapply(i$features, `[[`, "", "name"), c("annotation_1", "annotation_2"))
    bad <- tempfile(fileext = ".txt"); writeLines("not shapes", bad)
    expect_match(.annotation_inspect(bad, no_spaces())$problem, "not one GDAL reads")
    expect_error(.annotation_inspect(tempdir(), no_spaces()), "must be a file of polygons")
})

test_that("background removal is off unless asked, and flags a lone region", {
    skip_if_not_installed("terra")
    f <- geojson_file(list(
        feature("Polygon", list(sq(0, 0, 100, 100)), list(name = "tissue")),
        feature("Polygon", list(sq(10, 10, 20, 20)), list(name = "tumor"))))
    i <- .annotation_inspect(f, no_spaces())
    expect_identical(unlist(i$background), 1L)
    expect_identical(.annotation_import(f, no_spaces())$names, c("tissue", "tumor"))
    expect_identical(.annotation_import(f, no_spaces(), remove_background = TRUE)$names, "tumor")
    one <- geojson_file(list(feature("Polygon", list(sq(0, 0, 1, 1)))))
    expect_error(.annotation_import(one, no_spaces(), remove_background = TRUE), "leaves no polygons")
})

test_that("taken names stop an import unless it overwrites them", {
    skip_if_not_installed("terra")
    f <- geojson_file(list(feature("Polygon", list(sq(0, 0, 1, 1)), list(name = "tumor")),
                           feature("Polygon", list(sq(2, 2, 3, 3)), list(name = "stroma"))))
    expect_error(.annotation_import(f, no_spaces(), taken = c("tumor", "x")),
        "annotation names taken: tumor; overwrite = TRUE replaces them")
    imp <- .annotation_import(f, no_spaces(), taken = "tumor", overwrite = TRUE)
    expect_identical(imp$names, c("tumor", "stroma"))
    expect_identical(imp$replaced, "tumor")
    expect_identical(.annotation_inspect(f, no_spaces(), taken = "tumor")$taken, list("tumor"))
})

test_that("blank names continue annotation_<n> above those in use", {
    df <- data.frame(name = c("a", NA, "", "a", "a_2"))
    expect_identical(.import_names(df, "name", taken = "annotation_4"),
        c("a", "annotation_5", "annotation_6", "a_3", "a_2"))
})

test_that("coordinates map from flipped y and from an image's pixels", {
    skip_if_not_installed("terra")
    f <- geojson_file(list(feature("Polygon", list(sq(10, 10, 20, 20)))))
    sp <- no_spaces()
    expect_identical(names(sp), c("data", "flip_y"))
    i <- .annotation_inspect(f, sp, cells = list(x = rep(seq(1, 99, by = 2), 50),
        y = -rep(seq(1, 99, by = 2), each = 50)))
    expect_identical(i$suggested, "flip_y")   # positive y on an object whose y is negative
    expect_identical(i$coords, "flip_y")
    ring <- do.call(rbind, i$features[[1]]$polys[[1]][[1]])
    expect_equal(range(ring[, 2]), c(-20, -10))
    expect_identical(.annotation_inspect(f, sp, coords = "data")$coords, "data")
    expect_error(.annotation_inspect(f, sp, coords = "nope"), "`coords` must be one of: data, flip_y")
})

test_that("spaces are scored by how much of the shapes lies where the cells are", {
    skip_if_not_installed("terra")
    # Cells filling x 0..100, y -100..0 (y negative), one every 2
    g <- expand.grid(x = seq(1, 99, by = 2), y = -seq(1, 99, by = 2))
    cells <- list(x = g$x, y = g$y)
    fp <- .data_footprint(cells)
    expect_true(all(.on_footprint(fp, c(50, 1, 99), c(-50, -1, -99))))
    expect_false(any(.on_footprint(fp, c(150, 50, -50), c(-50, 50, -50))))
    # A square half on the data (x 50..150), with a hole; one far off
    f <- geojson_file(list(
        feature("Polygon", list(sq(50, 10, 150, 90), sq(60, 20, 80, 30))),
        feature("Polygon", list(sq(5000, 5000, 5010, 5010)))))
    sp <- no_spaces()
    i <- .annotation_inspect(f, sp, cells = cells)
    fits <- vapply(i$spaces, function(s) s$fit, 0)
    expect_identical(fits[[1]], 0)
    # flip_y: about half the square (x 50 to 100, and the one square the
    # footprint grows by), less the hole; the far one is off it
    expect_gt(fits[[2]], 3800 / 7900)
    expect_lt(fits[[2]], 0.6)
    expect_identical(i$suggested, "flip_y")
    expect_null(i$warning)
    expect_identical(.annotation_inspect(f, sp, cells = cells, coords = "data")$warning,
        "Annotations do not overlap any cells; check the coordinate space.")
    expect_null(.annotation_import(f, sp, cells = cells, coords = "flip_y")$warning)
    expect_match(.annotation_import(f, sp, cells = cells, coords = "data")$warning,
        "do not overlap any cells")
    # The holes are not on the data: a ring whose hole holds the cells
    ring <- geojson_file(list(feature("Polygon", list(sq(-100, 100, 200, -200), sq(-15, 15, 115, -115)))))
    expect_identical(.annotation_inspect(ring, sp, cells = cells, coords = "data")$spaces[[1]]$fit, 0)
    # No cells: no score, nothing to warn about, data first
    i <- .annotation_inspect(f, sp)
    expect_true(is.na(i$spaces[[1]]$fit))
    expect_identical(i$suggested, "data")
    expect_null(i$warning)
})

test_that("an image's full-resolution pixels map through its extent and affine", {
    skip_if_not_installed("terra")
    tif <- tempfile(fileext = ".tif")
    terra::writeRaster(terra::rast(nrows = 10, ncols = 20, vals = 1, extent = terra::ext(0, 20, 0, 10)),
        tif, datatype = "INT1U")
    entry <- list(name = "img", extent = list(xmin = 0, xmax = 4.25, ymin = -2.125, ymax = 0))
    m <- .pixels_to_data(entry, tif)
    p <- m %*% c(10, 5, 1)    # the centre pixel corner
    expect_equal(p[1:2], c(2.125, -1.0625))
    # an affine (here a shift) applies after the extent
    entry$affine <- c(1, 0, 100, 0, 1, 50)
    expect_equal((.pixels_to_data(entry, tif) %*% c(10, 5, 1))[1:2], c(102.125, 48.9375))
    # an image fitted into the data (added, not registered) has no place yet
    sp <- .annotation_spaces(list(entry, list(name = "fit", place = "fit", extent = entry$extent)),
        c(img = tif, fit = tif))
    expect_identical(names(sp), c("data", "flip_y", "img"))
    # the one being registered maps by the registration's transform
    reg <- list(image = "fit", transform = diag(c(2, 2, 1)))
    expect_identical(.annotation_spaces(list(list(name = "fit", place = "fit")), c(fit = tif), reg)$fit$m,
        diag(c(2, 2, 1)))
})

test_that("the rule for the cells inside leaves holes out and joins parts", {
    # The page's test grid (test/ui/annot-geom.test.ts): 100 cells at 0.5 ... 9.5
    xy <- expand.grid(x = 0:9 + 0.5, y = 0:9 + 0.5)
    ctx <- list(x = xy$x, y = xy$y)
    ring <- function(x0, y0, x1, y1) lapply(sq(x0, y0, x1, y1), as.numeric)
    n <- function(polys) sum(.eval_rule(.annotation_rule(polys), ctx))
    expect_identical(n(list(list(ring(0, 0, 10, 10)))), 100L)
    expect_identical(n(list(list(ring(0, 0, 10, 10), ring(2, 2, 5, 5)))), 91L)
    expect_identical(n(list(list(ring(0, 0, 10, 10), ring(2, 2, 5, 5), ring(6, 6, 8, 8)))), 87L)
    expect_identical(n(list(list(ring(0, 0, 2, 2)), list(ring(7, 7, 9, 9)))), 8L)
    expect_identical(.annotation_rule(list(list(ring(0, 0, 2, 2))))$kind, "polygon")
})

test_that("a stroke adds to and subtracts from a view's rule as the page does", {
    a <- lens_polygon(rbind(c(0, 0), c(1, 0), c(1, 1)))
    b <- lens_polygon(rbind(c(2, 2), c(3, 2), c(3, 3)))
    expect_identical(.stroke_rule(a, b, "replace", "spatial"), b)
    expect_identical(.stroke_rule(NULL, b, "subtract", "spatial"), NULL)
    u <- .stroke_rule(a, b, "add", "spatial")
    expect_identical(u$kind, "union")
    expect_length(.stroke_rule(u, a, "add", "spatial")$params$parts, 3L)   # extended, not nested
    s <- .stroke_rule(a, b, "subtract", "spatial")
    expect_identical(s$kind, "intersect")
    expect_true(s$params$parts[[2]]$negate)
})

test_that("GeoJSON R holds round-trips through polys, Polygon for one part", {
    one <- list(list(sq(0, 0, 1, 1), sq(0.2, 0.2, 0.4, 0.4)))
    g <- .polys_geojson(one)
    expect_identical(jsonlite::fromJSON(g)$geometry$type, "Polygon")
    back <- .geojson_polys(g)
    expect_length(back, 1L)
    expect_length(back[[1]], 2L)
    two <- list(list(sq(0, 0, 1, 1)), list(sq(2, 2, 3, 3)))
    expect_identical(jsonlite::fromJSON(.polys_geojson(two))$geometry$type, "MultiPolygon")
    expect_length(.geojson_polys(.polys_geojson(two)), 2L)
})

test_that("push_polygons keeps holes and every part", {
    skip_if_not_installed("terra")
    p <- .prep_overlay_polys(c("POLYGON((0 0,10 0,10 10,0 10,0 0),(2 2,5 2,5 5,2 5,2 2))",
        "MULTIPOLYGON(((0 0,1 0,1 1,0 0)),((5 5,6 5,6 6,5 5)))"), c("holed", "two"))
    expect_identical(lengths(p[[1]]$polys), 2L)
    expect_identical(lengths(p[[2]]$polys), c(1L, 1L))
})

# ── Export ───────────────────────────────────────────────────────────────────

# polys as numbers, to compare those from JSON (lists) with those read
num <- function(polys) rapply(polys, as.numeric, how = "replace") |>
    lapply(function(part) lapply(part, function(r) lapply(r, unlist)))
annots <- function() {
    holed <- list(sq(0, 0, 10, 10), sq(2, 2, 5, 5))
    two <- list(list(sq(20, 0, 22, 2)), list(sq(30, 0, 32, 2)))
    c(holed = .polys_geojson(list(holed)), two = .polys_geojson(two))
}

test_that("an export imports back the same in every format, holes and parts kept", {
    skip_if_not_installed("terra")
    a <- annots()
    for (ext in names(.export_formats)) {
        f <- tempfile(fileext = paste0(".", ext))
        expect_identical(.annotation_export(a, f), f)
        i <- suppressWarnings(.annotation_inspect(f, no_spaces(), coords = "data"))
        expect_null(i$problem, label = ext)
        expect_identical(lapply(i$features, function(x) lengths(x$polys)),
            list(2L, c(1L, 1L)), label = ext)
        # WKT carries no names
        want <- if (ext == "wkt") c("annotation_1", "annotation_2") else c("holed", "two")
        expect_identical(vapply(i$features, `[[`, "", "name"), want, label = ext)
    }
    # GeoJSON is written exactly
    f <- tempfile(fileext = ".geojson")
    .annotation_export(a, f)
    i <- .annotation_inspect(f, no_spaces(), coords = "data")
    expect_equal(num(i$features[[1]]$polys), num(.geojson_polys(a[["holed"]])))
})

test_that("an export in an image's pixels maps back to the data on import", {
    skip_if_not_installed("terra")
    a <- annots()
    m <- rbind(c(0.25, 0, 100), c(0, -0.25, 50), c(0, 0, 1))   # pixels to data, y down
    sp <- list(data = list(label = "Data", m = diag(3)), img = list(label = "Pixels", m = m))
    f <- tempfile(fileext = ".geojson")
    .annotation_export(a, f, m = m)
    px <- .annotation_inspect(f, sp, coords = "data")$features[[1]]$polys[[1]][[1]][[1]]
    expect_equal(px, c((0 - 100) / 0.25, (0 - 50) / -0.25))   # in pixels in the file
    back <- .annotation_inspect(f, sp, coords = "img")$features
    expect_equal(num(back[[1]]$polys), num(.geojson_polys(a[["holed"]])))
    expect_equal(num(back[[2]]$polys), num(.geojson_polys(a[["two"]])))
})

test_that("an export refuses an existing file unless it overwrites, and other extensions", {
    a <- annots()
    f <- tempfile(fileext = ".geojson")
    .annotation_export(a, f)
    expect_error(.annotation_export(a, f), "exists; overwrite = TRUE replaces it")
    expect_silent(.annotation_export(a["two"], f, overwrite = TRUE))
    expect_length(jsonlite::read_json(f)$features, 1L)
    expect_error(.annotation_export(a, tempfile(fileext = ".csv")), "must end in")
    expect_error(.annotation_export(list(), tempfile(fileext = ".wkt")), "no annotations")
    expect_identical(.export_path("/x/a", "gpkg"), "/x/a.gpkg")
    expect_identical(.export_path("/x/a.shp", "gpkg"), "/x/a.shp")
    expect_identical(.polys_wkt(list(list(sq(0, 0, 1, 1)))),
        "POLYGON ((0 0, 1 0, 1 1, 0 1, 0 0))")
})

test_that("the save dialog is offered a name, and only some dialogs confirm a replace", {
    got <- NULL
    withr::local_options(GiottoLens.dialog = function(kind, caption, path) {
        got <<- kind; file.path(tempdir(), "a.geojson") })
    expect_identical(.browse("save", "Save", name = "annotations.geojson"),
        normalizePath(file.path(tempdir(), "a.geojson"), mustWork = FALSE))
    expect_identical(got, "save")
    expect_false(.save_confirms("option"))
    expect_false(.save_confirms("rstudio"))
    expect_true(.save_confirms("osascript"))
})
