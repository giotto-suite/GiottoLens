# ── Annotations from a file of polygons (adr/0043) ────────────────────────────
#
# An annotation is a GeoJSON geometry, Polygon or MultiPolygon, named uniquely.
# Its shape as the page and the rules take it, `polys`: a list of parts, each a
# list of rings (the outer one, then its holes), each a list of [x, y] pairs.
# A file (GeoJSON, GeoPackage, Shapefile, KML, GML, WKT) is read with
# terra::vect() (GDAL), not GiottoClass's reader, which joins GeoJSON's holes
# and parts into one ring and recycles missing properties.

# Most features an import takes (option GiottoLens.annotation_max)
.annotation_max <- function() {
    n <- getOption("GiottoLens.annotation_max", 5000L)
    if (!is.numeric(n) || length(n) != 1L || is.na(n) || n < 1)
        stop("[GiottoLens] option GiottoLens.annotation_max must be a positive number",
            call. = FALSE)
    as.integer(n)
}

.need_terra <- function(site) {
    if (!requireNamespace("terra", quietly = TRUE))
        stop("[", site, "] annotation files need the terra package", call. = FALSE)
    invisible()
}

# The geometry types of a GeoJSON file's features, from the JSON itself: a
# FeatureCollection, a Feature, a GeometryCollection or a bare geometry
.geojson_types <- function(json) {
    type <- function(g) if (is.list(g) && is.character(g$type)) g$type[[1L]] else "none"
    switch(if (is.character(json$type)) json$type[[1L]] else "",
        FeatureCollection  = vapply(json$features, function(f) type(f$geometry), ""),
        Feature            = type(json$geometry),
        GeometryCollection = vapply(json$geometries, type, ""),
        type(json))
}

# File types the import window names. Any other file GDAL reads as polygons
# (FlatGeobuf, TopoJSON, ...) is read too.
.annotation_formats <- c(geojson = "GeoJSON", json = "GeoJSON", gpkg = "GeoPackage",
    shp = "Shapefile", kml = "KML", gml = "GML", wkt = "WKT, one shape a line")

# The file read: `sv` its polygons (CRS dropped, made valid), `dropped` the
# number of features that are not polygons, `n` the polygons, and `problem`
# (why it cannot be imported) instead of `sv` when it cannot be. GeoJSON's
# features are counted from the JSON and other files' from GDAL's layer
# (only its first), so a file above the cap is never read whole. WKT, which
# GDAL does not open as a file, is read a line at a time.
.read_annotation_file <- function(path, site) {
    .need_terra(site)
    if (!is.character(path) || length(path) != 1L || is.na(path) || !file.exists(path) ||
            dir.exists(path))
        stop("[", site, "] `path` must be a file of polygons", call. = FALSE)
    ext <- tolower(tools::file_ext(path))
    counted <- switch(ext,
        geojson = , json = .count_geojson(path),
        wkt = .count_wkt(path),
        .count_gdal(path))
    if (!is.null(counted$problem)) return(counted)
    out <- counted[c("n", "dropped")]
    if (!out$n)
        return(c(out, list(problem = "the file has no polygons")))
    if (out$n > .annotation_max())
        return(c(out, list(problem = sprintf(paste0("the file has %d polygons; an import takes ",
            "up to %d (option GiottoLens.annotation_max). Cell outlines are a segmentation, ",
            "not annotations."), out$n, .annotation_max()))))
    sv <- if (ext == "wkt") counted$sv else
        tryCatch(suppressWarnings(terra::vect(path)), error = function(e) e)
    if (inherits(sv, "error"))
        return(c(out, list(problem = paste("GDAL could not read the file:", conditionMessage(sv)))))
    if (terra::geomtype(sv) != "polygons" || nrow(sv) != out$n)
        return(c(out, list(problem = "the file's polygons could not be read")))
    terra::crs(sv) <- ""
    sv <- terra::makeValid(sv)
    terra::values(sv) <- .expand_json_columns(terra::values(sv))
    c(out, list(sv = sv))
}

# A GeoJSON file's polygons and other features, from the JSON itself
.count_geojson <- function(path) {
    json <- tryCatch(jsonlite::read_json(path, simplifyVector = FALSE),
        error = function(e) NULL)
    if (!is.list(json) || is.null(json$type))
        return(list(problem = "the file is not GeoJSON", n = 0L, dropped = 0L))
    poly <- .geojson_types(json) %in% c("Polygon", "MultiPolygon")
    list(n = sum(poly), dropped = sum(!poly))
}

