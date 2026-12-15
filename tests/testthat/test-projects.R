# Projects opened in the viewer, from R or the start page (adr/0019)

test_that("recent projects: newest first, once each, up to the cap", {
    f <- tempfile(fileext = ".json")
    expect_identical(nrow(.recent_projects(f)), 0L)
    dirs <- vapply(1:12, function(i) { d <- tempfile(); dir.create(d); d }, "")
    for (d in dirs) .add_recent(d, f)
    .add_recent(dirs[[5]], f)
    r <- .recent_projects(f)
    expect_identical(nrow(r), .lens_recent_max)
    expect_identical(r$path[[1]], normalizePath(dirs[[5]]))
    expect_identical(anyDuplicated(r$path), 0L)
    expect_identical(r$path[[2]], normalizePath(dirs[[12]]))
})

test_that("a snapshot's spatial units and feature types come from its manifest", {
    fx <- lens_image_fixture()
    src <- fx$g@source
    info <- GiottoDisk::snapshotInfo(src)
    tag <- info$tag[info$name == "fixture"]
    k <- .manifest_keys(file.path(src@path, "giottosave", tag, "manifest.json"))
    expect_identical(k$spat_units, "cell")
    expect_identical(k$feat_types, "rna")
    expect_identical(.manifest_keys(tempfile()), list())
    # "cell" / "rna" lead, whatever the manifest's order
    f <- tempfile(fileext = ".json")
    jsonlite::write_json(list(slots = list(
        spatial_info = list(list(keys = list(name = "nucleus")), list(keys = list(name = "cell"))),
        spatial_locs = list(list(keys = list(spat_unit = "aggregate"))),
        feat_info    = list(list(keys = list(feat_type = "protein")),
            list(keys = list(feat_type = "rna"))))), f, auto_unbox = TRUE)
    k <- .manifest_keys(f)
    expect_identical(k$spat_units, c("cell", "nucleus", "aggregate"))
    expect_identical(k$feat_types, c("rna", "protein"))
    # a unit with expression leads "cell" without
    jsonlite::write_json(list(slots = list(
        spatial_info = list(list(keys = list(name = "cell"))),
        spatial_locs = list(list(keys = list(spat_unit = "bin100"))),
        expression   = list(list(keys = list(spat_unit = "bin100", feat_type = "rna"))))),
        f, auto_unbox = TRUE)
    expect_identical(.manifest_keys(f)$spat_units, c("bin100", "cell"))
    jsonlite::write_json(list(slots = list(
        spatial_info = list(list(keys = list(name = "z0"))))), f, auto_unbox = TRUE)
    expect_identical(.manifest_keys(f), list(spat_units = "z0", feat_types = NULL))
    # Newest first; other tests may have saved into the fixture's project
    s <- .project_snapshots(src)
    created <- vapply(s, `[[`, "", "created")
    expect_identical(created, sort(created, decreasing = TRUE))
    s <- Filter(function(x) x$name == "fixture", s)[[1]]
    expect_match(s$created, "^\\d{4}-\\d\\d-\\d\\dT\\d\\d:\\d\\d:\\d\\dZ$")
    expect_identical(s$spat_units, list("cell"))
})

test_that("left-out keys come from the object: preferred, its defaults, its first", {
    bx <- lens_bins_fixture()
    expect_identical(.default_keys(bx$mem), list(spat_unit = "bin", feat_type = NULL))
    expect_identical(.default_keys(bx$mem, spat_unit = NULL)$spat_unit, NULL)
    fx <- lens_image_fixture()
    expect_identical(.default_keys(fx$g, prefer_unit = "nope"),
        list(spat_unit = "cell", feat_type = "rna"))
    # a unit with expression leads "cell" without, as on the start page
    g <- sw(GiottoClass::setGiotto(bx$mem, GiottoClass::createSpatLocsObj(
        bx$xy, spat_unit = "cell", name = "raw", verbose = FALSE), verbose = FALSE))
    GiottoClass::instructions(g, "active_spat_unit", initialize = FALSE) <- "cell"
    expect_identical(.default_keys(g)$spat_unit, "bin")
    expect_identical(.default_keys(g, prefer_unit = "cell")$spat_unit, "cell")
    # "cell" with expression leads the object's active unit
    m <- GiottoClass::getExpression(bx$mem, spat_unit = "bin", output = "matrix")
    g <- sw(GiottoClass::setGiotto(g, GiottoClass::createExprObj(m, spat_unit = "cell",
        feat_type = "rna", name = "raw"), verbose = FALSE))
    GiottoClass::instructions(g, "active_spat_unit", initialize = FALSE) <- "bin"
    expect_identical(.default_keys(g)$spat_unit, "cell")
    expect_identical(.default_keys(g, prefer_unit = "bin")$spat_unit, "bin")
})

