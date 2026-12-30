# ── giottoMulti ──────────────────────────────────────────────────────────────
#
# A giottoMulti is shown as one object (adr/0023, adr/0045): one cell table, one
# namespace. Cells are `sample::id`, as everything read through the multi is
# (spatValues(), pDataDT()), so catalog pulls and items need nothing of their
# own. The spatial layers are each sample's own tile stores, read from its
# child; a sample's tiles carry the affine that places it (`m` in the
# manifest), which the page applies after decoding. R writes the cell table
# and tile bounds already placed, so rules, hover and visibility all work in
# that one frame.
#
# Each sample's cells are a contiguous range of the cell table, and its tiles
# and images carry its index, so a spatial view can show one sample
# (`layers.cells.samples`: name, m, offset, n, extent; adr/0046).
#
# PROTOTYPE: placement is the multi's one combinedSpace when it has exactly
# one, else samples side by side in a row, a layout that belongs to the viewer
# and is not written to the object.

.is_multi <- function(x) inherits(x, "giottoMulti")

# Each sample's layers (.resolve_layers() of its child, at the child's own
# spatial unit and feature type for the multi's `spat_unit` / `feat_type`)
# and the 3 x 3 affine placing it. Samples without the spatial unit are left
# out; a sample without the feature type, or without its transcripts, is shown
# without points.
.resolve_multi_layers <- function(x, feat_type, spat_unit, stores = TRUE) {
    su_map <- x@mapping$spat_unit[[spat_unit]]
    if (is.null(su_map))
        stop(sprintf("[launch_lens] spat_unit '%s' not found; available: %s", spat_unit,
            paste(names(x@mapping$spat_unit), collapse = ", ")), call. = FALSE)
    ft_map <- if (!is.null(feat_type)) x@mapping$feat_type[[feat_type]]
    samples <- list()
    no_tx <- character()
    for (s in names(x@objects)) {
        su <- su_map[[s]]
        if (is.null(su) || is.na(su)) next
        ft <- if (!is.null(ft_map) && !is.na(ft_map[[s]])) ft_map[[s]]
        # The mapping also lists feature types a sample has only as expression
        if (!is.null(ft) && !ft %in% names(x[[s]]@feat_info)) {
            no_tx <- c(no_tx, s)
            ft <- NULL
        }
        layers <- .resolve_layers(x[[s]], NULL, ft, su, stores = stores)
        samples[[s]] <- c(list(name = s), layers)
    }
    if (!length(samples))
        stop(sprintf("[launch_lens] no sample has spat_unit '%s'", spat_unit), call. = FALSE)
    if (length(no_tx))
        message("[launch_lens] no transcripts of '", feat_type, "' in: ", toString(no_tx),
            "; shown without points")
    # One cell layer: polygons when every sample has them, else locations
    poly <- vapply(samples, function(l) !is.null(l$gpolygons), NA)
    if (any(poly) && !all(poly)) {
        message("[launch_lens] not every sample has polygons for '", spat_unit,
            "'; cells are shown from spatial locations")
        for (s in names(samples)[poly]) {
            samples[[s]]$locations <- .spat_locations(x[[s]], su_map[[s]])
            samples[[s]]$gpolygons <- NULL
        }
    }
    place <- .multi_placement(x, samples)
    for (s in names(samples)) samples[[s]]$m <- place[[s]]
    list(gpoints = NULL, gpolygons = NULL, locations = NULL, samples = samples)
}

# Sample name -> 3 x 3 affine into the frame the viewer shows
.multi_placement <- function(x, samples) {
    combined <- Filter(function(sp) methods::is(sp, "combinedSpace"),
        x@spaces %||% list())
    if (length(combined) == 1L) {
        sp <- combined[[1L]]
        return(lapply(stats::setNames(nm = names(samples)), function(s)
            .space_composite_affine(sp[s]) %||% diag(3L)))
    }
    .row_layout(lapply(samples, .sample_extent))
}

