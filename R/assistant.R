# ── The assistant: a model in the viewer (adr/0051, adr/0053) ───────────────
#
# The page's Assistant panel (and viewer$chat() in R) talk to Claude, ChatGPT,
# Gemini, or a model of Ollama's on this computer. The first three run in their
# company's own command-line app, signed in by the user, one process per viewer
# kept for the conversation (R/assistant-providers.R); for Ollama, R sends the
# conversation and runs the tools itself (R/assistant-ollama.R).
# It drives the viewer through tools: the LensViewer methods, served to an app
# as an MCP endpoint by the viewer's own server, under a secret that only the
# app is given (.lens_app(), `routes$mcp`). It gets no other tools: no shell, no
# files, no other MCP servers, and none of the user's or a project's settings.
#
# Tools run on R's main thread, on a later() turn after the request arrives
# (the request is answered by a promise), so a tool that asks the page
# (describe(), screenshot()) waits as it would from the console. A tool
# reports its warnings and messages to the model, never the console. Each tool
# says the R code it ran: the panel shows it, so whatever the model did can be
# done again from R.

.lens_mcp_name <- "giottolens"

# The text the model is given about the viewer and how to work in it
.lens_assistant_prompt <- function() paste(
    "You are the assistant inside GiottoLens, an interactive viewer for spatial",
    "transcriptomics data (Giotto objects). The user is looking at the viewer and",
    "talks to you in its Assistant panel. You change what the viewer shows, and build",
    "and run its workflow of Giotto steps (QC, clustering, cell types, spatial genes,",
    "niches, ...), with your tools, which are the",
    "viewer's R API; the panel shows each call and the R code it ran.",
    "",
    "How to work:",
    "- For a request about the view (colour, select, zoom, show genes), act at once",
    "  with the tools, then say in one or two sentences what you did. Do not ask",
    "  for confirmation of viewer changes: they are cheap to undo.",
    "- Never guess a column, category or gene name. Look it up first:",
    "  list_columns, column_values, find_items.",
    "- To compare a gene across groups (which cluster expresses it most), pull it",
    "  with pull_genes, then summarise_by the group column. To profile groups with",
    "  several genes (a marker panel), use marker_table once, not summarise_by per gene.",
    "",
    "Running analyses: everything that changes the data is a step of the viewer's",
    "workflow (the Workflow panel): a chain of Giotto steps the user can inspect,",
    "edit and rerun, run as background jobs on the object. Results are cell columns",
    "in the viewer, kept by the user's saves; the object's own columns stay as they",
    "were. You cannot run arbitrary R code: when no library step does what is asked,",
    "say so.",
    "- Before an analysis, read its guide with analysis_guide and look at the data:",
    "  list_columns, find_items.",
    "- There is one workflow, and the user may have built steps in it: start with",
    "  workflow_steps. Extend it; do not change or remove the user's steps unless",
    "  they ask. If the steps needed are already there, use them.",
    "- Add library steps or a template (workflow_library, workflow_add), read a",
    "  step's parameters (workflow_parameters), set those that matter (workflow_set),",
    "  then workflow_run once. Read results with workflow_result.",
    "- When the user asks for an analysis (re-cluster, label cell types), do it; say",
    "  first in one sentence what you will run. On a large object (100,000+ cells) the",
    "  steps take minutes; tell the user the Workflow panel shows progress.",
    "- The object may already have columns named like a step's results (leiden_clus,",
    "  cell_type): give the step's name parameter a new name (e.g. leiden_new) so the",
    "  old ones stay to compare.",
    "- Check each step's status after a run: report one that failed or is blocked,",
    "  with its message. Never present a result that did not run.",
    "- When done, tell the user the new column names, that viewer$save() keeps the",
    "  work, and that viewer$workflow()$gobject() returns the updated giotto object",
    "  (workflow_code gives the R code that redoes it).",
    "- You cannot see the screen. describe gives the view in words; screenshot",
    "  gives you an image of it when what it looks like matters.",
    "- A selection is one rule per source, combined with AND by default. Your",
    "  selections are the source 'r' and replace each other; the user's own",
    "  brushes and lassos stay. clear_selection removes yours.",
    "- When the user asks a question about the data, answer from what the tools",
    "  return; say so when the tools cannot tell.",
    "- Keep replies short. Plain text; markdown lists, tables and `code` are rendered.",
    sep = "\n")

