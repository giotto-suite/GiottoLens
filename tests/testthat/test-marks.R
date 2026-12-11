# A square grid of `n` x `n` bins, `spacing` apart, turned by `angle` degrees
square_grid <- function(n, spacing, angle, jitter = 0) {
    g <- expand.grid(col = seq_len(n) - 1L, row = seq_len(n) - 1L)
    a <- angle * pi / 180
    list(
        x = spacing * (g$col * cos(a) - g$row * sin(a)) + 100 + jitter * sin(seq_len(nrow(g))),
        y = spacing * (g$col * sin(a) + g$row * cos(a)) - 40 + jitter * cos(seq_len(nrow(g))),
        row = g$row, col = g$col
    )
}

test_that(".grid_fit recovers the spacing and rotation of a square grid", {
    for (angle in c(0, 7.5, -20, 33)) {
        g   <- square_grid(20, 8, angle, jitter = 0.5)
        fit <- .grid_fit(g$x, g$y, g$row, g$col)
        expect_identical(fit$shape, "square")
        expect_equal(fit$size, 8, tolerance = 1e-3)
        expect_equal(fit$angle, angle, tolerance = 1e-2)
    }
    # Turned by more than 45 degrees the square looks the same as turned by less
    g <- square_grid(10, 2, 80)
    expect_equal(.grid_fit(g$x, g$y, g$row, g$col)$angle, -10, tolerance = 1e-6)
    # Flipped y (images count rows down) is still a square grid
    g <- square_grid(10, 2, 0)
    expect_equal(.grid_fit(g$x, -g$y, g$row, g$col)$size, 2)
})

# Visium-like spots `spacing` apart on a hexagonal grid (columns of even rows
# even, odd rows odd), turned by `angle` degrees
hex_grid <- function(n, spacing, angle) {
    g <- expand.grid(col = 0:(2L * n), row = 0:n)
    g <- g[(g$row + g$col) %% 2 == 0, ]
    a <- angle * pi / 180
    cx <- g$col * spacing / 2
    cy <- g$row * spacing * sqrt(3) / 2
    list(x = cx * cos(a) - cy * sin(a) + 300, y = cx * sin(a) + cy * cos(a) - 70,
        row = g$row, col = g$col)
}

test_that(".grid_fit recovers the spacing and rotation of a hexagonal grid", {
    for (angle in c(0, 4, -12, 25)) {
        g   <- hex_grid(15, 100, angle)
        fit <- .grid_fit(g$x, g$y, g$row, g$col)
        expect_identical(fit$shape, "hex")
        expect_equal(fit$size, 100, tolerance = 1e-6)
        expect_equal(fit$angle, angle, tolerance = 1e-6)
    }
    # Turned by more than 30 degrees the hexagon looks the same as turned by less
    g <- hex_grid(8, 10, 50)
    expect_equal(.grid_fit(g$x, g$y, g$row, g$col)$angle, -10, tolerance = 1e-6)
    # Flipped y (images count rows down) is still a hexagonal grid
    g <- hex_grid(8, 10, 0)
    expect_identical(.grid_fit(g$x, -g$y, g$row, g$col)$shape, "hex")
    m <- .cell_mark(g$x, g$y, data.frame(row = g$row, col = g$col))
    expect_identical(m$shape, "hex")
    expect_equal(m$size, 10)
})

test_that(".grid_fit refuses grids that are neither square nor hexagonal", {
    # Rectangular bins
    g <- square_grid(10, 2, 0)
    expect_null(.grid_fit(g$x * 2, g$y, g$row, g$col))
    # Positions that do not follow the indices
    expect_null(.grid_fit(sin(g$col * 7 + g$row) * 50, cos(g$row * 3) * 50, g$row, g$col))
    # One row only
    expect_null(.grid_fit(1:5, rep(0, 5), rep(0L, 5), 0:4))
})

test_that(".nn_spacing is the median distance to the nearest neighbour", {
    g <- square_grid(40, 3, 15)
    expect_equal(.nn_spacing(g$x, g$y), 3, tolerance = 1e-6)
    # A few isolated cells and duplicates do not move it
    expect_equal(.nn_spacing(c(g$x, 1e4, g$x[1:5]), c(g$y, 1e4, g$y[1:5])), 3, tolerance = 1e-6)
    expect_identical(.nn_spacing(1, 1), 1)
})

test_that(".cell_mark takes the user's fields, then the grid, then the spacing", {
    g <- square_grid(10, 2, 5)
    grid <- data.frame(row = g$row, col = g$col)
    m <- .cell_mark(g$x, g$y, grid)
    expect_identical(m$shape, "square")
    expect_equal(m$size, 2)
    expect_equal(m$angle, 5)
    m <- .cell_mark(g$x, g$y)
    expect_identical(m$shape, "circle")
    expect_equal(m$size, 2)
    expect_identical(m$angle, 0)
    m <- .cell_mark(g$x, g$y, grid, list(shape = "hex", size = 3))
    expect_identical(m[c("shape", "size")], list(shape = "hex", size = 3))
    expect_equal(m$angle, 5)
})

