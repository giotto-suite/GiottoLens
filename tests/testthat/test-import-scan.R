# Several datasets at once: the technology from marker files, a folder
# scanned for the datasets in it (.import_scan())

touch <- function(...) {
    p <- file.path(...)
    dir.create(dirname(p), recursive = TRUE, showWarnings = FALSE)
    file.create(p)
    p
}

test_that("a dataset's technology is told by the files only its output has", {
    root <- withr::local_tempdir()
    touch(root, "x", "experiment.xenium")
    touch(root, "a", "experiment.spatial")
    touch(root, "m", "detected_transcripts.parquet")
    touch(root, "c", "S0_fov_positions_file.csv.gz")
    touch(root, "hd", "binned_outputs", "square_008um", "x")
    touch(root, "v", "outs", "spatial", "tissue_positions.csv")
    touch(root, "s", "feature_expression", "C1.cellbin.gef")
    touch(root, "none", "notes.txt")
    p <- function(d) .import_scan_platform(file.path(root, d))
    expect_equal(p("x"), "xenium")
    expect_equal(p("a"), "atera")
    expect_equal(p("m"), "merscope")
    expect_equal(p("c"), "cosmx")
    expect_equal(p("hd"), "visiumhd")
    expect_equal(p("v"), "visium")
    expect_equal(p("s"), "stereoseq")
    expect_null(p("none"))
})

test_that("a scan finds datasets in folders, not inside a dataset", {
    root <- withr::local_tempdir()
    touch(root, "run1", "S1_outs", "experiment.xenium")
    touch(root, "run1", "S1_outs", "nested", "experiment.xenium")
    touch(root, "run1", "S2_outs", "experiment.xenium")
    touch(root, "merscope", "exp", "region_R1", "cell_by_gene.csv")
    touch(root, ".hidden", "experiment.xenium")
    touch(root, "a", "b", "c", "d", "e", "experiment.xenium")   # deeper than 3
    r <- .import_scan(root, "test")
    dirs <- vapply(r$datasets, function(d) d$dir, "")
    rel <- sort(substring(dirs, nchar(r$dir) + 2L))
    expect_equal(rel, c("merscope/exp/region_R1", "run1/S1_outs", "run1/S2_outs"))
    expect_setequal(vapply(r$datasets, function(d) d$platform, ""), c("xenium", "merscope"))
    one <- .import_scan(file.path(root, "run1", "S2_outs"), "test")
    expect_length(one$datasets, 1L)
    expect_equal(one$datasets[[1L]]$dir, one$dir)
    expect_error(.import_scan(file.path(root, "nope"), "test"), "no folder")
})

test_that("a dataset found through a link is given as R checks it, link followed", {
    root <- withr::local_tempdir()
    real <- withr::local_tempdir()
    touch(real, "S1", "experiment.xenium")
    file.symlink(file.path(real, "S1"), file.path(root, "linked"))
    r <- .import_scan(root, "test")
    expect_length(r$datasets, 1L)
    expect_equal(r$datasets[[1L]]$dir, normalizePath(file.path(real, "S1")))
    expect_equal(r$datasets[[1L]]$dir, .import_dir_check(file.path(root, "linked"), "test"))
})
