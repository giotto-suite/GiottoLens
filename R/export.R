#' Export a GiottoLens manifest.json
#'
#' Generates the manifest JSON that tells the viewer where to find tile data,
#' and, when polygons are given, `cells.parquet` next to it: one row per cell
#' with its centroid, in the viewer's cell order. Called internally by
#' [launch_lens()]. Tile URLs are relative to the viewer page
#' (`data/<layer>/...`) and are answered by the viewer's server, which mounts
#' each layer's store directory under that name.
#'
#' @param gpoints   giottoPoints backed by a GiottoDisk tile store (optional)
#' @param gpolygons giottoPolygon backed by a GiottoDisk tile store (optional)
#' @param output    Path to write manifest.json
#' @return `output`, invisibly.
#' @export
export_manifest <- function(gpoints = NULL, gpolygons = NULL, output) {
    .export_session(gpoints, gpolygons, output, transfer = "auto")
    invisible(output)
}

# Writes manifest.json (and the cell table, `cells_file`, beside it). A viewer
# names the table per load: a page reloading onto another object must not get
# the previous one's from its cache. Cells come from the polygon tiles,
# or without polygons from `locations` (from .spat_locations()) (adr/0010).
# `mark`: a user mark (.check_mark()). `images`: manifest entries from
# .image_entries(). `catalog`: whether R has a catalog to pull from
# (R/catalog.R). Returns the cell IDs in the viewer's cell order
# (`cell_ids`, NULL without cells) and the cell layer's `source`, `mark` and
# `marks` (whether the mark is drawn by default).
.export_session <- function(gpoints, gpolygons, output, transfer = "auto",
                            images = list(), locations = NULL, mark = NULL,
                            load = 1L, cells_file = "cells.parquet", catalog = FALSE,
                            samples = NULL) {
    layers <- list()
    extent <- NULL
    cells  <- NULL
    dir.create(dirname(output), recursive = TRUE, showWarnings = FALSE)

    if (!is.null(samples)) {
        # A giottoMulti: every sample's layers, placed (R/multi.R)
        mx <- .export_multi_layers(samples, mark = mark)
        layers <- mx$layers
        cells <- list(table = mx$table)
    } else if (!is.null(gpolygons)) {
        cells <- .build_cells(gpolygons@spatVector)
        layers$cells <- .layer_manifest(gpolygons@spatVector, "polygons", cells$tiles)
        layers$cells$geometry <- TRUE
        # Drawn where the cells' polygons are not (adr/0037)
        layers$cells$mark  <- .cell_mark(cells$table$x, cells$table$y, mark = mark)
    } else if (!is.null(locations)) {
        cells <- .build_cells_xy(locations$xy)
        m <- .cell_mark(locations$xy$x, locations$xy$y, locations$grid, mark)
        layers$cells <- list(
            type = "cells", geometry = FALSE, mark = m,
            extent = .xy_extent(locations$xy, m$size / 2),
            tiles = .chunk_manifest(cells$tiles)
        )
    }
    if (!is.null(cells)) {
        if (!is.null(samples)) extent <- mx$extent
        layers$cells$cells <- list(url = paste0("session/", cells_file), n = nrow(cells$table))
        .write_cells(cells$table, file.path(dirname(output), cells_file))
        if (is.null(samples)) extent <- .merge_extent(extent, layers$cells$extent)
    }
    if (!is.null(gpoints)) {
        layers$transcripts <- .layer_manifest(gpoints@spatVector, "transcripts")
        layers$transcripts$genes <- as.list(sort(gpoints@unique_ID_cache))
        extent <- .merge_extent(extent, layers$transcripts$extent)
    }
    if (!length(layers))
        stop("[export_manifest] provide gpoints and/or gpolygons", call. = FALSE)

    manifest <- list(version = "0.5.0", load = load, extent = extent,
        transfer = transfer, layers = layers)
    if (length(images)) manifest$images <- images
    if (catalog) manifest$catalog <- TRUE
    jsonlite::write_json(manifest, output, auto_unbox = TRUE, digits = NA)
    list(
        cell_ids = cells$table$cell_ID,
        source   = if (!is.null(samples)) {
            if (isTRUE(layers$cells$geometry)) "polygons" else "locations"
        } else if (!is.null(gpolygons)) "polygons" else if (!is.null(locations)) "locations",
        mark     = layers$cells$mark
    )
}

# The manifest of a viewer showing no object. `load` as in .export_session();
# `project`: the directory of the project whose snapshots the page lists.
.export_empty <- function(output, load, project = NULL) {
    m <- list(version = "0.5.0", load = load, empty = TRUE,
        layers = structure(list(), names = character()))
    m$project <- project
    jsonlite::write_json(m, output, auto_unbox = TRUE)
    invisible(output)
}

# Directories the server mounts under data/<layer>/ (layer name → store path)
.layer_mounts <- function(gpoints = NULL, gpolygons = NULL, samples = NULL) {
    if (!is.null(samples)) return(.multi_mounts(samples))
    mounts <- list()
    if (!is.null(gpolygons)) mounts$polygons    <- gpolygons@spatVector@path
    if (!is.null(gpoints))   mounts$transcripts <- gpoints@spatVector@path
    mounts
}


