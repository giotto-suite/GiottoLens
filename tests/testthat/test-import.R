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
    # the project is named for the run in experiment.xenium
    expect_identical(f$name, "run_1")
    expect_identical(f$name_source, "experiment.xenium: run_name")
    expect_identical(f$details$run_name, "run 1")
    expect_null(f$description)
    expect_identical(f$project, file.path(base, "run_1"))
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
    expect_error(.import_detect("slideseq", d, tempdir(), "t"), "`platform` must be one of")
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
    expect_identical(f$name, "colon_1_region_R1")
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

test_that("the sample's name comes from the run's files, else the dataset folder's name", {
    # Xenium: region_name, else run_name; the run's details
    d <- fake_xenium()
    s <- .import_sample("xenium", d)
    expect_identical(s$name, "run_1")
    expect_identical(s$source, "experiment.xenium: run_name")
    jsonlite::write_json(list(run_name = "Human_Breast_S1_Top", region_name = "S1 Top",
        run_start_time = "2024-11-27T22:16:00Z", slide_id = "0088486", cassette_name = "",
        preservation_method = "ffpe", instrument_sn = "XETG00253", num_cells = 1234L),
        file.path(d, "experiment.xenium"), auto_unbox = TRUE)
    s <- .import_sample("xenium", d)
    expect_identical(s$name, "S1_Top")
    expect_identical(s$source, "experiment.xenium: region_name")
    expect_identical(s$details, list(run_name = "Human_Breast_S1_Top", region_name = "S1 Top",
        run_start_time = "2024-11-27T22:16:00Z", slide_id = "0088486",
        preservation_method = "ffpe", instrument_sn = "XETG00253"))
    # Atera: the same from experiment.spatial
    a <- tempfile("atera")
    dir.create(a)
    jsonlite::write_json(list(run_name = "run_01", slide_name = "slide_01", region_name = "region_01",
        slide_id = 111111L, sample_type = "ffpe"), file.path(a, "experiment.spatial"), auto_unbox = TRUE)
    s <- .import_sample("atera", a)
    expect_identical(s$name, "region_01")
    expect_identical(s$source, "experiment.spatial: region_name")
    expect_identical(s$details, list(run_name = "run_01", region_name = "region_01",
        slide_id = "111111", slide_name = "slide_01", sample_type = "ffpe"))
    # recorded on the snapshot, with the platform, and in the R code
    expect_identical(.import_extra(list(platform = "atera"), a)[1:2],
        list(platform = "atera", run_name = "run_01"))
    expect_match(.import_code(list(platform = "atera", fun = "createGiottoAteraObject",
        dir_arg = "atera_dir"), a, list(), "/p", "imported", NULL),
        "extra = list(platform = \"atera\", run_name = \"run_01\"", fixed = TRUE)
    # MERSCOPE: experimentName and the region; experimentDescription
    m <- fake_merscope()
    jsonlite::write_json(list(experimentName = "colon 1", experimentDescription = "Block 7\nslice 2\n"),
        file.path(dirname(m), "experiment.json"), auto_unbox = TRUE)
    s <- .import_sample("merscope", m)
    expect_identical(s$name, "colon_1_region_R1")
    expect_identical(s$description, "Block 7\nslice 2")
    expect_identical(s$details, list(experiment_name = "colon 1", region_name = "region_R1"))
    # CosMx: Run_Tissue_name of the metadata file's first row, else Run_name
    cx <- tempfile("cosmx")
    dir.create(cx)
    con <- gzfile(file.path(cx, "S0_metadata_file.csv.gz"), "w")
    writeLines(c("fov,cell_ID,Run_name,Run_Tissue_name", "1,1,Run0,colon S0"), con)
    close(con)
    expect_identical(.import_sample("cosmx", cx)$name, "colon_S0")
    expect_identical(.import_sample("cosmx", cx)$details,
        list(run_name = "Run0", tissue_name = "colon S0"))
    writeLines(c("fov,cell_ID,Run_name", "1,1,Run0"), file.path(cx, "S0_metadata_file.csv"))
    unlink(file.path(cx, "S0_metadata_file.csv.gz"))
    expect_identical(.import_sample("cosmx", cx)$name, "Run0")
    # Visium HD: Sample ID of metrics_summary.csv, in outs or the folder given
    v <- file.path(tempfile("vhd"), "outs")
    dir.create(v, recursive = TRUE)
    writeLines(c("Sample ID,Number of Reads", "Visium_HD_Human_Colon,100"),
        file.path(v, "metrics_summary.csv"))
    expect_identical(.import_sample("visiumhd", v)$name, "Visium_HD_Human_Colon")
    expect_identical(.import_sample("visiumhd", dirname(v))$name, "Visium_HD_Human_Colon")
    expect_identical(.import_sample("visiumhd", v)$source, "metrics_summary.csv: Sample ID")
    # Visium: the same, also in a file named for the sample
    vs <- tempfile("visium")
    dir.create(vs)
    writeLines(c("Sample ID,Number of Spots Under Tissue", "CytAssist_FFPE_Skin,3458"),
        file.path(vs, "CytAssist_FFPE_Skin_metrics_summary.csv"))
    s <- .import_sample("visium", vs)
    expect_identical(s$name, "CytAssist_FFPE_Skin")
    expect_identical(s$source, "CytAssist_FFPE_Skin_metrics_summary.csv: Sample ID")
    # Stereo-seq: the chip's serial number
    st <- tempfile("stereo")
    dir.create(file.path(st, "feature_expression"), recursive = TRUE)
    writeLines("x", file.path(st, "feature_expression", "C04687E314.tissue.gef"))
    expect_identical(.import_sample("stereoseq", st)$name, "C04687E314")
    # none in the files, or files that cannot be read: the folder's name
    e <- file.path(tempfile(), "my run (1)")
    dir.create(e, recursive = TRUE)
    expect_identical(.import_sample("atera", e), list(name = "my_run_1", source = "folder name",
        description = NULL, details = list()))
    writeLines("{ not json", file.path(e, "experiment.spatial"))
    expect_identical(.import_sample("atera", e)$name, "my_run_1")
    expect_identical(.import_sample("cosmx", e)$name, "my_run_1")
})

