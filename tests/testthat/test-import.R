# Importing a dataset into a new project (adr/0034)

ask <- function(v, ...) get("private", v$.__enclos_env__)$ask(list(...), function(r) NULL)

skip_no_giotto <- function() {
    skip_if_not_installed("Giotto")
    skip_if_not_installed("GiottoDisk")
}

field <- function(form, key) Filter(function(f) f$key == key, form$fields)[[1L]]

test_that("detection fills the form from Giotto's Xenium reader", {
    skip_no_giotto()
    d <- fake_xenium()
    base <- tempfile("base")
    dir.create(base)
    f <- .import_detect("xenium", d, base, "t")
    expect_identical(f$dir, normalizePath(d))
    expect_null(f$problem)
    expect_identical(field(f, "transcript_path")$value,
        file.path(normalizePath(d), "transcripts.parquet"))
    expect_true(field(f, "transcript_path")$info$exists)
    b <- field(f, "bounds_path")$value
    expect_identical(vapply(b, `[[`, "", "name"), c("cell", "nucleus"))
    im <- field(f, "load_images")$value
    expect_identical(vapply(im, `[[`, "", "name"), c("dapi", "18s"))
    al <- field(f, "load_aligned_images")$value
    expect_identical(al[[1L]]$name, "he")
    expect_identical(field(f, "feat_type")$value[[1L]]$feat_type, "rna")
    expect_identical(field(f, "qv_threshold")$value, 20)
    labels <- vapply(f$info, `[[`, "", "label")
    expect_true(all(c("Run", "Cells", "Pixel size") %in% labels))
    # the parent folder's name for a folder named outs
    expect_identical(f$project, file.path(base, basename(dirname(d))))
    # a folder's status has no size: nothing walks it
    expect_null(.import_path_info(d)$size)
    expect_true(.import_path_info(d)$dir)
    expect_identical(field(f, "transcript_path")$info$size, file.size(file.path(d, "transcripts.parquet")))
    expect_identical(field(f, "transcript_path")$pick, list("file", "folder"))
    # the aligned H&E found beside it is the one argument as detected
    expect_match(f$code, "load_aligned_images = list\\(he = c\\(")
    expect_match(f$code, "backend = src")
})

test_that("detection stops with the reader's error", {
    skip_no_giotto()
    d <- fake_xenium()
    unlink(file.path(d, "cell_feature_matrix.h5"))
    expect_error(.import_detect("xenium", d, tempdir(), "t"), "Giotto could not read")
    expect_error(.import_detect("visium", d, tempdir(), "t"), "`platform` must be one of")
    expect_error(.import_detect("xenium", file.path(d, "nope"), tempdir(), "t"), "no folder")
})

test_that("only values that differ from the reader's defaults become arguments", {
    skip_no_giotto()
    d <- fake_xenium()
    unlink(file.path(dirname(d), "slide_he_imagealignment.csv"))
    f <- .import_detect("xenium", d, tempdir(), "t")
    expect_identical(.import_form_args(f, list(), "t"), list())
    # the form's values sent back as the page sends them (with path info)
    vals <- lapply(stats::setNames(f$fields, vapply(f$fields, `[[`, "", "key")), `[[`, "value")
    expect_identical(.import_form_args(f, vals, "t"), list())

    im <- field(f, "load_images")$value
    im[[2L]]$on <- FALSE
    a <- .import_form_args(f, list(load_images = im, qv_threshold = 30), "t")
    expect_identical(a$qv_threshold, 30)
    expect_identical(a$load_images, list(dapi = im[[1L]]$path))

    b <- field(f, "bounds_path")$value
    b[[2L]]$on <- FALSE
    expect_identical(.import_form_args(f, list(bounds_path = b), "t")$bounds_path,
        list(cell = "cell"))
    b[[1L]]$path <- file.path(d, "cells.parquet")
    expect_identical(.import_form_args(f, list(bounds_path = b), "t")$bounds_path,
        list(cell = file.path(d, "cells.parquet")))
    a <- .import_form_args(f, list(bounds_path = list(), load_images = list()), "t")
    expect_true("bounds_path" %in% names(a) && is.null(a$bounds_path))
    expect_true("load_images" %in% names(a) && is.null(a$load_images))

    ft <- list(list(feat_type = "rna", keywords = ""), list(feat_type = "neg", keywords = "NegControl, Blank"))
    a <- .import_form_args(f, list(feat_type = ft), "t")
    expect_identical(a$feat_type, c("rna", "neg"))
    expect_identical(a$split_keyword, list(c("NegControl", "Blank")))

    expect_identical(.import_form_args(f, list(load_cellmeta = TRUE), "t"),
        list(load_cellmeta = TRUE))
    expect_error(.import_form_args(f, list(load_transcripts = "yes"), "t"), "true or false")
    expect_error(.import_form_args(f, list(expression_path = file.path(d, "nope.h5")), "t"),
        "no file")
    expect_error(.import_form_args(f, list(expression_path = ""), "t"), "turn off `load_expression`")
    expect_identical(.import_form_args(f, list(expression_path = "", load_expression = FALSE), "t"),
        list(load_expression = FALSE))
    expect_error(.import_form_args(f, list(feat_type = list(list(feat_type = "rna",
        keywords = "x"))), "t"), "first row takes no keywords")
    expect_error(.import_form_args(f, list(qv_threshold = -1), "t"), "at least 0")
    expect_error(.import_form_args(f, list(nope = 1), "t"), "unknown field")
})

