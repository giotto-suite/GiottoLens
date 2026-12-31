# A small object for the workflow's tests: 600 cells on a grid in three bands, each
# band a cell type with its own ten marker genes, 60 genes in all, raw counts,
# in a project (GiottoDisk). Small enough for every step of Preprocessing to run
# in seconds, with clusters the steps find.
lens_analysis_fixture <- local({
    fx <- NULL
    function() {
        testthat::skip_if_not_installed("GiottoClass")
        testthat::skip_if_not_installed("GiottoDisk")
        testthat::skip_if_not_installed("Giotto")
        if (!is.null(fx)) return(fx)
        grid <- expand.grid(col = 0:29, row = 0:19)
        ids <- sprintf("c%03d", seq_len(nrow(grid)))
        type <- c("A", "B", "C")[1L + (grid$col %/% 10L)]
        genes <- sprintf("gene%02d", 1:60)
        set.seed(7)
        rate <- matrix(1, 60L, length(ids))
        for (k in 1:3) rate[(k - 1L) * 10L + 1:10, type == c("A", "B", "C")[k]] <- 12
        m <- matrix(stats::rpois(length(rate), rate), 60L, dimnames = list(genes, ids))
        xy <- data.frame(sdimx = grid$col * 10, sdimy = -grid$row * 10, cell_ID = ids)
        g <- sw(GiottoClass::giotto())
        g <- sw(GiottoClass::setGiotto(g, GiottoClass::createExprObj(
            Matrix::Matrix(m, sparse = TRUE), spat_unit = "cell", feat_type = "rna",
            name = "raw"), verbose = FALSE))
        g <- sw(GiottoClass::setGiotto(g, GiottoClass::createSpatLocsObj(
            xy, spat_unit = "cell", name = "raw", verbose = FALSE), verbose = FALSE))
        meta <- data.frame(cell_ID = ids, band = type)
        g <- sw(GiottoClass::setGiotto(g, GiottoClass::createCellMetaObj(
            meta, spat_unit = "cell", feat_type = "rna", verbose = FALSE), verbose = FALSE))
        fx <<- list(g = .fixture_project(g), mem = g, xy = xy, meta = meta,
            markers = list(A = genes[1:10], B = genes[11:20], C = genes[21:30]))
        fx
    }
})