# A WKT file: one geometry a line, blank lines skipped; `sv` its polygons
.count_wkt <- function(path) {
    lines <- trimws(readLines(path, warn = FALSE))
    lines <- lines[nzchar(lines)]
    poly <- grepl("^(MULTI)?POLYGON\\b", toupper(lines))
    out <- list(n = sum(poly), dropped = sum(!poly))
    if (!out$n || out$n > .annotation_max()) return(out)
    sv <- tryCatch(terra::vect(lines[poly]), error = function(e) NULL)
    if (is.null(sv)) return(c(out, list(problem = "the file is not WKT")))
    c(out, list(sv = sv))
}

# Any other file, through GDAL without reading its geometries: its first
# layer's features, all polygons or none
.count_gdal <- function(path) {
    px <- tryCatch(suppressWarnings(terra::vect(path, proxy = TRUE)), error = function(e) e)
    if (inherits(px, "error"))
        return(list(problem = paste0("the file is not one GDAL reads as shapes (",
            paste(unique(.annotation_formats), collapse = ", "), ")"), n = 0L, dropped = 0L))
    n <- as.integer(nrow(px))
    if (terra::geomtype(px) == "polygons") list(n = n, dropped = 0L)
    else list(n = 0L, dropped = n)
}

# Properties GDAL gives as JSON text (QuPath's `classification`) become a
# column per scalar field, `classification.name`; the JSON column goes
.expand_json_columns <- function(df) {
    if (!ncol(df)) return(df)
    for (col in names(df)) {
        v <- df[[col]]
        if (!is.character(v)) next
        some <- v[!is.na(v)]
        if (!length(some) || !all(startsWith(trimws(some), "{"))) next
        parsed <- lapply(v, function(s) if (is.na(s)) list() else
            tryCatch(jsonlite::fromJSON(s, simplifyVector = FALSE), error = function(e) list()))
        fields <- unique(unlist(lapply(parsed, names)))
        for (f in fields) {
            vals <- vapply(parsed, function(p) {
                x <- p[[f]]
                if (length(x) == 1L && !is.list(x)) as.character(x) else NA_character_
            }, "")
            if (!all(is.na(vals))) df[[paste0(col, ".", f)]] <- vals
        }
        df[[col]] <- NULL
    }
    df
}

# The properties for the import window: name, type, values (up to 3
# distinct, non-empty) and how many features have one
.annotation_props <- function(df) {
    lapply(names(df), function(col) {
        v <- df[[col]]
        s <- as.character(v)
        s <- s[!is.na(s) & nzchar(s)]
        list(name = col, type = class(v)[[1L]], values = as.list(utils::head(unique(s), 3L)),
            filled = length(s))
    })
}

# The column names are taken from: of `name`, QuPath's classification and the
# other text columns, in that order, the one with the most values; NULL for
# none
.guess_name_col <- function(df) {
    cand <- unique(c(intersect(c("name", "classification.name"), names(df)),
        names(df)[vapply(df, is.character, NA)]))
    filled <- vapply(cand, function(col) sum(!is.na(df[[col]]) & nzchar(as.character(df[[col]]))), 0L)
    if (!length(cand) || max(filled) == 0L) return(NULL)
    cand[[which.max(filled)]]
}

# Names for the imported features: the column's values, blank ones
# annotation_<n> (n above any in `taken` or among them), repeated ones
# <name>_2, <name>_3, ... Names in `taken` are kept: they are what overwrite
# replaces.
.import_names <- function(df, col, taken = character(), n = nrow(df)) {
    nms <- if (is.null(col)) rep("", n) else as.character(df[[col]])
    nms[is.na(nms)] <- ""
    nms <- trimws(nms)
    used <- c(taken, nms)
    m <- regmatches(used, regexpr("^annotation_[0-9]+$", used))
    k <- max(c(0L, as.integer(sub("^annotation_", "", m))))
    blank <- !nzchar(nms)
    nms[blank] <- paste0("annotation_", k + seq_len(sum(blank)))
    seen <- character()
    for (i in seq_len(n)) {
        base <- nms[[i]]
        if (base %in% seen) {
            j <- 2L
            while (paste0(base, "_", j) %in% c(seen, nms)) j <- j + 1L
            nms[[i]] <- paste0(base, "_", j)
        }
        seen <- c(seen, nms[[i]])
    }
    nms
}