test_that("MERSCOPE: detection fills the form from Giotto's reader", {
    skip_no_giotto()
    d <- normalizePath(fake_merscope())
    f <- .import_detect("merscope", d, NULL, "t")
    expect_null(f$problem)
    expect_identical(f$label, "MERSCOPE")
    expect_identical(field(f, "transcript_path")$value, file.path(d, "detected_transcripts.parquet"))
    expect_identical(field(f, "bounds_path")$value, file.path(d, "cell_boundaries.parquet"))
    expect_identical(field(f, "bounds_path")$pick, list("file", "folder"))
    expect_identical(field(f, "expression_path")$value, file.path(d, "cell_by_gene.csv"))
    im <- field(f, "load_images")$value
    expect_identical(vapply(im, `[[`, "", "name"), "DAPI_z3")
    expect_false(im[[1L]]$on)
    expect_null(field(f, "score_threshold")$value)
    expect_true(field(f, "score_threshold")$optional)
    expect_identical(field(f, "split_keyword")$value, "Blank")
    labels <- vapply(f$info, `[[`, "", "label")
    expect_true(all(c("Region", "Experiment", "Panel", "FOVs", "Images") %in% labels))
    # as detected, the folder is the one argument
    expect_match(f$code, "createGiottoMerscopeObject(\n    merscope_dir = ", fixed = TRUE)
    expect_false(grepl("polygon_format", f$code, fixed = TRUE))
    # the experiment folder: a region folder is asked for
    expect_error(.import_detect("merscope", dirname(d), NULL, "t"), "choose a region folder: region_R1")
})

test_that("MERSCOPE: only values that differ from the reader's defaults become arguments", {
    skip_no_giotto()
    d <- normalizePath(fake_merscope())
    f <- .import_detect("merscope", d, NULL, "t")
    expect_identical(.import_form_args(f, list(), "t"), list())
    expect_identical(.import_form_args(f, list(score_threshold = 1.5,
        split_keyword = "Blank, Unassigned", load_cellmeta = TRUE), "t"),
        list(load_cellmeta = TRUE, score_threshold = 1.5, split_keyword = c("Blank", "Unassigned")))
    # a folder of boundaries is HDF5; another parquet file is passed
    dir.create(file.path(d, "cell_boundaries"))
    expect_identical(.import_form_args(f, list(bounds_path = file.path(d, "cell_boundaries")), "t"),
        list(polygon_format = "hdf5"))
    other <- file.path(d, "cb2.parquet")
    writeLines("x", other)
    expect_identical(.import_form_args(f, list(bounds_path = other), "t"), list(bounds_path = other))
    im <- field(f, "load_images")$value
    im[[1L]]$on <- TRUE
    expect_identical(.import_form_args(f, list(load_images = im), "t")$load_images,
        list(DAPI_z3 = file.path(d, "images", "mosaic_DAPI_z3.tif")))
    expect_error(.import_form_args(f, list(load_transcripts = FALSE, load_expression = FALSE), "t"),
        "load the transcripts")
    expect_error(.import_form_args(f, list(score_threshold = -1), "t"), "at least 0")
    expect_error(.import_form_args(f, list(split_keyword = " , "), "t"), "at least one keyword")
    expect_error(.import_form_args(f, list(bounds_path = ""), "t"), "no cell boundaries")
    expect_error(.import_form_args(f, list(nope = 1), "t"), "unknown field")
})