# The tools: name, description, JSON schema of the arguments, and `run(v, a,
# h)` with the LensViewer `v`, the arguments `a` and the host `h` (what the
# assistant is given of the viewer's internals). `run()` returns
# list(text, code, image?) or a character vector (the text).
.lens_assistant_tools <- function() {
    str <- function(desc) list(type = "string", description = desc)
    num <- function(desc) list(type = "number", description = desc)
    obj <- function(props = list(), required = character()) {
        s <- list(type = "object",
            properties = if (length(props)) props else structure(list(), names = character()))
        if (length(required)) s$required <- as.list(required)
        s
    }
    q <- function(x) encodeString(x, quote = "\"")
    shown <- function(x) paste(utils::capture.output(print(x)), collapse = "\n")
    # Genes' expression as metadata columns, the normalized values when there
    # are: list(added, have = genes now columns, missing = not in the object)
    pull_expr <- function(v, genes) {
        genes <- unique(as.character(genes))
        have <- intersect(genes, v$columns()$name)
        want <- setdiff(genes, have)
        tbl <- v$catalog()
        hit <- tbl[tbl$slot == "expression" & tbl$item %in% want, , drop = FALSE]
        hit <- hit[order(hit$item, hit$name != "normalized"), , drop = FALSE]
        hit <- hit[!duplicated(hit$item), c("source", "item"), drop = FALSE]
        added <- character()
        if (nrow(hit)) {
            before <- v$columns()$name
            v$pull(hit)
            added <- setdiff(v$columns()$name, before)
        }
        list(added = added, have = intersect(genes, v$columns()$name),
            missing = setdiff(want, hit$item))
    }
    pull_code <- function(genes) sprintf(
        "viewer$pull(subset(viewer$catalog(), slot == \"expression\" & item %%in%% c(%s)))",
        paste(q(genes), collapse = ", "))
    # A tool that waits returns poll(tick): a promise, resolved with the first
    # non-NULL `tick()`, which later() calls every quarter second. Nothing
    # blocks R while it waits; an error in `tick()` is the tool's error.
    poll <- function(tick) promises::promise(function(resolve, reject) {
        go <- function() {
            r <- .tool_result(tick())
            if (is.null(r)) later::later(go, 0.25) else resolve(r)
        }
        go()
    })
    # `fun(w)` with the viewer's workflow, its panel left shut (it shares the
    # left tray with the Assistant's); a promise of it while its worker is set up
    with_wf <- function(v, h, fun) {
        w <- v$workflow(open = FALSE)
        if (w$ready()) return(fun(w))
        w$open()
        t0 <- Sys.time()
        poll(function() {
            if (w$ready()) return(fun(w))
            if (is.function(h$cancelled) && isTRUE(h$cancelled())) stop("stopped", call. = FALSE)
            if (!w$busy() || as.numeric(Sys.time() - t0, units = "secs") > 120)
                stop("the workflow could not be set up; try again in a moment", call. = FALSE)
        })
    }
    steps_txt <- function(w) {
        s <- w$steps()
        if (!nrow(s)) return("The workflow has no steps.")
        paste(sprintf("%d. %s (%s): %s%s", seq_len(nrow(s)), s$id, s$label, s$status,
            ifelse(nzchar(s$message), paste0(" - ", s$message), "")), collapse = "\n")
    }
    step_state <- function(w, id) {
        st <- w$state()$steps
        ids <- vapply(st, `[[`, "", "id")
        if (!is.character(id) || length(id) != 1L || !id %in% ids)
            stop("no step '", id, "' in the workflow; its steps: ",
                if (length(ids)) paste(ids, collapse = ", ") else "none", call. = FALSE)
        st[[match(id, ids)]]
    }
    # The operations a template gives library step `step` (process has none of
    # its own, and does nothing without)
    template_ops <- function(step) for (t in .step_templates())
        for (s in t$steps) if (identical(s$step, step) && length(s$operations)) return(s$operations)
    # A parameter of a step's state as text; an operations parameter lists each
    # operation with its own
    param_txt <- function(p) {
        txt <- function(x) paste(vapply(unlist(x), as.character, ""), collapse = ", ")
        if (identical(p$type, "operations")) return(c(sprintf("- %s (operations, set with `operation`):", p$id),
            unlist(lapply(p$value, function(o) c(sprintf("  operation %s (%s)", o$id, o$label),
                paste0("  ", unlist(lapply(o$params, param_txt))))))))
        if (identical(p$type, "labels")) {
            gs <- vapply(p$groups, function(g) as.character(g$group), "")
            return(sprintf("- %s (labels of %s's groups) = %s; groups: %s", p$id, p$of,
                jsonlite::toJSON(list(outputs = lapply(p$outputs, function(o) list(name = o$name,
                    members = I(as.character(unlist(o$members))))), unassigned = p$unassigned), auto_unbox = TRUE),
                if (length(gs)) paste(gs, collapse = ", ") else "none until the step making the column has run"))
        }
        ch <- vapply(p$choices %||% list(), function(c) as.character(c$value %||% ""), "")
        ch <- ch[nzchar(ch)]
        sprintf("- %s (%s%s) = %s [default %s%s%s%s]%s", p$id, p$type,
            if (isTRUE(p$advanced)) ", advanced" else "", txt(p$value), txt(p$default),
            if (length(p$min)) paste("; min", p$min) else "", if (length(p$max)) paste("; max", p$max) else "",
            if (length(ch)) paste0("; one of ", paste(utils::head(ch, 30L), collapse = ", ")) else "",
            if (nzchar(p$help %||% "")) paste0(": ", substr(p$help, 1L, 400L)) else "")
    }
    # A parameter value from JSON: an array as a vector
    arg_value <- function(x) if (is.list(x) && is.null(names(x))) unlist(x) else x
    # The values given for library step or step `id`; labels as a grouping (a
    # lookup cluster = label becomes one)
    values_of <- function(w, id, vals) {
        st <- w$steps()
        lib <- .step_library()[[if (id %in% st$id) st$step[st$id == id] else id]]
        labels <- vapply(Filter(function(p) identical(p$type, "labels"), lib$params), `[[`, "", "id")
        vals <- lapply(vals %||% list(), arg_value)
        for (k in intersect(names(vals), labels)) vals[[k]] <- grouping(vals[[k]])
        vals
    }
    grouping <- function(x) {
        fields <- c("outputs", "unassigned", "overlap")
        if (length(x) && any(fields %in% names(x))) {
            more <- setdiff(names(x), fields)
            if (length(more)) stop("labels have no field '", more[1L], "'; fields: outputs, unassigned",
                call. = FALSE)
            x$unassigned <- x$unassigned %||% "keep"
            return(x)
        }
        lab <- unlist(x)
        if (!length(lab) || is.null(names(lab)) || !is.character(lab))
            stop("give labels as {\"outputs\": [{\"name\": label, \"members\": [clusters]}]} or {cluster: label}",
                call. = FALSE)
        by <- split(names(lab), factor(lab, levels = unique(lab)))
        list(outputs = unname(Map(function(n, m) list(name = n, members = m), names(by), by)),
            unassigned = "keep")
    }
    # What labels just set on step `id` name that is not a group of its column
    unmatched_txt <- function(w, id, ids) unlist(lapply(step_state(w, id)$params, function(p) {
        if (!identical(p$type, "labels") || !p$id %in% ids) return(NULL)
        gs <- vapply(p$groups, function(g) as.character(g$group), "")
        miss <- setdiff(unlist(lapply(p$outputs, `[[`, "members")), gs)
        if (length(gs) && length(miss)) sprintf("Note: %s names %s, not in %s's groups: %s.", p$id,
            paste(miss, collapse = ", "), p$of, paste(gs, collapse = ", "))
    }))
    # An argument list in R: name = value, ...
    args_code <- function(x) paste(names(x), vapply(x, function(v)
        paste(trimws(deparse(if (is.integer(v)) as.numeric(v) else v)), collapse = " "), ""),
        sep = " = ", collapse = ", ")
    # Select with `rule` (as source "r"), written in R as `rc`
    selected <- function(v, rule, rc) {
        v$select(rule)
        list(text = sprintf("%d cells selected.", length(v$selection)),
            code = sprintf("viewer$select(%s)", rc))
    }
    list(
        list(name = "describe",
            description = paste("The viewer in words: cells, the view in data coordinates, layers,",
                "colouring, the selection and its rules. With `by`, what the selection holds",
                "in that metadata column."),
            schema = obj(list(by = str("Optional metadata column to break the selection down by"))),
            run = function(v, a, h) list(text = shown(v$describe(by = a$by)),
                code = if (is.null(a$by)) "viewer$describe()" else sprintf("viewer$describe(by = %s)", q(a$by)))),
        list(name = "list_columns",
            description = paste("The metadata columns the viewer holds, with their kind",
                "(categorical or continuous) and, for categorical ones, the number of",
                "categories. These are what colour_by, column_values and the select tools take."),
            schema = obj(),
            run = function(v, a, h) {
                cols <- v$columns()
                list(text = if (!nrow(cols)) "No metadata columns yet." else shown(cols), code = "viewer$columns()")
            }),
        list(name = "column_values",
            description = paste("The values of one metadata column over all cells: each",
                "category with its count, or a numeric summary."),
            schema = obj(list(column = str("Metadata column name")), "column"),
            run = function(v, a, h) {
                x <- v$columns(a$column)
                if (is.numeric(x) && !is.factor(x))
                    return(list(text = shown(summary(x)), code = sprintf("summary(viewer$columns(%s))", q(a$column))))
                list(text = shown(utils::head(sort(table(x, useNA = "ifany"), decreasing = TRUE), 60)),
                    code = sprintf("table(viewer$columns(%s))", q(a$column)))
            }),
        list(name = "find_items",
            description = paste("Search what the object holds beyond the metadata (genes and",
                "other features, dim reductions, enrichments) by name, case ignored. Returns",
                "the matching items with their source and key."),
            schema = obj(list(query = str("Part of the item name, or a regular expression")), "query"),
            run = function(v, a, h) {
                tbl <- v$catalog()
                hit <- tbl[grepl(a$query, tbl$item, ignore.case = TRUE), c("slot", "feat_type", "name", "item", "key"), drop = FALSE]
                text <- if (!nrow(hit)) "Nothing matches." else
                    paste0(shown(utils::head(hit, 40)), if (nrow(hit) > 40) sprintf("\n... and %d more", nrow(hit) - 40) else "")
                list(text = text, code = sprintf("subset(viewer$catalog(), grepl(%s, item, ignore.case = TRUE))", q(a$query)))
            }),
        list(name = "pull_genes",
            description = paste("Add genes' expression to the metadata, one column per gene, so",
                "column_values, summarise_by and the select tools can use them. Reads the",
                "normalized values when the object has them. Returns the new columns' names."),
            schema = obj(list(genes = list(type = "array", items = list(type = "string"),
                description = "Gene names, as find_items gives them")), "genes"),
            run = function(v, a, h) {
                genes <- unique(unlist(a$genes))
                r <- pull_expr(v, genes)
                if (!length(r$have)) stop("none of these is in the object's expression: ",
                    paste(genes, collapse = ", "), "; try find_items", call. = FALSE)
                list(text = paste0(
                    if (length(r$added)) paste0("Added: ", paste(r$added, collapse = ", "), ". "),
                    if (length(setdiff(r$have, r$added))) paste0("Already columns: ",
                        paste(setdiff(r$have, r$added), collapse = ", "), ". "),
                    if (length(r$missing)) paste0("Not in the object's expression: ",
                        paste(r$missing, collapse = ", "), ".")),
                    code = pull_code(setdiff(genes, r$missing)))
            }),
        list(name = "summarise_by",
            description = paste("A numeric metadata column summarised per category of another:",
                "cells, mean, median and the share of cells above 0, for each category. For",
                "example a pulled gene by cluster, to find where it is highest."),
            schema = obj(list(column = str("Numeric metadata column, e.g. a pulled gene"),
                by = str("Categorical metadata column, e.g. clusters")), c("column", "by")),
            run = function(v, a, h) {
                x <- v$columns(a$column)
                g <- v$columns(a$by)
                if (!is.numeric(x) || is.factor(x)) stop("'", a$column, "' is not numeric", call. = FALSE)
                g <- factor(g)
                tab <- data.frame(category = levels(g),
                    cells = as.vector(table(g)),
                    mean = as.vector(tapply(x, g, mean, na.rm = TRUE)),
                    median = as.vector(tapply(x, g, stats::median, na.rm = TRUE)),
                    above_0 = as.vector(tapply(x > 0, g, mean, na.rm = TRUE)))
                tab <- tab[order(-tab$mean), , drop = FALSE]
                tab[c("mean", "median", "above_0")] <- lapply(tab[c("mean", "median", "above_0")], signif, 3)
                rownames(tab) <- NULL
                list(text = paste0(a$column, " by ", a$by, ":\n", shown(tab)),
                    code = sprintf("sort(tapply(viewer$columns(%s), viewer$columns(%s), mean), decreasing = TRUE)",
                    q(a$column), q(a$by)))
            }),
        list(name = "marker_table",
            description = paste("Many genes (or numeric columns) at once, per category of a",
                "column: the mean of each, and the percentage of cells above 0. Genes not yet",
                "columns are pulled first. Use it to profile clusters with a marker panel in",
                "one call, instead of summarise_by gene by gene."),
            schema = obj(list(genes = list(type = "array", items = list(type = "string"),
                    description = "Gene names (find_items) or numeric metadata columns"),
                by = str("Categorical metadata column, e.g. clusters")), c("genes", "by")),
            run = function(v, a, h) {
                genes <- unique(unlist(a$genes))
                r <- pull_expr(v, genes)
                cols <- Filter(function(x) is.numeric(v$columns(x)) && !is.factor(v$columns(x)), r$have)
                if (!length(cols)) stop("none of these is a gene in the object or a numeric column: ",
                    paste(genes, collapse = ", "), call. = FALSE)
                g <- factor(v$columns(a$by))
                stat <- function(f) {
                    m <- vapply(cols, function(cn) as.vector(tapply(v$columns(cn), g, f)),
                        numeric(nlevels(g)))
                    m <- matrix(m, nrow = nlevels(g), dimnames = list(levels(g), cols))
                    data.frame(cells = as.vector(table(g)), m, check.names = FALSE)
                }
                mean_tab <- stat(function(x) mean(x, na.rm = TRUE))
                mean_tab[cols] <- lapply(mean_tab[cols], signif, 2)
                pct_tab <- stat(function(x) mean(x > 0, na.rm = TRUE))
                pct_tab[cols] <- lapply(pct_tab[cols], function(x) round(100 * x))
                old <- options(width = 10000)
                on.exit(options(old), add = TRUE)
                list(text = paste0("Mean by ", a$by, ":\n", shown(mean_tab),
                    "\n\nPercent of cells above 0 by ", a$by, ":\n", shown(pct_tab[-1L]),
                    if (length(r$missing)) paste0("\n\nNot in the object's expression: ",
                        paste(r$missing, collapse = ", "), ".")),
                    code = paste0(if (length(r$added)) paste0(pull_code(r$added), "\n"),
                        sprintf("sapply(c(%s), function(x) tapply(viewer$columns(x), viewer$columns(%s), mean))",
                            paste(q(cols), collapse = ", "), q(a$by))))
            }),
        list(name = "analysis_guide",
            description = paste0("How to do an analysis with the workflow's steps: which steps, in ",
                "what order, which parameters matter, how to read the results. Read the guide ",
                "before starting an analysis it covers. Guides: ",
                paste(vapply(.lens_skills(), function(s) sprintf("%s (%s)", s$name, s$description),
                    ""), collapse = "; "), "."),
            schema = obj(list(name = str("The guide's name")), "name"),
            run = function(v, a, h) {
                s <- .lens_skills()[[a$name]]
                if (is.null(s)) stop("no guide '", a$name, "'; guides: ",
                    paste(names(.lens_skills()), collapse = ", "), call. = FALSE)
                list(text = s$body)
            }),
        list(name = "workflow_library",
            description = paste("The steps a workflow can take (Giotto's verbs with parameters:",
                "filter, process, PCA, UMAP, networks, clusters, markers, cell types, spatial",
                "genes, co-expression, niches, ...) and the templates (ready chains of them)."),
            schema = obj(),
            run = function(v, a, h) with_wf(v, h, function(w) {
                lib <- w$library()
                tpl <- w$templates()
                list(text = paste(c("Steps:", sprintf("- %s (%s): %s", lib$id, lib$label, lib$brief),
                    "", "Templates:", sprintf("- %s (%s): %s", tpl$id, tpl$label, tpl$steps)),
                    collapse = "\n"),
                    code = "viewer$workflow()$library()\nviewer$workflow()$templates()")
            })),
        list(name = "workflow_steps",
            description = paste("The workflow's steps in order: id, label, status (stale: not run",
                "with its current parameters; blocked: cannot run, the message says why) and",
                "message (a done step's summary). The user may have made some of them."),
            schema = obj(),
            run = function(v, a, h) with_wf(v, h, function(w) list(text = steps_txt(w),
                code = "viewer$workflow()$steps()"))),
        list(name = "workflow_add",
            description = paste("Add a library step, or a template's steps, to the workflow (at the",
                "end unless `at`). Nothing runs until workflow_run. Then read its parameters",
                "with workflow_parameters and set those that matter for this data."),
            schema = obj(list(step = str("A library step id"), template = str("Or a template id"),
                params = list(type = "object", description = "Optional parameter = value pairs of `step`"),
                operations = list(type = "array", description = paste("Optional, for step process:",
                    "its operations in order (default: the Preprocessing template's)"),
                    items = obj(list(op = list(type = "string", enum = list("normalize", "scale", "threshold")),
                        params = list(type = "object", description = "parameter = value pairs")), "op")),
                at = num("Optional position (1 = first)"))),
            run = function(v, a, h) with_wf(v, h, function(w) {
                if (is.null(a$step) == is.null(a$template))
                    stop("give one of `step` and `template`", call. = FALSE)
                before <- w$steps()$id
                at <- if (!is.null(a$at)) as.integer(a$at)
                at_code <- if (!is.null(at)) paste0(", at = ", at) else ""
                if (!is.null(a$template)) {
                    ids <- w$add_template(a$template, at = at)
                    code <- sprintf("viewer$workflow()$add_template(%s%s)", q(a$template), at_code)
                } else {
                    ps <- values_of(w, a$step, a$params)
                    ops <- a$operations %||% template_ops(a$step)
                    code <- sprintf("viewer$workflow()$add(%s%s%s)", q(a$step), at_code,
                        if (length(ps)) paste0(", params = list(", args_code(ps), ")") else "")
                    # A value refused must not leave the step behind
                    tryCatch({
                        ids <- w$add(a$step, at = at, params = ps)
                        for (o in ops) {
                            ov <- lapply(o$params %||% list(), arg_value)
                            w$add_operation(ids, o$op, params = ov)
                            code <- c(code, sprintf("viewer$workflow()$add_operation(%s, %s%s)", q(ids),
                                q(o$op), if (length(ov)) paste0(", params = list(", args_code(ov), ")") else ""))
                        }
                    }, error = function(e) {
                        for (id in setdiff(w$steps()$id, before)) w$remove(id)
                        stop(e)
                    })
                }
                list(text = paste0("Added: ", paste(ids, collapse = ", "), ".\n", steps_txt(w)),
                    code = paste(code, collapse = "\n"))
            })),
        list(name = "workflow_parameters",
            description = paste("A workflow step's parameters: value, default, range or choices,",
                "and what each does (from Giotto's help). Read it before workflow_set."),
            schema = obj(list(step = str("The step's id in the workflow")), "step"),
            run = function(v, a, h) with_wf(v, h, function(w) {
                st <- step_state(w, a$step)
                list(text = paste(c(sprintf("%s (%s), %s", st$id, st$label, st$status),
                    unlist(lapply(st$params, param_txt))), collapse = "\n"),
                    code = sprintf("Find(function(s) s$id == %s, viewer$workflow()$state()$steps)$params",
                        q(a$step)))
            })),
        list(name = "workflow_set",
            description = paste("Set parameters of a workflow step. The step and those below it",
                "become stale until workflow_run. With `operation`, set those of one operation",
                "of a process step. The Cell types step's labels take",
                "{\"outputs\": [{\"name\": \"T cell\", \"members\": [\"1\", \"5\"]}, ...],",
                "\"unassigned\": \"keep\"}: each output a label and the groups (clusters) it",
                "takes; \"unassigned\": \"keep\" keeps unlisted groups' names, \"na\" leaves them NA,",
                "\"other\" names them other. A lookup {\"1\": \"T cell\", \"2\": \"Macrophage\"}",
                "(cluster = label) is read too."),
            schema = obj(list(step = str("The step's id"),
                values = list(type = "object", description = "parameter = value pairs, e.g. {\"resolution\": 0.3}"),
                operation = str("Optional: the operation's id (workflow_parameters)")),
                c("step", "values")),
            run = function(v, a, h) with_wf(v, h, function(w) {
                step_state(w, a$step)
                if (!is.list(a$values) || !length(a$values) || is.null(names(a$values)))
                    stop("give `values` as {parameter: value}", call. = FALSE)
                op <- a$operation
                vals <- if (is.null(op)) values_of(w, a$step, a$values) else lapply(a$values, arg_value)
                # One at a time, so a value refused says which were set before it
                done <- character()
                bad <- NULL
                for (k in names(vals)) {
                    bad <- tryCatch({
                        if (is.null(op)) do.call(w$set, c(list(a$step), vals[k]))
                        else do.call(w$set_operation, c(list(a$step, op), vals[k]))
                        NULL
                    }, error = function(e) sub("^\\[[^]]*\\] *", "", conditionMessage(e)))
                    if (!is.null(bad)) break
                    done <- c(done, k)
                }
                list(text = paste(c(bad, if (!is.null(bad)) paste0("Set: ",
                        if (length(done)) paste(done, collapse = ", ") else "nothing", "."),
                        steps_txt(w), unmatched_txt(w, a$step, done)), collapse = "\n"),
                    error = !is.null(bad),
                    code = if (length(done)) sprintf("viewer$workflow()$%s(%s, %s)",
                        if (is.null(op)) "set" else "set_operation",
                        paste(q(c(a$step, op)), collapse = ", "), args_code(vals[done])))
            })),
        list(name = "workflow_remove",
            description = paste("Remove steps from the workflow: ones you added that failed or are",
                "not wanted. Never the user's own steps unless they ask. The steps below then",
                "read what is above them."),
            schema = obj(list(steps = list(type = "array", items = str("A step id"),
                description = "The step ids (workflow_steps)")), "steps"),
            run = function(v, a, h) with_wf(v, h, function(w) {
                ids <- unique(as.character(unlist(a$steps)))
                for (id in ids) step_state(w, id)
                for (id in ids) w$remove(id)
                list(text = paste0("Removed: ", paste(ids, collapse = ", "), ".\n", steps_txt(w)),
                    code = paste(sprintf("viewer$workflow()$remove(%s)", q(ids)), collapse = "\n"))
            })),
        list(name = "workflow_run",
            description = paste("Run the workflow's stale steps (or up to step `through`) as Giotto",
                "jobs on the object, and wait for them. Their cell columns appear in the viewer."),
            schema = obj(list(through = str("Optional: run up to this step"),
                wait = num("Seconds to wait for the steps to finish (default 1200, at most 3600)"))),
            run = function(v, a, h) with_wf(v, h, function(w) {
                if (!nrow(w$steps())) stop("the workflow has no steps; workflow_add", call. = FALSE)
                w$start(through = a$through)
                t0 <- Sys.time()
                secs <- min(max(as.numeric(a$wait %||% 1200), 0), 3600)
                poll(function() {
                    el <- as.numeric(Sys.time() - t0, units = "secs")
                    how <- if (is.function(h$workflow_shown) && !h$workflow_shown(w))
                        stop("the viewer shows another object now; this workflow was closed", call. = FALSE)
                        else if (!w$busy()) sprintf("Ended after %d s.", round(el))
                        else if (is.function(h$cancelled) && isTRUE(h$cancelled()))
                            "Stopped waiting; the steps go on running in the background."
                        else if (el >= secs) sprintf(paste("Still running after %d s; the steps go on in",
                            "the background. Call workflow_steps to see where they are."), round(el))
                    if (!is.null(how)) list(text = paste0(how, "\n", steps_txt(w)),
                        code = sprintf("viewer$workflow()$run(%s)",
                            if (is.null(a$through)) "" else paste0("through = ", q(a$through))))
                })
            })),
        list(name = "workflow_result",
            description = paste("A step's result: its summary, its cell columns and its tables (the",
                "first rows), such as the markers of each cluster."),
            schema = obj(list(step = str("The step's id"), rows = num("Table rows to show (default 15)"),
                groups = list(type = "array", items = list(type = "string"),
                    description = "Optional: only the table rows of these groups (clusters)")), "step"),
            run = function(v, a, h) with_wf(v, h, function(w) {
                st <- step_state(w, a$step)
                r <- w$result(a$step)
                if (is.null(r)) stop(sprintf("step %s is %s%s; no result for its current parameters",
                    st$id, st$status, if (nzchar(st$message)) paste0(" (", st$message, ")") else ""), call. = FALSE)
                rows <- max(1L, min(as.integer(a$rows %||% 15L), 200L))
                old <- options(width = 200L)
                on.exit(options(old), add = TRUE)
                tabs <- Filter(is.data.frame, r[setdiff(names(r), "meta")])
                table_txt <- function(k) {
                    d <- as.data.frame(tabs[[k]])
                    by <- intersect(c("cluster", "group"), names(d))
                    if (length(a$groups) && length(by))
                        d <- d[as.character(d[[by[1L]]]) %in% as.character(unlist(a$groups)), , drop = FALSE]
                    # A grouped table: its first rows are each group's, not the first group's alone
                    show <- if (length(by) && nrow(d) > rows) {
                        n <- stats::ave(seq_len(nrow(d)), as.character(d[[by[1L]]]), FUN = seq_along)
                        sort(utils::head(order(n), rows))
                    } else seq_len(min(rows, nrow(d)))
                    d2 <- d[show, , drop = FALSE]
                    num <- vapply(d2, is.double, NA)
                    d2[num] <- lapply(d2[num], signif, 3)
                    rownames(d2) <- NULL
                    c(sprintf("Table %s (%d of %d rows):", k, nrow(d2), nrow(d)), shown(d2))
                }
                list(text = paste(c(sprintf("Step %s (%s): %s", st$id, st$label, r$summary %||% st$status),
                    if (is.data.frame(r$meta)) paste("Cell columns:", paste(setdiff(names(r$meta),
                        "cell_ID"), collapse = ", ")),
                    unlist(lapply(names(tabs), table_txt))), collapse = "\n"),
                    code = sprintf("viewer$workflow()$result(%s)", q(a$step)))
            })),
        list(name = "workflow_code",
            description = paste("The R code of the workflow's steps over the giotto object `g`, with",
                "their current parameters: for the user to keep, or to rerun outside the viewer."),
            schema = obj(),
            run = function(v, a, h) with_wf(v, h, function(w) list(text = w$code(),
                code = "viewer$workflow()$code()"))),
        list(name = "colour_by",
            description = paste("Colour the cells by a metadata column, or by a gene's expression",
                "(`gene`), or by an item key from find_items. Give none to stop colouring."),
            schema = obj(list(column = str("Metadata column name, or an item key"),
                gene = str("Gene name: coloured by its expression"))),
            run = function(v, a, h) {
                if (!is.null(a$gene)) {
                    tbl <- v$catalog()
                    hit <- tbl[tbl$slot == "expression" & tbl$item == a$gene, , drop = FALSE]
                    if (!nrow(hit)) stop("no gene '", a$gene, "' in the object's expression; try find_items", call. = FALSE)
                    # The normalized values when the object has them
                    hit <- hit[order(hit$name != "normalized"), , drop = FALSE][1L, ]
                    v$color_by(hit$key)
                    return(list(text = sprintf("Coloured by %s (%s expression).", a$gene, hit$name),
                        code = sprintf("viewer$color_by(%s)", q(hit$key))))
                }
                v$color_by(a$column)
                list(text = if (is.null(a$column)) "Colouring cleared." else sprintf("Coloured by %s.", a$column),
                    code = if (is.null(a$column)) "viewer$color_by(NULL)" else sprintf("viewer$color_by(%s)", q(a$column)))
            }),
        list(name = "select_categories",
            description = "Select the cells whose categorical column has one of the given values.",
            schema = obj(list(column = str("Categorical metadata column"),
                values = list(type = "array", items = list(type = "string"), description = "Categories to select"),
                negate = list(type = "boolean", description = "Select all other cells instead")),
                c("column", "values")),
            run = function(v, a, h) selected(v, lens_categories(a$column, unlist(a$values), negate = isTRUE(a$negate)),
                sprintf("lens_categories(%s, c(%s)%s)", q(a$column), paste(q(unlist(a$values)), collapse = ", "),
                    if (isTRUE(a$negate)) ", negate = TRUE" else ""))),
        list(name = "select_range",
            description = "Select the cells whose numeric column is between min and max (inclusive).",
            schema = obj(list(column = str("Continuous metadata column"), min = num("Lower bound"),
                max = num("Upper bound"), negate = list(type = "boolean", description = "Select all other cells instead")),
                c("column", "min", "max")),
            run = function(v, a, h) selected(v, lens_range(a$column, a$min, a$max, negate = isTRUE(a$negate)),
                sprintf("lens_range(%s, %s, %s%s)", q(a$column), a$min, a$max,
                    if (isTRUE(a$negate)) ", negate = TRUE" else ""))),
        list(name = "select_region",
            description = "Select the cells inside a rectangle of the tissue, in data coordinates (see describe for the view's).",
            schema = obj(list(xmin = num("Left"), xmax = num("Right"), ymin = num("Bottom"), ymax = num("Top")),
                c("xmin", "xmax", "ymin", "ymax")),
            run = function(v, a, h) selected(v, lens_bbox(c(a$xmin, a$xmax, a$ymin, a$ymax)),
                sprintf("lens_bbox(c(%s, %s, %s, %s))", a$xmin, a$xmax, a$ymin, a$ymax))),
        list(name = "clear_selection",
            description = "Remove the assistant's selection rule (the user's own rules stay).",
            schema = obj(),
            run = function(v, a, h) {
                v$select(NULL)
                list(text = sprintf("Cleared. %d cells selected.", length(v$selection)), code = "viewer$select(NULL)")
            }),
        list(name = "zoom_to_selection",
            description = "Move the view to fit the selected cells.",
            schema = obj(),
            run = function(v, a, h) {
                if (!length(v$selection)) stop("nothing is selected", call. = FALSE)
                v$zoom_to()
                list(text = sprintf("Zoomed to %d selected cells.", length(v$selection)), code = "viewer$zoom_to()")
            }),
        list(name = "set_view",
            description = "Move the view: centre it on x, y (data coordinates) and/or set the zoom.",
            schema = obj(list(x = num("Centre x"), y = num("Centre y"), zoom = num("Zoom level (deck.gl, log2)")))
            , run = function(v, a, h) {
                v$set_view(x = a$x, y = a$y, zoom = a$zoom)
                args <- unlist(list(x = a$x, y = a$y, zoom = a$zoom))
                list(text = "View moved.", code = sprintf("viewer$set_view(%s)",
                    paste(names(args), args, sep = " = ", collapse = ", ")))
            }),
        list(name = "set_layer",
            description = "Show or hide a layer, or set its opacity.",
            schema = obj(list(name = list(type = "string", enum = list("poly", "tx", "annotations", "img"),
                    description = "poly: cells; tx: transcripts; annotations; img: all images"),
                show = list(type = "boolean", description = "Show (true) or hide (false)"),
                alpha = num("Opacity, 0 to 1")), "name"),
            run = function(v, a, h) {
                v$set_layer(a$name, show = a$show, alpha = a$alpha)
                args <- c(sprintf("%s", q(a$name)), if (!is.null(a$show)) sprintf("show = %s", toupper(a$show)),
                    if (!is.null(a$alpha)) sprintf("alpha = %s", a$alpha))
                list(text = "Done.", code = sprintf("viewer$set_layer(%s)", paste(args, collapse = ", ")))
            }),
        list(name = "show_genes",
            description = "Show these genes' transcripts as points (the transcript layer). An empty list hides them.",
            schema = obj(list(genes = list(type = "array", items = list(type = "string"))), "genes"),
            run = function(v, a, h) {
                g <- unlist(a$genes) %||% character()
                v$show_genes(g)
                list(text = sprintf("Showing %d gene(s).", length(g)),
                    code = sprintf("viewer$show_genes(c(%s))", paste(q(g), collapse = ", ")))
            }),
        list(name = "save_selection",
            description = "Save the current selection under a name, to restore or compare later.",
            schema = obj(list(name = str("Letters, digits, _ and -")), "name"),
            run = function(v, a, h) {
                v$save_selection(a$name)
                list(text = sprintf("Saved '%s'.", a$name), code = sprintf("viewer$save_selection(%s)", q(a$name)))
            }),
        list(name = "list_selections",
            description = "The saved selections, with their cell counts.",
            schema = obj(),
            run = function(v, a, h) list(text = shown(v$selections()), code = "viewer$selections()")),
        list(name = "restore_selection",
            description = "Make a saved selection the current one.",
            schema = obj(list(name = str("A saved selection's name")), "name"),
            run = function(v, a, h) {
                v$restore_selection(a$name)
                list(text = sprintf("Restored '%s': %d cells.", a$name, length(v$selection)),
                    code = sprintf("viewer$restore_selection(%s)", q(a$name)))
            }),
        list(name = "screenshot",
            description = "An image of the spatial view as the user sees it.",
            schema = obj(),
            run = function(v, a, h) {
                f <- v$screenshot()
                on.exit(unlink(f), add = TRUE)
                list(text = "The spatial view:", code = "viewer$screenshot()",
                    image = jsonlite::base64_enc(readBin(f, "raw", file.size(f))))
            })
    )
}