# Each feature's shape: parts, each its rings (outer first), each a list of
# [x, y] pairs
.sv_polys <- function(sv) {
    lapply(terra::geom(sv, list = TRUE), function(parts)
        lapply(parts, function(rings)
            lapply(rings, function(r) lapply(seq_along(r$x), function(i) c(r$x[[i]], r$y[[i]])))))
}

# `polys` with each point mapped by the 3 x 3 affine `m`
.map_polys <- function(polys, m) {
    if (is.null(m) || identical(unname(m), diag(3))) return(polys)
    lapply(polys, function(parts) lapply(parts, function(rings) lapply(rings, function(r)
        lapply(r, function(p) c(m[1L, 1L] * p[[1L]] + m[1L, 2L] * p[[2L]] + m[1L, 3L],
                                m[2L, 1L] * p[[1L]] + m[2L, 2L] * p[[2L]] + m[2L, 3L])))))
}

# Features that span more than 90% of the file's extent in x and y, which
# Giotto's background removal drops (`.identify_background_range_polygons()`);
# 1-based. One feature alone always does.
.background_features <- function(sv) {
    e <- as.vector(terra::ext(sv))
    w <- (e[[2L]] - e[[1L]]) * 0.9
    h <- (e[[4L]] - e[[3L]]) * 0.9
    which(vapply(seq_len(nrow(sv)), function(i) {
        b <- as.vector(terra::ext(sv[i]))
        (b[[2L]] - b[[1L]]) > w && (b[[4L]] - b[[3L]]) > h
    }, NA))
}

# ── Coordinate spaces ──

# The spaces a file's coordinates can be in, as 3 x 3 affines to data
# coordinates: "data", "flip_y" (y negated, for microns with y down against
# an object whose y is negated, as Giotto's Xenium reader makes it), and each
# image's full-resolution pixels (row 0 at the top). `images`: manifest entries
# (name, extent, affine, place) with `files` their paths by name. An image
# placed by fit has no place in data coordinates, except the one registered in
# the page (`registration`), whose transform maps its pixels to data.
.annotation_spaces <- function(images = list(), files = character(), registration = NULL) {
    out <- list(
        data   = list(label = "Data coordinates", m = diag(3)),
        flip_y = list(label = "Data coordinates, y flipped", m = diag(c(1, -1, 1))))
    reg_img <- if (!is.null(registration$transform)) registration$image
    for (e in images) {
        nm <- e$name
        m <- if (identical(nm, reg_img)) registration$transform
             else if (!identical(e$place, "fit") && !is.null(e$extent))
                 .pixels_to_data(e, files[[nm]])
        if (!is.null(m)) out[[nm]] <- list(label = paste0("Pixels of image ", nm), m = m)
    }
    out
}

# Full-resolution pixel (column, row) to data: through the image's extent
# (row 0 at ymax), then its affine. NULL if the TIFF cannot be read.
.pixels_to_data <- function(entry, file) {
    info <- if (!is.null(file) && file.exists(file)) tryCatch(.tiff_info(file), error = function(e) NULL)
    if (is.null(info) || !info$width || !info$height) return(NULL)
    e <- entry$extent
    p <- rbind(c((e$xmax - e$xmin) / info$width, 0, e$xmin),
               c(0, -(e$ymax - e$ymin) / info$height, e$ymax),
               c(0, 0, 1))
    a <- entry$affine
    if (length(a) == 6L) rbind(matrix(as.numeric(a), 2L, byrow = TRUE), c(0, 0, 1)) %*% p else p
}

# Where the data is: the squares of a grid over the cells that hold a cell,
# grown by one square so the gaps between cells count. A square is about two
# cells across (from the cells' density), at most 1,024 to a side. NULL
# without cells.
.data_footprint <- function(cells) {
    if (is.null(cells) || !length(cells$x)) return(NULL)
    x <- cells$x; y <- cells$y
    ok <- is.finite(x) & is.finite(y)
    x <- x[ok]; y <- y[ok]
    if (!length(x)) return(NULL)
    w <- diff(range(x)); h <- diff(range(y))
    size <- max(2 * sqrt(max(w * h, 1e-12) / length(x)), max(w, h) / 1024, 1e-9)
    nx <- floor(w / size) + 1L; ny <- floor(h / size) + 1L
    occ <- matrix(FALSE, nx + 2L, ny + 2L)          # a square of margin each side
    occ[cbind(floor((x - min(x)) / size) + 2L, floor((y - min(y)) / size) + 2L)] <- TRUE
    grown <- occ
    for (dx in -1:1) for (dy in -1:1) {
        src <- occ[pmin(pmax(seq_len(nrow(occ)) + dx, 1L), nrow(occ)),
                   pmin(pmax(seq_len(ncol(occ)) + dy, 1L), ncol(occ))]
        grown <- grown | src
    }
    list(x0 = min(x) - size, y0 = min(y) - size, size = size, occ = grown)
}

