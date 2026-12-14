# ── Workflow projects: the workflows of a lineage (adr/0043) ──────────────────
#
# A workflow project is a set of workflows (the workflow pane's tabs) over one
# object's lineage (`objUID()`), kept in the project at lens/workflows/<id>/
# and owned by the user who made it. Each workflow continues from a snapshot of
# the lineage, by name, and its Save steps write snapshots other workflows
# continue from: nothing else passes between them. A Save step that writes a
# new snapshot starts the workflows of the set that continue from its name.
#
# On disk, JSON and parquet only (as Lens saves, adr/0026):
#   workflow.json        version 4: id, label, owner, host, object, created,
#                        updated, the workflows in order (each `$snapshot()`),
#                        the active one, the selections' cells taken
#   workflow/<hash>-<table>.parquet   result tables, written once
#   selections/<hash>.parquet        the cells a selection parameter took
#   lock.json            who has it open to change: user, host, pid, session;
#                        rewritten every .heartbeat_s while open
#
# Set up when the workflow pane opens or `viewer$workflows()` is called, and
# written on its first change and then whenever it changes (`write()`, from
# the viewer's autosave). Only its owner changes or runs it, from one session
# at a time; others open it to read (`readonly()`).

.wp_format <- 4L

.wp_root <- function(path) file.path(path, "lens", "workflows")

# The workflow projects of project `path` (of lineage `object` when given, NULL
# for an object with none): a data.frame of id, label, owner, host, object,
# created, updated, tabs, live (open to change in a running session) and dir,
# the most recently updated first
.wp_list <- function(path, object) {
    root <- .wp_root(path)
    dirs <- if (dir.exists(root)) list.dirs(root, recursive = FALSE) else character()
    dirs <- dirs[!nzchar(Sys.readlink(dirs))]
    any <- missing(object)
    rows <- lapply(dirs, function(d) {
        j <- .read_bundle_json(file.path(d, "workflow.json"))
        if (!is.list(j) || !identical(as.integer(j$version), .wp_format) ||
                !identical(j$id, basename(d))) return(NULL)
        if (!any && !identical(j$object, object)) return(NULL)
        data.frame(id = j$id, label = as.character(j$label %||% j$id),
            owner = as.character(j$owner %||% ""), host = as.character(j$host %||% ""),
            object = as.character(j$object %||% NA), created = as.numeric(j$created %||% NA),
            updated = as.numeric(j$updated %||% NA), tabs = length(j$tabs %||% list()),
            live = !is.null(.wp_holder(d)), dir = d, stringsAsFactors = FALSE)
    })
    rows <- Filter(Negate(is.null), rows)
    if (!length(rows)) return(data.frame(id = character(), label = character(),
        owner = character(), host = character(), object = character(), created = numeric(),
        updated = numeric(), tabs = integer(), live = logical(), dir = character()))
    out <- do.call(rbind, rows)
    out[order(-out$updated), , drop = FALSE]
}

# The session holding workflow project `dir` open to change: its lock.json, or
# NULL when none does (no lock, or its session ended). As .session_live(): on
# this machine a process that runs, elsewhere a lock beaten lately.
.wp_holder <- function(dir) {
    f <- file.path(dir, "lock.json")
    b <- .read_bundle_json(f)
    if (!is.list(b)) return(NULL)
    live <- if (identical(b$host, Sys.info()[["nodename"]]) && is.numeric(b$pid)) {
        if (b$pid == Sys.getpid())
            any(vapply(as.list(.lens_registry), function(v)
                identical(get("private", v$.__enclos_env__)$session_id, b$session), NA))
        else isTRUE(tryCatch(tools::pskill(b$pid, 0L), error = function(e) FALSE,
            warning = function(w) FALSE))
    } else isTRUE(as.numeric(difftime(Sys.time(), file.mtime(f), units = "secs")) <
        4 * .heartbeat_s)
    if (live) b
}

# Delete the snapshots of project `src` whose names start with `prefix`
# (workflows' checkpoints): their objects go, the artifacts only they held are
# left for sourcePrune()
.drop_snapshots <- function(src, prefix) {
    info <- GiottoDisk::snapshotInfo(src)
    for (n in unique(info$name[startsWith(info$name, prefix)]))
        suppressMessages(GiottoDisk::snapshotDelete(src, n))
    invisible()
}