# Samples left to right in the order given, tops aligned, with a gap of a
# twentieth of the widest between them: translations only
.row_layout <- function(extents, gap = 0.05) {
    w <- vapply(extents, function(e) e[[2L]] - e[[1L]], 0)
    pad <- gap * max(w)
    top <- extents[[1L]][[4L]]
    x0 <- extents[[1L]][[1L]]
    out <- list()
    for (s in names(extents)) {
        e <- extents[[s]]
        m <- diag(3L)
        m[1L, 3L] <- x0 - e[[1L]]
        m[2L, 3L] <- top - e[[4L]]
        out[[s]] <- m
        x0 <- x0 + (e[[2L]] - e[[1L]]) + pad
    }
    out
}

# A sample's native extent (xmin, xmax, ymin, ymax): its cells', else its
# points'
.sample_extent <- function(l) {
    if (!is.null(l$gpolygons)) return(unlist(l$gpolygons@spatVector@params$disk_extent))
    if (!is.null(l$locations)) return(c(range(l$locations$xy$x), range(l$locations$xy$y)))
    unlist(l$gpoints@spatVector@params$disk_extent)
}

# GiottoClass's per-sample affine of a space. Internal there; the viewer
# needs it exported (or an equivalent) to place samples.
.space_composite_affine <- function(space) {
    utils::getFromNamespace(".space_composite_affine", "GiottoClass")(space)
}

.is_identity <- function(m) is.null(m) || isTRUE(all.equal(unname(m), diag(3L)))

# Points (x, y) through 3 x 3 affine `m`
.apply_affine <- function(m, x, y) {
    list(x = m[1L, 1L] * x + m[1L, 2L] * y + m[1L, 3L],
         y = m[2L, 1L] * x + m[2L, 2L] * y + m[2L, 3L])
}

# The bounding box (xmin, xmax, ymin, ymax) of a box through `m`
.affine_box <- function(m, xmin, xmax, ymin, ymax) {
    p <- .apply_affine(m, c(xmin, xmax, xmax, xmin), c(ymin, ymin, ymax, ymax))
    c(min(p$x), max(p$x), min(p$y), max(p$y))
}

# ── Export ───────────────────────────────────────────────────────────────────

