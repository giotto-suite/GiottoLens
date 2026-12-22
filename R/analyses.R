# ── Analysis runs ─────────────────────────────────────────────────────────────
#
# An analysis module's run (PLAN_workflow.md, "Sessions, analysis modules and
# keeping results"): a short workflow owned by the session, rooted at the
# snapshot shown, on the workflow engine (R/workflow.R), seeded from the
# analysis's template. Runs explore one state: they are the session's work, not
# the lineage's record, and only add columns and tables. A run's per-cell
# outputs are the viewer's metadata, named `<run name>_<column>`; its tables stay
# with the session (`workflow/<key hash>-<table>.parquet` in the working bundle).
# A run may read the session's own columns (another run's, pushed ones): the
# worker puts them on its object by cell ID before the code runs.

# The analyses offered: what a module is for (`kind`: the shape of its results,
# which decides its views), the template its runs start from
.module_analyses <- function() {
    a <- list(
        list(id = "niches", label = "Niches", icon = "hexagon", kind = "groups",
            template = "niches"),
        list(id = "interactions", label = "Spatial interactions", icon = "git-compare-arrows",
            kind = "pairs", template = "interactions"),
        list(id = "spatial_genes", label = "Spatial genes", icon = "map", kind = "features",
            template = "spatial_genes"),
        list(id = "coexpression", label = "Co-expression modules", icon = "layers",
            kind = "features", template = "coexpression"))
    tp <- .step_templates()
    a <- lapply(a, function(x) c(x, list(brief = tp[[x$template]]$brief %||% "")))
    stats::setNames(a, vapply(a, `[[`, "", "id"))
}

# A run's name, for its columns: its label in lower case, `_` between words
.run_name <- function(label) {
    x <- gsub("^_+|_+$", "", gsub("[^a-z0-9]+", "_", tolower(label)))
    if (nzchar(x)) x else "run"
}