# A new workflow project id: wp-<date>-<random>
.wp_new_id <- function() paste0("wp-", format(Sys.time(), "%Y%m%d"), "-", .rand_id(6L))

# A snapshot name made from a label: lower case, runs of other characters as _
.wp_slug <- function(x) {
    x <- gsub("[^a-z0-9]+", "_", tolower(x))
    x <- gsub("^_+|_+$", "", x)
    if (nzchar(x)) x else "saved"
}

# `make(id, hooks)` makes a workflow (`.LensWorkflow`) with the hooks a
# workflow of a set takes. `host`: what the set needs of the viewer:
#   snapshots()       the project's snapshots (GiottoDisk::snapshotInfo())
#   dir               the project's path (NULL: none; nothing is written)
#   user, session     who and which session this is
#   shown()           list(name, tag) of the snapshot the viewer shows
#   selections()      the viewer's saved selections' names
#   cells(name)       a saved selection's cell IDs now
#   drop(prefix)      delete the snapshots whose names start with `prefix`
# `meta`: an existing project's (from workflow.json), NULL for a new one.
.LensWorkflowSet <- R6::R6Class(".LensWorkflowSet",
    public = list(
        initialize = function(make, host, meta = NULL, on_change = NULL) {
            private$make <- make
            private$host <- host
            private$on_change <- on_change
            me <- host$user %||% Sys.info()[["user"]]
            private$proj <- meta %||% list(id = .wp_new_id(), label = "Workflows", owner = me,
                host = Sys.info()[["nodename"]], object = host$object, created = as.numeric(Sys.time()))
            private$sel_api <- list(
                names = function() host$selections(),
                freeze = function(name) private$freeze(name),
                frozen = function(key) {
                    f <- private$frozen[[key]]
                    if (!is.null(f)) f[c("name", "n", "at")]
                },
                ids = function(key) private$frozen_ids(key))
            private$lock()
        },

        # ── The workflows (tabs) ──

        # Add a workflow labelled `label` (default "Workflow <n>") continuing
        # from snapshot `input` (a name; default the one the viewer shows);
        # returns its id
        add = function(label = NULL, id = NULL, input = NULL) {
            private$writable()
            n <- length(private$wfs) + 1L
            id <- id %||% {
                k <- n
                while (paste0("wf", k) %in% names(private$wfs)) k <- k + 1L
                paste0("wf", k)
            }
            if (!grepl("^[A-Za-z][A-Za-z0-9_]*$", id) || id %in% names(private$wfs))
                stop("[LensWorkflowSet] not a new workflow id: ", id, call. = FALSE)
            auto <- is.null(label)
            if (auto) {
                k <- n
                taken <- vapply(private$wfs, `[[`, "", "label")
                while (paste("Workflow", k) %in% taken) k <- k + 1L
                label <- paste("Workflow", k)
            }
            private$check_label(label)
            name <- input %||% private$shown()$name
            private$check_input(id, name)
            ch <- private$make(id, private$hooks(id, list(name = name, tag = private$resolve(name))))
            # Over the snapshot of one set up already, it takes that setup
            for (o in private$wfs) ch$set_info(o$wf$worker_info())
            private$wfs[[id]] <- list(id = id, label = trimws(label), wf = ch, auto = auto)
            if (is.null(private$current)) private$current <- id
            private$touch()
            invisible(id)
        },

        # Remove workflow `id`; the set always keeps one. The snapshots its
        # Save steps wrote stay; its checkpoints go.
        remove = function(id) {
            private$writable()
            private$check(id)
            private$wfs[[id]]$wf$cancel()
            private$wfs[[id]] <- NULL
            if (is.function(private$host$drop))
                private$host$drop(paste0("wfc_", private$proj$id, "_", id, "_"))
            if (!length(private$wfs)) self$add()
            if (identical(private$current, id)) private$current <- names(private$wfs)[[1L]]
            private$touch()
            invisible(self)
        },

        rename = function(id, label) {
            private$writable()
            private$check(id)
            private$check_label(label)
            private$wfs[[id]]$label <- trimws(label)
            private$wfs[[id]]$auto <- FALSE
            private$touch()
            invisible(self)
        },

        # Workflow `id` continues from snapshot `name`; refused when it would
        # continue, through saves, from its own output
        set_input = function(id, name) {
            private$writable()
            private$check(id)
            private$check_input(id, name)
            private$wfs[[id]]$wf$set_input(name, private$resolve(name))
            invisible(self)
        },

        # Show workflow `id` on the page (the one messages without an id go to)
        activate = function(id) {
            private$check(id)
            private$current <- id
            # The page shows it: its worker is set up without waiting
            private$wfs[[id]]$wf$open()
            private$touch()
            invisible(self)
        },

        # The workflow `id` (default: the active one)
        get = function(id = NULL) {
            if (!length(private$wfs)) {
                # A set read only gets its first workflow only from its file
                ro <- private$ro
                private$ro <- NULL
                on.exit(private$ro <- ro, add = TRUE)
                self$add()
            }
            id <- id %||% private$current
            private$check(id)
            private$wfs[[id]]$wf
        },
        active = function() private$current,

        # The workflows: id, label, input (the snapshot name it continues
        # from), steps, whether active
        list = function() {
            w <- unname(private$wfs)
            data.frame(id = vapply(w, `[[`, "", "id"), label = vapply(w, `[[`, "", "label"),
                input = vapply(w, function(x) x$wf$input()$name %||% "", ""),
                steps = vapply(w, function(x) nrow(x$wf$steps()), 0L),
                active = vapply(w, function(x) identical(x$id, private$current), NA),
                row.names = NULL)
        },

        # Add template `template` to workflow `id`; a workflow with an
        # automatic label and no steps takes the template's label
        add_template = function(id, template, ...) {
            ch <- self$get(id)
            x <- private$wfs[[id %||% private$current]]
            empty <- !ch$has_work()
            ids <- ch$add_template(template, ...)
            ps <- .step_templates()[[template]]
            if (empty && isTRUE(x$auto) && !is.null(ps$label) &&
                    !ps$label %in% vapply(private$wfs, `[[`, "", "label"))
                self$rename(x$id, ps$label)
            invisible(ids)
        },

        # Run workflow `id`'s stale steps down to `through`, waiting; then the
        # workflows continuing from what its Save steps wrote, in turn
        run = function(id = NULL, through = NULL) {
            private$writable()
            private$sync <- private$sync + 1L
            on.exit(private$sync <- private$sync - 1L, add = TRUE)
            self$get(id)$run(through)
            done <- character()
            while (length(private$queue)) {
                nxt <- private$queue[[1L]]
                private$queue <- private$queue[-1L]
                if (nxt %in% done || is.null(private$wfs[[nxt]])) next
                done <- c(done, nxt)
                private$wfs[[nxt]]$wf$run()
            }
            invisible(self)
        },
        start = function(id = NULL, through = NULL) {
            private$writable()
            self$get(id)$start(through)
            invisible(self)
        },
        cancel = function() {
            for (x in private$wfs) x$wf$cancel()
            invisible(self)
        },
        busy = function() any(vapply(private$wfs, function(x) x$wf$busy(), NA)),
        ready = function() length(private$wfs) > 0L && self$get()$ready(),
        open = function() {
            self$get()$open()
            invisible(self)
        },
        has_work = function() any(vapply(private$wfs, function(x) x$wf$has_work(), NA)),

        # ── The workflow project ──

        # id, label, owner, object, dir (NULL until written or without a
        # project), readonly (why it cannot be changed, or NULL) and whether it
        # is written
        info = function() c(private$proj[c("id", "label", "owner", "object")],
            list(dir = private$dir(), readonly = private$ro, written = private$written)),
        # Why it cannot be changed here (another's, or open in another
        # session), or NULL
        readonly = function() private$ro,
        rename_project = function(label) {
            private$writable()
            private$check_label(label)
            private$proj$label <- trimws(label)
            private$touch()
            invisible(self)
        },

        # Write it to its folder when it changed since: the first time once it
        # has work (a set never changed is never written). Returns whether it
        # wrote.
        write = function() {
            dir <- private$dir()
            if (!private$dirty || !is.null(private$ro) || is.null(dir)) return(invisible(FALSE))
            if (!private$written && !self$has_work()) return(invisible(FALSE))
            dir.create(file.path(dir, "workflow"), recursive = TRUE, showWarnings = FALSE)
            dir.create(file.path(dir, "selections"), showWarnings = FALSE)
            if (!private$written) private$beat(force = TRUE)
            for (t in self$result_tables()) {
                f <- file.path(dir, t$file)
                if (!file.exists(f)) arrow::write_parquet(t$table, f)
            }
            for (k in names(private$frozen)) {
                f <- file.path(dir, "selections", paste0(sub("^sel:", "", k), ".parquet"))
                if (!file.exists(f)) arrow::write_parquet(data.frame(cell_ID = private$frozen_ids(k)), f)
            }
            private$proj$updated <- as.numeric(Sys.time())
            .write_json_atomic(self$snapshot(), file.path(dir, "workflow.json"))
            private$written <- TRUE
            private$dirty <- FALSE
            invisible(TRUE)
        },
        # Rewrite lock.json when a beat is due (the viewer's autosave)
        heartbeat = function() private$beat(),
        # Let go of it: the lock goes, nothing runs
        release = function() {
            self$cancel()
            f <- if (!is.null(private$dir())) file.path(private$dir(), "lock.json")
            b <- if (!is.null(f)) .read_bundle_json(f)
            if (is.list(b) && identical(b$session, private$host$session) &&
                    isTRUE(b$pid == Sys.getpid())) unlink(f)
            invisible(self)
        },

        # What workflow.json holds
        snapshot = function() list(version = .wp_format, id = private$proj$id,
            label = private$proj$label, owner = private$proj$owner, host = private$proj$host,
            object = private$proj$object, created = private$proj$created,
            updated = private$proj$updated %||% as.numeric(Sys.time()),
            active = private$current,
            tabs = unname(lapply(private$wfs, function(x) list(id = x$id, label = x$label,
                auto = isTRUE(x$auto), workflow = x$wf$snapshot()))),
            selections = lapply(private$frozen, function(f) f[c("name", "n", "at")])),
        result_tables = function() unlist(lapply(unname(private$wfs), function(x)
            x$wf$result_tables()), recursive = FALSE),

        # Rebuild what snapshot() gave (`read_table(file)` reads a result
        # table, `read_cells(key)` a selection's cells). Values are checked as
        # set() checks them. Returns what was left out.
        restore = function(snap, read_table, read_cells = function(key) NULL) {
            one <- function(x) is.character(x) && length(x) == 1L && !is.na(x) && nzchar(x)
            for (x in private$wfs) x$wf$cancel()
            private$wfs <- list()
            private$current <- NULL
            private$frozen <- list()
            for (k in names(snap$selections %||% list())) {
                f <- snap$selections[[k]]
                if (grepl("^sel:[0-9a-f]{32}$", k) && is.list(f) && one(f$name))
                    private$frozen[[k]] <- list(name = f$name, n = as.integer(f$n %||% NA),
                        at = as.numeric(f$at %||% NA), read = function() read_cells(k))
            }
            left <- character()
            ro <- private$ro
            private$ro <- NULL
            on.exit(private$ro <- ro, add = TRUE)
            for (w in snap$tabs %||% list()) {
                if (!is.list(w) || !one(w$id) || !grepl("^[A-Za-z][A-Za-z0-9_]*$", w$id) ||
                        !one(w$label) || w$id %in% names(private$wfs)) {
                    left <- c(left, "a workflow")
                    next
                }
                name <- if (is.list(w$workflow$input) && one(w$workflow$input$name))
                    w$workflow$input$name else private$shown()$name
                ch <- private$make(w$id, private$hooks(w$id, list(name = name,
                    tag = private$resolve(name))))
                private$wfs[[w$id]] <- list(id = w$id, label = trimws(w$label), wf = ch,
                    auto = isTRUE(w$auto))
                l <- ch$restore(w$workflow, read_table)
                if (length(l)) left <- c(left, paste0(w$label, ": ", l))
            }
            if (one(snap$active) && snap$active %in% names(private$wfs)) private$current <- snap$active
            else if (length(private$wfs)) private$current <- names(private$wfs)[[1L]]
            private$written <- TRUE
            private$dirty <- FALSE
            private$notify()
            unique(left)
        },

        # ── For the viewer ──

        # The active workflow's state, with the tabs, the project and the
        # snapshots of the lineage a workflow can continue from
        state = function() {
            st <- self$get()$state()
            c(st, list(active = private$current,
                tabs = unname(lapply(private$wfs, function(x) {
                    # A tab not set up yet is not planned here: that would set
                    # its worker up while the page waits
                    up <- x$wf$ready() && !x$wf$input()$moved %||% FALSE
                    s <- if (up) x$wf$steps()$status else rep("stale", x$wf$size())
                    inp <- x$wf$input()
                    list(id = x$id, label = x$label, busy = x$wf$busy(), steps = length(s),
                        status = private$tab_status(x$wf$busy(), s), input = inp$name %||% "",
                        saves = as.list(x$wf$save_names()))
                })),
                project = list(id = private$proj$id, label = private$proj$label,
                    owner = private$proj$owner, readonly = private$ro,
                    mine = identical(private$proj$owner, private$host$user)),
                shown = private$shown()$name, snapshots = private$lineage()))
        },
        # Cell metadata the workflows' done steps reported, joined by cell_ID
        meta = function() {
            out <- NULL
            for (x in private$wfs) {
                m <- x$wf$meta()
                if (is.null(m)) next
                if (is.null(out)) { out <- m; next }
                out <- out[setdiff(names(out), setdiff(names(m), "cell_ID"))]
                out <- merge(out, m, by = "cell_ID", all = TRUE, sort = FALSE)
            }
            out
        },
        take_color = function() {
            col <- NULL
            for (x in private$wfs) col <- x$wf$take_color() %||% col
            col
        },
        item_job = function(key) {
            for (x in private$wfs) {
                j <- x$wf$item_job(key)
                if (!is.null(j)) return(j)
            }
            NULL
        },
        # Look at the project's snapshots again (a save from elsewhere)
        refresh = function() {
            private$snaps <- NULL
            private$notify()
            invisible(self)
        }
    ),

    private = list(
        make = NULL, host = NULL, on_change = NULL, sel_api = NULL,
        proj = NULL,             # list(id, label, owner, host, object, created, updated)
        wfs = list(),            # by id: list(id, label, wf, auto (label not chosen))
        current = NULL,          # the active workflow's id
        frozen = list(),         # by key sel:<hash>: list(name, n, at, ids or read())
        ro = NULL,               # why it cannot be changed here, or NULL
        dirty = FALSE,           # changed since written
        written = FALSE,         # has a folder of its own
        beat_at = 0,
        sync = 0L,               # run()s under way: saves queue their followers
        queue = character(),     # workflows to run after the run under way
        snaps = NULL,            # the project's snapshots, cached: list(at, mtime, info)

        # The snapshot the viewer shows, list(name, tag): it does not change
        # while the set is open (a switch closes it)
        shown_snap = NULL,
        shown = function() private$shown_snap %||% (private$shown_snap <- private$host$shown()),

        dir = function() {
            p <- private$host$dir
            if (!is.null(p)) file.path(.wp_root(p), private$proj$id)
        },

        # Take the lock, unless this is another's or another session holds it:
        # then the set is read only, with the reason
        lock = function() {
            me <- private$host$user %||% Sys.info()[["user"]]
            if (!identical(private$proj$owner, me)) {
                private$ro <- sprintf("this workflow project is %s's; copy it to change it",
                    private$proj$owner)
                return(invisible())
            }
            dir <- private$dir()
            b <- if (!is.null(dir)) .wp_holder(dir)
            if (!is.null(b) && !identical(b$session, private$host$session))
                private$ro <- sprintf("open in another session (%s); close it there to change it here",
                    b$host %||% "")
        },
        beat = function(force = FALSE) {
            dir <- private$dir()
            if (!is.null(private$ro) || is.null(dir) || !dir.exists(dir)) return(invisible())
            if (!force && as.numeric(Sys.time()) - private$beat_at < .heartbeat_s) return(invisible())
            .write_json_atomic(list(user = private$proj$owner, host = Sys.info()[["nodename"]],
                pid = Sys.getpid(), session = private$host$session, beat = as.numeric(Sys.time())),
                file.path(dir, "lock.json"))
            private$beat_at <- as.numeric(Sys.time())
            invisible()
        },
        writable = function() {
            if (!is.null(private$ro)) stop("[LensWorkflowSet] ", private$ro, call. = FALSE)
        },

        # The project's snapshots that are not deleted, looked up again when
        # its giottosave/ changed or after a few seconds
        snapshots = function() {
            gs <- if (!is.null(private$host$dir)) file.path(private$host$dir, "giottosave")
            mt <- if (!is.null(gs)) file.mtime(gs) else NA
            s <- private$snaps
            if (is.null(s) || !identical(s$mtime, mt) || as.numeric(Sys.time()) - s$at > 5) {
                info <- tryCatch(private$host$snapshots(), error = function(e) NULL)
                if (is.data.frame(info) && "deleted" %in% names(info))
                    info <- info[!info$deleted, , drop = FALSE]
                s <- private$snaps <- list(at = as.numeric(Sys.time()), mtime = mt, info = info)
            }
            s$info
        },
        # The live tag of snapshot `name`, or NA
        resolve = function(name) {
            info <- private$snapshots()
            if (!is.data.frame(info) || !nrow(info)) return(NA_character_)
            rows <- info[info$name == name, , drop = FALSE]
            if (!nrow(rows)) return(NA_character_)
            rows$tag[[which.max(as.numeric(rows$created))]]
        },
        # The lineage's snapshots for the page: name, tag, created, creator,
        # and the workflow of the set whose Save step writes it
        lineage = function() {
            info <- private$snapshots()
            if (!is.data.frame(info) || !nrow(info)) return(list())
            obj <- private$proj$object
            if (!is.null(obj) && "object" %in% names(info))
                info <- info[!is.na(info$object) & info$object == obj, , drop = FALSE]
            # Checkpoints are not for continuing from
            info <- info[!startsWith(info$name, "wfc_"), , drop = FALSE]
            info <- info[order(-as.numeric(info$created)), , drop = FALSE]
            by <- private$writers()
            lapply(seq_len(nrow(info)), function(i) list(name = info$name[[i]], tag = info$tag[[i]],
                created = as.numeric(info$created[[i]]), creator = info$creator[[i]],
                by = by[[info$name[[i]]]] %||% ""))
        },
        # The label of the workflow whose Save step writes each name
        writers = function() {
            out <- list()
            for (x in private$wfs) for (n in x$wf$save_names()) out[[n]] <- x$label
            out
        },

        # The cells of saved selection `name` taken now, kept by their key
        freeze = function(name) {
            ids <- as.character(private$host$cells(name))
            key <- paste0("sel:", .strings_md5(c(name, ids)))
            if (is.null(private$frozen[[key]]))
                private$frozen[[key]] <- list(name = name, n = length(ids),
                    at = as.numeric(Sys.time()), ids = ids)
            private$touch()
            key
        },
        frozen_ids = function(key) {
            f <- private$frozen[[key]]
            if (is.null(f)) stop("[LensWorkflowSet] no cells kept for ", key, call. = FALSE)
            if (is.null(f$ids)) {
                ids <- f$read()
                if (is.null(ids)) stop("[LensWorkflowSet] the cells of '", f$name,
                    "' could not be read", call. = FALSE)
                private$frozen[[key]]$ids <- ids
                return(ids)
            }
            f$ids
        },

        # The arguments workflow `id` takes as one of the set
        hooks = function(id, input) list(
            input = input,
            resolve = function(name) private$resolve(name),
            selections = private$sel_api,
            on_saved = function(name, tag) private$saved(id, name, tag),
            check_save = function(name) private$check_save(id, name),
            save_name = function() private$new_save_name(id),
            checkpoints = if (!is.null(private$host$dir)) list(
                prefix = paste0("wfc_", private$proj$id, "_", id), session = private$host$session),
            writable = function() private$writable(),
            on_change = function(ch) private$changed(id)),

        # A Save step of workflow `id` wrote `tag` of `name`: the workflows
        # continuing from it go on, after the run under way when it waits
        saved = function(id, name, tag) {
            private$snaps <- NULL
            for (x in private$wfs) {
                if (identical(x$id, id) || !identical(x$wf$input()$name, name)) next
                if (private$sync > 0L) private$queue <- c(private$queue, x$id)
                else if (!x$wf$busy()) x$wf$start()
            }
        },

        # Which workflows continue from each workflow's saves, with `id`'s
        # input or save names as given: a cycle there is an error
        check_cycle = function(id, input = NULL, saves = NULL) {
            ins <- lapply(private$wfs, function(x) x$wf$input()$name %||% "")
            outs <- lapply(private$wfs, function(x) x$wf$save_names())
            if (!is.null(input)) ins[[id]] <- input
            if (!is.null(saves)) outs[[id]] <- saves
            next_of <- function(t) names(Filter(function(i) i %in% outs[[t]], ins))
            # From `id` along continuing workflows: back to `id` is a cycle
            seen <- character()
            todo <- next_of(id)
            while (length(todo)) {
                t <- todo[[1L]]
                todo <- todo[-1L]
                if (identical(t, id)) stop("[LensWorkflowSet] that would make a workflow continue, ",
                    "through saves, from its own output", call. = FALSE)
                if (t %in% seen) next
                seen <- c(seen, t)
                todo <- c(todo, next_of(t))
            }
        },
        check_input = function(id, name) {
            if (!is.character(name) || length(name) != 1L || !nzchar(name))
                stop("[LensWorkflowSet] a workflow continues from one snapshot, by name", call. = FALSE)
            if (!is.null(private$wfs[[id]]) && name %in% private$wfs[[id]]$wf$save_names())
                stop("[LensWorkflowSet] a workflow cannot continue from its own save '", name, "'",
                    call. = FALSE)
            if (!is.null(private$wfs[[id]])) private$check_cycle(id, input = name)
        },
        check_save = function(id, name) {
            x <- private$wfs[[id]]
            if (is.null(x)) return(invisible())
            if (identical(x$wf$input()$name, name))
                stop("[LensWorkflowSet] a Save step cannot write '", name, "', the snapshot its ",
                    "workflow continues from", call. = FALSE)
            for (o in private$wfs) if (!identical(o$id, id) && name %in% o$wf$save_names())
                stop("[LensWorkflowSet] '", name, "' is written by a Save step of ", o$label,
                    call. = FALSE)
            private$check_cycle(id, saves = union(x$wf$save_names(), name))
        },
        # A name for a new Save step of workflow `id`: from its label, one no
        # snapshot or Save step has
        new_save_name = function(id) {
            base <- .wp_slug(private$wfs[[id]]$label %||% "saved")
            info <- private$snapshots()
            taken <- c(if (is.data.frame(info)) info$name,
                unlist(lapply(private$wfs, function(x) x$wf$save_names())))
            name <- base
            k <- 1L
            while (name %in% taken) name <- paste0(base, "_", k <- k + 1L)
            name
        },

        # A workflow's status for its tab: running, empty, error (a step
        # failed or is blocked), done (every step) or stale
        tab_status = function(busy, s) {
            if (busy) "running" else if (!length(s)) "empty"
            else if (any(s %in% c("error", "blocked"))) "error"
            else if (all(s == "done")) "done" else "stale"
        },
        check = function(id) {
            if (!is.character(id) || length(id) != 1L || is.null(private$wfs[[id]]))
                stop("[LensWorkflowSet] no workflow '", paste(id, collapse = ""), "'; workflows: ",
                    paste(names(private$wfs), collapse = ", "), call. = FALSE)
        },
        check_label = function(label) {
            if (!is.character(label) || length(label) != 1L || is.na(label) || !nzchar(trimws(label)))
                stop("[LensWorkflowSet] a label is one string", call. = FALSE)
        },

        # A workflow changed: one set up passes its setup to those over the
        # same snapshot that are not
        changed = function(id) {
            info <- private$wfs[[id]]$wf$worker_info()
            if (!is.null(info)) for (o in private$wfs) o$wf$set_info(info)
            private$touch()
        },
        touch = function() {
            private$dirty <- TRUE
            private$notify()
        },
        notify = function() if (is.function(private$on_change)) private$on_change(self)
    )
)
