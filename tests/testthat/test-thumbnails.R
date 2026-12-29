# Thumbnails of a project's objects (adr/0048)

thumb_png <- function() {
    f <- tempfile(fileext = ".png")
    grDevices::png(f, 4, 2); graphics::par(mar = rep(0, 4)); graphics::plot.new(); grDevices::dev.off()
    readBin(f, "raw", file.size(f))
}

test_that("only a PNG is kept, under its snapshot's tag", {
    skip_no_giotto()
    path <- tempfile("thumb")
    on.exit(unlink(path, recursive = TRUE), add = TRUE)
    src <- suppressMessages(GiottoDisk::sourceCreate(path))
    f <- .thumb_write(src, "a.x", thumb_png())
    expect_identical(basename(f), "a.x.png")
    # None at all is no file, not ".png"
    expect_identical(.thumb_file(src, character()), character())
    expect_identical(list.files(.thumb_dir(src)), "a.x.png")
    expect_error(.thumb_write(src, "b.x", charToRaw("<svg></svg>")), "must be a PNG")
    expect_match(.thumb_url(f), "^data:image/png;base64,iVBOR")
})

test_that("one is drawn per object without any, and those of deleted snapshots go", {
    skip_no_giotto()
    d <- datasets_dir("atera_mini_tiny")
    path <- tempfile("thumbs")
    suppressMessages(GiottoDisk::sourceCreate(path))
    on.exit(unlink(path, recursive = TRUE), add = TRUE)
    spec <- .import_spec("atera", "t")
    for (s in c("one", "two"))
        suppressWarnings(suppressMessages(.jw_import(spec$fun, list(atera_dir = d), path, s,
            NULL, 1L, "RDS", platform = "atera")))
    src <- .project_source(path, "t")
    g <- suppressMessages(GiottoClass::loadGiotto(path, name = "one"))
    suppressMessages(GiottoDisk::snapshotSave(src, g, name = "one_b", verbose = FALSE))
    two <- suppressMessages(GiottoClass::loadGiotto(path, name = "two"))
    both <- suppressWarnings(suppressMessages(GiottoClass::createGiottoMulti(list(one = g, two = two))))
    suppressWarnings(suppressMessages(GiottoDisk::snapshotSave(src, both, name = "both", verbose = FALSE)))

    # One per object, the newest version; not the combined object's parts
    todo <- .thumbs(src)$missing
    expect_setequal(todo, c("one_b", "two", "both"))
    files <- .thumb_file(src, names(todo))
    expect_identical(.jw_thumbs(src@path, unname(todo), files, .thumb_size), files)
    t <- .thumbs(src)
    expect_length(t$missing, 0L)
    expect_setequal(names(t$files), names(todo))
    skip_if_not_installed("png")
    for (f in files) {
        p <- png::readPNG(f)
        expect_identical(dim(p)[2:1], .thumb_size)
        # Cells on black (13 of them: a square each)
        expect_gt(mean(p[, , 1] > 0.2), 0.005)
        expect_lt(mean(p[, , 1] > 0.2), 0.1)
    }

    GiottoDisk::snapshotDelete(src, "two")
    expect_false(any(grepl("^two", basename(.thumbs(src)$files))))
    expect_false(any(grepl("^two", list.files(.thumb_dir(src)))))

    # What the page says of each object
    s <- .project_snapshots(src)
    s <- stats::setNames(s, vapply(s, `[[`, "", "name"))
    expect_identical(s$one$dataset$platform, "atera")
    expect_gt(s$one$cells, 0)
    expect_equal(s$both$cells, s$one$cells * 2)
})