# Run tool `name` with arguments `args`: list(text, code, image, error). Its
# warnings and messages are added to the text (the model reads them), never the
# console; an error is the result, with `error = TRUE`.
.lens_run_tool <- function(tools, name, args, viewer, host) {
    tool <- Filter(function(t) identical(t$name, name), tools)
    if (!length(tool))
        return(list(text = paste0("No tool '", name, "'."), error = TRUE))
    .tool_result(tool[[1L]]$run(viewer, args %||% list(), host))
}

# What `expr` (a tool, or a step of one that waits) gives, as a result:
# list(text, code, image, error); a promise of one stays a promise, NULL
# (still waiting) stays NULL
.tool_result <- function(expr) {
    notes <- character()
    res <- withCallingHandlers(
        tryCatch(expr,
            error = function(e) list(text = sub("^\\[[^]]*\\] *", "", conditionMessage(e)), error = TRUE)),
        warning = function(w) {
            notes <<- c(notes, conditionMessage(w))
            invokeRestart("muffleWarning")
        },
        message = function(m) {
            notes <<- c(notes, trimws(conditionMessage(m)))
            invokeRestart("muffleMessage")
        })
    finish <- function(res) {
        if (is.character(res)) res <- list(text = paste(res, collapse = "\n"))
        if (length(notes))
            res$text <- paste(c(res$text, paste("Note:", sub("^\\[[^]]*\\] *", "", notes))), collapse = "\n")
        res$error <- isTRUE(res$error)
        res
    }
    if (is.null(res)) NULL
    else if (promises::is.promise(res)) promises::then(res, finish)
    else finish(res)
}

