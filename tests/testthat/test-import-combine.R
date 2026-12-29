# Objects of a project combined into one (giottoMulti, adr/0047)

# A project of atera_mini_tiny imported as each of `names`
atera_project <- function(names, path = tempfile("combine_proj")) {
    d <- datasets_dir("atera_mini_tiny")
    if (!dir.exists(path)) suppressMessages(GiottoDisk::sourceCreate(path))
    for (s in names) import_atera(path, s, d)
    normalizePath(path)
}
import_atera <- function(path, name, d = datasets_dir("atera_mini_tiny"))
    suppressWarnings(suppressMessages(.jw_import(.import_spec("atera", "t")$fun,
        list(atera_dir = d), path, name, NULL, 1L, "RDS", platform = "atera")))
combine_atera <- function(path, snapshots, name = "combined")
    suppressWarnings(suppressMessages(.jw_combine(path,
        .combine_check(path, snapshots, name, "t"), name)))
listed <- function(path) {
    s <- .project_snapshots(.project_source(path, "t"))
    stats::setNames(s, vapply(s, `[[`, "", "name"))
}

test_that("the R code of a combine loads each sample's snapshot, combines and saves", {
    code <- .combine_code("/p", c(a = "a_filtered", b = "b"), "combined", "two runs")
    expect_match(code, "GiottoDisk::gDirSource(\"/p\")", fixed = TRUE)
    expect_match(code, "lapply(c(a = \"a_filtered\", b = \"b\")", fixed = TRUE)
    expect_match(code, "createGiottoMulti(objs)", fixed = TRUE)
    expect_match(code, "name = \"combined\", description = \"two runs\"", fixed = TRUE)
    # createGiottoMulti() records the parents
    expect_no_match(code, "parents")
})

test_that("objects of a project combine, and again with one imported later", {
    skip_no_giotto()
    skip_on_cran()
    path <- atera_project(c("left", "right"))
    on.exit(unlink(path, recursive = TRUE), add = TRUE)
    expect_identical(combine_atera(path, c("left", "right")), list(path = path, name = "combined"))
    before <- listed(path)

    # The project lists the objects and the combined one, not its parts
    expect_setequal(names(before), c("left", "right", "combined"))
    expect_true(all(c("combined_left", "combined_right") %in%
        GiottoDisk::snapshotInfo(path)$name))
    expect_setequal(unlist(before$combined$samples), c("left", "right"))
    expect_identical(before$left$samples, list())
    # made from the objects, by tag
    expect_setequal(unlist(before$combined$parents), c(before$left$tag, before$right$tag))

    # A third dataset: the project and what is in it stay as they are
    import_atera(path, "third")
    expect_identical(.import_snapshot_default(path, "combined"), "combined_2")
    combine_atera(path, c("left", "right", "third"), "combined_2")
    after <- listed(path)
    expect_setequal(names(after), c("left", "right", "third", "combined", "combined_2"))
    for (n in names(before)) expect_identical(after[[n]]$tag, before[[n]]$tag)
    expect_setequal(unlist(after$combined_2$samples), c("left", "right", "third"))
    m <- suppressMessages(GiottoDisk::snapshotLoad(GiottoDisk::gDirSource(path), name = "combined_2"))
    expect_s4_class(m, "giottoMulti")
    expect_identical(names(m@objects), c("left", "right", "third"))

    # Deleting a combined object takes its parts, and leaves the objects
    GiottoDisk::snapshotDelete(GiottoDisk::gDirSource(path), "combined")
    expect_setequal(GiottoDisk::snapshotInfo(path)$name, c("left", "right", "third", "combined_2",
        "combined_2_left", "combined_2_right", "combined_2_third"))
    # An object deleted: the combined one still opens, from its own parts
    GiottoDisk::snapshotDelete(GiottoDisk::gDirSource(path), "third")
    suppressMessages(GiottoDisk::sourcePrune(GiottoDisk::gDirSource(path), grace = 0))
    m <- suppressWarnings(suppressMessages(GiottoClass::loadGiotto(path, name = "combined_2")))
    expect_identical(names(m@objects), c("left", "right", "third"))
})