# Whether points lie on the footprint
.on_footprint <- function(fp, x, y) {
    i <- floor((x - fp$x0) / fp$size) + 1L
    j <- floor((y - fp$y0) / fp$size) + 1L
    ok <- i >= 1L & i <= nrow(fp$occ) & j >= 1L & j <= ncol(fp$occ)
    out <- logical(length(x))
    out[ok] <- fp$occ[cbind(i[ok], j[ok])]
    out
}

# How much of the shapes' area lies on the data (.data_footprint()), 0 to 1,
# the measure of a coordinate space. `polys`: features of parts of rings, in
# data coordinates; a part is its outer ring less its holes. Each feature is
# sampled on a 24 x 24 grid over its box and weighed by its area. NA without
# a footprint.
.space_share <- function(polys, fp, k = 24L) {
    if (is.null(fp)) return(NA_real_)
    area <- on <- 0
    for (parts in polys) {
        pts <- do.call(rbind, lapply(parts, function(rings) .as_ring(rings[[1L]])))
        if (is.null(pts) || !nrow(pts)) next
        bx <- range(pts[, 1L]); by <- range(pts[, 2L])
        g <- expand.grid(x = bx[1L] + (seq_len(k) - 0.5) * diff(bx) / k,
                         y = by[1L] + (seq_len(k) - 0.5) * diff(by) / k)
        inside <- logical(nrow(g))
        for (rings in parts) {
            part <- .pip(.as_ring(rings[[1L]]), g$x, g$y)
            for (hole in rings[-1L]) part <- part & !.pip(.as_ring(hole), g$x, g$y)
            inside <- inside | part
        }
        if (!any(inside)) next
        a <- diff(bx) * diff(by) * mean(inside)
        area <- area + a
        on <- on + a * mean(.on_footprint(fp, g$x[inside], g$y[inside]))
    }
    if (area > 0) on / area else 0
}

# The space chosen first: the one with the most of the shapes on the data,
# the first of equals (data before flip_y before images); "data" when none
# has any
.suggest_space <- function(shares) {
    f <- unlist(shares)
    if (!length(f) || all(is.na(f)) || max(f, na.rm = TRUE) <= 0) return("data")
    names(f)[which.max(f)]
}

# The warning when none of the shapes lies on the data in the space chosen
.off_data_note <- function(share) {
    if (is.null(share) || is.na(share) || share > 0) return(NULL)
    "Annotations do not overlap any cells; check the coordinate space."
}

# ── Selecting the cells inside ──

# The rule for the cells inside an annotation's `polys`: a part is its outer
# ring, less its holes; parts are a union. One ring is one polygon rule, as a
# lasso makes. Rules that exist, no new kind (adr/0043).
.annotation_rule <- function(polys) {
    ring <- function(r) do.call(rbind, lapply(r, function(p) as.numeric(unlist(p))))
    part_rule <- function(rings) {
        outer <- lens_polygon(ring(rings[[1L]]))
        if (length(rings) == 1L) return(outer)
        lens_intersect(outer, lens_polygon(lapply(rings[-1L], ring), negate = TRUE))
    }
    parts <- lapply(polys, part_rule)
    if (length(parts) == 1L) parts[[1L]] else do.call(lens_union, parts)
}

# A stroke's rule added to a view's (`prev`): selection/selection.ts
# strokeRule() and asPart(). Subtracting from no rule leaves none.
.stroke_rule <- function(prev, part, op, source) {
    if (op == "subtract") part$negate <- !isTRUE(part$negate)
    if (op == "replace") return(part)
    if (is.null(prev)) return(if (op == "add") part)
    kind <- if (op == "add") "union" else "intersect"
    parts <- if (identical(prev$kind, kind) && !isTRUE(prev$negate)) c(prev$params$parts, list(part))
             else list(prev, part)
    list(source = source, kind = kind, params = list(parts = parts))
}