# ── The MCP endpoint (Streamable HTTP, JSON responses only) ──────────────────

# One JSON-RPC request to the endpoint: list(status, headers, body), or a
# promise of one (tools/call, which runs on a later() turn). `call_tool(name,
# args)` returns .lens_run_tool()'s list.
.mcp_handle <- function(req, tools, call_tool) {
    if (!identical(req$REQUEST_METHOD, "POST")) return(.http_status(405L))
    # A browser always sends an Origin on a POST; the CLI sends none
    if (nzchar(req$HTTP_ORIGIN %||% "")) return(.mcp_http(403L, list(error = "forbidden")))
    body <- tryCatch(
        jsonlite::fromJSON(rawToChar(req$rook.input$read()), simplifyVector = FALSE),
        error = function(e) NULL)
    if (!is.list(body) || is.null(body$method))
        return(.mcp_http(400L, .rpc_error(NULL, -32700L, "parse error")))
    id <- body$id
    # A notification (no id): accepted, no answer
    if (is.null(id)) return(list(status = 202L, headers = list(), body = ""))
    p <- body$params %||% list()
    switch(body$method,
        initialize = .mcp_http(200L, .rpc_result(id, list(
            protocolVersion = p$protocolVersion %||% "2025-06-18",
            capabilities = list(tools = structure(list(), names = character())),
            serverInfo = list(name = .lens_mcp_name,
                version = as.character(utils::packageVersion("GiottoLens")))))),
        ping = .mcp_http(200L, .rpc_result(id, structure(list(), names = character()))),
        "tools/list" = .mcp_http(200L, .rpc_result(id, list(tools = lapply(tools, function(t)
            list(name = t$name, description = t$description, inputSchema = t$schema))))),
        "tools/call" = promises::promise(function(resolve, reject) {
            later::later(function() {
                failed <- function(e) list(text = conditionMessage(e), error = TRUE)
                answer <- function(r) {
                    content <- list(list(type = "text", text = r$text %||% ""))
                    if (!is.null(r$image))
                        content[[2L]] <- list(type = "image", data = r$image, mimeType = "image/png")
                    resolve(.mcp_http(200L, .rpc_result(id, list(content = content, isError = isTRUE(r$error)))))
                }
                r <- tryCatch(call_tool(p$name, p$arguments), error = failed)
                # A tool that waits answers when its promise does
                if (promises::is.promise(r)) promises::then(r, answer, function(e) answer(failed(e)))
                else answer(r)
            })
        }),
        .mcp_http(200L, .rpc_error(id, -32601L, paste0("no method '", body$method, "'"))))
}