test_that("Visium HD details: from binned_outputs, the outs folder or the output folder holding it", {
    run <- tempfile("vhd_run")
    dir.create(file.path(run, "outs", "binned_outputs", "square_008um"), recursive = TRUE)
    dir.create(file.path(run, "outs", "binned_outputs", "square_016um"))
    dir.create(file.path(run, "outs", "segmented_outputs"))
    for (d in c(run, file.path(run, "outs"), file.path(run, "outs", "binned_outputs"))) {
        i <- .import_visiumhd_info(d, file.path(run, "outs", "binned_outputs", "square_008um"))
        v <- stats::setNames(vapply(i, `[[`, "", "value"), vapply(i, `[[`, "", "label"))
        expect_identical(v[["Bins"]], "8, 16 \u00b5m")
        expect_identical(v[["Folder"]], "square_008um")
        expect_identical(v[["Segmentation"]], "segmented_outputs")
    }
})

test_that("Visium HD bin sizes: the square_<size>um folders found, else 2, 8 and 16", {
    bo <- file.path(tempfile("vhd"), "outs", "binned_outputs")
    dir.create(file.path(bo, "square_016um"), recursive = TRUE)
    dir.create(file.path(bo, "square_002um"))
    expect_identical(.import_visiumhd_sizes(dirname(dirname(bo))), c(2L, 16L))
    expect_identical(.import_visiumhd_sizes(file.path(bo, "square_016um")), c(2L, 8L, 16L))
})

test_that("Visium HD: the output folder and outs are read from binned_outputs", {
    run <- file.path(tempfile("vhd"), "my_run")
    outs <- file.path(run, "outs")
    bo <- file.path(outs, "binned_outputs")
    dir.create(file.path(bo, "square_008um"), recursive = TRUE)
    bo <- normalizePath(bo)
    expect_identical(.import_visiumhd_dir(run), bo)
    expect_identical(.import_visiumhd_dir(outs), bo)
    expect_identical(.import_visiumhd_dir(bo), bo)
    sq <- file.path(bo, "square_008um")
    expect_identical(.import_visiumhd_dir(sq), sq)
    expect_identical(.import_spec("visiumhd", "t")$dir, .import_visiumhd_dir)
    # the sample and project names as from outs
    writeLines(c("Sample ID,Number of Reads", "HD_Colon,100"), file.path(outs, "metrics_summary.csv"))
    expect_identical(.import_sample("visiumhd", bo)$name, "HD_Colon")
    unlink(file.path(outs, "metrics_summary.csv"))
    expect_identical(.import_sample("visiumhd", bo)$name, "my_run")
    expect_identical(.import_project_name(bo), "my_run")
    expect_identical(.import_project_name("/d/sample1/binned_outputs"), "sample1")
})

test_that("project names: cleaned, checked; new projects go in GiottoLens in the home folder", {
    expect_identical(.import_clean_name(" run 1 "), "run_1")
    expect_identical(.import_clean_name("_x  y."), "x_y")
    expect_identical(.import_clean_name(NA_character_), "")
    expect_identical(.import_name_check("S0", "t"), "S0")
    expect_error(.import_name_check("a b", "t"), "the project name must be")
    expect_error(.import_name_check("_a", "t"), "the project name must be")
    expect_error(.import_name_check(NULL, "t"), "the project name must be")
    if (.Platform$OS.type != "windows")
        expect_identical(.default_projects_dir(), file.path(path.expand("~"), "GiottoLens"))
    expect_identical(.import_default_project("/d/run1", "/b", "S0"), file.path("/b", "S0"))
})