# An annotation's GeoJSON (as R holds it) to `polys`
.geojson_polys <- function(geojson) {
    g <- jsonlite::fromJSON(geojson, simplifyVector = FALSE)
    if (identical(g$type, "Feature")) g <- g$geometry
    switch(g$type %||% "",
        Polygon = list(g$coordinates),
        MultiPolygon = g$coordinates,
        stop("[GiottoLens] an annotation must be a Polygon or MultiPolygon", call. = FALSE))
}

# `polys` as the GeoJSON Feature R holds for an annotation: a Polygon for one
# part, else a MultiPolygon
.polys_geojson <- function(polys) {
    geom <- if (length(polys) == 1L) list(type = "Polygon", coordinates = polys[[1L]])
            else list(type = "MultiPolygon", coordinates = polys)
    as.character(jsonlite::toJSON(list(type = "Feature", geometry = geom, properties = NULL),
        auto_unbox = TRUE, digits = NA, null = "null"))
}

# ── Inspect and import ──

# What the import window shows for `path` with the choices given: the
# features' count, properties, the name column (guessed when NULL), the
# coordinate spaces with how much of the shapes' area lies on the data in
# each (`fit`, 0 to 1: where `cells`, list(x, y) in data coordinates, are;
# NA without) and the one with the most, the features background removal
# would drop, the names and which are taken, `features` (name, polys in data
# coordinates, background) for the preview over `extent`, and `warning` when
# none lies on the data in `coords`. `coords` NULL: the space with the most.
# A file that cannot be imported has `problem` and nothing else to show.
.annotation_inspect <- function(path, spaces, extent = NULL, taken = character(),
                                coords = NULL, name_col = NULL, cells = NULL,
                                site = "LensViewer") {
    r <- .read_annotation_file(path, site)
    out <- list(path = path, n = r$n, dropped = r$dropped, max = .annotation_max(),
        extent = extent)
    if (!is.null(r$problem)) return(c(out, list(problem = r$problem)))
    sv <- r$sv
    df <- terra::values(sv)
    raw <- .sv_polys(sv)
    fp <- .data_footprint(cells)
    fits <- lapply(spaces, function(s) .space_share(.map_polys(raw, s$m), fp))
    suggested <- .suggest_space(fits)
    coords <- coords %||% suggested
    if (!coords %in% names(spaces))
        stop("[", site, "] `coords` must be one of: ", paste(names(spaces), collapse = ", "),
            call. = FALSE)
    # NULL: guessed; "": none, every name annotation_<n>
    if (is.null(name_col)) name_col <- .guess_name_col(df)
    else if (identical(name_col, "")) name_col <- NULL
    else if (!name_col %in% names(df))
        stop("[", site, "] the file has no property '", name_col, "'; it has: ",
            if (ncol(df)) paste(names(df), collapse = ", ") else "none", call. = FALSE)
    nms <- .import_names(df, name_col, taken, n = nrow(sv))
    bg <- .background_features(sv)
    polys <- .map_polys(raw, spaces[[coords]]$m)
    c(out, list(
        properties = .annotation_props(df),
        name_col   = name_col,
        spaces     = lapply(names(spaces), function(k) list(id = k, label = spaces[[k]]$label,
                         fit = fits[[k]])),
        suggested  = suggested,
        coords     = coords,
        warning    = .off_data_note(fits[[coords]]),
        background = as.list(bg),
        taken      = as.list(intersect(nms, taken)),
        features   = lapply(seq_along(polys), function(i) list(name = nms[[i]], polys = polys[[i]],
                         background = i %in% bg))))
}

# The annotations an import adds: list(names, polys), after the checks: a
# readable file, names not taken unless `overwrite`. Background features are
# left out with `remove_background`; `warning` as .annotation_inspect() gives
# it, given the `cells`.
.annotation_import <- function(path, spaces, taken = character(), name_col = NULL,
                               coords = "data", remove_background = FALSE, overwrite = FALSE,
                               cells = NULL, site = "LensViewer$import_annotations") {
    if (!is.character(coords) || length(coords) != 1L || is.na(coords))
        stop("[", site, "] `coords` must be one string", call. = FALSE)
    if (!is.null(name_col) && (!is.character(name_col) || length(name_col) != 1L || is.na(name_col)))
        stop("[", site, "] `name_col` must be one property name or NULL", call. = FALSE)
    info <- .annotation_inspect(path, spaces, NULL, taken, coords = coords, name_col = name_col,
        cells = cells, site = site)
    if (!is.null(info$problem)) stop("[", site, "] ", info$problem, call. = FALSE)
    feats <- info$features
    if (isTRUE(remove_background)) feats <- Filter(function(f) !isTRUE(f$background), feats)
    if (!length(feats)) stop("[", site, "] background removal leaves no polygons", call. = FALSE)
    nms <- vapply(feats, `[[`, "", "name")
    clash <- intersect(nms, taken)
    if (length(clash) && !isTRUE(overwrite))
        stop("[", site, "] annotation names taken: ", paste(clash, collapse = ", "),
            "; overwrite = TRUE replaces them", call. = FALSE)
    list(names = nms, polys = lapply(feats, `[[`, "polys"), replaced = clash, warning = info$warning)
}

