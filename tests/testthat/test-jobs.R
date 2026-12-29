# Jobs run in the viewer's mirai daemon, which keeps the object shown loaded
# between them (R/jobs.R, adr/0025).

jobs_viewer <- function() {
    fx <- lens_bins_fixture()
    v <- suppressMessages(launch_lens(fx$g, spat_unit = "bin", feat_type = NULL, open = FALSE))
    list(v = v, priv = lens_priv(v))
}

test_that("a job runs over the object shown, loaded once by the daemon", {
    jv <- jobs_viewer()
    on.exit(jv$v$close(), add = TRUE)
    priv <- jv$priv
    n <- priv$run_job("t", "count", function(g) length(GiottoClass::spatIDs(g, spat_unit = "bin")),
        apply = function(x) x * 2L)
    expect_identical(n, 1800L)
    addr <- function() priv$run_job("t", "address", function(g) rlang::obj_address(g))
    a <- addr()
    expect_identical(addr(), a)
    # Writes go to the project's vault, not a temp source
    dump <- priv$run_job("t", "dump", function(g) GiottoDisk::getArtifactDumpDir())
    expect_identical(normalizePath(dump), normalizePath(file.path(priv$project@path, "artifacts")))

    expect_error(priv$run_job("t", "boom", function(g) stop("boom!")), "\\[t\\] boom error: boom!")
    expect_length(jv$v$jobs()$id, 0L)
})

test_that("a job over a large object that fails says so at once", {
    jv <- jobs_viewer()
    on.exit(jv$v$close(), add = TRUE)
    # The call holding a million IDs took over a minute to deparse, with the
    # job still shown as running
    end <- NULL
    t0 <- Sys.time()
    jv$priv$start_job("boom", function(g, ids) stop("boom!"),
        list(ids = sprintf("%07d-aaaaaaaa-1", seq_len(1e6))), on_end = function(r) end <<- r)
    expect_true(pump_until(function() !is.null(end), timeout = 20))
    expect_lt(as.numeric(Sys.time() - t0, units = "secs"), 15)
    expect_identical(end$state, "error")
    expect_match(paste(unlist(end), collapse = " "), "boom!", fixed = TRUE)
})

test_that("a running job is interrupted by a cancel, and the daemon keeps its object", {
    jv <- jobs_viewer()
    on.exit(jv$v$close(), add = TRUE)
    priv <- jv$priv
    a <- priv$run_job("t", "address", function(g) rlang::obj_address(g))
    end <- NULL
    applied <- FALSE
    id <- priv$start_job("sleep", function(g) { Sys.sleep(30); 1 },
        apply = function(x) applied <<- TRUE, on_end = function(r) end <<- r)
    expect_identical(jv$v$jobs()$label, "sleep")
    later::run_now(0.5)
    t0 <- Sys.time()
    expect_true(jv$v$cancel_job(id))
    expect_true(pump_until(function() !is.null(end), timeout = 10))
    expect_lt(as.numeric(Sys.time() - t0, units = "secs"), 5)
    expect_identical(end$state, "cancelled")
    expect_false(applied)
    expect_false(jv$v$cancel_job(id))
    expect_identical(priv$run_job("t", "address", function(g) rlang::obj_address(g)), a)
})

test_that("a result is dropped once the object shown changes", {
    jv <- jobs_viewer()
    on.exit(jv$v$close(), add = TRUE)
    priv <- jv$priv
    end <- NULL
    applied <- FALSE
    priv$start_job("wait", function(g) { Sys.sleep(1); 1 },
        apply = function(x) applied <<- TRUE, on_end = function(r) end <<- r)
    priv$load_seq <- priv$load_seq + 1L
    expect_true(pump_until(function() !is.null(end), timeout = 30))
    expect_identical(end$state, "cancelled")
    expect_identical(end$message, "the object shown changed")
    expect_false(applied)
})