# ── internals ─────────────────────────────────────────────────────────────────

# `cell_tiles`: per-tile offsets and centroid bounds from .build_cells().
# `mount`: the directory name its tile URLs use (the layer's, but for a
# giottoMulti's samples)
.layer_manifest <- function(store, layer, cell_tiles = NULL, mount = layer) {
    st <- .store_tiles(store)

    tiles <- lapply(seq_len(nrow(st)), function(i) {
        file <- st$file[i]
        t <- list(
            index = st$index[i],
            xmin  = st$xmin[i], xmax = st$xmax[i],
            ymin  = st$ymin[i], ymax = st$ymax[i],
            n     = st$n[i],
            url   = paste0("data/", mount, "/", file),    # Range reads
            file  = paste0("files/", mount, "/", file),   # whole file
            # Lets the viewer skip a size probe before its Range reads
            bytes = file.size(file.path(store@path, file))
        )
        if (is.na(t$n)) t$n <- NULL
        if (!is.null(cell_tiles)) {
            ct <- cell_tiles[i, ]
            # Rows of this tile are cells offset .. offset + n - 1
            t$offset <- ct$offset
            t$n      <- ct$n
            t$cbounds <- c(ct$cxmin, ct$cxmax, ct$cymin, ct$cymax)
        }
        t
    })

    disk_ext <- store@params$disk_extent  # xmin, xmax, ymin, ymax
    out <- list(
        type   = if (layer == "polygons") "cells" else "points",
        uid    = store@uid,
        extent = list(
            xmin = disk_ext[[1]], xmax = disk_ext[[2]],
            ymin = disk_ext[[3]], ymax = disk_ext[[4]]
        ),
        tiles  = tiles
    )
    if (layer == "polygons") out$id_col <- "poly_ID"
    out
}

# The tiles of a points or polygons store as the viewer reads them: index,
# bounds, row count and parquet file (relative to the store directory). Plan
# tiles without records have no file and are left out. A tile written as
# several parquet files gives one row per file, with the tile's bounds and its
# share of the tile's rows by file size; its first file keeps the tile's index,
# the others take indices after the store's last tile. An untiled parquetGeomStore is one
# tile: its one file, over its extent.
.store_tiles <- function(store) {
    if (methods::.hasSlot(store, "tiles")) {
        b    <- store@tiles@bounds    # [xmin, xmax, ymin, ymax] per row
        meta <- store@tiles@metadata  # columns: tile, n_records
        keep <- is.na(meta$n_records) | meta$n_records > 0
        b    <- b[keep, , drop = FALSE]
        meta <- meta[keep, , drop = FALSE]
        files <- lapply(meta$tile, function(i) .tile_files(store, i))
        k <- lengths(files)
        row <- rep(seq_along(k), k)
        first <- !duplicated(row)
        index <- meta$tile[row]
        index[!first] <- max(c(store@tiles@metadata$tile, 0L)) + seq_len(sum(!first))
        file <- unlist(files, use.names = FALSE)
        # A split tile's count is shared among its files by size, not read from
        # them: on a store of 60k files the opening was 75 s, and the page uses
        # point counts only to size its transcript budget
        n <- meta$n_records[row]
        split <- k[row] > 1L
        if (any(split)) {
            size <- file.size(file.path(store@path, file[split]))
            n[split] <- round(n[split] * size / stats::ave(size, row[split], FUN = sum))
        }
        return(data.frame(index = as.integer(index), xmin = b[row, 1], xmax = b[row, 2],
            ymin = b[row, 3], ymax = b[row, 4], n = n, file = file, row.names = NULL))
    }
    file <- list.files(store@path, pattern = "\\.parquet$", recursive = TRUE)
    if (length(file) != 1L)
        stop("[launch_lens] expected one parquet file in the untiled store at '",
            store@path, "', found ", length(file), call. = FALSE)
    e <- store@params$disk_extent
    data.frame(index = 1L, xmin = e[[1L]], xmax = e[[2L]], ymin = e[[3L]], ymax = e[[4L]],
        n = arrow::open_dataset(file.path(store@path, file))$num_rows, file = file)
}

# The parquet files of a tile, relative to the store directory, sorted
.tile_files <- function(store, tile_idx) {
    tile_dir <- file.path(
        paste0("source_id=", store@uid),
        sprintf("tile_index=%03d", tile_idx)
    )
    # GiottoDisk writes one tile_index level per tile; stores written before
    # GiottoDisk#75 nest a second tile_index=000 level until they are rewritten
    for (dir in c(tile_dir, file.path(tile_dir, "tile_index=000"))) {
        f <- sort(list.files(file.path(store@path, dir), pattern = "\\.parquet$"))
        if (length(f)) return(file.path(dir, f))
    }
    stop("[.tile_files] no tile parquet found under '",
        file.path(store@path, tile_dir), "'", call. = FALSE)
}