# ── Annotations written to a file ────────────────────────────────────────────
#
# The reverse of an import: the annotations, mapped from data coordinates into
# one of the import's spaces by the inverse of its matrix, so a file exported
# in an image's pixels and imported in them lands where it was.

# Formats an export writes, by extension: GDAL's driver name; GeoJSON and WKT
# are written here, GeoJSON exactly and WKT a shape a line (no names)
.export_formats <- c(geojson = "GeoJSON", gpkg = "GPKG", shp = "ESRI Shapefile",
    kml = "KML", gml = "GML", wkt = "WKT")

# `polys` as WKT: POLYGON for one part, else MULTIPOLYGON
.polys_wkt <- function(polys) {
    ring <- function(r) paste0("(", paste(vapply(r, function(p)
        paste(format(p[[1L]], digits = 15L), format(p[[2L]], digits = 15L)), ""),
        collapse = ", "), ")")
    part <- function(rings) paste0("(", paste(vapply(rings, ring, ""), collapse = ", "), ")")
    if (length(polys) == 1L) paste("POLYGON", part(polys[[1L]]))
    else paste0("MULTIPOLYGON (", paste(vapply(polys, part, ""), collapse = ", "), ")")
}

# The file an export writes: `path` with the format's extension added when it
# has none of the formats'
.export_path <- function(path, format) {
    if (tolower(tools::file_ext(path)) %in% names(.export_formats)) path
    else paste0(path, ".", format)
}

# Write annotations `geojson` (GeoJSON strings named by the annotations'
# names) to `path`, its format from its extension, in space `m` (the import's
# matrix for that space: file to data). Refuses an existing file unless
# `overwrite`. Returns the path, invisibly.
.annotation_export <- function(geojson, path, m = diag(3), overwrite = FALSE,
                               site = "LensViewer$export_annotations") {
    if (!is.character(path) || length(path) != 1L || is.na(path) || !nzchar(path))
        stop("[", site, "] `path` must be one file path", call. = FALSE)
    ext <- tolower(tools::file_ext(path))
    if (!ext %in% names(.export_formats))
        stop("[", site, "] `path` must end in .", paste(names(.export_formats), collapse = ", ."),
            call. = FALSE)
    if (!length(geojson)) stop("[", site, "] no annotations to export", call. = FALSE)
    if (!dir.exists(dirname(path)))
        stop("[", site, "] no folder ", dirname(path), call. = FALSE)
    if (file.exists(path) && !isTRUE(overwrite))
        stop("[", site, "] ", path, " exists; overwrite = TRUE replaces it", call. = FALSE)
    inv <- solve(m)
    polys <- .map_polys(lapply(unname(geojson), .geojson_polys), inv)   # one per annotation
    nms <- names(geojson)
    switch(ext,
        geojson = {
            feats <- lapply(seq_along(polys), function(i) {
                p <- polys[[i]]
                geom <- if (length(p) == 1L) list(type = "Polygon", coordinates = p[[1L]])
                        else list(type = "MultiPolygon", coordinates = p)
                list(type = "Feature", geometry = geom, properties = list(name = nms[[i]]))
            })
            writeLines(jsonlite::toJSON(list(type = "FeatureCollection", features = feats),
                auto_unbox = TRUE, digits = NA), path)
        },
        wkt = writeLines(vapply(polys, .polys_wkt, ""), path),
        {
            .need_terra(site)
            sv <- terra::vect(vapply(polys, .polys_wkt, ""))
            terra::values(sv) <- data.frame(name = nms)
            suppressWarnings(terra::writeVector(sv, path, filetype = .export_formats[[ext]],
                overwrite = TRUE))
        })
    invisible(path)
}