test_that("the page hears of jobs and their progress, and can cancel one", {
    testthat::skip_if_not_installed("websocket")
    jv <- jobs_viewer()
    on.exit(jv$v$close(), add = TRUE)
    priv <- jv$priv
    a <- ws_client(ws_url(jv$v), load = priv$load_seq)
    on.exit(a$ws$close(), add = TRUE, after = FALSE)
    expect_true(pump_until(function() jv$v$connected()))

    end <- NULL
    priv$start_job("steps", function(g) {
        for (i in 1:4) { .lens_progress(i, 4, "step"); Sys.sleep(0.4) }
        TRUE
    }, ref = "p1", progress = TRUE, on_end = function(r) end <<- r)
    expect_true(pump_until(function() !is.null(end), timeout = 60))
    expect_identical(end$state, "done")
    expect_true(pump_until(function() any(vapply(ws_msgs(a, "job"), function(m) identical(m$data$state, "done"), NA))))
    heard <- ws_msgs(a, "job")
    expect_true(all(vapply(heard, function(m) identical(m$data$ref, "p1"), NA)))
    prog <- Filter(Negate(is.null), lapply(heard, function(m) m$data$progress))
    expect_gte(length(prog), 2L)
    expect_identical(prog[[length(prog)]]$total, 4L)
    expect_false(file.exists(file.path(priv$session, "jobs", "1.progress")))

    # A cancel from the page
    id <- priv$start_job("sleep", function(g) { Sys.sleep(30); 1 }, on_end = function(r) end <<- r)
    later::run_now(0.3)
    # A page that connects while it runs hears of it
    b <- ws_client(ws_url(jv$v), load = priv$load_seq)
    on.exit(b$ws$close(), add = TRUE, after = FALSE)
    expect_true(pump_until(function() any(vapply(b$state$msgs, function(m)
        m$type == "job" && identical(m$data$id, id) && identical(m$data$state, "running"), NA))))
    hit <- Find(function(m) m$type == "job", b$state$msgs)
    expect_true(is.numeric(hit$data$started))
    # Not ws_ask(): its own `id` argument would take the job's
    b$ws$send(jsonlite::toJSON(list(type = "ask", id = "c1", data = list(op = "cancel_job", id = id)),
        auto_unbox = TRUE))
    expect_true(pump_until(function() identical(end$state, "cancelled"), timeout = 10))
    answer <- function() Find(function(m) m$type == "answer" && identical(m$data$id, "c1"), b$state$msgs)
    expect_true(pump_until(function() !is.null(answer())))
    expect_true(answer()$data$data$cancelled)
})

test_that("jobs need an object from a snapshot, and close() stops the daemon", {
    fx <- lens_fixture()
    v <- launch_lens(fx$gpoints, fx$gpolygons, open = FALSE)
    on.exit(v$close(), add = TRUE)
    expect_error(lens_priv(v)$start_job("x", function(g) 1),
        "jobs need an object shown from a snapshot")

    jv <- jobs_viewer()
    priv <- jv$priv
    priv$run_job("t", "start", function(g) TRUE)
    profile <- priv$job_profile
    expect_true(is.character(profile))
    suppressMessages(jv$v$close())
    expect_null(priv$job_profile)
    expect_identical(as.integer(mirai::status(.compute = profile)$connections), 0L)
})

test_that("a worker that exits fails its jobs, and the next job starts another", {
    jv <- jobs_viewer()
    on.exit(jv$v$close(), add = TRUE)
    priv <- jv$priv
    pid <- function() priv$run_job("t", "pid", function(g) { message("worker ", Sys.getpid()); Sys.getpid() })
    a <- pid()
    # What the worker prints is in its log
    expect_true(paste("worker", a) %in% readLines(priv$worker_log()))

    # The job running and the one queued behind it
    end <- queued <- NULL
    priv$start_job("sleep", function(g) { Sys.sleep(30); 1 }, on_end = function(r) end <<- r)
    priv$start_job("next", function(g) 1, on_end = function(r) queued <<- r)
    later::run_now(0.5)
    tools::pskill(a, tools::SIGKILL)
    expect_true(pump_until(function() !is.null(end) && !is.null(queued), timeout = 15))
    for (r in list(end, queued)) {
        expect_identical(r$state, "error")
        expect_match(r$message, "the R worker exited; the next job starts another\\. What it printed is in .*worker\\.log")
    }
    expect_length(jv$v$jobs()$id, 0L)
    b <- pid()
    expect_false(identical(b, a))

    # One that exits between jobs: the next starts another
    profile <- priv$job_profile
    tools::pskill(b, tools::SIGKILL)
    expect_true(pump_until(function() .job_daemon_lost(profile), timeout = 10))
    expect_false(identical(pid(), b))
    expect_true(paste("worker", a) %in% readLines(priv$worker_log()))
})

