# ── Thumbnails of a project's objects (adr/0048) ─────────────────────────────
#
# As Xenium Explorer does: a small picture of the spatial view as it was last
# left, sent by the page (`thumbnail`, ui/thumbnail.ts) and kept in the
# project, lens/thumbnails/<snapshot tag>.png. An object never shown has none:
# the first time its project is listed, one is drawn from its cells in a job.

.thumb_size <- c(400L, 200L)

.thumb_dir <- function(src) file.path(.lens_dir(src), "thumbnails")

.thumb_file <- function(src, tag) file.path(.thumb_dir(src), sprintf("%s.png", tag))

# Keep `png` (raw) as the thumbnail of snapshot `tag`: written beside its file
# and renamed into place
.thumb_write <- function(src, tag, png) {
    magic <- as.raw(c(0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a))
    if (length(png) < 8L || length(png) > 2e6 || !identical(png[1:8], magic))
        stop("[LensViewer] a thumbnail must be a PNG of at most 2 MB", call. = FALSE)
    dir.create(.thumb_dir(src), recursive = TRUE, showWarnings = FALSE)
    f <- .thumb_file(src, tag)
    tmp <- paste0(f, ".", .rand_id(6L), ".tmp")
    on.exit(unlink(tmp), add = TRUE)
    writeBin(png, tmp)
    if (!file.rename(tmp, f)) stop("[LensViewer] could not write ", f, call. = FALSE)
    invisible(f)
}

# The thumbnails of `src`: `files`, tag -> PNG for the snapshots that have
# one, and `missing`, a snapshot (tag -> name) of each object with none on any
# of its versions, its newest. `info`: GiottoDisk::snapshotInfo(). Thumbnails
# of deleted snapshots are removed.
.thumbs <- function(src, info = GiottoDisk::snapshotInfo(src)) {
    info <- info[order(info$created, decreasing = TRUE), , drop = FALSE]
    have <- list.files(.thumb_dir(src), pattern = "\\.png$")
    tags <- sub("\\.png$", "", have)
    unlink(file.path(.thumb_dir(src), have[!tags %in% info$tag]))
    parts <- unlist(.combined_parts(info), use.names = FALSE)
    info <- info[!info$tag %in% parts, , drop = FALSE]
    object <- ifelse(is.na(info$object), info$tag, info$object)
    done <- info$tag %in% tags
    todo <- !object %in% object[done] & !duplicated(object)
    list(files = stats::setNames(.thumb_file(src, info$tag[done]), info$tag[done]),
        missing = stats::setNames(info$name[todo], info$tag[todo]))
}

# A PNG as a data URL, for the page
.thumb_url <- function(file)
    paste0("data:image/png;base64,", jsonlite::base64_enc(readBin(file, "raw", file.size(file))))

# ── Daemon side (a job in a daemon of its own, jobs.R) ───────────────────────

# Draw a thumbnail for each of `snapshots` (names) of the project at `path`
# into `files`: its cells' density in Inferno on black, the whole section in
# `size` pixels. A giottoMulti's samples are side by side. One that cannot be
# drawn (no cell has a location) is left out. Returns the files written.
.jw_thumbs <- function(path, snapshots, files, size) {
    cells <- function(g) {
        xy <- GiottoClass::getSpatialLocations(g, output = "data.table")
        xy <- data.frame(x = as.numeric(xy$sdimx), y = as.numeric(xy$sdimy))
        xy[is.finite(xy$x) & is.finite(xy$y), , drop = FALSE]
    }
    draw <- function(name, file) {
        g <- suppressMessages(GiottoClass::loadGiotto(path, name = name, verbose = FALSE))
        xy <- if (inherits(g, "giottoMulti")) {
            each <- lapply(g@objects, cells)
            gap <- 0.05 * max(vapply(each, function(d) diff(range(d$x)), 0))
            at <- 0
            for (i in seq_along(each)) {
                d <- each[[i]]
                each[[i]] <- data.frame(x = d$x - min(d$x) + at, y = d$y - max(d$y))
                at <- at + diff(range(d$x)) + gap
            }
            do.call(rbind, each)
        } else cells(g)
        if (!nrow(xy)) return(FALSE)
        w <- max(diff(range(xy$x)), 1e-9)
        h <- max(diff(range(xy$y)), 1e-9)
        k <- min(size / c(w, h))
        # Squares of 1 to 8 pixels, larger for few cells, so tissue reads as
        # an area rather than as specks
        px <- min(8, max(1, ceiling(sqrt(w * k * h * k / nrow(xy)))))
        nc <- max(1L, ceiling(w * k / px))
        nr <- max(1L, ceiling(h * k / px))
        col <- pmin(nc, 1L + floor((xy$x - min(xy$x)) * k / px))
        row <- pmin(nr, 1L + floor((max(xy$y) - xy$y) * k / px))
        n <- tabulate((col - 1L) * nr + row, nc * nr)
        # Up to the 99th percentile, so one crowded square does not darken the rest
        top <- max(1, stats::quantile(n[n > 0], 0.99, names = FALSE))
        pal <- grDevices::hcl.colors(256L, "Inferno")
        fill <- rep("#000000", length(n))
        fill[n > 0] <- pal[56 + round(200 * pmin(1, n[n > 0] / top))]
        tmp <- paste0(file, ".tmp")
        on.exit(unlink(tmp), add = TRUE)
        grDevices::png(tmp, width = size[[1L]], height = size[[2L]], bg = "#000000")
        ok <- FALSE
        tryCatch({
            graphics::par(mar = c(0, 0, 0, 0), xaxs = "i", yaxs = "i")
            graphics::plot.new()
            graphics::plot.window(c(0, size[[1L]]), c(0, size[[2L]]))
            x0 <- (size[[1L]] - nc * px) / 2
            y0 <- (size[[2L]] - nr * px) / 2
            graphics::rasterImage(grDevices::as.raster(matrix(fill, nr, nc)), x0, y0,
                x0 + nc * px, y0 + nr * px, interpolate = FALSE)
            ok <- TRUE
        }, finally = grDevices::dev.off())
        ok && file.rename(tmp, file)
    }
    dir.create(dirname(files[[1L]]), recursive = TRUE, showWarnings = FALSE)
    done <- vapply(seq_along(snapshots), function(i) tryCatch(draw(snapshots[[i]], files[[i]]),
        error = function(e) {
            message("no thumbnail for ", snapshots[[i]], ": ", conditionMessage(e))
            FALSE
        }), NA)
    files[done]
}