test_that("a new project from the page: a name in the default folder or one picked", {
    skip_no_giotto()
    d <- normalizePath(fake_xenium())
    pick <- d
    withr::local_options(GiottoLens.dialog = function(kind, caption, path) pick)
    withr::local_options(GiottoLens.preferences_file = tempfile(fileext = ".json"))
    withr::local_options(GiottoLens.recent_projects = tempfile(fileext = ".json"))
    v <- launch_lens(open = FALSE)
    on.exit(v$close(), add = TRUE)
    expect_identical(ask(v, op = "browse", purpose = "dataset")$data$path, d)
    # without preference import_dir: the default projects folder
    n <- ask(v, op = "import_name", platform = "xenium", dir = d)$data
    expect_identical(n$name, "run_1")
    expect_identical(n$source, "experiment.xenium: run_name")
    expect_identical(n$details$run_name, "run 1")
    expect_identical(n$parent, normalizePath(.default_projects_dir(), mustWork = FALSE))
    # with it: that folder
    base <- tempfile("base")
    dir.create(base)
    base <- normalizePath(base)
    lens_preferences(import_dir = base)
    expect_identical(ask(v, op = "import_name", platform = "xenium", dir = d)$data$parent, base)
    code <- ask(v, op = "import_code", platform = "xenium", dir = d,
        new_project = list(parent = base, name = "run_1"))$data$code
    expect_match(code, file.path(base, "run_1"), fixed = TRUE)
    # a name R does not take, a folder not picked, a folder not empty
    expect_error(ask(v, op = "import_code", platform = "xenium", dir = d,
        new_project = list(parent = base, name = "a b")), "the project name must be")
    expect_error(ask(v, op = "import_code", platform = "xenium", dir = d,
        new_project = list(parent = normalizePath(tempdir()), name = "x")), "Choose button")
    dir.create(file.path(base, "taken"))
    writeLines("x", file.path(base, "taken", "a"))
    expect_error(ask(v, op = "import_code", platform = "xenium", dir = d,
        new_project = list(parent = base, name = "taken")), "not empty")
    expect_error(ask(v, op = "import_code", platform = "xenium", dir = d, new_project = "x"),
        "must be a list of parent and name")
    # the project folder's dialog starts in the default folder, not in one
    # neither picked nor the default
    other <- tempfile("other")
    dir.create(other)
    pick <- normalizePath(other)
    started <- NULL
    withr::local_options(GiottoLens.dialog = function(kind, caption, path) {
        started <<- path
        pick
    })
    expect_identical(ask(v, op = "browse", purpose = "parent", from = base)$data$path, pick)
    expect_identical(started, base)
    unpicked <- tempfile("unpicked")
    dir.create(unpicked)
    ask(v, op = "browse", purpose = "parent", from = normalizePath(unpicked))
    expect_false(identical(started, normalizePath(unpicked)))
    code <- ask(v, op = "import_code", platform = "xenium", dir = d,
        new_project = list(parent = pick, name = "s1"))$data$code
    expect_match(code, file.path(pick, "s1"), fixed = TRUE)
    # the dataset folder must be picked for its name too
    expect_error(ask(v, op = "import_name", platform = "xenium", dir = tempdir()), "Choose button")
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

# ── Atera, CosMx, Visium HD, Stereo-seq ──────────────────────────────────────

test_that("Visium HD and Stereo-seq: the R code calls the import function, then create_gobject()", {
    skip_no_giotto()
    spec <- .import_spec("visiumhd", "t")
    code <- .import_code(spec, "/d", list(bin = 16L, load_transcripts = TRUE), "/p", "imported", NULL)
    expect_match(code, "x <- Giotto::importVisiumHD(\n    visiumhd_dir = \"/d\",\n    bin = 16L,\n    backend = src\n)",
        fixed = TRUE)
    expect_match(code, "g <- x$create_gobject(\n    load_transcripts = TRUE\n)", fixed = TRUE)
    code <- .import_code(.import_spec("stereoseq", "t"), "/d", list(), "/p", "imported", NULL)
    expect_match(code, "g <- x$create_gobject()", fixed = TRUE)
    expect_identical(.import_reader_split(spec, list(bin = 16L, tissue_only = TRUE, load_image = FALSE)),
        list(reader = list(bin = 16L, tissue_only = TRUE), create = list(load_image = FALSE)))
})

test_that("CosMx: feature types follow the control probe names of the expression matrix", {
    default <- list(list(feat_type = "rna", keywords = ""),
        list(feat_type = "negprobes", keywords = "NegPrb"))
    f <- tempfile(fileext = ".csv")
    writeLines("fov,cell_ID,EPCAM,Negative1,Negative2,SystemControl1", f)
    rows <- .import_cosmx_feat(f, default)
    expect_identical(vapply(rows, `[[`, "", "feat_type"), c("rna", "negprobes", "falsecode"))
    expect_identical(vapply(rows, `[[`, "", "keywords"), c("", "Negative", "SystemControl"))
    writeLines("fov,cell_ID,EPCAM", f)
    expect_identical(.import_cosmx_feat(f, default), default)
    expect_identical(.import_cosmx_feat("", default), default)
})

test_that("scalar fields: checked, and arguments only where they differ from the default", {
    form <- list(fields = list(
        .import_field("bin", "Bin", "loading", "number", 8, min = 2),
        .import_field("on", "On", "loading", "bool", TRUE),
        .import_field("kind", "Kind", "loading", "text", "raw"),
        .import_field("p", "P", "files", "path", "")))
    expect_identical(.import_scalar_args(form, list()), list())
    expect_identical(.import_scalar_args(form, list(bin = 16, on = FALSE, kind = " filtered ")),
        list(bin = 16, on = FALSE, kind = "filtered"))
    expect_error(.import_scalar_args(form, list(bin = 1)), "`bin` must be a number of at least 2")
    expect_error(.import_scalar_args(form, list(on = "yes")), "`on` must be true or false")
    expect_error(.import_scalar_args(form, list(p = "/no/such/file")), "`p`: no file /no/such/file")
    expect_error(.import_scalar_args(form, list(p = ""), need = "p"), "`p`: no file; give one")
    expect_error(.import_scalar_args(form, list(other = 1)), "unknown field: other")
})

# The GiottoData datasets atera_mini_tiny, cosmx_mini_colon_wtx,
# visiumhd_mini_crc and stereoseq_mini_mouse_eyeball, unzipped in
# GIOTTOLENS_DATASETS_DIR
datasets_dir <- function(name) {
    base <- Sys.getenv("GIOTTOLENS_DATASETS_DIR")
    skip_if(!nzchar(base), "GIOTTOLENS_DATASETS_DIR not set")
    d <- file.path(base, name)
    inner <- file.path(d, name)
    if (dir.exists(inner)) d <- inner
    skip_if(!dir.exists(d), paste("no", name, "in GIOTTOLENS_DATASETS_DIR"))
    normalizePath(d)
}

test_that("Atera: detection fills the form; as detected, the folder is the one argument", {
    skip_no_giotto()
    d <- datasets_dir("atera_mini_tiny")
    f <- suppressWarnings(.import_detect("atera", d, NULL, "t"))
    expect_null(f$problem)
    expect_identical(f$label, "Atera")
    expect_identical(field(f, "transcript_path")$value, file.path(d, "transcripts.zarr.zip"))
    expect_identical(vapply(field(f, "bounds_path")$value, `[[`, "", "name"), c("cell", "nucleus"))
    expect_length(field(f, "load_images")$value, 4L)
    expect_true("Run" %in% vapply(f$info, `[[`, "", "label"))
    expect_identical(.import_form_args(f, list(), "t"), list())
    expect_match(f$code, "createGiottoAteraObject(\n    atera_dir = ", fixed = TRUE)
    a <- .import_form_args(f, list(qv_threshold = 30, bounds_path = list(
        list(name = "cell", path = file.path(d, "cells.zarr.zip"), on = TRUE))), "t")
    expect_identical(a, list(qv_threshold = 30, bounds_path = list(cell = "cell")))
})

test_that("CosMx: detection fills the form with the export's control probe names", {
    skip_no_giotto()
    d <- datasets_dir("cosmx_mini_colon_wtx")
    f <- suppressWarnings(.import_detect("cosmx", d, NULL, "t"))
    expect_null(f$problem)
    expect_match(field(f, "transcript_path")$value, "_tx_file\\.csv\\.gz$")
    a <- .import_form_args(f, list(), "t")
    expect_identical(a, list(load_expression = TRUE, feat_type = c("rna", "negprobes", "falsecode"),
        split_keyword = list("Negative", "SystemControl")))
    expect_false(field(f, "load_expression")$default)
    expect_identical(.import_form_args(f, list(version = "v6", load_transcripts = FALSE), "t")[
        c("version", "load_transcripts", "load_expression")],
        list(version = "v6", load_transcripts = FALSE, load_expression = TRUE))
    expect_null(.import_form_args(f, list(load_expression = FALSE), "t")$load_expression)
    ver <- field(f, "version")
    expect_identical(ver$type, "choice")
    expect_identical(vapply(ver$choices, `[[`, "", "value"), c("default", "v6", "legacy"))
    expect_error(.import_form_args(f, list(version = "v7"), "t"),
        "`version` must be one of default, v6, legacy")
    expect_error(.import_form_args(f, list(load_transcripts = FALSE, load_expression = FALSE), "t"),
        "load the transcripts or the expression matrix")
})

test_that("Visium HD from the page: the output folder holding outs", {
    skip_no_giotto()
    d <- datasets_dir("visiumhd_mini_crc")
    run <- file.path(tempfile("vhd"), "my_run")
    dir.create(run, recursive = TRUE)
    skip_if_not(file.symlink(d, file.path(run, "outs")), "no symbolic links")
    pick <- normalizePath(run)
    withr::local_options(GiottoLens.dialog = function(kind, caption, path) pick)
    withr::local_options(GiottoLens.preferences_file = tempfile(fileext = ".json"))
    withr::local_options(GiottoLens.recent_projects = tempfile(fileext = ".json"))
    v <- launch_lens(open = FALSE)
    on.exit(v$close(), add = TRUE)
    expect_identical(ask(v, op = "browse", purpose = "dataset")$data$path, pick)
    f <- suppressWarnings(ask(v, op = "import_detect", platform = "visiumhd", dir = pick)$data)
    expect_identical(f$dir, file.path(d, "binned_outputs"))
    expect_null(f$problem)
    code <- suppressWarnings(ask(v, op = "import_code", platform = "visiumhd",
        dir = f$dir))$data$code
    expect_match(code, sprintf("visiumhd_dir = \"%s\"", file.path(d, "binned_outputs")), fixed = TRUE)
})

test_that("Visium HD: an outs folder; reader and create_gobject() arguments", {
    skip_no_giotto()
    d <- datasets_dir("visiumhd_mini_crc")
    f <- suppressWarnings(.import_detect("visiumhd", d, NULL, "t"))
    expect_null(f$problem)
    expect_identical(f$dir, file.path(d, "binned_outputs"))
    info <- stats::setNames(vapply(f$info, `[[`, "", "value"), vapply(f$info, `[[`, "", "label"))
    expect_identical(info[["Bins"]], "2, 8, 16 \u00b5m")
    expect_identical(info[["Folder"]], "square_008um")
    bin <- f$fields[[which(vapply(f$fields, `[[`, "", "key") == "bin")]]
    expect_identical(bin$type, "choice")
    expect_identical(bin$value, 8)
    expect_identical(vapply(bin$choices, `[[`, 0, "value"), c(2, 8, 16))
    expect_identical(vapply(bin$choices, `[[`, "", "label"), c("2 \u00b5m", "8 \u00b5m", "16 \u00b5m"))
    expect_error(.import_form_args(f, list(bin = 4), "t"), "`bin` must be one of 2, 8, 16")
    expect_identical(.import_form_args(f, list(), "t"), list())
    expect_match(f$code, "x <- Giotto::importVisiumHD(\n    visiumhd_dir = ", fixed = TRUE)
    a <- .import_form_args(f, list(bin = 16, create_tessellated_polys = TRUE), "t")
    expect_identical(a, list(bin = 16L, create_tessellated_polys = TRUE))
    expect_identical(.import_args_check(.import_spec("visiumhd", "t"), a, "t", f$dir), a)
    expect_error(.import_args_check(.import_spec("visiumhd", "t"), list(nope = 1), "t", f$dir),
        "not an argument of Giotto::importVisiumHD\\(\\): nope")
    expect_identical(field(f, "expression_source")$type, "choice")
    expect_error(.import_form_args(f, list(expression_source = "all"), "t"),
        "`expression_source` must be one of raw, filtered")
})

test_that("Visium: an outs folder; reader and create_gobject() arguments", {
    skip_no_giotto()
    d <- file.path(datasets_dir("Visium"), "outs")
    skip_if(!dir.exists(d), "no Visium/outs in GIOTTOLENS_DATASETS_DIR")
    f <- suppressWarnings(.import_detect("visium", d, NULL, "t"))
    expect_null(f$problem)
    expect_identical(f$label, "Visium")
    labels <- vapply(f$info, `[[`, "", "label")
    expect_true(all(c("Spots", "Spots under tissue") %in% labels))
    expect_identical(.import_form_args(f, list(), "t"), list())
    expect_match(f$code, "x <- Giotto::importVisium(\n    visium_dir = ", fixed = TRUE)
    a <- .import_form_args(f, list(expression_source = "filtered", load_polygons = FALSE), "t")
    expect_identical(a, list(expression_source = "filtered", load_polygons = FALSE))
    expect_identical(.import_reader_split(.import_spec("visium", "t"), a),
        list(reader = list(expression_source = "filtered"), create = list(load_polygons = FALSE)))
    expect_identical(vapply(field(f, "expression_source")$choices, `[[`, "", "value"),
        c("raw", "filtered"))
    expect_identical(vapply(field(f, "feature_id_type")$choices, `[[`, "", "value"),
        c("symbol", "ensembl"))
    expect_error(.import_form_args(f, list(feature_id_type = "gene"), "t"),
        "`feature_id_type` must be one of symbol, ensembl")
    expect_identical(.import_detect("visium", dirname(d), NULL, "t")$dir, normalizePath(d))
})

test_that("Visium: imported spots are polygons, or hexagons on the spot grid without them", {
    skip_no_giotto()
    skip_on_cran()
    d <- file.path(datasets_dir("Visium"), "outs")
    skip_if(!dir.exists(d), "no Visium/outs in GIOTTOLENS_DATASETS_DIR")
    spec <- .import_spec("visium", "t")
    for (pol in c(TRUE, FALSE)) {
        path <- tempfile("visium_proj")
        on.exit(unlink(path, recursive = TRUE), add = TRUE)
        suppressWarnings(suppressMessages(.jw_import(spec$fun, list(visium_dir = d,
            load_polygons = pol), path, "imported", NULL, 1L, "rds", platform = "visium",
            reader = spec$reader, reader_args = c(spec$dir_arg, spec$reader_args))))
        x <- suppressMessages(GiottoClass::loadGiotto(path, name = "imported", verbose = FALSE))
        k <- .default_keys(x)
        expect_identical(k$spat_unit, "cell")
        l <- .resolve_layers(x, NULL, k$feat_type, k$spat_unit)
        if (pol) {
            expect_false(is.null(l$gpolygons))
        } else {
            expect_identical(.cell_mark(l$locations$xy$x, l$locations$xy$y,
                l$locations$grid)$shape, "hex")
        }
    }
})

test_that("Stereo-seq: detection fills the form from the SAW output", {
    skip_no_giotto()
    d <- datasets_dir("stereoseq_mini_mouse_eyeball")
    f <- suppressWarnings(.import_detect("stereoseq", d, NULL, "t"))
    expect_null(f$problem)
    expect_match(field(f, "gef_path")$value, "\\.gef$")
    has_tx <- "load_transcripts" %in% vapply(f$fields, `[[`, "", "key")
    tx <- if (has_tx) list(load_transcripts = TRUE) else list()
    expect_identical(.import_form_args(f, list(), "t"), tx)
    expect_identical(.import_form_args(f, list(type = "cell"), "t"), c(list(type = "cell"), tx))
    expect_error(.import_form_args(f, list(bin_size = "100"), "t"), "`bin_size` must be")
    expect_error(.import_form_args(f, list(gef_path = ""), "t"), "`gef_path`: no file; give one")
    ty <- field(f, "type")
    expect_identical(ty$type, "choice")
    expect_identical(ty$value, "bin")
    expect_true(ty$redetect)
    expect_identical(vapply(ty$choices, `[[`, "", "value"), c("bin", "cell"))
    expect_length(f$options, 0L)
    bin <- field(f, "bin_size")
    expect_identical(bin$type, "choice")
    expect_identical(bin$value, "bin100")
    expect_identical(vapply(bin$choices, `[[`, "", "value"),
        paste0("bin", c(1, 5, 10, 20, 50, 100, 150, 200)))
    expect_identical(vapply(bin$choices, `[[`, "", "label")[c(1, 5, 6)],
        c("bin1 (0.5 \u00b5m)", "bin50 (25 \u00b5m)", "bin100 (50 \u00b5m)"))
    expect_identical(.import_form_args(f, list(bin_size = "bin50"), "t"),
        c(list(bin_size = "bin50"), tx))
    expect_error(.import_form_args(f, list(bin_size = "bin25"), "t"), "`bin_size` must be one of")
    if (has_tx) {
        expect_true(field(f, "load_transcripts")$value)
        expect_false(field(f, "load_transcripts")$default)
        expect_identical(.import_form_args(f, list(load_transcripts = FALSE), "t"), list())
        expect_error(.import_form_args(f, list(load_binpoints = TRUE), "t"),
            "unknown field: load_binpoints")
    }
})

test_that("Stereo-seq: type cell detects the cell bin .gef and its fields", {
    skip_no_giotto()
    d <- datasets_dir("stereoseq_mini_mouse_eyeball")
    f <- suppressWarnings(.import_detect("stereoseq", d, NULL, "t", options = list(type = "cell")))
    expect_null(f$problem)
    expect_identical(f$options, list(type = "cell"))
    expect_identical(field(f, "type")$value, "cell")
    expect_match(field(f, "gef_path")$value, "cellbin\\.gef$")
    keys <- vapply(f$fields, `[[`, "", "key")
    expect_false(any(c("bin_size", "mask_path", "load_mask") %in% keys))
    expect_true(field(f, "load_polygons")$value)
    tx <- if ("load_transcripts" %in% keys) list(load_transcripts = TRUE) else list()
    expect_identical(.import_form_args(f, list(), "t"), c(list(type = "cell"), tx))
    expect_error(.import_detect("stereoseq", d, NULL, "t", options = list(size = 1)),
        "`options` must be named by the form's options: type")
    expect_error(.import_detect("stereoseq", d, NULL, "t", options = list(type = c("a", "b"))),
        "option `type` must be one value")
})

test_that("Stereo-seq types: bin for a binned .gef, cell for a cell bin .gef", {
    d <- withr::local_tempdir()
    expect_identical(.import_stereoseq_types(d), character())
    dir.create(file.path(d, "feature_expression"))
    file.create(file.path(d, "feature_expression", "C1.adjusted.cellbin.gef"))
    expect_identical(.import_stereoseq_types(d), "cell")
    file.create(file.path(d, "C1.tissue.gef"))
    expect_identical(.import_stereoseq_types(d), c("bin", "cell"))
})

test_that("Stereo-seq bin sizes: bin1 to bin200 without a .gef, with the current size", {
    s <- .import_stereoseq_sizes("", "bin30")
    expect_identical(vapply(s, `[[`, "", "value"),
        paste0("bin", c(1, 5, 10, 20, 30, 50, 100, 150, 200)))
    expect_identical(s[[1L]]$label, "bin1")
    expect_length(.import_stereoseq_sizes(file.path(tempdir(), "none.gef")), 8L)
})

test_that("the import job imports Atera, CosMx, Visium HD and Stereo-seq folders", {
    skip_no_giotto()
    skip_on_cran()
    sets <- list(atera = "atera_mini_tiny", cosmx = "cosmx_mini_colon_wtx",
        visiumhd = "visiumhd_mini_crc", stereoseq = "stereoseq_mini_mouse_eyeball")
    values <- list(cosmx = list(version = "v6"), visiumhd = list(bin = 16))
    for (pl in names(sets)) {
        d <- datasets_dir(sets[[pl]])
        spec <- .import_spec(pl, "t")
        form <- suppressWarnings(.import_detect(pl, d, NULL, "t"))
        args <- .import_form_args(form, values[[pl]], "t")
        proj <- tempfile(paste0(pl, "_proj"))
        on.exit(unlink(proj, recursive = TRUE), add = TRUE)
        r <- suppressWarnings(suppressMessages(.jw_import(spec$fun,
            c(stats::setNames(list(form$dir), spec$dir_arg), args), proj, "imported", NULL, 1L, "rds",
            platform = pl, reader = spec$reader, reader_args = c(spec$dir_arg, spec$reader_args))))
        expect_identical(r$path, normalizePath(proj))
        info <- GiottoDisk::snapshotInfo(proj)
        expect_identical(info$extra[[1L]]$platform, pl)
        g <- suppressMessages(GiottoDisk::snapshotLoad(proj, name = "imported"))
        expect_gt(ncol(g), 0L)
    }
})

# ── Import record and removal ────────────────────────────────────────────────

# A project as the start page makes it, with an import's files written in it
fake_import_project <- function(created = FALSE) {
    path <- tempfile("proj")
    if (!created) suppressMessages(GiottoDisk::sourceCreate(path))
    before <- .import_project_state(path)
    .import_record_start(path, before, "xenium", "/data", "imported")
    if (created) suppressMessages(GiottoDisk::sourceCreate(path))
    dir.create(file.path(path, "artifacts", "a1", "data"), recursive = TRUE)
    writeLines("x", file.path(path, "artifacts", "a1", "data", "part-0.parquet"))
    dir.create(file.path(path, "giottosave", "imported.t1"), recursive = TRUE)
    writeLines("{}", file.path(path, "giottosave", "imported.t1", "manifest.json"))
    writeLines("{}", file.path(path, "giottodir.00000009.json"))
    writeLines("changed", file.path(path, "giottodir.json"))
    list(path = path, before = before)
}

test_that("a folder holding only the operating system's files is empty", {
    d <- tempfile("empty")
    dir.create(d)
    on.exit(unlink(d, recursive = TRUE), add = TRUE)
    file.create(file.path(d, ".DS_Store"))
    expect_identical(.import_project_check(d, "t", empty = TRUE), normalizePath(d))
    file.create(file.path(d, "x.txt"))
    expect_error(.import_project_check(d, "t", empty = TRUE), "is not empty")
})

test_that("an import's record lists the files it added; removal deletes only those", {
    skip_no_giotto()
    fx <- fake_import_project()
    on.exit(unlink(fx$path, recursive = TRUE), add = TRUE)
    kept <- setdiff(.import_files(fx$path), c("giottodir.json", "giottodir.00000009.json",
        "artifacts/a1/data/part-0.parquet", "giottosave/imported.t1/manifest.json"))
    .import_record_done(fx$path)
    rec <- .import_record_read(fx$path)
    expect_identical(rec$state, "done")
    expect_setequal(rec$added, c("giottodir.00000009.json",
        "artifacts/a1/data/part-0.parquet", "giottosave/imported.t1/manifest.json"))
    # the viewer's sessions and saves made since are kept
    dir.create(file.path(fx$path, "lens", "session-1"), recursive = TRUE)
    writeLines("{}", file.path(fx$path, "lens", "session-1", "state.json"))
    file.create(file.path(fx$path, "artifacts", ".DS_Store"))
    info <- .import_record_info(fx$path)
    expect_true(info$removable)
    expect_identical(info$files, 3L)
    expect_identical(.import_remove(fx$path, "t"), 3L)
    expect_false(dir.exists(file.path(fx$path, "artifacts")))
    expect_false(dir.exists(file.path(fx$path, "giottosave")))
    expect_false(file.exists(file.path(fx$path, .import_record_name)))
    expect_true(file.exists(file.path(fx$path, "lens", "session-1", "state.json")))
    expect_true(all(file.exists(file.path(fx$path, kept))))
    expect_identical(readBin(file.path(fx$path, "giottodir.json"), "raw", 1e4), fx$before$json)
    # the project takes an import again
    expect_identical(.import_project_check(fx$path, "t"), normalizePath(fx$path))
    expect_null(.import_record_info(fx$path))
})

test_that("files added after the import stop its removal, and nothing is deleted", {
    skip_no_giotto()
    fx <- fake_import_project()
    on.exit(unlink(fx$path, recursive = TRUE), add = TRUE)
    .import_record_done(fx$path)
    writeLines("x", file.path(fx$path, "artifacts", "a1", "data", "part-1.parquet"))
    info <- .import_record_info(fx$path)
    expect_false(info$removable)
    expect_match(info$reason, "1 file\\(s\\) were added after the import, such as artifacts/a1/data/part-1.parquet")
    files <- .import_files(fx$path)
    expect_error(.import_remove(fx$path, "t"), "cannot remove the import")
    expect_identical(.import_files(fx$path), files)
})

test_that("an import that did not end can be removed; a folder it made goes with it", {
    skip_no_giotto()
    fx <- fake_import_project()
    on.exit(unlink(fx$path, recursive = TRUE), add = TRUE)
    expect_identical(.import_record_read(fx$path)$state, "running")
    expect_true(.import_record_info(fx$path)$removable)
    .import_remove(fx$path, "t")
    expect_false(dir.exists(file.path(fx$path, "artifacts")))
    expect_true(file.exists(file.path(fx$path, "giottodir.00000001.json")))
    made <- fake_import_project(created = TRUE)
    on.exit(unlink(made$path, recursive = TRUE), add = TRUE)
    .import_remove(made$path, "t")
    expect_false(dir.exists(made$path))
})

test_that("a project without a record cannot be removed by Lens", {
    skip_no_giotto()
    path <- tempfile("proj")
    suppressMessages(GiottoDisk::sourceCreate(path))
    on.exit(unlink(path, recursive = TRUE), add = TRUE)
    expect_null(.import_record_info(path))
    expect_error(.import_remove(path, "t"), "no record of an import made by GiottoLens")
})

test_that("a real import is removed and imported again", {
    skip_no_giotto()
    skip_on_cran()
    d <- datasets_dir("atera_mini_tiny")
    path <- tempfile("atera_proj")
    suppressMessages(GiottoDisk::sourceCreate(path))
    on.exit(unlink(path, recursive = TRUE), add = TRUE)
    start <- .import_files(path)
    spec <- .import_spec("atera", "t")
    run <- function() {
        .import_record_start(path, .import_project_state(path), "atera", d, "imported")
        suppressWarnings(suppressMessages(.jw_import(spec$fun, list(atera_dir = d), path,
            "imported", NULL, 1L, "rds", platform = "atera")))
        .import_record_done(path)
    }
    run()
    rec <- .import_record_read(path)
    expect_length(rec$tags, 1L)
    expect_gt(length(rec$added), 5L)
    .import_remove(path, "t")
    expect_setequal(.import_files(path), start)
    expect_length(.snapshot_tags(path), 0L)
    run()
    expect_length(.snapshot_tags(path), 1L)
})

test_that("bin points are left out of the viewer's layers, with a message", {
    skip_no_giotto()
    skip_on_cran()
    d <- datasets_dir("stereoseq_mini_mouse_eyeball")
    path <- tempfile("stereo_proj")
    on.exit(unlink(path, recursive = TRUE), add = TRUE)
    spec <- .import_spec("stereoseq", "t")
    suppressWarnings(suppressMessages(.jw_import(spec$fun, list(stereoseq_dir = d,
        load_binpoints = TRUE), path, "imported", NULL, 1L, "rds", platform = "stereoseq",
        reader = spec$reader, reader_args = c(spec$dir_arg, spec$reader_args))))
    x <- suppressMessages(GiottoClass::loadGiotto(path, name = "imported", verbose = FALSE))
    expect_s4_class(x@feat_info$rna, "giottoBinPoints")
    k <- .default_keys(x)
    expect_message(l <- .resolve_layers(x, NULL, k$feat_type, k$spat_unit),
        "bin points, which the viewer does not show")
    expect_null(l$gpoints)
    expect_false(is.null(l$locations))
})
