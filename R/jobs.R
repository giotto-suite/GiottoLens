# Jobs (adr/0025): work the viewer runs in a background R process, so R's
# main thread keeps serving the page and the console stays free. Each viewer
# has one mirai daemon of its own (a compute profile named for it), started by
# the first job and stopped by close(); one that exits fails the jobs it had,
# and the next job starts another. Dispatcher is on, so a running job can
# be interrupted; cleanup is off, so the daemon keeps what it loaded between
# jobs: the object shown, read from the project path and snapshot name, and
# read again only when those change. Anything a job writes goes to that
# project's vault, never to a temp source. A job is a function of the object,
# `fun(g, ...)`; its result is applied on the main thread from the later loop.
#
# The daemon loads installed packages only, never a development copy of this
# one: the functions below run there as plain functions (`.job_fun()`), and a
# job's `fun` must call other packages by `pkg::`.

# Packages the daemon loads before anything else: arrow before GDAL (terra,
# through GiottoClass), or the two collide over the 'file' filesystem scheme
# and store reads fail ("features not found" from spatValues())
.job_packages <- c("arrow", "GiottoDisk", "GiottoClass")

# `f` without its package environment, so it runs on the daemon unchanged
.job_fun <- function(f) {
    environment(f) <- globalenv()
    f
}

# ── Daemon side (plain functions, assigned in the daemon's global env) ──────

# The object shown, loaded once per project path and snapshot name. What it
# writes goes to the project's vault.
.jw_object <- function(path, name) {
    w <- get0(".lens_w", envir = globalenv(), inherits = FALSE)
    if (!is.null(w) && identical(w$path, path) && identical(w$name, name)) return(w$g)
    assign(".lens_w", NULL, envir = globalenv())
    g <- suppressMessages(GiottoClass::loadGiotto(path, name = name, verbose = FALSE))
    if (inherits(g@source, "gDirSource"))
        GiottoDisk::setArtifactDumpDir(g@source, verbose = FALSE)
    assign(".lens_w", list(path = path, name = name, g = g), envir = globalenv())
    g
}

# do.call(fun, args), whose error is signalled again once the call is gone.
# do.call() puts the arguments themselves in the call, the object included,
# and mirai deparses every call on the stack when a job fails: over an hour
# for an object of half a million cells, with the job shown as running.
.jw_do <- function(fun, args) tryCatch(do.call(fun, args), error = function(e) {
    e["call"] <- list(NULL)
    stop(e)
})

# One job: `fun(g, ...)` over the object shown, `progress` the file
# .lens_progress() writes to (NULL: none)
.jw_run <- function(fun, args, path, name, progress) {
    assign(".lens_progress_file", progress, envir = globalenv())
    on.exit(assign(".lens_progress_file", NULL, envir = globalenv()), add = TRUE)
    .jw_do(fun, c(list(.jw_object(path, name)), args))
}

# One job in a daemon of its own (an import, adr/0035): `fun(...)`, with no
# object. Its process ID goes beside the progress file, so the viewer can tell
# when a stopped one has exited (.job_when_exited()).
.jw_call <- function(fun, args, progress) {
    if (!is.null(progress)) writeLines(as.character(Sys.getpid()), paste0(progress, ".pid"))
    assign(".lens_progress_file", progress, envir = globalenv())
    on.exit(assign(".lens_progress_file", NULL, envir = globalenv()), add = TRUE)
    .jw_do(fun, args)
}

# For a job's `fun`: report how far it is, at most every 0.25 s (and always at
# the end). The viewer reads it and tells the page.
.lens_progress <- function(done, total, what = "") {
    f <- get0(".lens_progress_file", envir = globalenv(), inherits = FALSE)
    if (is.null(f)) return(invisible())
    now <- proc.time()[["elapsed"]]
    last <- get0(".lens_progress_t", envir = globalenv(), inherits = FALSE) %||% -Inf
    if (now - last < 0.25 && done < total) return(invisible())
    assign(".lens_progress_t", now, envir = globalenv())
    tmp <- paste0(f, ".tmp")
    writeLines(paste(as.numeric(done), as.numeric(total), what, sep = "\t"), tmp)
    file.rename(tmp, f)
    invisible()
}