# ── Cells ────────────────────────────────────────────────────────────────────
#
# The viewer numbers cells 0..N-1 in the order of the cell table: the polygon
# tiles concatenated in manifest order, or spatial locations sorted into grid
# chunks (adr/0010). Each tile or chunk is then a contiguous range of cell
# indices, so the browser maps a tile row to its cell by addition, prunes
# rule evaluation by chunk bounds, keeps per-cell data in typed arrays, and
# never needs string IDs. R keeps the IDs and translates (adr/0002).

.build_cells <- function(store) {
    st <- .store_tiles(store)
    tile_idx <- st$index
    parts <- lapply(st$file, function(file) {
        f    <- file.path(store@path, file)
        cols <- names(arrow::open_dataset(f)$schema)
        tbl  <- arrow::read_parquet(f,
            col_select = intersect(c("poly_ID", "x_index", "y_index"), cols))
        if (!"poly_ID" %in% names(tbl)) tbl$poly_ID <- NA_character_
        tbl
    })
    n      <- vapply(parts, nrow, integer(1L))
    offset <- c(0L, cumsum(n)[-length(n)])
    rng    <- function(f) vapply(parts, function(p)
        if (nrow(p)) f(p) else NA_real_, numeric(1L))
    table <- data.frame(
        cell_ID = as.character(unlist(lapply(parts, `[[`, "poly_ID"), use.names = FALSE)),
        x = unlist(lapply(parts, `[[`, "x_index"), use.names = FALSE),
        y = unlist(lapply(parts, `[[`, "y_index"), use.names = FALSE)
    )
    dup <- anyDuplicated(stats::na.omit(table$cell_ID))
    if (dup)
        warning("[export_manifest] cell ID '", table$cell_ID[dup],
            "' appears in more than one polygon tile row", call. = FALSE)
    list(
        table = table,
        tiles = data.frame(
            index = tile_idx, offset = offset, n = n,
            cxmin = rng(function(p) min(p$x_index)), cxmax = rng(function(p) max(p$x_index)),
            cymin = rng(function(p) min(p$y_index)), cymax = rng(function(p) max(p$y_index))
        )
    )
}

# Cells from spatial locations (`xy`: cell_ID, x, y), sorted into a square
# grid of chunks of about `per_chunk` cells, numbered row by row; empty
# chunks are dropped and cells keep their input order within a chunk.
.build_cells_xy <- function(xy, per_chunk = 16384L) {
    n <- nrow(xy)
    k <- max(1L, as.integer(ceiling(sqrt(n / per_chunk))))
    bin <- function(v) {
        r <- range(v)
        if (r[2L] == r[1L]) return(integer(n))
        pmin(k - 1L, as.integer(floor((v - r[1L]) / (r[2L] - r[1L]) * k)))
    }
    chunk <- bin(xy$y) * k + bin(xy$x)
    o     <- order(chunk, method = "radix")  # stable
    chunk <- chunk[o]
    table <- data.frame(cell_ID = as.character(xy$cell_ID[o]), x = xy$x[o], y = xy$y[o])
    dup <- anyDuplicated(table$cell_ID)
    if (dup)
        warning("[export_manifest] cell ID '", table$cell_ID[dup],
            "' appears more than once in the spatial locations", call. = FALSE)
    ids <- unique(chunk)
    n_per <- tabulate(match(chunk, ids), length(ids))
    xs <- split(table$x, chunk)
    ys <- split(table$y, chunk)
    list(
        table = table,
        tiles = data.frame(
            index = seq_along(ids) - 1L, offset = c(0L, cumsum(n_per)[-length(n_per)]),
            n = n_per,
            cxmin = vapply(xs, min, 0), cxmax = vapply(xs, max, 0),
            cymin = vapply(ys, min, 0), cymax = vapply(ys, max, 0),
            row.names = NULL
        )
    )
}

# Manifest entries for chunks that have no tile file: cell ranges and bounds
.chunk_manifest <- function(tiles) {
    lapply(seq_len(nrow(tiles)), function(i) {
        t <- tiles[i, ]
        list(index = t$index, offset = t$offset, n = t$n,
            xmin = t$cxmin, xmax = t$cxmax, ymin = t$cymin, ymax = t$cymax,
            cbounds = c(t$cxmin, t$cxmax, t$cymin, t$cymax))
    })
}

.xy_extent <- function(xy, pad = 0) {
    list(xmin = min(xy$x) - pad, xmax = max(xy$x) + pad,
        ymin = min(xy$y) - pad, ymax = max(xy$y) + pad)
}

# The viewer reads x and y into Float32Arrays at boot; cell_ID is only read
# when a tooltip needs an ID whose polygon tile is not loaded.
.write_cells <- function(table, path) {
    arrow::write_parquet(arrow::arrow_table(
        x = arrow::Array$create(table$x)$cast(arrow::float32()),
        y = arrow::Array$create(table$y)$cast(arrow::float32()),
        cell_ID = table$cell_ID
    ), path)
}

.merge_extent <- function(e1, e2) {
    if (is.null(e1)) return(e2)
    list(
        xmin = min(e1$xmin, e2$xmin), xmax = max(e1$xmax, e2$xmax),
        ymin = min(e1$ymin, e2$ymin), ymax = max(e1$ymax, e2$ymax)
    )
}