test_that("a worker that exits twice in a row stops jobs until restart_worker()", {
    jv <- jobs_viewer()
    on.exit(jv$v$close(), add = TRUE)
    priv <- jv$priv
    die <- function(g) tools::pskill(Sys.getpid(), tools::SIGKILL)
    expect_error(priv$run_job("t", "die", die), "exited; the next job starts another")
    expect_error(priv$run_job("t", "die", die), "exited again, so jobs wait for viewer\\$restart_worker\\(\\)")
    # Not started: fails at once
    t0 <- Sys.time()
    expect_error(priv$run_job("t", "one", function(g) 1), "exited twice in a row")
    expect_lt(as.numeric(Sys.time() - t0, units = "secs"), 2)
    expect_null(priv$job_profile)
    expect_length(jv$v$jobs()$id, 0L)
    # A page that connects hears that jobs are stopped, and of the restart
    testthat::skip_if_not_installed("websocket")
    a <- ws_client(ws_url(jv$v), load = priv$load_seq)
    on.exit(a$ws$close(), add = TRUE, after = FALSE)
    expect_true(pump_until(function() length(ws_msgs(a, "worker")) > 0L))
    expect_true(ws_msgs(a, "worker")[[1L]]$data$stopped)

    expect_identical(jv$v$restart_worker(), jv$v)
    expect_true(pump_until(function() length(ws_msgs(a, "worker")) > 1L))
    expect_false(ws_msgs(a, "worker")[[2L]]$data$stopped)
    expect_identical(priv$run_job("t", "one", function(g) 1), 1)
    # A job ended on the new worker: one exit restarts again
    expect_error(priv$run_job("t", "die", die), "the next job starts another")
    expect_identical(priv$run_job("t", "one", function(g) 1), 1)
})

test_that("a job the page started reports to the page when it ends; R's to the console", {
    jv <- jobs_viewer()
    on.exit(jv$v$close(), add = TRUE)
    priv <- jv$priv
    end <- NULL
    expect_no_warning(priv$for_page("pull", priv$start_job("from page", function(g) 1,
        apply = function(x) warning("[site] applied ", x), on_end = function(r) end <<- r)))
    expect_no_warning(expect_true(pump_until(function() !is.null(end), timeout = 30)))
    e <- utils::tail(priv$log_entries, 1L)[[1L]]
    expect_identical(e$action, "warning")
    expect_identical(e$detail$where, "from page")
    expect_identical(e$detail$message, "applied 1")

    end <- NULL
    priv$start_job("from R", function(g) 1,
        apply = function(x) warning("applied ", x), on_end = function(r) end <<- r)
    expect_warning(pump_until(function() !is.null(end), timeout = 30), "applied 1")
})

test_that("a lost or restarted worker ends the jobs in it, not one in another worker", {
    jv <- jobs_viewer()
    on.exit(jv$v$close(), add = TRUE)
    priv <- jv$priv
    pid <- function() priv$run_job("t", "pid", function(g) Sys.getpid())
    a <- pid()
    # A job in a worker of its own (as an import's), standing in
    other <- new.env(parent = emptyenv())
    other$profile <- "elsewhere"
    other$end <- function(...) stop("ended by the viewer's worker")
    priv$running_jobs[["999"]] <- other
    on.exit(priv$running_jobs[["999"]] <- NULL, add = TRUE, after = FALSE)
    expect_length(priv$in_worker(), 0L)
    tools::pskill(a, tools::SIGKILL)
    expect_true(pump_until(function() .job_daemon_lost(priv$job_profile), timeout = 10))
    expect_false(identical(pid(), a))
    expect_identical(priv$running_jobs[["999"]], other)
    jv$v$restart_worker()
    expect_identical(priv$running_jobs[["999"]], other)
    expect_null(other$cancelled)
})

test_that("a job in a worker of its own and the viewer's worker do not end each other", {
    jv <- jobs_viewer()
    on.exit(jv$v$close(), add = TRUE)
    priv <- jv$priv
    pid <- function() priv$run_job("t", "pid", function(g) Sys.getpid())
    a <- pid()
    # Its own worker exiting ends it alone, naming its own log
    end <- NULL
    priv$start_job("own", function() tools::pskill(Sys.getpid(), tools::SIGKILL), own = TRUE,
        on_end = function(r) end <<- r)
    expect_true(pump_until(function() !is.null(end), timeout = 60))
    expect_identical(end$state, "error")
    expect_match(end$message, "its R worker exited; what it printed is in .*jobs.*\\.log$")
    expect_identical(priv$worker_lost, 0L)
    expect_identical(pid(), a)
    # The viewer's worker exiting leaves it running
    end <- NULL
    priv$start_job("own", function() { Sys.sleep(4); 2 }, own = TRUE, on_end = function(r) end <<- r)
    tools::pskill(a, tools::SIGKILL)
    expect_true(pump_until(function() .job_daemon_lost(priv$job_profile), timeout = 10))
    expect_false(identical(pid(), a))
    expect_true(pump_until(function() !is.null(end), timeout = 60))
    expect_identical(end$state, "done")
    expect_identical(end$result, 2)
})