# For a job's `fun`: a checklist of steps, written beside the progress file
# as JSON for the viewer to send to the page. `steps`: list of list(id,
# label), all pending. Returns functions: set(id, label, state) with state
# "running", "done" or "error" (an unknown id is added before the last step),
# count(done, total) for the running step, log(text), and finish(ok), which
# marks what is still running as an error when `ok` is FALSE and drops the
# steps that never started, or marks them done when no step ever reported.
.lens_step_tracker <- function(steps) {
    s <- new.env(parent = emptyenv())
    s$steps <- lapply(steps, function(x) list(id = x$id, label = x$label, state = "pending"))
    s$log <- character()
    s$reported <- FALSE
    s$t <- -Inf
    now <- function() as.numeric(Sys.time())
    write <- function(force = TRUE) {
        f <- get0(".lens_progress_file", envir = globalenv(), inherits = FALSE)
        if (is.null(f)) return(invisible())
        t <- proc.time()[["elapsed"]]
        if (!force && t - s$t < 0.25) return(invisible())
        s$t <- t
        f <- paste0(f, ".steps")
        tmp <- paste0(f, ".tmp")
        writeLines(jsonlite::toJSON(list(steps = s$steps, log = utils::tail(s$log, 200L)),
            auto_unbox = TRUE, null = "null", digits = NA), tmp)
        file.rename(tmp, f)
        invisible()
    }
    which_id <- function(id) which(vapply(s$steps, `[[`, "", "id") == id)
    set <- function(id, label = id, state) {
        i <- which_id(id)
        if (!length(i)) {
            i <- max(length(s$steps), 1L)
            s$steps <- append(s$steps, list(list(id = id, label = label, state = "pending")),
                after = i - 1L)
        }
        st <- s$steps[[i]]
        st$state <- state
        if (state == "running") st$started <- now() else st$ended <- now()
        s$steps[[i]] <- st
        write()
    }
    list(
        set = set,
        step = function(id, label, state) {
            s$reported <- TRUE
            set(id, label, switch(state, start = "running", done = "done", "error"))
        },
        count = function(done, total) {
            i <- which(vapply(s$steps, `[[`, "", "state") == "running")
            if (!length(i)) return(invisible())
            i <- i[[length(i)]]
            first <- is.null(s$steps[[i]]$total)
            s$steps[[i]]$done <- as.numeric(done)
            s$steps[[i]]$total <- as.numeric(total)
            write(force = first || done >= total)
        },
        log = function(text) {
            s$log <- c(s$log, text)
            write(force = FALSE)
        },
        finish = function(ok) {
            states <- vapply(s$steps, `[[`, "", "state")
            if (!ok) {
                for (i in which(states == "running")) {
                    s$steps[[i]]$state <- "error"
                    s$steps[[i]]$ended <- now()
                }
            } else if (s$reported) {
                s$steps <- s$steps[states != "pending"]
            } else {
                for (i in which(states == "pending")) s$steps[[i]]$state <- "done"
            }
            write()
        },
        steps = function() s$steps
    )
}

# A steps file as list(steps, log), or NULL
.read_steps <- function(file) {
    if (is.null(file) || !file.exists(file)) return(NULL)
    tryCatch(jsonlite::fromJSON(file, simplifyVector = FALSE), error = function(e) NULL)
}

# ── Main side ───────────────────────────────────────────────────────────────

