# Two samples of the fixture's cells with the same `rna` expression; samples
# named in `points` have transcripts too
.multi_fixture <- function(points) {
    sample <- function(with) {
        fx <- .fixture_layers()
        ids <- fx$meta$cell_ID
        g <- sw(GiottoClass::giotto())
        g <- sw(GiottoClass::setGiotto(g, fx$gpolygons, verbose = FALSE))
        g <- sw(GiottoClass::setGiotto(g, GiottoClass::createExprObj(
            matrix(rep(1:4, length(ids)), 4L, dimnames = list(c("Actb", "Cd3e", "Ms4a1", "Epcam"), ids)),
            spat_unit = "cell", feat_type = "rna", name = "raw"), verbose = FALSE))
        if (with) g <- sw(GiottoClass::setGiotto(g, fx$gpoints, verbose = FALSE))
        g
    }
    sw(GiottoClass::createGiottoMulti(lapply(c(a = "a", b = "b"), function(s) sample(s %in% points))))
}

test_that("a sample with expression and no transcripts is shown without them", {
    skip_if_not_installed("GiottoDisk")
    mg <- .multi_fixture("b")
    expect_message(l <- .resolve_multi_layers(mg, "rna", "cell"),
        "no transcripts of 'rna' in: a", fixed = TRUE)
    expect_null(l$samples$a$gpoints)
    expect_s4_class(l$samples$b$gpoints, "giottoPoints")

    out <- .export_multi_layers(l$samples)
    expect_equal(vapply(out$layers$cells$samples, `[[`, 0L, "n"), c(100L, 100L))
    # The tiles are the second sample's, by its index and mount
    tx <- out$layers$transcripts
    expect_equal(unique(vapply(tx$tiles, `[[`, 0, "sample")), 1)
    expect_named(.multi_mounts(l$samples), c("polygons-1", "polygons-2", "transcripts-2"), ignore.order = TRUE)
})

test_that("samples that all have no transcripts are shown as cells", {
    skip_if_not_installed("GiottoDisk")
    mg <- .multi_fixture(character())
    l <- suppressMessages(.resolve_multi_layers(mg, "rna", "cell"))
    out <- .export_multi_layers(l$samples)
    expect_null(out$layers$transcripts)
    expect_length(out$layers$cells$samples, 2L)
})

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
