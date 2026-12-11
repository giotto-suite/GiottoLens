# ── Cell marks (adr/0010) ────────────────────────────────────────────────────
#
# A mark is how the viewer draws a cell where no polygon is drawn: a dot, or a
# circle, square or hexagon `size` data units across, turned by `angle`
# degrees (adr/0037).

.mark_shapes <- c("circle", "square", "hex", "dot")

# A mark given to launch_lens() or set_mark(): a list with any of shape, size
# and angle. `site` names the caller in errors.
.check_mark <- function(mark, site = "launch_lens") {
    if (is.null(mark)) return(NULL)
    bad <- function(...) stop(sprintf("[%s] ", site), ..., call. = FALSE)
    if (!is.list(mark) || is.null(names(mark)) ||
        !all(names(mark) %in% c("shape", "size", "angle")))
        bad("`mark` is a list with any of shape, size and angle")
    num1 <- function(v) is.numeric(v) && length(v) == 1L && is.finite(v)
    if (!is.null(mark$shape) &&
        !(is.character(mark$shape) && length(mark$shape) == 1L && mark$shape %in% .mark_shapes))
        bad("mark shape is \"circle\", \"square\", \"hex\" or \"dot\"")
    if (!is.null(mark$size) && !(num1(mark$size) && mark$size > 0))
        bad("mark size is a positive number in data units")
    if (!is.null(mark$angle) && !num1(mark$angle))
        bad("mark angle is a number of degrees")
    mark
}

# The mark the viewer draws, as `drawnMark()` in render/marks.ts works it out:
# the launch mark (`cells$mark`) with the viewer's shape, size and angle
# (`cellMark` in its config, from set_mark()) on top; NULL, for dots, without
# a launch mark.
.drawn_mark <- function(cells, override = NULL) {
    override <- as.list(override)
    if (is.null(cells$mark)) return(NULL)
    m <- utils::modifyList(cells$mark, override[intersect(names(override), c("shape", "size", "angle"))])
    # JSON gives whole numbers back as integers
    m$size  <- as.numeric(m$size)
    m$angle <- as.numeric(m$angle)
    m
}

# Whether cells with polygons draw them, as `polygonsOn()` in render/marks.ts:
# the viewer's setting (set_mark(polygons =)), else preference draw_polygons
.polygons_on <- function(override = NULL) {
    on <- as.list(override)$polygons
    if (is.null(on)) .lens_pref("draw_polygons") == "on" else isTRUE(on)
}

# Where `n` cells with polygons draw them, as `drawsPolygons()` works it out
# (adr/0037, adr/0040): "always" (at most `polygons_max_cells`, or no limit),
# "zoomed in" (where at most `polygons_max_cells` are in view, and with
# `polygon_render_distance` set (over 0) the scale bar shows it or less; the
# mark elsewhere) or "never"
# (polygons off: the mark)
.polygons_drawn <- function(override = NULL, n) {
    max <- .lens_pref("polygons_max_cells")
    if (!.polygons_on(override)) "never"
    else if (max == 0 || n <= max) "always"
    else "zoomed in"
}

# "squares 2 across at 10 degrees", for describe()
.mark_text <- function(m) {
    if (is.null(m) || m$shape == "dot") return("dots")
    shape <- c(circle = "circles", square = "squares", hex = "hexagons")[[m$shape]]
    turn  <- if (m$shape != "circle" && m$angle != 0) sprintf(" at %s degrees", signif(m$angle, 3))
    sprintf("%s %s across%s", shape, signif(m$size, 4), turn %||% "")
}

# The mark for cells at `x`, `y`: the user's fields first, then a fit of the
# bin grid (`grid`: row and col per cell, from array_row/array_col), then the
# spacing of neighbouring cells as a circle's diameter.
.cell_mark <- function(x, y, grid = NULL, mark = NULL) {
    fit <- if (!is.null(grid)) .grid_fit(x, y, grid$row, grid$col)
    list(
        shape = mark$shape %||% fit$shape %||% "circle",
        size  = mark$size  %||% fit$size %||% .nn_spacing(x, y),
        angle = mark$angle %||% fit$angle %||% 0
    )
}

# Bins on a square or hexagonal grid: x and y as linear functions of the
# array column and row give the bin spacing and the grid's rotation exactly.
# Square: one step along a row and one along a column are equally long, at
# right angles; the mark is a square one step across. Hexagonal (Visium's
# spots: columns of even rows even, odd rows odd): a row step is sqrt(3)
# times a column step, at right angles; the mark is a hexagon two column
# steps across its flats, the spot spacing, so neighbouring marks touch.
# NULL for other grids, or when a bin sits more than half a bin off the fit.
.grid_fit <- function(x, y, row, col) {
    ok <- is.finite(x) & is.finite(y) & is.finite(row) & is.finite(col)
    if (sum(ok) < 3L) return(NULL)
    X  <- cbind(1, as.numeric(col[ok]), as.numeric(row[ok]))
    fx <- stats::lm.fit(X, x[ok])
    fy <- stats::lm.fit(X, y[ok])
    if (fx$rank < 3L) return(NULL)
    u  <- unname(c(fx$coefficients[2L], fy$coefficients[2L]))  # one column on
    v  <- unname(c(fx$coefficients[3L], fy$coefficients[3L]))  # one row on
    lu <- sqrt(sum(u^2))
    lv <- sqrt(sum(v^2))
    if (abs(sum(u * v)) > 0.02 * lu * lv) return(NULL)
    angle <- atan2(u[2L], u[1L]) * 180 / pi
    if (abs(lu - lv) <= 0.02 * max(lu, lv)) {
        size <- (lu + lv) / 2
        # A square turned by 90 degrees is the same square
        out <- list(shape = "square", size = size, angle = ((angle + 45) %% 90) - 45)
    } else if (abs(lv - sqrt(3) * lu) <= 0.02 * lv) {
        size <- (2 * lu + 2 * lv / sqrt(3)) / 2
        # A hexagon turned by 60 degrees is the same hexagon
        out <- list(shape = "hex", size = size, angle = ((angle + 30) %% 60) - 30)
    } else {
        return(NULL)
    }
    if (max(abs(fx$residuals), abs(fy$residuals)) > size / 2) return(NULL)
    out
}

# Median distance from a cell to its nearest neighbour, over up to `n_sample`
# cells spread evenly through the x order. Each cell is compared with the
# cells in an x window around it, found by binary search; coincident cells
# are skipped.
.nn_spacing <- function(x, y, n_sample = 1000L) {
    n <- length(x)
    if (n < 2L) return(1)
    o  <- order(x)
    xs <- x[o]
    ys <- y[o]
    area <- diff(range(x)) * diff(range(y))
    w <- if (area > 0) 3 * sqrt(area / n) else max(diff(range(x)), diff(range(y))) / n * 3
    nearest <- function(i, w) {
        j <- seq.int(findInterval(xs[i] - w, xs) + 1L, findInterval(xs[i] + w, xs))
        d2 <- (xs[j] - xs[i])^2 + (ys[j] - ys[i])^2
        d2 <- d2[d2 > 0]
        if (length(d2)) sqrt(min(d2)) else NA_real_
    }
    d <- vapply(unique(round(seq(1, n, length.out = min(n, n_sample)))), function(i) {
        di <- nearest(i, w)
        # Nearer cells may lie outside the window when this one is isolated
        if (is.na(di) || di > w) nearest(i, Inf) else di
    }, numeric(1L))
    s <- stats::median(d, na.rm = TRUE)
    if (is.na(s)) 1 else s
}