test_that("the checklist of steps follows the form and the reader's arguments", {
    skip_no_giotto()
    d <- normalizePath(fake_merscope())
    f <- .import_detect("merscope", d, NULL, "t")
    ids <- function(s) vapply(s, `[[`, "", "id")
    expect_identical(ids(.import_merscope_steps(f, list())),
        c("transcripts", "polygons:cell", "expression"))
    expect_identical(ids(.import_merscope_steps(f, list(load_transcripts = FALSE,
        load_cellmeta = TRUE, load_images = list(DAPI_z3 = "/x.tif")))),
        c("polygons:cell", "expression", "cellmeta", "image:DAPI_z3"))
    x <- normalizePath(fake_xenium())
    fx <- .import_detect("xenium", x, NULL, "t")
    expect_identical(ids(.import_xenium_steps(fx, list())),
        c("transcripts", "polygons:cell", "polygons:nucleus", "expression", "featmeta",
            "image:dapi", "image:18s"))
    s <- .import_xenium_steps(fx, list(bounds_path = NULL, load_images = NULL,
        load_aligned_images = list(he = c("/a.tif", "/a.csv"))))
    expect_identical(ids(s), c("transcripts", "expression", "featmeta", "aligned:he", "spatlocs"))
    expect_identical(s[[4L]]$label, "Aligned image: he")
})

test_that("the step tracker writes the checklist beside the progress file", {
    pf <- tempfile()
    assign(".lens_progress_file", pf, envir = globalenv())
    on.exit(rm(".lens_progress_file", envir = globalenv()), add = TRUE)
    read <- function() .read_steps(paste0(pf, ".steps"))
    states <- function() vapply(read()$steps, function(s) paste(s$id, s$state), "")
    tr <- .lens_step_tracker(list(list(id = "project", label = "P"), list(id = "transcripts",
        label = "T"), list(id = "image:x", label = "I"), list(id = "snapshot", label = "S")))
    tr$set("project", state = "running")
    tr$set("project", state = "done")
    tr$step("transcripts", "Transcripts", "start")
    tr$count(3, 12)
    s <- read()$steps[[2L]]
    expect_identical(c(s$state, s$done, s$total), c("running", "3", "12"))
    tr$step("transcripts", "Transcripts", "done")
    tr$step("polygons:cell", "Polygons: cell", "start")
    expect_identical(states(), c("project done", "transcripts done", "image:x pending",
        "polygons:cell running", "snapshot pending"))
    tr$log("a message")
    tr$step("polygons:cell", "Polygons: cell", "done")
    tr$set("snapshot", state = "running")
    tr$set("snapshot", state = "done")
    tr$finish(TRUE)
    # a planned step that never started is dropped
    expect_identical(states(), c("project done", "transcripts done", "polygons:cell done",
        "snapshot done"))
    expect_identical(unlist(read()$log), "a message")
    s <- read()$steps[[2L]]
    expect_true(s$ended >= s$started)

    # a failure marks the running step; no step reported: the rest are done
    tr <- .lens_step_tracker(list(list(id = "a", label = "A"), list(id = "b", label = "B")))
    tr$set("a", state = "running")
    tr$finish(FALSE)
    expect_identical(states(), c("a error", "b pending"))
    tr <- .lens_step_tracker(list(list(id = "a", label = "A"), list(id = "b", label = "B")))
    tr$finish(TRUE)
    expect_identical(states(), c("a done", "b done"))
})

