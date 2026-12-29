# A new project whose import does not finish is removed (adr/0049), and
# nothing else ever is

undo_project <- function(token = "tok", path = tempfile("undo_proj")) {
    dir.create(path)
    suppressMessages(GiottoDisk::sourceCreate(path))
    dir.create(file.path(path, "artifacts"), showWarnings = FALSE)
    writeLines("x", file.path(path, "artifacts", "part.parquet"))
    if (!is.null(token)) writeLines(c(token, "1"), file.path(path, .import_mark))
    normalizePath(path)
}
entries <- function(path) sort(list.files(path, all.files = TRUE, no.. = TRUE))

test_that("what an unfinished import left is removed: its folder, or what it wrote in one that was there", {
    skip_no_giotto()
    p <- undo_project()
    # a snapshot being written is not one
    dir.create(file.path(p, "giottosave", ".staging_imported.abc"), recursive = TRUE)
    expect_null(.import_undo_project(p, "tok", "imported", existed = FALSE))
    expect_false(dir.exists(p))
    # done already: nothing to say
    expect_null(.import_undo_project(p, "tok", "imported", existed = FALSE))

    q <- undo_project()
    writeLines("x", file.path(q, ".DS_Store"))
    on.exit(unlink(q, recursive = TRUE), add = TRUE)
    expect_null(.import_undo_project(q, "tok", "imported", existed = TRUE))
    expect_identical(entries(q), ".DS_Store")
    # taken as a new project again
    expect_identical(.import_project_check(q, "t", empty = TRUE), q)
})

test_that("a project is kept whole when anything in it may not be the import's", {
    skip_no_giotto()
    kept <- function(p, why, token = "tok") {
        on.exit(unlink(p, recursive = TRUE))
        before <- list.files(p, all.files = TRUE, recursive = TRUE)
        expect_match(.import_undo_project(p, token, "imported", existed = FALSE), why)
        expect_identical(list.files(p, all.files = TRUE, recursive = TRUE), before)
    }
    # no mark: made some other way, or its import finished
    kept(undo_project(NULL), "not made by this import")
    # another import's
    kept(undo_project("other"), "not made by this import")
    # a snapshot, also one with the import's own name
    for (s in c("theirs.abc", "imported.abc", ".staging_theirs.abc")) {
        p <- undo_project()
        dir.create(file.path(p, "giottosave", s), recursive = TRUE)
        writeLines("x", file.path(p, "giottosave", s, "gobject.RDS"))
        kept(p, "a snapshot was saved in it")
    }
    # someone's files, hidden or not, and the viewer's own (`lens`)
    for (f in c("notes.txt", ".hidden", "lens")) {
        p <- undo_project()
        writeLines("x", file.path(p, f))
        kept(p, "it holds other files")
    }
})

test_that("an import writes only what its removal knows, and leaves no mark when it finishes", {
    skip_no_giotto()
    skip_on_cran()
    d <- datasets_dir("atera_mini_tiny")
    p <- tempfile("marked")
    on.exit(unlink(p, recursive = TRUE), add = TRUE)
    suppressWarnings(suppressMessages(.jw_import(.import_spec("atera", "t")$fun, list(atera_dir = d),
        p, "imported", NULL, 1L, "RDS", platform = "atera", new = TRUE, token = "tok")))
    expect_identical(setdiff(entries(p), .import_entries), character())
    expect_match(.import_undo_project(p, "tok", "imported", FALSE), "a snapshot was saved in it: imported")
    expect_identical(GiottoDisk::snapshotInfo(p)$name, "imported")
})

test_that("an import does not start in a folder filled since, nor in a project being made", {
    skip_no_giotto()
    p <- tempfile("filled")
    dir.create(p)
    on.exit(unlink(p, recursive = TRUE), add = TRUE)
    writeLines("x", file.path(p, "notes.txt"))
    expect_error(suppressMessages(.jw_import("f", list(), p, "x", NULL, 1L, "RDS", new = TRUE, token = "tok")),
        "no longer empty")
    expect_identical(entries(p), "notes.txt")

    q <- undo_project()
    on.exit(unlink(q, recursive = TRUE), add = TRUE)
    writeLines(c("tok", Sys.getpid()), file.path(q, .import_mark))
    expect_error(.import_project_check(q, "t"), "an import is making the project")
    # one whose import is gone does not block it
    writeLines(c("tok", "99999999"), file.path(q, .import_mark))
    expect_identical(.import_project_check(q, "t"), q)
})

test_that("a job's process is waited for, and killed when it stays", {
    skip_on_cran()
    sleeper <- function() {
        f <- tempfile()
        system2(file.path(R.home("bin"), "Rscript"), c("--vanilla", "-e",
            shQuote(sprintf("writeLines(as.character(Sys.getpid()), '%s'); Sys.sleep(60)", f))),
            wait = FALSE)
        t0 <- Sys.time()
        while (is.null(.read_pid(f)) && Sys.time() < t0 + 20) Sys.sleep(0.05)
        .read_pid(f)
    }
    a <- sleeper()
    expect_true(.pid_alive(a))
    expect_identical(.job_when_exited(a, function() .pid_alive(a), timeout = 0.2, wait = TRUE), FALSE)
    b <- sleeper()
    out <- NULL
    .job_when_exited(b, function() out <<- .pid_alive(b), timeout = 0.2)
    pump_until(function() !is.null(out), 10)
    expect_false(out)
    expect_false(.pid_alive(NULL))
})