test_that("open_project() shows the start page, and checkout() a snapshot as saved", {
    bx <- lens_bins_fixture()
    proj <- bx$g@source@path
    v <- launch_lens(open = FALSE)
    on.exit(v$close(), add = TRUE)
    priv <- lens_priv(v)
    expect_error(v$open_project(tempdir()), "not a GiottoDisk project")
    expect_error(v$checkout("fixture"), "no project open")

    v$open_project(proj)
    m <- jsonlite::fromJSON(file.path(priv$session, "manifest.json"))
    expect_true(m$empty)
    expect_identical(m$project, normalizePath(proj))
    expect_false(priv$loaded)
    expect_output(print(v), "project:")
    expect_error(v$gobject(), "or viewer\\$checkout\\(name\\) first")
    expect_identical(.recent_projects()$path[[1]], normalizePath(proj))

    # That a checkout saves no new snapshot is checked below, without a manifest
    v$checkout("fixture")
    expect_true(priv$loaded)
    expect_identical(priv$spat_unit, "bin")
    expect_null(priv$feat_type)
    expect_length(priv$cell_ids, 900L)
    expect_error(v$checkout("nope"), "no snapshot 'nope'.*fixture")
})

test_that("a snapshot without a manifest is shown as it is, without a new save", {
    bx <- lens_bins_fixture()
    g <- .fixture_project(bx$mem)
    src <- g@source
    on.exit(unlink(src@path, recursive = TRUE), add = TRUE)
    info <- GiottoDisk::snapshotInfo(src)
    unlink(file.path(src@path, "giottosave", info$tag, "manifest.json"))
    v <- launch_lens(project = src@path, open = FALSE)
    on.exit(v$close(), add = TRUE)
    v$checkout("fixture", spat_unit = "bin", feat_type = NULL)
    expect_identical(lens_priv(v)$snapshot, info$tag)
    expect_identical(nrow(GiottoDisk::snapshotInfo(src)), 1L)
})

test_that("Lens work is set aside by opening another object, and dropped only with discard", {
    bx <- lens_bins_fixture()
    proj <- bx$g@source@path
    left <- .lens_saves(bx$g@source, sessions = TRUE)
    unlink(left$dir[left$kind == "session"], recursive = TRUE)
    v <- launch_lens(bx$g, spat_unit = "bin", feat_type = NULL, open = FALSE)
    on.exit(v$close(), add = TRUE)
    v$annotations <- list(x = "{}")
    # The start page: the work is set aside, and comes back with its snapshot
    expect_no_error(v$open_project(proj))
    expect_false(lens_priv(v)$loaded)
    v$checkout("fixture", spat_unit = "bin", feat_type = NULL)
    expect_identical(v$annotations, list(x = "{}"))
    # From the page too; with discard it goes
    res <- suppressMessages(lens_ask(v, op = "open", path = proj, name = "fixture"))
    expect_null(res$error)
    expect_identical(v$annotations, list(x = "{}"))
    expect_message(res <- lens_ask(v, op = "open", path = proj, name = "fixture", discard = TRUE),
        "opened snapshot 'fixture'")
    expect_null(res$error)
    expect_identical(v$annotations, list())
})