# The cells and transcripts layers of a multi, its samples' tiles one after
# another. Tile indices are renumbered so they stay unique across samples
# (the page caches tiles by layer and index); tile bounds and the cell table
# are placed; each placed tile carries `m` ([a, b, c, d, e, f]: x' = a x +
# b y + c, y' = d x + e y + f) for the page to apply to what it decodes.
# Store directories are mounted as polygons-<i> / transcripts-<i>
# (.multi_mounts()). Returns list(layers, extent, table) as
# .export_session() builds them.
.export_multi_layers <- function(samples, mark = NULL) {
    nm <- names(samples)
    poly <- !is.null(samples[[1L]]$gpolygons)
    layers <- list()
    extent <- NULL
    tables <- list()
    ranges <- list()
    if (poly) {
        tiles <- list()
        offset <- 0L
        next_index <- 0L
        for (i in seq_along(samples)) {
            l <- samples[[i]]
            store <- l$gpolygons@spatVector
            cells <- .build_cells(store)
            tb <- cells$table
            p <- .apply_affine(l$m, tb$x, tb$y)
            tb$x <- p$x
            tb$y <- p$y
            tb$cell_ID <- paste0(nm[[i]], "::", tb$cell_ID)
            ct <- cells$tiles
            ct$offset <- ct$offset + offset
            for (k in seq_len(nrow(ct))) {
                r <- ct$offset[[k]] - offset + seq_len(ct$n[[k]])
                if (length(r)) {
                    ct$cxmin[[k]] <- min(tb$x[r]); ct$cxmax[[k]] <- max(tb$x[r])
                    ct$cymin[[k]] <- min(tb$y[r]); ct$cymax[[k]] <- max(tb$y[r])
                }
            }
            lm <- .layer_manifest(store, "polygons", ct, mount = paste0("polygons-", i))
            lm$tiles <- .place_tiles(lm$tiles, l$m, next_index, sample = i - 1L)
            ranges[[i]] <- list(offset = offset, n = nrow(tb),
                extent = .placed_extent(lm$extent, l$m))
            next_index <- next_index + length(lm$tiles)
            tiles <- c(tiles, lm$tiles)
            tables[[i]] <- tb
            offset <- offset + nrow(tb)
            extent <- .merge_extent(extent, .placed_extent(lm$extent, l$m))
        }
        table <- do.call(rbind, tables)
        layers$cells <- list(type = "cells", extent = extent, tiles = tiles,
            id_col = "poly_ID", geometry = TRUE,
            mark = .cell_mark(table$x, table$y, mark = mark))
    } else {
        xy <- do.call(rbind, lapply(seq_along(samples), function(i) {
            l <- samples[[i]]
            p <- .apply_affine(l$m, l$locations$xy$x, l$locations$xy$y)
            data.frame(cell_ID = paste0(nm[[i]], "::", l$locations$xy$cell_ID),
                x = p$x, y = p$y)
        }))
        grids <- lapply(samples, function(l) l$locations$grid)
        grid <- if (all(!vapply(grids, is.null, NA))) do.call(rbind, grids)
        # Grid chunks per sample, so each sample stays one range of the table
        parts <- split(xy, factor(sub("::.*$", "", xy$cell_ID), levels = nm))
        built <- lapply(parts, .build_cells_xy)
        off <- 0L
        for (i in seq_along(built)) {
            t <- built[[i]]$tiles
            t$offset <- t$offset + off
            t$index <- t$index + (if (i > 1L) sum(vapply(built[seq_len(i - 1L)],
                function(b) nrow(b$tiles), 0L)) else 0L)
            t$sample <- i - 1L
            built[[i]]$tiles <- t
            tb <- built[[i]]$table
            ranges[[i]] <- list(offset = off, n = nrow(tb), extent = .xy_extent(tb))
            off <- off + nrow(tb)
        }
        cells <- list(table = do.call(rbind, lapply(built, `[[`, "table")),
            tiles = do.call(rbind, lapply(built, `[[`, "tiles")))
        rownames(cells$table) <- NULL
        if (!is.null(grid)) grid <- grid[match(cells$table$cell_ID, xy$cell_ID), , drop = FALSE]
        m <- .cell_mark(cells$table$x, cells$table$y, grid, mark)
        chunks <- .chunk_manifest(cells$tiles)
        for (k in seq_along(chunks)) chunks[[k]]$sample <- cells$tiles$sample[[k]]
        layers$cells <- list(type = "cells", geometry = FALSE, mark = m,
            extent = .xy_extent(cells$table, m$size / 2), tiles = chunks)
        table <- cells$table
        extent <- layers$cells$extent
    }

    pts <- Filter(function(l) !is.null(l$gpoints), samples)
    if (length(pts)) {
        tiles <- list()
        tx_extent <- NULL
        next_index <- 0L
        for (s in names(pts)) {
            l <- pts[[s]]
            store <- l$gpoints@spatVector
            lm <- .layer_manifest(store, "transcripts",
                mount = paste0("transcripts-", match(s, nm)))
            lm$tiles <- .place_tiles(lm$tiles, l$m, next_index, sample = match(s, nm) - 1L)
            next_index <- next_index + length(lm$tiles)
            tiles <- c(tiles, lm$tiles)
            tx_extent <- .merge_extent(tx_extent, .placed_extent(lm$extent, l$m))
        }
        genes <- sort(unique(unlist(lapply(pts, function(l) l$gpoints@unique_ID_cache))))
        layers$transcripts <- list(type = "points", extent = tx_extent, tiles = tiles,
            genes = as.list(genes))
        extent <- .merge_extent(extent, tx_extent)
    }
    layers$cells$samples <- lapply(seq_along(nm), function(i) c(list(name = nm[[i]],
        m = .affine_vector(samples[[i]]$m)), ranges[[i]]))
    list(layers = layers, extent = extent, table = table)
}