test_that(".check_mark rejects malformed marks", {
    expect_null(.check_mark(NULL))
    expect_identical(.check_mark(list(size = 2)), list(size = 2))
    expect_error(.check_mark("square"), "list with any of")
    expect_error(.check_mark(list(width = 2)), "list with any of")
    expect_error(.check_mark(list(shape = "star")), "circle")
    expect_error(.check_mark(list(size = -1)), "positive")
    expect_error(.check_mark(list(angle = NA_real_)), "degrees")
})

test_that(".drawn_mark puts the viewer's setting over the launch mark", {
    bins <- list(mark = list(shape = "square", size = 2, angle = 10))
    segmented <- list(mark = list(shape = "circle", size = 10, angle = 0))
    expect_identical(.drawn_mark(bins), bins$mark)
    expect_identical(.drawn_mark(segmented), segmented$mark)
    expect_null(.drawn_mark(list(), list(shape = "circle")))
    expect_identical(.drawn_mark(bins, list(shape = "circle", size = 3, polygons = FALSE)),
        list(shape = "circle", size = 3, angle = 10))
    expect_identical(.drawn_mark(bins, list(shape = "dot"))$shape, "dot")
    expect_identical(.mark_text(bins$mark), "squares 2 across at 10 degrees")
    expect_identical(.mark_text(segmented$mark), "circles 10 across")
    expect_identical(.mark_text(NULL), "dots")
    expect_identical(.mark_text(list(shape = "dot", size = 10, angle = 0)), "dots")
})

test_that(".polygons_drawn follows set_mark(polygons =), then the preferences", {
    local_pref_file()
    expect_identical(.polygons_drawn(NULL, 10), "always")
    expect_identical(.polygons_drawn(list(polygons = FALSE), 10), "never")
    lens_preferences(polygons_max_cells = 5)
    expect_identical(.polygons_drawn(NULL, 10), "zoomed in")
    lens_preferences(draw_polygons = "off")
    expect_identical(.polygons_drawn(NULL, 10), "never")
    expect_identical(.polygons_drawn(list(polygons = TRUE), 10), "zoomed in")
})

test_that(".polygons_drawn draws polygons at every zoom within polygons_max_cells", {
    local_pref_file()
    lens_preferences(polygons_max_cells = 10)
    expect_identical(.polygons_drawn(NULL, 10), "always")
    lens_preferences(polygons_max_cells = 9)
    expect_identical(.polygons_drawn(NULL, 10), "zoomed in")
    lens_preferences(polygons_max_cells = 0)
    expect_identical(.polygons_drawn(NULL, 1e9), "always")
    # 0 (the default) is off; a length turns it on
    expect_identical(lens_preferences()$polygon_render_distance, 0)
    expect_error(lens_preferences(polygon_render_distance = -1))
    expect_identical(lens_preferences(polygon_render_distance = 100)$polygon_render_distance, 100)
})

# The mark inferred at launch; a given one is in test-launch.R
test_that("set_mark checks its arguments, and describe() reports the cells", {
    fx <- lens_bins_fixture()
    v  <- launch_lens(fx$g, spat_unit = "bin", feat_type = NULL, open = FALSE)
    on.exit(v$close(), add = TRUE)
    expect_error(v$set_mark(shape = "star"), "\\[set_mark\\] mark shape")
    expect_error(v$set_mark(size = 0), "\\[set_mark\\] mark size")
    expect_error(v$set_mark(polygons = NA), "\\[set_mark\\] polygons")
    expect_error(v$set_mark(shape = "star"), "\"dot\"")
    d <- v$describe()
    expect_identical(d$cells$source, "locations")
    expect_identical(d$cells$mark$shape, "square")
    expect_output(print(d), "900 from spatial locations, drawn as squares 2 across at 10 degrees")

    fx2 <- lens_fixture()
    p <- launch_lens(fx2$gpoints, open = FALSE)
    on.exit(p$close(), add = TRUE)
    expect_error(p$set_mark(size = 1), "no cells")
    expect_null(p$describe()$cells)
})

test_that("describe() says how cells with polygons are drawn when zoomed out", {
    local_pref_file()
    fx <- lens_fixture()
    v  <- launch_lens(NULL, fx$gpolygons, open = FALSE)
    on.exit(v$close(), add = TRUE)
    d <- v$describe()
    expect_identical(d$cells$polygons, "always")
    expect_output(print(d), "from polygons, drawn as polygons at every zoom")
    # More cells than the preference: the launch mark where polygons are not drawn
    lens_preferences(polygons_max_cells = 1)
    d <- v$describe()
    expect_identical(d$cells$polygons, "zoomed in")
    expect_identical(d$cells$mark$shape, "circle")
    expect_output(print(d), "drawn as polygons, and as circles [0-9.]+ across when zoomed out")
    # Polygons off: the mark only
    lens_preferences(draw_polygons = "off")
    expect_output(print(v$describe()), "from polygons, drawn as circles [0-9.]+ across")
})