test_that("the page asks R over the socket and gets answers back", {
    skip_if_not_installed("websocket")
    local_mocked_bindings(.dialog_tool = function() NULL)
    bx <- lens_bins_fixture()
    proj <- bx$g@source@path
    v <- launch_lens(project = proj, open = FALSE)
    on.exit(v$close(), add = TRUE)
    a <- ws_client(ws_url(v), load = 1L)
    expect_true(pump_until(function() v$connected()))
    ws_ask(a, "1", op = "projects")
    r <- ws_answer(a, "1")
    expect_identical(r$data$current, normalizePath(proj))
    expect_false(r$data$browse)
    ws_ask(a, "2", op = "snapshots", path = proj)
    r <- ws_answer(a, "2")
    expect_true("fixture" %in% vapply(r$data$snapshots, `[[`, "", "name"))
    expect_null(r$data$current)
    ws_ask(a, "3", op = "snapshots", path = tempdir())
    expect_match(ws_answer(a, "3")$error, "not a GiottoDisk project")
    ws_ask(a, "4", op = "nope")
    expect_identical(ws_answer(a, "4")$error, "unknown request")
    expect_message(ws_ask(a, "5", op = "open", path = proj, name = "fixture"), NA)
    expect_true(pump_until(function() lens_priv(v)$loaded))
    info <- GiottoDisk::snapshotInfo(bx$g@source)
    expect_identical(ws_answer(a, "5")$data$snapshot, info$tag[info$name == "fixture"])
    expect_true(length(ws_msgs(a, "reload")) > 0L)
    a$ws$close()
})

test_that("a dialog answers an absolute path, starts in a folder that exists, and a cancel picks nothing", {
    d <- tempfile()
    dir.create(d)
    if (exists("dir", envir = .dialog_last)) rm("dir", envir = .dialog_last)
    got <- NULL
    withr::local_options(GiottoLens.dialog = function(kind, caption, path) {
        got <<- list(kind, caption, path)
        paste0(d, "/")
    })
    expect_true(.can_browse())
    expect_identical(.browse("file", "Pick", d), normalizePath(d))
    expect_identical(got, list("file", "Pick", d))
    # a start folder that does not exist: the folder last picked from, else home
    .browse("folder", "Pick", file.path(d, "no"))
    expect_identical(got, list("folder", "Pick", dirname(normalizePath(d))))
    rm("dir", envir = .dialog_last)
    .browse("folder", "Pick", file.path(d, "no"))
    expect_identical(got, list("folder", "Pick", path.expand("~")))
    withr::local_options(GiottoLens.dialog = function(...) NULL)
    expect_null(.browse("folder", "Pick"))
    withr::local_options(GiottoLens.dialog = function(...) "")
    expect_null(.browse("folder", "Pick"))
})

test_that("object_info() reads the snapshot's sidecars: save tags and contents", {
    bx <- lens_bins_fixture()
    g <- .fixture_project(bx$mem)
    src <- g@source
    on.exit(unlink(src@path, recursive = TRUE), add = TRUE)
    GiottoDisk::snapshotMetadata(src, "fixture", description = "bins <1>",
        labels = c("qc", "v2"), extra = list(owner = "ana", tissue = "lung"))
    v <- launch_lens(project = src@path, open = FALSE)
    on.exit(v$close(), add = TRUE)
    expect_error(v$object_info(), "no object is shown")
    v$checkout("fixture", spat_unit = "bin", feat_type = NULL)

    i <- v$object_info()
    s <- i$snapshot
    expect_identical(s$name, "fixture")
    expect_identical(s$owner, "ana")
    expect_identical(s$description, "bins <1>")
    expect_identical(s$labels, list("qc", "v2"))
    expect_identical(s$extra, list(tissue = "lung"))
    expect_true(s$keep)
    expect_null(i$save)
    expect_identical(i$object$class, "giotto")
    expect_identical(i$counts$cells$bin, 900L)
    # metadata lists its columns without the ID; a record with only the ID is left out
    meta <- unlist(lapply(i$contents$cell_metadata, function(grp)
        vapply(grp$items, `[[`, "", "name")))
    expect_false("cell_ID" %in% meta)
    expect_true(all(lengths(lapply(i$contents$cell_metadata, `[[`, "items")) > 0L))
    expect_false(any(c("cell_ID", "feat_ID") %in% names(i$contents)))
    expect_identical(vapply(i$contents$spatial_locs[[1]]$items, `[[`, "", "name"), "raw")

    # the page's ask answers the same, as JSON
    res <- lens_ask(v, op = "object_info")
    expect_identical(res$data$snapshot$owner, "ana")
    expect_match(.encode_ws_message("answer", res), '"labels":\\["qc","v2"\\]')

    # the Lens save open
    v$annotations <- list(a = "{}")
    v$save("tumor", description = "regions")
    expect_identical(v$object_info()$save[c("name", "description")],
        list(name = "tumor", description = "regions"))

    # a snapshot saved without a manifest still describes the save
    unlink(file.path(src@path, "giottosave", s$tag, "manifest.json"))
    i <- v$object_info()
    expect_identical(i$snapshot$owner, "ana")
    expect_null(i$contents)
    expect_null(i$counts)
})