test_that("a sample is named by its object, whichever version is combined", {
    skip_no_giotto()
    skip_on_cran()
    path <- atera_project(c("left", "right"))
    on.exit(unlink(path, recursive = TRUE), add = TRUE)
    src <- GiottoDisk::gDirSource(path)
    g <- suppressMessages(GiottoClass::loadGiotto(path, name = "left"))
    suppressMessages(GiottoDisk::snapshotSave(src, g, name = "left_filtered", verbose = FALSE))
    check <- function(snapshots, name = "combined") .combine_check(path, snapshots, name, "t")

    expect_identical(check(c("left_filtered", "right", "right")),
        c(left = "left_filtered", right = "right"))
    expect_identical(check(c(tumor = "left_filtered", "right")),
        c(tumor = "left_filtered", right = "right"))
    # two versions of one object: only when each is named
    expect_error(check(c("left", "left_filtered")), "would both be sample left")
    expect_identical(check(c(a = "left", b = "left_filtered")), c(a = "left", b = "left_filtered"))

    expect_error(check("left"), "two or more")
    expect_error(check(c("left", "z")), "no snapshot z")
    expect_error(check(c("left", "right"), "right"), "already has a snapshot named right")
    expect_error(check(c("left", "right"), "bad name"), "letters, digits")
    expect_error(check(c("a b" = "left", "right")), "a sample's name must be")
    # GiottoDisk would save a part as left_filtered
    expect_error(check(c(filtered = "right", other = "left"), "left"), "already has")
    empty <- tempfile("none")
    dir.create(empty)
    expect_error(.combine_check(empty, c("a", "b"), "c", "t"), "not a GiottoDisk project")

    combine_atera(path, c("left_filtered", "right"))
    expect_error(check(c("combined", "right"), "more"),
        "combined is combined already; combine the objects it was made from: left, right")
    # a snapshot whose name only looks like a part's is listed
    suppressMessages(GiottoDisk::snapshotSave(src, g, name = "combined_later", verbose = FALSE))
    expect_true("combined_later" %in% names(listed(path)))
})

test_that("a combine that did not finish leaves nothing, so its name is free again", {
    skip_no_giotto()
    skip_on_cran()
    path <- atera_project(c("left", "right"))
    on.exit(unlink(path, recursive = TRUE), add = TRUE)
    src <- GiottoDisk::gDirSource(path)
    g <- suppressMessages(GiottoClass::loadGiotto(path, name = "left"))
    save <- function(name, creator) suppressMessages(GiottoDisk::snapshotSave(src, g, name = name,
        creator = creator, verbose = FALSE))
    samples <- c(left = "left", right = "right")
    save("combined_right", "GiottoLens")
    since <- Sys.time()
    save("combined_left", "GiottoLens")
    expect_error(.combine_check(path, samples, "combined", "t"), "already has a snapshot named")
    # only what this combine saved
    expect_identical(.combine_undo(path, samples, "combined", since), "combined_left")
    expect_setequal(GiottoDisk::snapshotInfo(path)$name, c("left", "right", "combined_right"))
})

test_that("combine_snapshots() runs the combine as a job and opens the object", {
    skip_no_giotto()
    skip_on_cran()
    proj <- atera_project(c("left", "right"))
    on.exit(unlink(proj, recursive = TRUE), add = TRUE)
    v <- launch_lens(open = FALSE)
    on.exit(v$close(discard = TRUE), add = TRUE)
    expect_error(v$combine_snapshots(proj, "left"), "two or more")
    r <- suppressMessages(v$combine_snapshots(proj, c(L = "left", "right")))
    expect_identical(r$name, "combined")
    expect_match(r$code, "createGiottoMulti", fixed = TRUE)
    priv <- get("private", v$.__enclos_env__)
    expect_true(priv$loaded)
    expect_setequal(unique(sub("::.*", "", priv$cell_ids)), c("L", "right"))
})