.rpc_result <- function(id, result) list(jsonrpc = "2.0", id = id, result = result)
.rpc_error  <- function(id, code, message)
    list(jsonrpc = "2.0", id = id, error = list(code = code, message = message))
.mcp_http <- function(status, x) list(status = status,
    headers = list("Content-Type" = "application/json"),
    body = as.character(jsonlite::toJSON(x, auto_unbox = TRUE, null = "null", digits = NA)))

# How long the app waits on one of the viewer's tools, in ms: above the longest
# wait of a tool (an hour, workflow_run's `wait`), with nothing sent meanwhile
.lens_tool_timeout_ms <- 3900 * 1000

# The analysis guides: inst/assistant/skills/<name>/SKILL.md, by name. Each is a
# Claude Code skill file: front matter `name` and `description`, then the guide.
.lens_skills <- function() {
    dir <- system.file("assistant", "skills", package = "GiottoLens")
    files <- if (nzchar(dir)) list.files(dir, "^SKILL\\.md$", recursive = TRUE, full.names = TRUE)
    out <- lapply(files, function(f) {
        lines <- readLines(f, warn = FALSE, encoding = "UTF-8")
        fm <- which(lines == "---")
        if (length(fm) < 2L || fm[[1L]] != 1L) return(NULL)
        field <- function(k) sub(paste0("^", k, ":\\s*"), "",
            grep(paste0("^", k, ":"), lines[2:(fm[[2L]] - 1L)], value = TRUE)[1L])
        list(name = field("name"), description = field("description"),
            body = trimws(paste(lines[-seq_len(fm[[2L]])], collapse = "\n")))
    })
    out <- Filter(function(s) !is.null(s) && !is.na(s$name), out)
    stats::setNames(out, vapply(out, `[[`, "", "name"))
}