test_that("the tree's parents go on through deleted snapshots; sizes and disk use come along", {
    bx <- lens_bins_fixture()
    g1 <- .fixture_project(bx$mem)
    src <- g1@source
    on.exit(unlink(src@path, recursive = TRUE), add = TRUE)
    g2 <- sw(GiottoDisk::snapshotSave(src, g1, name = "b", verbose = FALSE))
    g3 <- sw(GiottoDisk::snapshotSave(src, g2, name = "c", verbose = FALSE))
    sw(GiottoDisk::snapshotSave(src, g1, name = "d", verbose = FALSE))
    sw(GiottoDisk::snapshotDelete(src, "b"))

    s <- .project_snapshots(src)
    by <- setNames(s, vapply(s, `[[`, "", "name"))
    expect_setequal(names(by), c("fixture", "c", "d"))
    tag <- function(n) by[[n]]$tag
    expect_identical(by$c$parents, list(tag("fixture")))
    expect_identical(by$d$parents, list(tag("fixture")))
    expect_identical(by$fixture$parents, list())
    # One object saved four times: one lineage
    expect_length(unique(vapply(s, `[[`, "", "object")), 1L)
    expect_identical(by$c$object, GiottoClass::objUID(g3))
    expect_true(all(vapply(s, function(x) x$bytes >= x$own_bytes && x$own_bytes > 0, TRUE)))

    d <- .project_disk(src)
    expect_named(d, c("vault", "snapshots", "prunable", "graced"))
    expect_true(d$vault > 0)
    expect_true(is.null(d$prunable$newest) || is.character(d$prunable$newest))
})

test_that("the start page deletes a snapshot, never the one shown, and prunes", {
    bx <- lens_bins_fixture()
    g1 <- .fixture_project(bx$mem)
    src <- g1@source
    on.exit(unlink(src@path, recursive = TRUE), add = TRUE)
    sw(GiottoDisk::snapshotSave(src, g1, name = "other", verbose = FALSE))
    v <- launch_lens(project = src@path, open = FALSE)
    on.exit(v$close(), add = TRUE)
    v$checkout("fixture", spat_unit = "bin", feat_type = NULL)

    res <- lens_ask(v, op = "delete_snapshot", path = src@path, name = "fixture")
    expect_match(res$error, "'fixture' is shown")
    res <- lens_ask(v, op = "delete_snapshot", path = src@path, name = "nope")
    expect_match(res$error, "no snapshot 'nope'")
    res <- lens_ask(v, op = "delete_snapshot", path = src@path, name = "other")
    expect_null(res$error)
    info <- GiottoDisk::snapshotInfo(src)
    expect_identical(info$name, "fixture")

    priv <- lens_priv(v)
    priv$running_jobs <- list(`1` = new.env())
    res <- lens_ask(v, op = "prune", path = src@path)
    expect_match(res$error, "jobs are running")
    priv$running_jobs <- list()
    res <- lens_ask(v, op = "prune", path = src@path)
    expect_null(res$error)
    expect_named(res$data, c("n", "bytes"))
    expect_identical(GiottoDisk::snapshotInfo(src)$name, "fixture")
})