# An import job that makes the project, then waits (`then` "wait"), waits deaf
# to interrupts, fails or dies
held_import <- function(then) {
    f <- function(project, snapshot, token = NULL, new, ...) {
        if (new) {
            dir.create(project, showWarnings = FALSE)
            writeLines(c(token, Sys.getpid()), file.path(project, ".giottolens-import"))
            suppressMessages(GiottoDisk::sourceCreate(project))
        }
        dir.create(file.path(project, "artifacts"), showWarnings = FALSE)
        writeLines("x", file.path(project, "artifacts", "part.parquet"))
        THEN
    }
    body(f)[[length(body(f))]] <- switch(then, wait = quote(Sys.sleep(60)),
        deaf = quote(suspendInterrupts(for (i in 1:600) Sys.sleep(0.1))), fail = quote(stop("broken")),
        die = quote(tools::pskill(Sys.getpid(), 9L)))
    f
}
# A viewer with no page, and its import of atera_mini_tiny into `p` begun
# and seen to have written
begin <- function(v, p, ...) {
    id <- suppressMessages(v$import_dataset(datasets_dir("atera_mini_tiny"), p, platform = "atera",
        wait = FALSE, open = FALSE, ...))
    pump_until(function() file.exists(file.path(p, "artifacts", "part.parquet")), 60)
    id
}
ended <- function(v) pump_until(function() is.null(v$.__enclos_env__$private$import_job), 30)
undo_viewer <- function(env = parent.frame()) {
    withr::local_options(GiottoLens.preferences_file = tempfile(fileext = ".json"),
        GiottoLens.recent_projects = tempfile(fileext = ".json"), .local_envir = env)
    v <- suppressMessages(launch_lens(open = FALSE))
    withr::defer(suppressMessages(v$close(discard = TRUE)), envir = env)
    v
}

test_that("an import stopped, failed or killed leaves no new project, and its name is free", {
    skip_no_giotto()
    skip_on_cran()
    v <- undo_viewer()
    P <- v$.__enclos_env__$private
    p <- tempfile("stopped")
    on.exit(unlink(p, recursive = TRUE), add = TRUE)
    for (how in c("wait", "deaf", "fail", "die")) {
        local({
            local_mocked_bindings(.jw_import = held_import(how))
            if (how %in% c("wait", "deaf")) {
                id <- begin(v, p)
                expect_true(P$cancel(id))
            } else suppressMessages(v$import_dataset(datasets_dir("atera_mini_tiny"), p, platform = "atera",
                wait = FALSE, open = FALSE))
            ended(v)
            expect_false(dir.exists(p), info = how)
        })
    }
    # the real one runs into the same folder
    r <- suppressWarnings(suppressMessages(v$import_dataset(datasets_dir("atera_mini_tiny"), p,
        platform = "atera", snapshot = "first", open = FALSE)))
    expect_identical(GiottoDisk::snapshotInfo(p)$name, "first")

    # a second one stopped leaves the project and the first
    local({
        local_mocked_bindings(.jw_import = held_import("wait"))
        id <- begin(v, p, snapshot = "second")
        expect_true(P$cancel(id))
        ended(v)
    })
    expect_identical(GiottoDisk::snapshotInfo(p)$name, "first")
    expect_s4_class(suppressMessages(GiottoDisk::snapshotLoad(p, name = "first")), "giotto")
})

test_that("a snapshot another session saves while a project is made keeps it", {
    skip_no_giotto()
    skip_on_cran()
    d <- datasets_dir("atera_mini_tiny")
    other <- tempfile("other")
    p <- tempfile("shared")
    on.exit(unlink(c(other, p), recursive = TRUE), add = TRUE)
    v <- undo_viewer()
    local_mocked_bindings(.jw_import = held_import("wait"))
    id <- begin(v, p)
    # another viewer's import is refused while this one makes the project
    expect_error(undo_viewer()$import_dataset(d, p, platform = "atera", wait = FALSE), "an import is making")
    # R code is not: its snapshot
    g <- suppressWarnings(suppressMessages(Giotto::createGiottoAteraObject(d,
        backend = GiottoDisk::gDirSource(p), verbose = FALSE)))
    suppressMessages(GiottoDisk::snapshotSave(GiottoDisk::gDirSource(p), g, name = "theirs", verbose = FALSE))
    v$.__enclos_env__$private$cancel(id)
    expect_message(ended(v), "was kept: a snapshot was saved in it: theirs")
    expect_s4_class(suppressMessages(GiottoDisk::snapshotLoad(p, name = "theirs")), "giotto")
})

test_that("closing the viewer during an import removes the project it was making", {
    skip_no_giotto()
    skip_on_cran()
    v <- undo_viewer()
    p <- tempfile("closed")
    on.exit(unlink(p, recursive = TRUE), add = TRUE)
    local_mocked_bindings(.jw_import = held_import("wait"))
    begin(v, p)
    pid <- as.integer(readLines(file.path(p, .import_mark))[[2L]])
    suppressMessages(v$close(discard = TRUE))
    expect_false(dir.exists(p))
    expect_false(.pid_alive(pid))
})