test_that("a project folder is new or empty, local, in a folder that exists", {
    base <- tempfile("base")
    dir.create(base)
    expect_identical(.import_project_check(file.path(base, "p"), "t"),
        normalizePath(file.path(base, "p"), mustWork = FALSE))
    dir.create(file.path(base, "empty"))
    expect_no_error(.import_project_check(file.path(base, "empty"), "t"))
    dir.create(file.path(base, "full"))
    writeLines("x", file.path(base, "full", "a"))
    expect_error(.import_project_check(file.path(base, "full"), "t"), "not empty")
    expect_error(.import_project_check(file.path(base, "full", "a"), "t"), "is a file")
    expect_error(.import_project_check(file.path(base, "no", "p"), "t"), "no folder")
    expect_error(.import_project_check(NA_character_, "t"), "must be a folder path")
    # a GiottoDisk project without snapshots takes a dataset; a new project only an empty folder
    if (requireNamespace("GiottoDisk", quietly = TRUE)) {
        pr <- file.path(base, "proj")
        dir.create(pr)
        suppressMessages(GiottoDisk::sourceCreate(pr))
        expect_identical(.import_project_check(pr, "t"), normalizePath(pr))
        expect_error(.import_project_check(pr, "t", empty = TRUE), "not empty")
    }
    expect_identical(.cloud_synced(c("/Users/a/Library/CloudStorage/GoogleDrive-x/p",
        "/Users/a/OneDrive - BU/p", "C:\\Users\\a\\OneDrive\\p", "/Users/a/Dropbox/p",
        "/Users/a/Documents/p", "/Users/a/OneDriveNot")), c(TRUE, TRUE, TRUE, TRUE, FALSE, TRUE))

    # a name taken: _2, _3...
    d <- file.path(base, "full")
    expect_identical(.import_default_project(file.path(tempdir(), "full"), base),
        file.path(base, "full_2"))
    expect_identical(.import_default_project(file.path(tempdir(), "my run (1)"), base),
        file.path(base, "my_run_1"))
    expect_identical(.import_snapshot_check("imported", "t"), "imported")
    expect_error(.import_snapshot_check("a b", "t"), "`snapshot` must be")
})

test_that("the default folder: preference, else the fallback, else none and a folder is asked for", {
    withr::local_options(GiottoLens.preferences_file = tempfile(fileext = ".json"))
    expect_identical(.import_base("/x"), "/x")
    expect_null(.import_base())
    expect_identical(.import_default_project("/d/run1", NULL), "")
    expect_error(.import_project_check("", "t"), "give a folder for the new project, or set preference `import_dir`")
    expect_match(.import_code(list(fun = "createGiottoXeniumObject", dir_arg = "xenium_dir"), "/d",
        list(), "", "imported", NULL), "sourceCreate(\"<project folder>\")", fixed = TRUE)
    lens_preferences(import_dir = "/data/projects")
    expect_identical(.import_base("/x"), "/data/projects")
})

test_that("the R code passes the arguments given and saves a snapshot", {
    spec <- list(platform = "xenium", fun = "createGiottoXeniumObject", dir_arg = "xenium_dir")
    code <- .import_code(spec, "/d", list(qv_threshold = 30, load_images = NULL), "/p", "imported",
        "first")
    expect_identical(strsplit(code, "\n")[[1L]], c(
        "GiottoDisk::setArtifactDumpDir(\"/p\")",
        "src <- GiottoDisk::sourceCreate(\"/p\")",
        "g <- Giotto::createGiottoXeniumObject(",
        "    xenium_dir = \"/d\",",
        "    qv_threshold = 30,",
        "    load_images = NULL,",
        "    backend = src",
        ")",
        paste0("GiottoDisk::snapshotSave(src, g, name = \"imported\", description = \"first\", ",
            "extra = list(platform = \"xenium\"))")))
    expect_error(.import_args_check(list(fun = "createGiottoXeniumObject", dir_arg = "xenium_dir"),
        list(nope = 1), "t"), "not an argument of Giotto::createGiottoXeniumObject")
})

test_that("a failed import removes what it wrote, and only that", {
    p <- tempfile("proj")
    before <- .import_project_state(p)
    expect_null(before)
    dir.create(file.path(p, "giottosave"), recursive = TRUE)
    .import_cleanup(p, before)
    expect_false(dir.exists(p))
    # a project made before: its giottodir.json comes back as it was
    dir.create(p)
    writeLines("{}", file.path(p, "giottodir.json"))
    before <- .import_project_state(p)
    dir.create(file.path(p, "x"))
    writeLines("{\"a\": 1}", file.path(p, "giottodir.json"))
    .import_cleanup(p, before)
    expect_identical(list.files(p, all.files = TRUE, no.. = TRUE), "giottodir.json")
    expect_identical(readLines(file.path(p, "giottodir.json")), "{}")
})