# ── Saved chats (adr/0052) ───────────────────────────────────────────────────

# Each conversation is one JSON file, `<id>.json`, in `lens/chats/` of the
# project shown, else in .user_chat_dir(). Written after each message and turn,
# so a chat is kept when a new one starts, the viewer closes or R stops. Never
# through a link: the project is a folder others may write to (adr/0033).
.chat_format <- 1L
.chat_id_re <- "^[0-9]{8}-[0-9]{6}-[a-z0-9]{6}$"

# Chats of a viewer without a project: option GiottoLens.chat_dir, else
# `chats/` in GiottoLens's user data folder
.user_chat_dir <- function() getOption("GiottoLens.chat_dir",
    file.path(tools::R_user_dir("GiottoLens", "data"), "chats"))

.new_chat_id <- function() paste0(format(Sys.time(), "%Y%m%d-%H%M%S"), "-", tolower(.rand_id(6L)))

.check_chat_id <- function(id, site) {
    if (!is.character(id) || length(id) != 1L || is.na(id) || !grepl(.chat_id_re, id))
        stop("[", site, "] `id` must be one chat id, as chats() lists them", call. = FALSE)
    id
}

# Sys.readlink() is NA for a path that does not exist
.is_link <- function(path) { r <- Sys.readlink(path); !is.na(r) && nzchar(r) }

