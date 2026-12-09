# ── A set of workflows over the object shown (the Analysis panel's tabs) ───────
#
# Each workflow is a `.LensWorkflow` over the same snapshot, sharing one worker
# and its setup. A workflow's item parameters may take another workflow's
# outputs (`sources`): the newest by default, unless a default source is set
# for that kind of item. Running a step that reads one first runs, in its
# workflow, the steps up to the one that makes it. Saved as version 3 of the
# workflow in state.json: the workflows in order, each as `$snapshot()`, with
# the active one and the defaults.

# `make(id, hooks)` makes a workflow: `hooks` are the arguments a workflow of
# a set takes (sources, default_for, source_ready, run_source, forget_source,
# on_change)
.LensWorkflowSet <- R6::R6Class(".LensWorkflowSet",
    public = list(
        initialize = function(make, on_change = NULL) {
            private$make <- make
            private$on_change <- on_change
        },

        # Something the workflows read from outside changed (the saved
        # selections): the offers kept are made again
        invalidate = function() {
            private$epoch <- private$epoch + 1L
            invisible(self)
        },

        # Add a workflow labelled `label` (default "Workflow <n>"); returns its id
        add = function(label = NULL, id = NULL) {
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
            ch <- private$make(id, private$hooks(id))
            info <- Find(Negate(is.null), lapply(private$wfs, function(x) x$wf$worker_info()))
            if (!is.null(info)) ch$set_info(info)
            private$wfs[[id]] <- list(id = id, label = trimws(label), wf = ch, auto = auto)
            if (is.null(private$current)) private$current <- id
            private$notify()
            invisible(id)
        },

        # Remove workflow `id`; the set always keeps one
        remove = function(id) {
            private$check(id)
            private$wfs[[id]]$wf$cancel()
            private$wfs[[id]] <- NULL
            private$defs <- Filter(function(k) !startsWith(k, paste0("wf:", id, ":")),
                private$defs)
            if (!length(private$wfs)) self$add()
            if (identical(private$current, id)) private$current <- names(private$wfs)[[1L]]
            private$notify()
            invisible(self)
        },

        rename = function(id, label) {
            private$check(id)
            private$check_label(label)
            private$wfs[[id]]$label <- trimws(label)
            private$wfs[[id]]$auto <- FALSE
            private$notify()
            invisible(self)
        },

        # Show workflow `id` on the page (the one messages without an id go to)
        activate = function(id) {
            private$check(id)
            private$current <- id
            private$notify()
            invisible(self)
        },

        # The workflow `id` (default: the active one)
        get = function(id = NULL) {
            if (!length(private$wfs)) self$add()
            id <- id %||% private$current
            private$check(id)
            private$wfs[[id]]$wf
        },
        active = function() private$current,

        # The workflows: id, label, steps, whether active
        list = function() {
            w <- unname(private$wfs)
            data.frame(id = vapply(w, `[[`, "", "id"), label = vapply(w, `[[`, "", "label"),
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

        # The source an empty item parameter of `kind` takes when it has no
        # item made above it: a key (<name>, or wf:<workflow>:<name>), or NULL
        # to take the newest
        set_default = function(kind, key = NULL) {
            if (!is.character(kind) || length(kind) != 1L || !nzchar(kind))
                stop("[LensWorkflowSet] a default is set for one kind of item", call. = FALSE)
            if (!is.null(key) && (!is.character(key) || length(key) != 1L || is.na(key)))
                stop("[LensWorkflowSet] a default source is one key", call. = FALSE)
            private$defs[[kind]] <- if (is.null(key) || !nzchar(key)) NULL else key
            private$notify()
            invisible(self)
        },
        defaults = function() private$defs,

        # Run workflow `id`'s stale steps down to `through`, its sources first
        run = function(id = NULL, through = NULL) {
            self$get(id)$run(through)
            invisible(self)
        },
        start = function(id = NULL, through = NULL) {
            self$get(id)$start(through)
            invisible(self)
        },
        cancel = function() {
            private$waiters <- list()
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

        # The active workflow's state, with the tabs and defaults
        state = function() {
            st <- self$get()$state()
            c(st, list(active = private$current, defaults = private$defs,
                tabs = unname(lapply(private$wfs, function(x) {
                    s <- if (isTRUE(st$ready)) x$wf$steps()$status else character()
                    list(id = x$id, label = x$label, busy = x$wf$busy(), steps = length(s),
                        status = private$tab_status(x$wf$busy(), s))
                }))))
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

        snapshot = function() list(version = 3L, active = private$current,
            defaults = private$defs,
            workflows = unname(lapply(private$wfs, function(x) list(id = x$id, label = x$label,
                workflow = x$wf$snapshot())))),
        result_tables = function() unlist(lapply(unname(private$wfs), function(x)
            x$wf$result_tables()), recursive = FALSE),

        # Rebuild what snapshot() gave (version 3), or one workflow's save
        # (version 1) as the first workflow. Returns what was left out
        restore = function(snap, read_table) {
            one <- function(x) is.character(x) && length(x) == 1L && !is.na(x) && nzchar(x)
            private$waiters <- list()
            for (x in private$wfs) x$wf$cancel()
            private$wfs <- list()
            private$current <- NULL
            private$defs <- list()
            left <- character()
            ver <- suppressWarnings(as.integer(snap$version))
            parts <- if (identical(ver, 3L)) Filter(function(w) is.list(w) && one(w$id) &&
                    grepl("^[A-Za-z][A-Za-z0-9_]*$", w$id) && one(w$label), snap$workflows %||% list())
                else list(list(id = "wf1", label = "Workflow 1", workflow = snap))
            for (w in parts) {
                if (w$id %in% names(private$wfs)) { left <- c(left, "a workflow"); next }
                self$add(w$label, id = w$id)
                l <- private$wfs[[w$id]]$wf$restore(w$workflow, read_table)
                if (length(l)) left <- c(left, paste0(w$label, ": ", l))
            }
            if (!length(private$wfs)) self$add()
            if (one(snap$active) && snap$active %in% names(private$wfs)) private$current <- snap$active
            for (k in names(snap$defaults %||% list())) if (one(snap$defaults[[k]]))
                private$defs[[k]] <- snap$defaults[[k]]
            private$notify()
            unique(left)
        }
    ),

    private = list(
        make = NULL, on_change = NULL,
        wfs = list(),            # by id: list(id, label, wf, auto (label not chosen))
        current = NULL,          # the active workflow's id
        defs = list(),           # by item kind: the key an empty parameter takes
        planning = character(),  # workflows whose plan is being made: not sources
        epoch = 0L,              # changes of any workflow, the set or the selections
        memo = list(),           # offers by workflow and the workflows left out
        memo_stamp = NULL,       # the epoch and workflows' stamps `memo` was made at
        waiters = list(),        # list(wf, then): run once workflow wf is not busy
        sourcing = character(),  # "<wf>\r<step>" being run for another workflow, nested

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
                stop("[LensWorkflowSet] a workflow's label is one string", call. = FALSE)
        },

        # The arguments workflow `id` takes as one of the set
        hooks = function(id) list(
            sources = function() private$sources_for(id),
            default_for = function(kind) private$defs[[kind]],
            source_ready = function(wf, step) {
                x <- private$wfs[[wf]]
                !is.null(x) && x$wf$done(step) && x$wf$holds(step)
            },
            run_source = function(wf, step, then) private$run_source(wf, step, then),
            forget_source = function(wf, step) {
                x <- private$wfs[[wf]]
                if (!is.null(x)) x$wf$forget(step)
            },
            on_change = function(ch) private$changed(id)),

        # The other workflows' outputs, each with `ext`: list(wf, label, step,
        # okey, at, done); a workflow whose plan is being made is left out
        #
        # A workflow's offers are kept by the workflows left out of them (those
        # being planned) until anything changes: the workflows, the set or the
        # selections (`epoch`), or any workflow's results (its `stamp()`, which
        # a run changes before it tells anyone). Without that,
        # planning one of n workflows plans the others along every order of
        # them, (n-1)! times over, and again on every call (adr/0038).
        sources_for = function(id) {
            # Checked by the outermost plan only: a plan changes nothing
            if (!length(private$planning)) {
                st <- c(private$epoch, vapply(private$wfs, function(x) x$wf$stamp(), ""))
                if (!identical(st, private$memo_stamp)) {
                    private$memo <- list()
                    private$memo_stamp <- st
                }
            }
            private$planning <- c(private$planning, id)
            on.exit(private$planning <- setdiff(private$planning, id), add = TRUE)
            out <- list()
            for (x in private$wfs) {
                if (identical(x$id, id) || x$id %in% private$planning) next
                k <- paste(c(x$id, sort(private$planning)), collapse = "\r")
                offers <- private$memo[[k]]
                if (is.null(offers)) {
                    offers <- list(tryCatch(x$wf$offers(), error = function(e) list()))
                    private$memo[[k]] <- offers
                }
                for (it in offers[[1L]])
                    out[[length(out) + 1L]] <- c(it[intersect(c("kind", "name", "type", "src"), names(it))],
                        list(ext = list(wf = x$id, label = x$label, step = it$step, okey = it$okey,
                            at = it$at, done = it$done)))
            }
            out
        },

        # Run workflow `wf` down to `step`: at once (`then` NULL), or as jobs,
        # calling `then` once it is not busy
        #
        # A step already being made further up (`sourcing`) is not run again:
        # two workflows can each read the other's newest output of a name (both
        # normalize), and running one for the other would recurse until R's
        # stack runs out. The step reading it is then left with its input not made.
        run_source = function(wf, step, then) {
            x <- private$wfs[[wf]]
            if (is.null(x)) { if (is.function(then)) then(); return(invisible()) }
            if (is.null(then)) {
                k <- paste(wf, step, sep = "\r")
                if (k %in% private$sourcing) return(invisible())
                private$sourcing <- c(private$sourcing, k)
                on.exit(private$sourcing <- setdiff(private$sourcing, k), add = TRUE)
                return(x$wf$run(step))
            }
            private$waiters[[length(private$waiters) + 1L]] <- list(wf = wf, then = then)
            x$wf$start(step)
            invisible()
        },

        # A workflow changed: the others take its setup, waiters on it whose
        # workflow is not busy go on, and the set tells its owner
        changed = function(id) {
            private$epoch <- private$epoch + 1L
            x <- private$wfs[[id]]
            info <- if (!is.null(x)) x$wf$worker_info()
            if (!is.null(info)) for (o in private$wfs) o$wf$set_info(info)
            done <- Filter(function(w) identical(w$wf, id) && !isTRUE(x$wf$busy()), private$waiters)
            if (length(done)) {
                private$waiters <- Filter(function(w) !(identical(w$wf, id) && !isTRUE(x$wf$busy())),
                    private$waiters)
                for (w in done) later::later(w$then)
            }
            private$notify()
        },
        notify = function() {
            private$epoch <- private$epoch + 1L
            if (is.function(private$on_change)) private$on_change(self)
        }
    )
)
