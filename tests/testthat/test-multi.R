test_that(".row_layout puts samples side by side, tops aligned", {
    ext <- list(a = c(0, 100, -50, 0), b = c(500, 700, -80, -10))
    m <- .row_layout(ext, gap = 0.05)
    expect_equal(m$a, diag(3L))
    # b starts a gap (5% of the widest, 200) after a's right edge, its top at a's
    expect_equal(m$b[1:2, 3], c(100 + 10 - 500, 0 - -10))
    expect_equal(m$b[1:2, 1:2], diag(2L))
})

test_that(".place_tiles renumbers tiles and places bounds through the affine", {
    tiles <- list(list(index = 7L, xmin = 0, xmax = 10, ymin = -5, ymax = 0),
                  list(index = 9L, xmin = 10, xmax = 20, ymin = -5, ymax = 0))
    same <- .place_tiles(tiles, diag(3L), 3L)
    expect_equal(vapply(same, `[[`, 0L, "index"), 3:4)
    expect_null(same[[1L]]$m)
    m <- diag(3L)
    m[1:2, 3] <- c(100, 1)
    moved <- .place_tiles(tiles, m, 0L)
    expect_equal(unlist(moved[[2L]][c("xmin", "xmax", "ymin", "ymax")]),
        c(xmin = 110, xmax = 120, ymin = -4, ymax = 1))
    expect_equal(moved[[1L]]$m, c(1, 0, 100, 0, 1, 1))
})

test_that(".affine_box bounds a rotated box", {
    quarter <- rbind(c(0, -1, 0), c(1, 0, 0), c(0, 0, 1))
    expect_equal(.affine_box(quarter, 0, 2, 0, 1), c(-1, 0, 0, 2))
})