# A chat's title: the first line of its first message, at most 80 characters
.chat_title <- function(turns) {
    for (t in turns) if (identical(t$role, "user") && is.character(t$text) && length(t$text) == 1L) {
        s <- trimws(strsplit(t$text, "\n", fixed = TRUE)[[1L]][1L] %||% "")
        return(if (nchar(s) > 80L) paste0(substr(s, 1L, 79L), "\u2026") else s)
    }
    ""
}

.write_chat <- function(dir, chat) {
    if (.is_link(dir)) stop("[chats] ", dir, " is a link; chats are not saved through links", call. = FALSE)
    dir.create(dir, showWarnings = FALSE, recursive = TRUE)
    f <- file.path(dir, paste0(chat$id, ".json"))
    if (.is_link(f)) stop("[chats] ", f, " is a link; chats are not saved through links", call. = FALSE)
    # Written whole, then renamed: a reader never sees half a chat
    tmp <- tempfile("chat-", tmpdir = dir, fileext = ".tmp")
    on.exit(unlink(tmp), add = TRUE)
    jsonlite::write_json(chat, tmp, auto_unbox = TRUE, null = "null", digits = NA)
    if (!file.rename(tmp, f)) stop("[chats] could not write ", f, call. = FALSE)
    invisible(f)
}

# One saved chat, or NULL when there is none or it is not a chat file. The
# turns keep only what the panel shows; the file may have been edited by others
.read_chat <- function(dir, id) {
    f <- file.path(dir, paste0(id, ".json"))
    if (!grepl(.chat_id_re, id) || .is_link(dir) || !file.exists(f) || dir.exists(f) || .is_link(f))
        return(NULL)
    x <- tryCatch(jsonlite::read_json(f, simplifyVector = FALSE), error = function(e) NULL)
    if (!is.list(x) || !identical(x[["id"]], id) || !identical(as.integer(x[["format"]]), .chat_format) ||
            !is.list(x[["turns"]]))
        return(NULL)
    str1 <- function(v) if (is.character(v) && length(v) == 1L && !is.na(v)) v
    num1 <- function(v) if (is.numeric(v) && length(v) == 1L) as.numeric(v) else NA_real_
    turns <- lapply(x[["turns"]], function(t) {
        if (!is.list(t)) return(NULL)
        if (identical(t[["role"]], "user"))
            return(list(role = "user", text = str1(t[["text"]]) %||% "", from = str1(t[["from"]])))
        if (!identical(t[["role"]], "assistant")) return(NULL)
        parts <- Filter(function(p) is.list(p) && (identical(p[["type"]], "text") && !is.null(str1(p[["text"]])) ||
            identical(p[["type"]], "tool") && !is.null(str1(p[["name"]]))), t[["parts"]] %||% list())
        list(role = "assistant", parts = parts, done = TRUE, error = str1(t[["error"]]))
    })
    list(id = id, title = str1(x[["title"]]) %||% "", created = num1(x[["created"]]),
        updated = num1(x[["updated"]]), model = str1(x[["model"]]),
        turns = Filter(Negate(is.null), turns))
}

# data.frame of the chats in `dir`, the latest first: id, title, created,
# updated, messages (those typed), model
.list_chats <- function(dir) {
    ids <- if (dir.exists(dir) && !.is_link(dir)) sub("\\.json$", "", list.files(dir, pattern = "\\.json$"))
    ids <- ids[grepl(.chat_id_re, ids)]
    rows <- lapply(ids, function(id) {
        x <- .read_chat(dir, id)
        if (is.null(x)) return(NULL)
        data.frame(id = id, title = x$title, created = x$created, updated = x$updated,
            messages = sum(vapply(x$turns, function(t) identical(t$role, "user"), NA)),
            model = x$model %||% NA_character_)
    })
    out <- do.call(rbind, Filter(Negate(is.null), rows))
    if (is.null(out)) out <- data.frame(id = character(), title = character(), created = numeric(),
        updated = numeric(), messages = integer(), model = character())
    out$created <- .POSIXct(out$created)
    out$updated <- .POSIXct(out$updated)
    out <- out[order(out$updated, decreasing = TRUE), , drop = FALSE]
    rownames(out) <- NULL
    out
}

.delete_chat <- function(dir, id, site) {
    f <- file.path(dir, paste0(.check_chat_id(id, site), ".json"))
    if (is.null(.read_chat(dir, id))) stop("[", site, "] no saved chat '", id, "'", call. = FALSE)
    unlink(f)
    invisible(TRUE)
}

.join_parts <- function(x, sep) paste(x[nzchar(x)], collapse = sep)

# The chat_history() data.frame of a list of turns
.chat_history_df <- function(turns) {
    rows <- lapply(turns, function(t) {
        if (identical(t$role, "user")) return(data.frame(role = "user", text = t$text, tools = "", code = ""))
        tl <- Filter(function(p) identical(p$type, "tool"), t$parts)
        tx <- Filter(function(p) identical(p$type, "text"), t$parts)
        data.frame(role = "assistant",
            text = .join_parts(vapply(tx, function(p) p$text %||% "", ""), "\n\n"),
            tools = paste(vapply(tl, function(p) p$name %||% "", ""), collapse = ", "),
            code = .join_parts(vapply(tl, function(p) if (is.character(p$code)) p$code[1L] else "", ""),
                "\n"))
    })
    if (!length(rows)) return(data.frame(role = character(), text = character(),
        tools = character(), code = character()))
    do.call(rbind, rows)
}

# ── LensAssistant ────────────────────────────────────────────────────────────