test_that("the page's paths come from dialogs: new project, detect, code; refused while an import runs", {
    skip_no_giotto()
    d <- normalizePath(fake_xenium())
    proj <- tempfile("proj")
    dir.create(proj)
    proj <- normalizePath(proj)
    pick <- proj
    withr::local_options(GiottoLens.dialog = function(kind, caption, path) pick)
    withr::local_options(GiottoLens.preferences_file = tempfile(fileext = ".json"))
    withr::local_options(GiottoLens.recent_projects = tempfile(fileext = ".json"))
    v <- launch_lens(open = FALSE)
    on.exit(v$close(), add = TRUE)
    # a new project: the folder picked, made a GiottoDisk project
    expect_identical(ask(v, op = "new_project")$data$path, proj)
    expect_true(file.exists(file.path(proj, "giottodir.json")))
    expect_true(ask(v, op = "snapshots", path = proj)$data$browse)
    # a folder holding files is not a new project
    full <- tempfile("full")
    dir.create(full)
    writeLines("x", file.path(full, "a"))
    pick <- normalizePath(full)
    expect_error(ask(v, op = "new_project"), "not empty")
    # a folder not picked in a dialog is refused; there is no path status
    expect_error(ask(v, op = "import_detect", platform = "xenium", dir = d), "Choose button")
    expect_identical(ask(v, op = "import_paths", paths = list(d))$error, "unknown request")
    pick <- d
    p <- ask(v, op = "browse", purpose = "dataset")$data
    expect_identical(p$path, d)
    expect_true(p$info$dir)
    f <- ask(v, op = "import_detect", platform = "xenium", dir = d)$data
    expect_identical(f$platform, "xenium")
    code <- ask(v, op = "import_code", platform = "xenium", dir = d, project = proj,
        values = list(qv_threshold = 25), snapshot = "s1")$data$code
    expect_match(code, "qv_threshold = 25")
    expect_match(code, "name = \"s1\"")
    expect_match(code, proj, fixed = TRUE)
    # a path neither in the form nor picked is refused before it is read
    expect_error(ask(v, op = "import_code", platform = "xenium", dir = d,
        values = list(gene_panel_json_path = "/no/such.json")), "/no/such.json: choose files")
    expect_error(ask(v, op = "import_code", platform = "xenium", dir = d,
        values = list(load_images = list(list(name = "x", path = "/etc/hosts")))), "choose files")
    # a file picked in a dialog is taken
    other <- tempfile(fileext = ".json")
    writeLines("{}", other)
    pick <- normalizePath(other)
    p <- ask(v, op = "browse", purpose = "file", from = d)$data
    code <- ask(v, op = "import_code", platform = "xenium", dir = d, project = proj,
        values = list(gene_panel_json_path = p$path))$data$code
    expect_match(code, p$path, fixed = TRUE)
    # the project must be a GiottoDisk project
    expect_error(ask(v, op = "import_code", platform = "xenium", dir = d, project = full),
        "not a GiottoDisk project")
    # a cancelled dialog picks nothing
    pick <- NULL
    expect_null(ask(v, op = "browse", purpose = "dataset")$data$path)
    expect_null(ask(v, op = "new_project")$data$path)
    priv <- get("private", v$.__enclos_env__)
    priv$import_job <- 99L
    expect_error(ask(v, op = "import_run", platform = "xenium", dir = d, project = proj),
        "an import is running")
})

# A real Xenium folder: GIOTTOLENS_XENIUM_DIR. Runs the import job, opens the
# snapshot and starts Preprocessing.
test_that("import_dataset() imports a Xenium folder and opens it", {
    skip_no_giotto()
    skip_on_cran()
    dir <- Sys.getenv("GIOTTOLENS_XENIUM_DIR")
    skip_if(!nzchar(dir), "GIOTTOLENS_XENIUM_DIR not set")
    proj <- tempfile("xen_proj")
    on.exit(unlink(proj, recursive = TRUE), add = TRUE)
    v <- launch_lens(open = FALSE)
    on.exit(v$close(discard = TRUE), add = TRUE)
    r <- v$import_dataset(dir, project = proj, load_images = NULL, analyze = TRUE)
    expect_identical(r$path, normalizePath(proj))
    expect_match(r$code, "load_images = NULL")
    priv <- get("private", v$.__enclos_env__)
    expect_true(priv$loaded)
    expect_gt(length(priv$cell_ids), 0L)
    info <- GiottoDisk::snapshotInfo(priv$project)
    expect_identical(info$creator[info$name == "imported"], "GiottoLens")
    # analyze = TRUE: Preprocessing starts once the snapshot is shown
    expect_true(pump_until(function() !is.null(priv$lens_analysis), 120))
    expect_true(get("private", priv$lens_analysis$.__enclos_env__)$started)
    expect_null(priv$analyze_next)
})