# Tiles renumbered from `first` and placed by `m`: bounds (and cell bounds)
# through it, and `m` itself when it moves anything. `sample`: the 0-based
# index of the sample they belong to
.place_tiles <- function(tiles, m, first, sample = NULL) {
    lapply(seq_along(tiles), function(k) {
        t <- tiles[[k]]
        t$index <- first + k - 1L
        t$sample <- sample
        if (.is_identity(m)) return(t)
        b <- .affine_box(m, t$xmin, t$xmax, t$ymin, t$ymax)
        t$xmin <- b[[1L]]; t$xmax <- b[[2L]]; t$ymin <- b[[3L]]; t$ymax <- b[[4L]]
        t$m <- .affine_vector(m)
        t
    })
}

.placed_extent <- function(e, m) {
    b <- .affine_box(m, e$xmin, e$xmax, e$ymin, e$ymax)
    list(xmin = b[[1L]], xmax = b[[2L]], ymin = b[[3L]], ymax = b[[4L]])
}

# Mounts for .export_multi_layers()'s tile URLs
.multi_mounts <- function(samples) {
    mounts <- list()
    for (i in seq_along(samples)) {
        l <- samples[[i]]
        if (!is.null(l$gpolygons)) mounts[[paste0("polygons-", i)]] <- l$gpolygons@spatVector@path
        if (!is.null(l$gpoints)) mounts[[paste0("transcripts-", i)]] <- l$gpoints@spatVector@path
    }
    mounts
}

# ── Images ───────────────────────────────────────────────────────────────────

# Each sample's images, named `sample::image`, with the placement of their
# sample as attribute `place` (image name -> 3 x 3 affine) and its 0-based
# index as attribute `sample` (image name -> index)
.pick_multi_images <- function(x, images, samples) {
    out <- list()
    place <- list()
    which <- list()
    for (s in names(samples)) {
        imgs <- x[[s]]@images
        names(imgs) <- paste0(s, "::", names(imgs))
        out <- c(out, imgs)
        for (n in names(imgs)) {
            place[[n]] <- samples[[s]]$m
            which[[n]] <- match(s, names(samples)) - 1L
        }
    }
    if (!is.null(images)) {
        if (isFALSE(images)) return(list())
        missing <- setdiff(images, names(out))
        if (length(missing))
            stop(sprintf("[launch_lens] image(s) not found: %s; available: %s",
                paste(missing, collapse = ", "), paste(names(out), collapse = ", ")),
                call. = FALSE)
        out <- out[images]
    }
    attr(out, "place") <- place[names(out)]
    attr(out, "sample") <- which[names(out)]
    out
}

# ── Keys ─────────────────────────────────────────────────────────────────────

# .default_keys() for a multi, from its mapping
.default_multi_keys <- function(x, spat_unit = NA, feat_type = NA, prefer_unit = NULL,
                                prefer_feat = NULL) {
    auto <- function(key) is.atomic(key) && length(key) == 1L && is.na(key)
    pick <- function(have, prefer) {
        hit <- intersect(prefer, have)
        if (length(hit)) hit[[1L]] else if (length(have)) have[[1L]]
    }
    if (auto(spat_unit))
        spat_unit <- pick(names(x@mapping$spat_unit), c(prefer_unit, "cell"))
    if (auto(feat_type))
        feat_type <- pick(names(x@mapping$feat_type), c(prefer_feat, "rna"))
    list(spat_unit = spat_unit, feat_type = feat_type)
}