# The conversation of one viewer with the assistant. Turns are lists: a user turn
# list(role = "user", text, from), an assistant turn list(role = "assistant",
# parts, done, error, cost); a part is list(type = "text", text) or
# list(type = "tool", id, name, input, code, result, error). `host`: list of
# functions the viewer gives it (see LensViewer private assistant_host()).
LensAssistant <- R6::R6Class("LensAssistant",
    public = list(
        initialize = function(viewer, host) {
            private$viewer <- viewer
            private$host <- host
            private$tools <- .lens_assistant_tools()
        },
        # The provider of the conversation under way, else the one chosen
        provider = function() .assistant_provider(if (length(private$turns) && !is.null(private$backend)) private$backend$id()),
        # Send `text` as the user; `from` "page" or "r" (where it was typed)
        send = function(text, from = "r") {
            if (!is.character(text) || length(text) != 1L || is.na(text) || !nzchar(trimws(text)))
                stop("[LensViewer$chat] `text` must be one non-empty string", call. = FALSE)
            if (self$busy())
                stop("[LensViewer$chat] the assistant is still answering; wait, or cancel it", call. = FALSE)
            # A conversation is never passed on to another provider
            self$follow_provider()
            private$start()
            if (is.null(private$chat_id)) {
                private$chat_id <- .new_chat_id()
                private$chat_dir <- private$host$chat_dir()
                private$created <- Sys.time()
            }
            private$turns[[length(private$turns) + 1L]] <- list(role = "user", text = text, from = from)
            private$turns[[length(private$turns) + 1L]] <- list(role = "assistant", parts = list(), done = FALSE)
            private$err <- NULL
            private$working <- TRUE
            private$cancelled <- FALSE
            private$backend$send(text)
            private$save_chat()
            private$push(full = TRUE)
            invisible(self)
        },
        busy = function() isTRUE(private$working),
        # Stop the answer under way, keeping the conversation
        cancel = function() {
            if (!self$busy()) return(invisible(self))
            private$cancelled <- TRUE
            private$backend$interrupt()
            invisible(self)
        },
        # The user chose another provider: the conversation with the last one
        # ends (saved), unless it is still answering
        follow_provider = function() {
            if (!is.null(private$backend) && !self$busy() &&
                !identical(private$backend$id(), .assistant_provider()$id)) self$reset()
            invisible(self)
        },
        # Start a new conversation: the app is stopped and starts again on the
        # next send. The one ended stays saved (adr/0052), unless `save = FALSE`
        # (it is being deleted)
        reset = function(save = TRUE) {
            if (isTRUE(save)) private$save_chat()
            private$stop_app()
            private$turns <- list()
            private$err <- NULL
            private$model <- NULL
            private$chat_id <- NULL
            private$save_error <- NULL
            private$push(full = TRUE)
            invisible(self)
        },
        # The id of the conversation under way, NULL before its first message
        current_chat = function() private$chat_id,
        close = function() {
            private$save_chat()
            private$stop_app()
            private$host$send <- function(...) invisible()
        },
        # The last reply's text
        reply = function() {
            t <- Filter(function(x) identical(x$role, "assistant"), private$turns)
            if (!length(t)) return("")
            parts <- Filter(function(p) identical(p$type, "text"), t[[length(t)]]$parts)
            .join_parts(vapply(parts, `[[`, "", "text"), "\n\n")
        },
        history = function() .chat_history_df(private$turns),
        # What the page shows (`assistant_state`); `save_error` when the chat
        # could not be written
        state = function() list(available = is.null(why <- .assistant_unavailable(self$provider())), why = why,
            busy = self$busy(), model = private$model,
            error = private$err, turns = private$turns, chat_id = private$chat_id,
            save_error = private$save_error, setup = .assistant_setup_status())
    ),
    private = list(
        viewer = NULL, host = NULL, tools = NULL,
        backend = NULL,
        turns = list(), working = FALSE, err = NULL, model = NULL,
        codes = list(), dirty = FALSE, cancelled = FALSE,
        chat_id = NULL, chat_dir = NULL, created = NULL, save_error = NULL,

        # The conversation to its file (adr/0052). A failure is told to the
        # page (`save_error`), never stops the chat and never reaches the console
        save_chat = function() {
            if (is.null(private$chat_id) || !length(private$turns)) return(invisible())
            chat <- list(format = .chat_format, id = private$chat_id,
                title = .chat_title(private$turns), created = as.numeric(private$created),
                updated = as.numeric(Sys.time()), model = private$model, turns = private$turns)
            err <- tryCatch({ .write_chat(private$chat_dir, chat); NULL },
                warning = function(w) conditionMessage(w), error = function(e) conditionMessage(e))
            if (!identical(err, private$save_error)) {
                private$save_error <- err
                private$push(full = TRUE)
            }
            invisible()
        },

        start = function() {
            if (is.null(private$backend)) private$use_backend(.assistant_provider())
            if (private$backend$alive()) return(invisible())
            why <- .assistant_unavailable(self$provider())
            if (!is.null(why)) stop("[LensViewer$chat] the assistant is not available: ", why, call. = FALSE)
            private$backend$start()
        },
        use_backend = function(p) {
            host <- private$host
            private$backend <- p$backend(p, list(dir = host$dir, model = function() .assistant_model(p),
                open_mcp = function() host$mcp_url(host$open_mcp(function(name, args) private$call_tool(name, args))),
                close_mcp = host$close_mcp, tools = function() private$tools,
                call_tool = function(name, args) private$call_tool(name, args)), private$events())
        },
        # The app stopped, and forgotten: the next message starts the one chosen then
        stop_app = function() {
            if (!is.null(private$backend)) private$backend$stop()
            private$backend <- NULL
            private$working <- FALSE
        },

        current = function() {
            n <- length(private$turns)
            if (n && identical(private$turns[[n]]$role, "assistant")) n else NA_integer_
        },
        add_part = function(part) {
            n <- private$current()
            if (is.na(n)) return(invisible())
            parts <- private$turns[[n]]$parts
            parts[[length(parts) + 1L]] <- part
            private$turns[[n]]$parts <- parts
            private$dirty <- TRUE
        },
        # What a backend tells (R/assistant-providers.R), kept as the parts of
        # the turn being written
        events = function() list(
            model = function(name) private$model <- name,
            text_start = function() private$add_part(list(type = "text", text = "")),
            text = function(delta) {
                n <- private$current()
                if (is.na(n)) return(invisible())
                parts <- private$turns[[n]]$parts
                k <- length(parts)
                if (!k || !identical(parts[[k]]$type, "text")) {
                    private$add_part(list(type = "text", text = ""))
                    k <- k + 1L
                }
                private$turns[[n]]$parts[[k]]$text <- paste0(private$turns[[n]]$parts[[k]]$text, delta)
                private$dirty <- TRUE
            },
            tool_start = function(id, name, input) {
                if (is.na(private$current()) || length(private$part_of(id))) return(invisible())
                private$add_part(list(type = "tool", id = id, name = name,
                    input = if (length(input)) input else structure(list(), names = character())))
            },
            tool_end = function(id, text, error) {
                n <- private$current()
                k <- private$part_of(id)
                if (!length(k)) return(invisible())
                part <- private$turns[[n]]$parts[[k]]
                part$result <- substr(text, 1L, 2000L)
                part$error <- isTRUE(error)
                key <- private$code_key(part$name, part$input)
                part$code <- private$codes[[key]]
                private$codes[[key]] <- NULL
                private$turns[[n]]$parts[[k]] <- part
                private$dirty <- TRUE
            },
            done = function(error = NULL, cost = NULL, ms = NULL) {
                n <- private$current()
                if (!is.na(n)) {
                    private$turns[[n]]$done <- TRUE
                    private$turns[[n]]$cost <- cost
                    private$turns[[n]]$ms <- ms
                    # Nothing said after its last tool call
                    said <- Filter(function(p) !identical(p$type, "text") || nzchar(p$text), private$turns[[n]]$parts)
                    silent <- !length(said) || !identical(said[[length(said)]]$type, "text")
                    private$turns[[n]]$error <- if (private$cancelled) "Stopped." else error %||%
                        if (silent) paste(self$provider()$label, "ended without a reply.")
                }
                private$cancelled <- FALSE
                private$working <- FALSE
                private$dirty <- TRUE
                private$save_chat()
            },
            died = function(msg) if (private$working) private$fail(if (private$cancelled) "Stopped." else msg),
            tick = function() if (private$dirty) private$push()),
        # Which part of the turn being written is the tool call `id`
        part_of = function(id) {
            n <- private$current()
            if (is.na(n)) return(integer())
            which(vapply(private$turns[[n]]$parts, function(p) identical(p$id, id), NA))
        },
        fail = function(msg) {
            n <- private$current()
            if (!is.na(n)) {
                private$turns[[n]]$done <- TRUE
                private$turns[[n]]$error <- msg
            }
            private$err <- msg
            private$cancelled <- FALSE
            private$working <- FALSE
            private$dirty <- TRUE
            private$save_chat()
        },

        # A tool call from the app (the MCP endpoint), on R's main thread
        call_tool = function(name, args) {
            # A tool that waits (workflow steps) stops waiting when its turn is
            # stopped or over
            n <- length(private$turns)
            host <- c(private$host, list(cancelled = function()
                private$cancelled || !private$working || length(private$turns) != n))
            keep <- function(r) {
                if (!is.null(r$code)) private$codes[[private$code_key(name, args)]] <- r$code
                r
            }
            r <- .lens_run_tool(private$tools, name, args, private$viewer, host)
            if (promises::is.promise(r)) promises::then(r, keep) else keep(r)
        },
        code_key = function(name, args) paste(name,
            jsonlite::toJSON(args %||% list(), auto_unbox = TRUE, null = "null", digits = NA)),

        # To the page: the whole conversation, or the turn being written
        push = function(full = FALSE) {
            private$dirty <- FALSE
            n <- length(private$turns)
            if (full || !n) private$host$send("assistant_state", self$state())
            else private$host$send("assistant_turn", list(index = n, turn = private$turns[[n]],
                busy = self$busy(), model = private$model))
        }
    )
)