.LensRuns <- R6::R6Class(".LensRuns",
    public = list(
        # `make()`: a new run's workflow (rooted at the snapshot shown, with the
        # session's columns); `on_change(runs)`: after any change
        # `host`: what keeping a run needs of the viewer: list(from() (the
        # snapshot shown: name, tag), snapshots() (the project's), session,
        # workflows() (its workflow project))
        initialize = function(make, on_change = NULL, host = NULL) {
            private$make <- make
            private$on_change <- on_change
            private$host <- host
        },

        # The analyses offered: id, label, kind, icon, brief
        catalog = function() {
            cat <- .module_analyses()
            data.frame(id = names(cat), label = vapply(cat, `[[`, "", "label"),
                kind = vapply(cat, `[[`, "", "kind"), icon = vapply(cat, `[[`, "", "icon"),
                brief = vapply(cat, `[[`, "", "brief"), row.names = NULL)
        },

        # A new run of analysis `analysis`, its steps from the analysis's
        # template, named `label` (default "<analysis> <n>"); `params`: values
        # by step id, list(<step> = list(<param> = value)). Returns its id
        add = function(analysis, label = NULL, params = list()) {
            site <- "LensRuns$add"
            a <- .module_analyses()[[analysis]]
            if (is.null(a)) stop("[", site, "] no analysis '", analysis, "'; analyses: ",
                paste(names(.module_analyses()), collapse = ", "), call. = FALSE)
            n <- sum(vapply(private$runs, function(r) identical(r$analysis, analysis), NA)) + 1L
            label <- label %||% paste(a$label, n)
            private$check_label(label, site)
            private$seq <- private$seq + 1L
            id <- paste0("run_", private$seq)
            wf <- private$make()
            wf$add_template(a$template)
            for (st in names(params)) do.call(wf$set, c(list(st), params[[st]]))
            private$runs[[id]] <- list(id = id, analysis = analysis, label = label,
                name = private$free_name(label), wf = wf, created = as.numeric(Sys.time()))
            private$changed()
            invisible(id)
        },

        # Run `id` as far as its steps go (waits); returns its workflow
        run = function(id) {
            wf <- self$get(id)
            wf$run()
            invisible(wf)
        },
        # Start running `id` in the background
        start = function(id) {
            self$get(id)$start()
            invisible(self)
        },

        # Run `id`'s workflow: set its steps' values, read its results
        get = function(id) private$run_of(id, "LensRuns$get")$wf,

        # The runs: id, analysis, label, name (its columns' prefix), status,
        # kept (the snapshot it was kept as, NA if not)
        list = function() {
            rs <- unname(private$runs)
            data.frame(id = vapply(rs, `[[`, "", "id"), analysis = vapply(rs, `[[`, "", "analysis"),
                label = vapply(rs, `[[`, "", "label"), name = vapply(rs, `[[`, "", "name"),
                status = vapply(rs, function(r) private$status(r$wf), ""),
                kept = vapply(rs, function(r) r$kept$name %||% NA_character_, ""), row.names = NULL)
        },

        rename = function(id, label) {
            r <- private$run_of(id, "LensRuns$rename")
            private$check_label(label, "LensRuns$rename", but = id)
            private$runs[[id]]$label <- label
            private$runs[[id]]$name <- private$free_name(label, but = id)
            private$changed()
            invisible(self)
        },
        remove = function(id) {
            r <- private$run_of(id, "LensRuns$remove")
            r$wf$cancel()
            private$runs[[id]] <- NULL
            private$changed()
            invisible(self)
        },

        # Keep run `id` in the lineage: the object its steps made (its group
        # columns, networks, enrichments) saved as a kept child of the snapshot
        # shown, named `name` (default: the run's name, made free). The run
        # stays, marked with it. Returns the snapshot's name
        keep = function(id, name = NULL) {
            site <- "LensRuns$keep"
            r <- private$run_of(id, site)
            if (!identical(private$status(r$wf), "done"))
                stop("[", site, "] '", r$label, "' has not run since it last changed: run it first",
                    call. = FALSE)
            taken <- private$taken_names()
            if (is.null(name)) {
                name <- r$name
                n <- 1L
                while (name %in% taken) name <- paste0(r$name, "_", n <- n + 1L)
            } else if (!is.character(name) || length(name) != 1L ||
                    !grepl("^[A-Za-z0-9_-]{1,64}$", name) || name %in% taken)
                stop("[", site, "] `name` must be a free snapshot name: letters, digits, '_' or '-'",
                    call. = FALSE)
            from <- private$host$from()
            tag <- r$wf$keep(name, session = private$host$session, extra = list(lens_kept = list(
                analysis = r$analysis, run = r$label, from = from$tag)))
            private$runs[[id]]$kept <- list(name = name, tag = tag, at = as.numeric(Sys.time()))
            private$changed()
            invisible(name)
        },

        # Run `id`'s steps as a workflow of the lineage: a new tab of the
        # workflow project continuing from the snapshot shown, its values as
        # the run's, ending with a Save step. Returns the tab's id
        to_workflow = function(id) {
            r <- private$run_of(id, "LensRuns$to_workflow")
            set <- private$host$workflows()
            tab <- set$add(r$label, input = private$host$from()$name)
            ch <- set$get(tab)
            ch$restore(r$wf$snapshot(), function(f) NULL)
            ch$add("save", params = list(name = r$name))
            invisible(tab)
        },

        # The runs' per-cell outputs, as viewer columns named `<run name>_<column>`
        meta = function() {
            out <- NULL
            for (r in private$runs) {
                m <- r$wf$meta()
                if (is.null(m) || ncol(m) < 2L) next
                k <- setdiff(names(m), "cell_ID")
                names(m)[match(k, names(m))] <- paste0(r$name, "_", k)
                out <- if (is.null(out)) m else merge(out, m, by = "cell_ID", all = TRUE, sort = FALSE)
            }
            out
        },

        # For the page: the analyses offered, and each run with its steps as
        # its workflow's state() gives them
        state = function() list(
            catalog = unname(lapply(.module_analyses(), function(a)
                a[c("id", "label", "kind", "icon", "brief")])),
            runs = unname(lapply(private$runs, function(r) {
                ws <- r$wf$state()
                list(id = r$id, analysis = r$analysis, label = r$label, name = r$name,
                    kept = r$kept$name, status = private$status(r$wf), busy = isTRUE(ws$busy),
                    ready = !identical(ws$ready, FALSE), steps = ws$steps %||% list())
            }))),

        has_work = function() length(private$runs) > 0L,
        cancel = function() for (r in private$runs) r$wf$cancel(),

        # What the session keeps (state.json `analyses`), its tables named by
        # file in result_tables()
        snapshot = function() list(version = 1L, seq = private$seq,
            runs = unname(lapply(private$runs, function(r) list(id = r$id, analysis = r$analysis,
                label = r$label, name = r$name, created = r$created, kept = r$kept,
                workflow = r$wf$snapshot())))),
        result_tables = function() unlist(lapply(unname(private$runs), function(r)
            r$wf$result_tables()), recursive = FALSE),

        # Rebuild what snapshot() gave, checked as add() checks; returns what
        # was left out
        restore = function(snap, read_table) {
            left <- character()
            one <- function(x) is.character(x) && length(x) == 1L && !is.na(x) && nzchar(x)
            if (!is.list(snap) || !identical(as.integer(snap$version), 1L))
                return("the analyses (saved by another version)")
            for (r in snap$runs %||% list()) {
                if (!is.list(r) || !one(r$id) || !grepl("^run_[0-9]+$", r$id) ||
                        is.null(.module_analyses()[[r$analysis %||% ""]]) || !one(r$label) ||
                        r$id %in% names(private$runs)) {
                    left <- c(left, "an analysis run")
                    next
                }
                wf <- private$make()
                left <- c(left, wf$restore(r$workflow, read_table))
                kept <- if (is.list(r$kept) && one(r$kept$name) && one(r$kept$tag)) r$kept[c("name", "tag", "at")]
                private$runs[[r$id]] <- list(id = r$id, analysis = r$analysis, label = r$label,
                    name = private$free_name(r$label), wf = wf, kept = kept,
                    created = if (is.numeric(r$created)) r$created else as.numeric(Sys.time()))
            }
            private$seq <- max(c(0L, as.integer(snap$seq),
                as.integer(sub("^run_", "", names(private$runs)))), na.rm = TRUE)
            private$changed()
            left
        },

        print = function(...) {
            cat("<LensRuns>", length(private$runs), "runs\n")
            if (length(private$runs)) print(self$list(), row.names = FALSE)
            invisible(self)
        }
    ),
    private = list(
        make = NULL,
        on_change = NULL,
        host = NULL,
        runs = list(),
        # Snapshot names taken in the project, deleted ones included
        taken_names = function() as.character(private$host$snapshots()$name),
        seq = 0L,

        run_of = function(id, site) {
            r <- if (is.character(id) && length(id) == 1L) private$runs[[id]]
            if (is.null(r)) stop("[", site, "] no run '", paste(id, collapse = ", "), "'; runs: ",
                if (length(private$runs)) paste(names(private$runs), collapse = ", ") else "none",
                call. = FALSE)
            r
        },
        check_label = function(label, site, but = NULL) {
            if (!is.character(label) || length(label) != 1L || is.na(label) || !nzchar(trimws(label)))
                stop("[", site, "] `label` must be one string", call. = FALSE)
            taken <- vapply(private$runs[setdiff(names(private$runs), but)], `[[`, "", "label")
            if (label %in% taken) stop("[", site, "] a run is already named '", label, "'", call. = FALSE)
        },
        # A run's name not taken by another run's
        free_name = function(label, but = NULL) {
            base <- .run_name(label)
            taken <- vapply(private$runs[setdiff(names(private$runs), but)], `[[`, "", "name")
            name <- base
            n <- 1L
            while (name %in% taken) name <- paste0(base, "_", n <- n + 1L)
            name
        },
        status = function(wf) {
            st <- wf$steps()$status
            if (!length(st)) "empty"
            else if (any(st == "running")) "running"
            else if (any(st == "error")) "error"
            else if (all(st == "done")) "done"
            else if (any(st == "blocked")) "blocked"
            else "stale"
        },
        changed = function() if (is.function(private$on_change)) private$on_change(self)
    )
)