# Start the daemon for compute profile `profile` and set it up: the session's
# library paths, its packages and the job helpers. What it prints goes to
# `log` (appended), so a daemon that dies leaves its last words there.
.job_daemon <- function(profile, log = NULL) {
    mirai::daemons(1L, dispatcher = TRUE, cleanup = FALSE, .compute = profile)
    helpers <- lapply(list(.jw_object = .jw_object, .jw_do = .jw_do, .jw_run = .jw_run, .jw_call = .jw_call,
        .lens_progress = .lens_progress, .lens_step_tracker = .lens_step_tracker,
        `%||%` = function(x, y) if (is.null(x)) y else x), .job_fun)
    mirai::everywhere({
        if (!is.null(log)) {
            con <- file(log, open = "at")
            sink(con)
            sink(con, type = "message")
        }
        .libPaths(lib)
        for (p in pkgs) requireNamespace(p, quietly = TRUE)
        options(giotto.use_conda = FALSE, giotto.check_core = FALSE)
        for (n in names(helpers)) assign(n, helpers[[n]], envir = globalenv())
    }, .args = list(lib = .libPaths(), pkgs = .job_packages, helpers = helpers, log = log),
        .compute = profile)
    invisible(profile)
}

# Whether the daemon of `profile` connected once and has gone: it exited, and
# what is queued for it would wait forever
.job_daemon_lost <- function(profile) {
    s <- tryCatch(mirai::info(.compute = profile), error = function(e) NULL)
    !is.null(s) && isTRUE(s[["cumulative"]] >= 1L) && isTRUE(s[["connections"]] == 0L)
}

.job_stop_daemon <- function(profile) {
    if (!is.null(profile)) try(mirai::daemons(0L, .compute = profile), silent = TRUE)
}

# The process ID in file `f`, or NULL
.read_pid <- function(f) {
    pid <- if (file.exists(f)) suppressWarnings(as.integer(readLines(f, n = 1L, warn = FALSE)))
    if (length(pid) == 1L && !is.na(pid) && pid > 0L) pid
}

# Whether process `pid` runs. Signal 0 only asks, but not on Windows.
.pid_alive <- function(pid) {
    if (is.null(pid)) return(FALSE)
    if (.Platform$OS.type != "windows") return(isTRUE(tools::pskill(pid, 0L)))
    out <- suppressWarnings(system2("tasklist", c("/NH", "/FI", shQuote(paste("PID eq", pid))),
        stdout = TRUE, stderr = FALSE))
    any(grepl(paste0("\\b", pid, "\\b"), out))
}

# `then()` once the job process `pid` has exited, so it writes nothing more;
# killed when it has not after `timeout` seconds. Polled from the later loop,
# or with `wait` before this returns.
.job_when_exited <- function(pid, then, timeout = 5, wait = FALSE) {
    end <- Sys.time() + timeout
    killed <- FALSE
    gone <- function() {
        if (!.pid_alive(pid)) return(TRUE)
        if (!killed && Sys.time() > end) {
            killed <<- TRUE
            tools::pskill(pid, tools::SIGKILL)
        }
        # not killed either: go on rather than wait forever
        killed && Sys.time() > end + timeout
    }
    if (wait) {
        while (!gone()) Sys.sleep(0.05)
        return(then())
    }
    poll <- function() if (gone()) then() else later::later(poll, 0.05)
    poll()
    invisible()
}

# A job's error as its message: mirai gives it as printed ("Error in f(): ...")
.job_error_text <- function(e) sub("^Error( in [^:]*)?: *", "", trimws(conditionMessage(e)))

# An ask's answer from a job's end (start_job()'s `on_end`): its result
# through `data`, or its message with code "cancelled" for a cancelled one
.job_answer <- function(r, data = identity) {
    switch(r$state,
        done      = list(data = data(r$result)),
        cancelled = list(error = r$message %||% "cancelled", code = "cancelled"),
        list(error = r$message))
}

# A progress file's line as list(done, total, what), or NULL
.read_progress <- function(file) {
    if (is.null(file) || !file.exists(file)) return(NULL)
    p <- tryCatch(strsplit(readLines(file, n = 1L, warn = FALSE), "\t", fixed = TRUE)[[1L]],
        error = function(e) NULL)
    if (length(p) < 2L) return(NULL)
    list(done = as.numeric(p[[1L]]), total = as.numeric(p[[2L]]),
        what = if (length(p) > 2L) p[[3L]] else "")
}
