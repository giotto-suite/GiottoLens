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

test_that(".pick_multi_images takes samples without images", {
    skip_if_not_installed("GiottoClass")
    g <- GiottoClass::giotto()
    x <- list(a = g, b = g)
    samples <- list(a = list(m = diag(3)), b = list(m = diag(3)))
    out <- .pick_multi_images(x, NULL, samples)
    expect_length(out, 0L)
    expect_length(attr(out, "place"), 0L)
})

test_that("the QC filter runs on a multi with a spatial unit no sample has expression for", {
    skip_if_not_installed("Giotto")
    skip_if_not_installed("GiottoClass")
    # samples with cell expression and nucleus polygons but no nucleus
    # expression (as Xenium imports are)
    sample <- function(prefix) {
        set.seed(1)
        ids <- paste0(prefix, seq_len(40))
        m <- matrix(rpois(30 * 40, 3), 30, dimnames = list(paste0("g", 1:30), ids))
        g <- suppressWarnings(suppressMessages(GiottoClass::createGiottoObject(m,
            spatial_locs = data.frame(x = runif(40), y = runif(40), cell_ID = ids),
            verbose = FALSE)))
        sq <- data.frame(poly_ID = rep(ids, each = 4L), x = rep(seq_len(40), each = 4L) +
            c(0, 0.5, 0.5, 0), y = rep(c(0, 0, 0.5, 0.5), 40L))
        nuc <- GiottoClass::createGiottoPolygon(sq, name = "nucleus", verbose = FALSE)
        g <- suppressWarnings(suppressMessages(GiottoClass::addGiottoPolygons(g, list(nuc))))
        locs <- GiottoClass::createSpatLocsObj(data.frame(x = runif(40), y = runif(40),
            cell_ID = ids), spat_unit = "nucleus", name = "raw", verbose = FALSE)
        suppressWarnings(suppressMessages(GiottoClass::setGiotto(g, locs, verbose = FALSE)))
    }
    mg <- suppressWarnings(suppressMessages(GiottoClass::createGiottoMulti(
        list(a = sample("a"), b = sample("b")))))
    out <- suppressWarnings(suppressMessages(Giotto::filterGiotto(mg,
        expression_threshold = 1, feat_det_in_min_cells = 1, min_det_feats_per_cell = 1,
        verbose = FALSE)))
    expect_length(GiottoClass::spatIDs(out), 80L)
})
