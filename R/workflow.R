# ── Analysis steps (experimental) ────────────────────────────────────────────
#
# A step is one chunk of R code over the giotto object `g`, with parameters.
# A workflow is an ordered list of steps: each step reads the object the object
# steps above it made, rooted at the snapshot shown. Unlike the steps of
# LensAnalysis (adr/0021), a step names what it reads by item, chosen from
# what the object has at its place in the workflow, never by the parameters of
# another step; so a step can go anywhere what it reads is made above it.
#
# `.step()` builds one:
#   id, label     : id (letters, digits, "_") and name
#   kind          : the Giotto verb family: "filter", "process", "reduce",
#                   "network", "cluster" or "analyze". Where the step is listed,
#                   and what it does in the viewer (`.kind_effects()`): a
#                   filter's pass column, a cluster column coloured by.
#   methods       : optional `.methods()`: the methods the verb works by (Giotto
#                   param classes), one picked per step from a menu of those the
#                   object's expression has a method for (`.cw_dispatch()`).
#                   Adds parameter `method` and each method's fields, shown for
#                   that method only, and fills `method_args` (the shown fields
#                   of the method picked, by name) and `method_call` (the param
#                   object's constructor call), for `..(method_args)` and
#                   `.(method_call)` in the chunk.
#   fun           : the Giotto function it calls, for help texts
#   brief         : one sentence
#   params        : as LensAnalysis steps' (analysis-steps.R), plus selection
#                   parameters (`.selection_param()`) and item parameters
#                   (`.item_param()`), whose R value is the item chosen:
#                   list(kind, name, ...) (`type` for an nn_network)
#   chunk         : the code, quoted. `.(x)` is filled with the R value of
#                   parameter `x` (bquote()); any expression of parameters may
#                   be used inside `.()`. The code filled in is what runs and
#                   what `$code()` shows. A chunk that assigns `g` is an object
#                   step: the `g` it leaves is the input of the steps below.
#                   Other steps are result steps: what they assign besides `g`
#                   is their result, and the steps below read the same object
#                   they did.
#   writes        : function(p) of the items an object step adds to the object
#                   (list of `.item()`); the menus of item parameters below it
#                   list them before anything runs. Cell and feature metadata
#                   columns are found when the step runs; others must be listed.
#   reads         : function(p) of the items the step reads besides its item
#                   parameters (list of `.item()`, often empty), which declares
#                   that these and the item parameters are all it reads. NULL
#                   (undeclared): it may read anything of the object.
#   prepare       : optional function(p) returning `p`, run before the chunk
#                   is filled, for values derived from others (default names)
#   report        : optional function(g, vars, p, before), run in the worker
#                   after the chunk: `g` the object after it (result steps: the
#                   one they read), `vars` what the chunk assigned besides `g`,
#                   `before` the object it read. Returns what is shown:
#                   `summary`, `meta` (cell metadata columns), and the tables
#                   `results` declares.
#   results       : the tables its report gives (list of `.result()`), or a
#                   function(p) of them: each an output of the step, with the
#                   columns that play a role and the view it is drawn in by
#                   default. A table the report gives that is not declared, or
#                   one without a column it declares, is an error of the step.
#   changes_cells : TRUE when the step can drop cells (a filter)
#   check         : optional function(p) returning why the step cannot run
#                   with these values (a reason, shown as blocked), or NULL
#   derived       : names `prepare` adds to `p` that the chunk fills in
#   defaults      : optional function(info) of parameter values for the object
#                   (`info`, `.cw_init()`), over the parameters' defaults
#
# Value nodes and wires. A value node is a named value off the spine (the PCs
# several steps use); a wire takes it into a parameter of a step (a port: a
# range, number or text parameter, `.bindable()`). A node has no type until
# its first wire, which gives it the port's type and, without a value, the
# step's. A wire is used (the step takes the node's value: the code run is
# filled with it and keyed by it, so setting the same value again leaves the
# steps done; the code shown names the node, assigned at the top) or
# overridden (the step takes its own value, and the code shown says what it
# overrides). Setting a wired parameter overrides its wire; the wire stays.
#
# An operations parameter (`.operations_param()`) holds an ordered list of
# operations, each a Giotto param family (`.operation()`: Normalize, Scale,
# ...) with its own method menu, filled in as `list(<constructor calls>)`.
#
# Keys (adr/0021 for LensAnalysis steps'). A declared step's key is its code, its
# parameter values, the keys of the steps that wrote the items it reads and
# the key of the last step above it that changes cells (the snapshot when
# none). An undeclared step's key is its code, its parameter values and the
# key of the object above it. An object step also has an object key: its key
# and the object key above it, the object after it. A change reruns the steps
# whose key changes; an object step whose key is the same but whose object
# key is not (something above changed that it does not read) is not run
# again: the worker copies what it wrote onto the new object (`.cw_put()`).
# A step found to write an item it did not list is treated as undeclared.
#
# Step definitions are functions named `.steplib_<id>()`, templates (lists of
# steps with parameter values) `.template_<id>()`; both are found by name.
#
# Reports and chunks run in the jobs' daemon (adr/0025) as plain code: they
# call packages with `::` only.

.step_kinds <- c("filter", "process", "reduce", "network", "cluster", "analyze")

.step <- function(id, label, chunk, kind, fun = "", brief = "",
                  params = list(), methods = NULL, writes = NULL, reads = NULL,
                  prepare = NULL, report = NULL, changes_cells = FALSE, check = NULL,
                  derived = character(), defaults = NULL, results = list()) {
    if (!grepl("^[A-Za-z][A-Za-z0-9_]*$", id))
        stop("[.step] step id '", id, "' is not a name", call. = FALSE)
    if (!kind %in% .step_kinds)
        stop("[.step] ", id, ": kind must be one of ", paste(.step_kinds, collapse = ", "),
            call. = FALSE)
    if (!is.language(chunk)) stop("[.step] ", id, ": chunk must be quoted code", call. = FALSE)
    if (!is.null(methods)) params <- c(.method_params(methods), params)
    ids <- vapply(params, `[[`, "", "id")
    if (anyDuplicated(ids)) stop("[.step] ", id, ": duplicated parameter ids", call. = FALSE)
    used <- unique(unlist(lapply(.chunk_fills(chunk), .fill_vars)))
    bad <- setdiff(used, c(ids, derived, if (!is.null(methods)) c("method_args", "method_call")))
    if (length(bad)) stop("[.step] ", id, ": .() uses ", paste(bad, collapse = ", "),
        ", not parameters", call. = FALSE)
    object <- .assigns_g(chunk)
    if (object && is.null(writes)) writes <- function(p) list()
    list(id = id, label = label, kind = kind, fun = fun, brief = brief, params = params,
        methods = methods, chunk = chunk, object = object, writes = writes, reads = reads,
        prepare = prepare, report = report, changes_cells = isTRUE(changes_cells),
        check = check, defaults = defaults, results = results)
}

# A table a step reports under `id`, and its columns that play a role: `cell`
# (a cell ID), `feat` (a gene or feature ID), `group` (a category: a cluster,
# selection, niche); the others are measures. What a view needs, and what a
# click on a row does, follow the roles. Anything a plot needs computed
# (-log10 p) is a column of the table: views do not transform. `preset`
# (`.preset()`) is the view it is drawn in by default; NULL, a table.
.result <- function(id, label = id, cell = NULL, feat = NULL, group = NULL, preset = NULL)
    list(id = id, label = label, roles = list(cell = cell, feat = feat, group = group),
        preset = preset)

# The views a result is drawn in, by the columns each takes: required, then
# optional
.views <- list(
    table = list(required = character(), optional = character()),
    bar = list(required = c("x", "y"), optional = character()),
    scatter = list(required = c("x", "y"), optional = "colour"),
    heatmap = list(required = c("row", "column", "value"), optional = character()))

# A view of a result: `view` (a name of `.views`) and its columns, by channel
.preset <- function(view, ...) {
    v <- .views[[view]]
    if (is.null(v)) stop("[.preset] no view '", view, "'; views: ",
        paste(names(.views), collapse = ", "), call. = FALSE)
    cols <- list(...)
    bad <- setdiff(names(cols), c(v$required, v$optional))
    miss <- setdiff(v$required, names(cols))
    if (length(bad) || length(miss)) stop("[.preset] ", view, " takes ",
        paste(c(v$required, v$optional), collapse = ", "),
        if (length(miss)) paste0("; missing: ", paste(miss, collapse = ", ")), call. = FALSE)
    list(view = view, columns = cols)
}

# Why `columns` (by channel) do not fit view `view`, as an error
.check_view <- function(view, columns) {
    v <- .views[[view]]
    if (is.null(v)) stop("[LensWorkflow] no view '", view, "'; views: ",
        paste(names(.views), collapse = ", "), call. = FALSE)
    bad <- setdiff(names(columns), c(v$required, v$optional))
    if (length(bad)) stop("[LensWorkflow] a ", view, " view has no ",
        paste(bad, collapse = ", "), call. = FALSE)
    invisible()
}

# The results step `step` declares for values `p` (none when they cannot be
# worked out from them)
.step_results <- function(step, p) {
    r <- step$results
    if (is.function(r)) tryCatch(r(p), error = function(e) list()) else r %||% list()
}

# Why a report `res` does not match the results `decl` declares, or NULL
.results_problem <- function(decl, res) {
    ids <- vapply(decl, `[[`, "", "id")
    tabs <- setdiff(names(Filter(is.data.frame, res)), "meta")
    extra <- setdiff(tabs, ids)
    if (length(extra)) return(sprintf("reported table %s it does not declare",
        paste0("'", extra, "'", collapse = ", ")))
    for (o in decl) {
        t <- res[[o$id]]
        if (!is.data.frame(t)) return(sprintf("reported no table '%s'", o$id))
        miss <- setdiff(c(unlist(o$roles), unlist(o$preset$columns)), names(t))
        if (length(miss)) return(sprintf("table '%s' has no column %s", o$id,
            paste0("'", miss, "'", collapse = ", ")))
    }
    NULL
}

# A value node as a step reads it: its name, `type` (the parameter type it
# fits: "range", "number" or "text") and R value
.variable <- function(name, type, value) .item("variable", name, type = type, value = value)

# The node types a parameter of type `type` takes a wire from (its port)
.bindable <- function(type) switch(type %||% "", range = "range", number = "number",
    text = "text", labels = "groups", character())

# A node's value of type `type` from `value` (R value, or text from the page:
# "1:12", "15")
.node_value <- function(type, value) {
    if (identical(type, "groups")) return(.groups_value(value))
    if (is.null(value)) return(NULL)
    par <- list(type = type)
    if (identical(type, "number") && is.character(value)) value <- as.numeric(value)
    if (identical(type, "number") && (length(value) != 1L || is.na(value)))
        stop("must be one number", call. = FALSE)
    .param_r(par, .param_key(par, value))
}

# A node's value as shown: R code, e.g. 1:12
.value_text <- function(v) paste(deparse(v, width.cutoff = 60L), collapse = "")

# ── Methods: how a verb works ───────────────────────────────────────────────
#
# `.methods(list(.method(...), ...), verb, ctor)`: `verb` is the Giotto generic
# the methods dispatch through (`c(generic, package)`, e.g. c("reduceData",
# "GiottoClass")) and `on` what it is tested on: "expression" (the class of
# the object's raw expression values) or a class name such as "igraph". NULL
# verb: every method is offered. `ctor` is the Giotto constructor that makes
# the param object from a method id (`normParam("log", base = 2)`), for
# `method_call`.
.methods <- function(list, verb = NULL, on = "expression", ctor = NULL) {
    names(list) <- vapply(list, `[[`, "", "id")
    list(list = list, verb = verb, on = on, ctor = ctor)
}

# One method: id (as the constructor or the Giotto function takes it), label,
# `cls` the param class dispatched on, and `fields`, its parameters. With
# `ctor`, the fields are those of the param object `ctor(id)` makes (its
# `@param` list or its slots), with their values as defaults, overridden by
# `spec` (by field: changes to the parameter made, or a whole parameter for a
# field with no form of its own; NULL drops it); `fields` adds others.
.method <- function(id, label = id, cls = NULL, fields = list(), ctor = NULL, spec = list()) {
    if (!is.null(ctor)) fields <- c(.class_fields(ctor, id, spec), fields)
    list(id = id, label = label, cls = cls, fields = fields)
}

# The fields of the param object Giotto's `ctor(method)` makes, as parameters.
# A field's form follows its default: TRUE/FALSE a yes/no menu, a number a
# number box, more than one string a menu of them; others are left out unless
# `spec` gives a whole parameter (one with a `type`).
.class_fields <- function(ctor, method, spec = list()) {
    obj <- getExportedValue("Giotto", ctor)(method)
    defaults <- if (methods::.hasSlot(obj, "param")) methods::slot(obj, "param")
        else stats::setNames(lapply(methods::slotNames(obj), function(n) methods::slot(obj, n)),
            methods::slotNames(obj))
    out <- list()
    for (f in names(defaults)) {
        if (f %in% names(spec) && is.null(spec[[f]])) next
        d <- defaults[[f]]
        par <- if (!is.null(spec[[f]]$type)) spec[[f]]
            else if (is.logical(d) && length(d) == 1L && !is.na(d)) .yes_no(f, f, d)
            else if (is.numeric(d) && length(d) == 1L && !is.na(d)) {
                big <- abs(d) >= 100
                .num(f, f, d, if (big) c(d / 100, d * 100) else c(0, max(1, 4 * abs(d))),
                    min = if (d >= 0) 0 else NULL, integer = is.integer(d), log = big)
            } else if (is.character(d) && length(d) > 1L)
                .param(f, f, lapply(d, function(v) .ch(v, value = v)), d[[1L]])
            else NULL
        if (is.null(par)) next
        if (!is.null(spec[[f]]) && is.null(spec[[f]]$type)) par <- utils::modifyList(par, spec[[f]])
        out[[length(out) + 1L]] <- par
    }
    out
}

# The parameters a `.methods()` adds: `method` (a menu of the method ids, the
# first the default) and the fields, each shown for the methods that have it
.method_params <- function(m) {
    ms <- m$list
    menu <- .param("method", "method", unname(lapply(ms, function(x)
        .ch(x$id, x$label, value = x$id))), ms[[1L]]$id)
    fields <- list()
    for (x in ms) for (f in x$fields) {
        if (is.null(fields[[f$id]])) { f$methods <- x$id; fields[[f$id]] <- f }
        else fields[[f$id]]$methods <- c(fields[[f$id]]$methods, x$id)
    }
    c(list(menu), lapply(unname(fields), function(f) {
        if (length(f$methods) < length(ms)) f$show_if <- c(list(method = f$methods), f$show_if)
        f$methods <- NULL
        f
    }))
}

# `method_args` and `method_call` for the method picked in `p`: the fields of
# that method that apply (`show_if`) and are not NULL, by name
.method_fill <- function(m, params, p, keys) {
    x <- m$list[[p$method]]
    ids <- vapply(x$fields, `[[`, "", "id")
    args <- list()
    for (par in params) if (par$id %in% ids && .param_shown(par, keys) && !is.null(p[[par$id]]))
        args[par$id] <- list(p[[par$id]])
    p$method_args <- args
    if (!is.null(m$ctor))
        p$method_call <- as.call(c(list(call("::", as.name("Giotto"), as.name(m$ctor)), x$id), args))
    p
}

# The (generic, package, class) dispatch checks of a `.methods()`, by method id
.method_checks <- function(m) {
    if (is.null(m$verb)) return(list())
    lapply(Filter(function(x) !is.null(x$cls), m$list), function(x)
        list(generic = m$verb[[1L]], package = m$verb[[2L]], on = m$on, cls = x$cls))
}

# The method ids of `m` the object takes, from `ok` (named by check key)
.methods_offered <- function(m, ok) {
    ids <- names(m$list)
    if (is.null(m$verb)) return(ids)
    Filter(function(i) {
        cls <- m$list[[i]]$cls
        is.null(cls) || isTRUE(ok[[.check_key(m$verb[[1L]], m$on, cls)]])
    }, ids)
}

.check_key <- function(generic, on, cls) paste(generic, on, cls, sep = "|")

# An item of the object: a kind ("expression", a dimension reduction method
# such as "pca" or "umap", "nn_network", "spatial_network", "spatial_locs",
# "cell_group" (a categorical cell metadata column), "feat_meta" (a feature
# metadata column)) and a name
.item <- function(kind, name, ...) c(list(kind = kind, name = name), list(...))

# A parameter naming an item of `kind`; empty takes the first of `prefer`
# the object has, else the last made above the step
# The types of value nodes; and how many genes a groups node shows a group by
.node_types <- c("range", "number", "text", "groups")
.label_feats <- 5L

# A groups node's value, checked: `outputs` (each a name and the input groups
# it takes, in order), whether an input may go to several outputs (`overlap`),
# and what becomes of an input in none (`unassigned`: "na", "keep" its own
# name, or "other")
.groups_value <- function(v) {
    if (is.null(v)) v <- list()
    if (!is.list(v)) stop("must be a list of outputs", call. = FALSE)
    one <- function(x) is.character(x) && length(x) == 1L && !is.na(x)
    outs <- list()
    for (o in v$outputs %||% list()) {
        if (!is.list(o) || !one(o$name) || !nzchar(trimws(o$name)))
            stop("each output needs a name", call. = FALSE)
        nm <- trimws(o$name)
        if (nm %in% vapply(outs, `[[`, "", "name"))
            stop("two outputs are named '", nm, "'", call. = FALSE)
        m <- unlist(o$members %||% list())
        if (length(m) && (!is.character(m) && !is.numeric(m)))
            stop("output '", nm, "' takes groups by name", call. = FALSE)
        m <- unique(as.character(m[!is.na(m)]))
        outs[[length(outs) + 1L]] <- list(name = nm, members = m)
    }
    un <- v$unassigned %||% "na"
    if (!one(un) || !un %in% c("na", "keep", "other"))
        stop("`unassigned` must be \"na\", \"keep\" or \"other\"", call. = FALSE)
    list(outputs = outs, overlap = isTRUE(v$overlap), unassigned = un)
}
# A groups node's value as text: its outputs, and how many inputs are in
# several (`dups`), not whether they may be
.groups_text <- function(v, dups = character()) {
    n <- length(v$outputs)
    sprintf("%d output%s%s", n, if (n == 1L) "" else "s",
        if (length(dups)) sprintf(", %d group%s in several", length(dups),
            if (length(dups) == 1L) "" else "s") else "")
}

# A parameter taking an output name per group of the column parameter `of`
# names: its own grouping (by default each group keeps its name), or a groups
# node's wired in
.labels_param <- function(id, label, of) list(id = id, label = label, type = "labels", of = of,
    choices = list(), default = .groups_key(list(unassigned = "keep")))

.item_param <- function(id, label, kind, prefer = character()) {
    list(id = id, label = label, type = "item", kind = kind, prefer = prefer,
        choices = list(), default = "")
}

# A parameter naming a saved selection of the viewer (adr/0029): the step is
# keyed by its rules, the code run gets its cell IDs as a variable (`.()` fills
# in its symbol) and the code shown reads them from the viewer. `<id>_name` is
# its name ("" for none); a step using it lists it in `derived`
.selection_param <- function(id, label, optional = FALSE) {
    list(id = id, label = label, type = "selection", optional = optional, choices = list(),
        default = "")
}

# A parameter holding operations of ids `accepts`, in order (`.operation()`);
# its R value is the call list(<constructor calls>)
.operations_param <- function(id, label, accepts) {
    list(id = id, label = label, type = "operations", accepts = accepts, choices = list(),
        default = list())
}

# An operation: a Giotto param family (`ctor`, e.g. normParam) with its methods
# (`.methods()` of `.method(..., ctor = ctor)`), one picked per operation
.operation <- function(id, label, methods, brief = "") {
    list(id = id, label = label, brief = brief, methods = methods,
        params = .method_params(methods))
}

# Every operation, by id
.operation_library <- function() {
    env <- environment(.operation_library)
    fns <- ls(env, pattern = "^\\.oplib_", all.names = TRUE)
    ops <- lapply(fns, function(f) get(f, envir = env)())
    names(ops) <- vapply(ops, `[[`, "", "id")
    ops
}

# The R value of an operations parameter: the call list(<ctor>(<method>, <fields>))
.operations_call <- function(ops, defs) {
    as.call(c(list(as.name("list")), lapply(ops, function(st) {
        op <- defs[[st$op]]
        p <- list()
        for (par in op$params)
            p[par$id] <- list(.param_r(par, st$values[[par$id]] %||% par$default))
        .method_fill(op$methods, op$params, p, st$values)$method_call
    })))
}

.kind_label <- function(kind) switch(kind,
    expression = "expression values", pca = "PCA", umap = "UMAP",
    nn_network = "nearest network", spatial_network = "spatial network",
    spatial_locs = "spatial locations", cell_group = "categorical cell column",
    feat_meta = "feature metadata column", spat_enrich = "spatial enrichment", kind)

# The arguments of the .() and ..() calls in a chunk
.chunk_fills <- function(x) {
    if (!is.call(x)) return(list())
    if ((identical(x[[1L]], as.name(".")) || identical(x[[1L]], as.name(".."))) &&
            length(x) == 2L) return(list(x[[2L]]))
    unlist(lapply(as.list(x)[-1L], .chunk_fills), recursive = FALSE)
}

# The variables a .() expression reads; in `x$name`, `x` only
.fill_vars <- function(x) {
    if (is.name(x)) return(as.character(x))
    if (!is.call(x)) return(character())
    if (identical(x[[1L]], as.name("$"))) return(.fill_vars(x[[2L]]))
    unlist(lapply(as.list(x)[-1L], .fill_vars))
}

# Whether code assigns `g`
.assigns_g <- function(x) {
    if (!is.call(x)) return(FALSE)
    f <- x[[1L]]
    if (is.name(f) && as.character(f) %in% c("<-", "=", "<<-") && length(x) == 3L &&
            identical(x[[2L]], as.name("g")))
        return(TRUE)
    any(vapply(as.list(x)[-1L], .assigns_g, NA))
}

# The chunk with its .() filled from `p`, and its ..() spliced in (a list of
# arguments)
.fill_chunk <- function(chunk, p) {
    env <- list2env(p, parent = environment(.fill_chunk))
    do.call(bquote, list(chunk, where = env, splice = TRUE))
}

# Code as text, without the braces around a chunk
.chunk_text <- function(code) {
    stmts <- if (is.call(code) && identical(code[[1L]], as.name("{"))) as.list(code)[-1L]
        else list(code)
    paste(vapply(stmts, function(s) paste(deparse(s, width.cutoff = 80L), collapse = "\n"), ""),
        collapse = "\n")
}

# The last item of `avail` of `kind` and `name`, or NULL
.find_item <- function(avail, kind, name) {
    for (it in rev(avail)) if (is.null(it$ext) && identical(it$kind, kind) &&
        identical(it$name, name)) return(it)
    NULL
}

# The value an item parameter takes item `it` by: its name, or for another
# workflow's output (`it$ext`) wf:<workflow id>:<name>
.wf_item_key <- function(it) if (is.null(it$ext)) it$name else paste0("wf:", it$ext$wf, ":", it$name)
# How a menu shows item `it`: its name, or <workflow> > <name>
.wf_item_label <- function(it) if (is.null(it$ext)) it$name else paste0(it$ext$label, " \u203a ", it$name)

# The item an item parameter takes among `avail`, or NULL. Empty `key`: among
# the items made above it in the workflow (`by`) when there are any, a
# preferred one or the last; else the item of key `default` when there is
# one; else the newest of other workflows' outputs (`ext`, last in `avail`)
# when there are any; else a preferred one or the last
.pick_item <- function(avail, par, key, default = NULL) {
    of <- Filter(function(it) identical(it$kind, par$kind), avail)
    if (!length(of)) return(NULL)
    keys <- vapply(of, .wf_item_key, "")
    if (nzchar(key %||% "")) {
        i <- match(key, rev(keys))
        return(if (is.na(i)) NULL else rev(of)[[i]])
    }
    pick <- function(xs) {
        names <- vapply(xs, `[[`, "", "name")
        for (pr in par$prefer) {
            i <- match(pr, rev(names))
            if (!is.na(i)) return(rev(xs)[[i]])
        }
        xs[[length(xs)]]
    }
    own <- Filter(function(it) !is.null(it$by), of)
    if (length(own)) return(pick(own))
    if (!is.null(default)) {
        i <- match(default, rev(keys))
        if (!is.na(i)) return(rev(of)[[i]])
    }
    ext <- Filter(function(it) !is.null(it$ext), of)
    if (length(ext)) return(ext[[length(ext)]])
    pick(of)
}

# Every step, by id
.step_library <- function() {
    env <- environment(.step_library)
    fns <- ls(env, pattern = "^\\.steplib_", all.names = TRUE)
    steps <- lapply(fns, function(f) get(f, envir = env)())
    names(steps) <- vapply(steps, `[[`, "", "id")
    steps
}

# Every template, by id: list(id, label, brief, steps = list(list(step, params)))
.step_templates <- function() {
    env <- environment(.step_templates)
    fns <- ls(env, pattern = "^\\.template_", all.names = TRUE)
    sets <- lapply(fns, function(f) get(f, envir = env)())
    names(sets) <- vapply(sets, `[[`, "", "id")
    sets
}

# What a template does, at length: its `description`, `inputs` and `outputs`,
# else those of the analysis of the same id it was ported from (the Analysis
# panel's catalog, `.analysis_entry_<id>()`), until the catalog retires
.about_template <- function(ps) {
    f <- get0(paste0(".analysis_entry_", ps$id), envir = environment(.about_template),
        mode = "function")
    ent <- if (!is.null(f)) f() else list()
    list(description = ps$description %||% ent$description %||% "",
        inputs = as.list(ps$inputs %||% ent$inputs), outputs = as.list(ps$outputs %||% ent$outputs))
}


# A step with help texts from the help files of the functions its parameters
# are passed to (analysis-rd-help.R): its chunk read as a LensAnalysis step's run(), with
# each `.(x)` as `p$x`
.step_help <- function(step) {
    ids <- vapply(step$params, `[[`, "", "id")
    as_p <- function(x) {
        if (is.name(x) && as.character(x) %in% ids) return(call("$", as.name("p"), x))
        if (!is.call(x)) return(x)
        if (identical(x[[1L]], as.name("$"))) { x[[2L]] <- as_p(x[[2L]]); return(x) }
        for (i in seq_along(x)[-1L]) if (!is.null(x[[i]])) x[[i]] <- as_p(x[[i]])
        x
    }
    unfill <- function(x) {
        if (!is.call(x)) return(x)
        if (identical(x[[1L]], as.name(".")) && length(x) == 2L) return(as_p(x[[2L]]))
        # ..(method_args): every field of every method, by name
        if (identical(x[[1L]], as.name("..")) && length(x) == 2L) return(NULL)
        args <- as.list(x)
        keep <- !vapply(args, function(a) is.call(a) && identical(a[[1L]], as.name("..")), NA)
        if (!all(keep)) {
            x <- as.call(c(args[keep], lapply(stats::setNames(nm = method_fields),
                function(f) call("$", as.name("p"), as.name(f)))))
        }
        for (i in seq_along(x)[-1L]) if (!is.null(x[[i]])) x[[i]] <- unfill(x[[i]])
        x
    }
    method_fields <- unique(unlist(lapply(step$methods$list, function(m)
        vapply(m$fields, `[[`, "", "id")))) %||% character()
    run <- function(g, p) NULL
    body(run) <- unfill(step$chunk)
    rd <- tryCatch(.with_rd_help(list(fun = step$fun, params = step$params, run = run)),
        error = function(e) NULL)
    if (!is.null(rd)) step$params <- rd$params
    step
}

# A step's default values: its parameters', and those its `defaults(info)`
# gives for the object (`info`: what the worker found, `.cw_init()`)
.step_defaults <- function(step, disk, info = NULL) {
    vals <- .default_values(list(x = step), disk)$x
    if (is.function(step$defaults) && !is.null(info)) {
        d <- step$defaults(info)
        vals[names(d)] <- d
    }
    vals
}

# A step's parameters with their default values, as its reads() and writes()
# take them; an item parameter as any item of its kind
.step_default_p <- function(step, disk, info = NULL) {
    vals <- .step_defaults(step, disk, info)
    p <- list()
    for (par in step$params) {
        if (identical(par$type, "item")) p[par$id] <- list(list(kind = par$kind, name = ""))
        else if (!identical(par$type, "operations")) p[par$id] <- list(.param_r(par, vals[[par$id]]))
    }
    p
}

# What a step needs above it with its default values: list(kind, name), name
# NULL for any of the kind
.step_requires <- function(step, disk, info = NULL) {
    out <- lapply(Filter(function(par) identical(par$type, "item"), step$params),
        function(par) list(kind = par$kind, name = NULL))
    if (is.function(step$reads)) {
        p <- .step_default_p(step, disk, info)
        for (r in tryCatch(step$reads(p), error = function(e) list()))
            out[[length(out) + 1L]] <- list(kind = r$kind, name = r$name)
    }
    out
}

# The kinds of item a step makes with its default values: the page names the
# step a need comes from by them
.step_makes <- function(step, disk) {
    if (!is.function(step$writes)) return(list())
    w <- tryCatch(step$writes(.step_default_p(step, disk)), error = function(e) list())
    as.list(unique(vapply(w, `[[`, "", "kind")))
}

# A parameter for the page, as the steps' are (LensAnalysis step_schema());
# an item parameter is a menu of the items of its kind in `avail`, after
# "auto", which names the one it takes
.step_param_schema <- function(par, value, avail, disk, ops = list(), offered = NULL,
                               wire = NULL, selections = character(), default = NULL) {
    base <- list(id = par$id, label = par$label, help = par$help %||% "",
        help_src = par$help_src, advanced = isTRUE(par$advanced),
        show_if = if (length(par$show_if)) lapply(par$show_if, as.list),
        port = as.list(.bindable(par$type)), wire = wire)
    if (identical(par$type, "operations")) return(c(base, list(type = "operations",
        accepts = as.list(par$accepts),
        value = unname(lapply(value %||% list(), function(st) {
            op <- ops[[st$op]]
            list(id = st$id, op = st$op, label = op$label, brief = op$brief,
                ctor = paste0(op$methods$ctor, "(\"", st$values$method, "\")"),
                params = lapply(op$params, function(q) .step_param_schema(q,
                    st$values[[q$id]], avail, disk, offered = offered[[st$op]])))
        })))))
    if (identical(par$type, "labels")) {
        v <- .param_r(par, value)
        return(c(base, list(type = "labels", of = par$of, outputs = lapply(v$outputs, function(o)
            list(name = o$name, members = as.list(o$members))), overlap = v$overlap,
            unassigned = v$unassigned)))
    }
    if (identical(par$type, "selection")) {
        names <- union(selections, if (nzchar(value %||% "")) value)
        return(c(base, list(type = "choice", value = value %||% "", default = "",
            choices = c(list(list(value = "", label = if (isTRUE(par$optional)) "none"
                else if (length(selections)) "pick a saved selection" else "no saved selections")),
                lapply(names, function(n) list(value = n, label = n))))))
    }
    if (identical(par$type, "item")) {
        of <- Filter(function(it) identical(it$kind, par$kind), avail)
        keys <- vapply(of, .wf_item_key, "")
        of <- of[!duplicated(keys, fromLast = TRUE)]
        auto <- .pick_item(avail, par, "", default)
        return(c(base, list(type = "choice", value = value %||% "", default = "",
            choices = c(list(list(value = "", label = if (is.null(auto)) "auto (none above)"
                else paste0("auto (", .wf_item_label(auto), ")"))),
                lapply(of, function(it) list(value = .wf_item_key(it), label = .wf_item_label(it)))))))
    }
    choices <- .offered(par$choices, disk)
    # The method menu lists the methods the object's expression has
    if (identical(par$id, "method") && is.character(offered))
        choices <- Filter(function(c) c$value %in% offered, choices)
    c(base, list(type = par$type, value = value, min = par$min, max = par$max,
        integer = isTRUE(par$integer), slider = par$slider, auto = isTRUE(par$auto),
        placeholder = par$placeholder,
        default = .default_values(list(x = list(params = list(par))), disk)$x[[par$id]],
        choices = unname(lapply(choices, function(c) list(value = c$value, label = c$label)))))
}

# What a step of each kind does in the viewer, beside showing its results:
#   prefix  its cell metadata columns are named `<step id>_<column>` (a
#           filter's `pass`: two filters keep two columns)
#   color   the viewer colours the cells by its column when it runs from a
#           change (not when its result is reused)
#   offer   the step offers "colour by" for its columns
.kind_effects <- function(kind) switch(kind,
    filter  = list(prefix = TRUE,  color = FALSE, offer = TRUE),
    cluster = list(prefix = FALSE, color = TRUE,  offer = TRUE),
    list(prefix = FALSE, color = FALSE, offer = FALSE))

# ── Worker side (runs in the jobs' daemon, or in-process for a local runner) ──
#
# The workflow's state is the daemon's global `.lens_c`, or `state` when given
# (the local runner's): the base object (the snapshot's, with the workflow's
# spatial unit and feature type active), objects by object key, and by key
# what each step wrote (`taken`), assigned (`vars`) and reported. These
# functions run in the daemon as plain functions: they call packages with
# `::`, and the helpers below through the state (`w$items`, `w$take`, `w$put`),
# which .cw_init() is given.

# The items of `g` for spatial unit `su` and feature type `ft`; `meta = FALSE`
# leaves out metadata columns
.cw_items <- function(g, su, ft, meta = TRUE) {
    items <- list()
    add <- function(kind, name, ...) items[[length(items) + 1L]] <<-
        c(list(kind = kind, name = name), list(...))
    q <- function(x) tryCatch(as.data.frame(x), error = function(e) NULL)
    ex <- q(GiottoClass::list_expression(g, spat_unit = su, feat_type = ft))
    for (n in unique(ex$name)) add("expression", n)
    dr <- q(GiottoClass::list_dim_reductions(g, spat_unit = su, feat_type = ft))
    for (i in seq_len(NROW(dr))) add(dr$dim_type[[i]], dr$name[[i]])
    nn <- q(GiottoClass::list_nearest_networks(g, spat_unit = su, feat_type = ft))
    for (i in seq_len(NROW(nn))) add("nn_network", nn$name[[i]], type = nn$nn_type[[i]])
    for (n in tryCatch(GiottoClass::list_spatial_networks_names(g, spat_unit = su),
        error = function(e) NULL)) add("spatial_network", n)
    for (n in tryCatch(GiottoClass::list_spatial_enrichments_names(g, spat_unit = su,
        feat_type = ft), error = function(e) NULL)) add("spat_enrich", n)
    sl <- q(GiottoClass::list_spatial_locations(g, spat_unit = su))
    for (n in unique(sl$name)) add("spatial_locs", n)
    if (!meta) return(items)
    m <- q(GiottoClass::pDataDT(g, spat_unit = su, feat_type = ft))
    for (k in setdiff(names(m), "cell_ID")) {
        x <- m[[k]]
        if (is.numeric(x) && any(x[!is.na(x)] != round(x[!is.na(x)]))) next
        if (!is.numeric(x) && !is.character(x) && !is.factor(x) && !is.logical(x)) next
        n <- length(unique(x[!is.na(x)]))
        if (n >= 2L && n <= 200L) add("cell_group", k)
    }
    fm <- q(GiottoClass::fDataDT(g, spat_unit = su, feat_type = ft))
    for (k in setdiff(names(fm), "feat_ID")) add("feat_meta", k)
    items
}

# What an object step wrote in `out` over `before`: the objects of the items
# it listed (`writes`), the cell and feature metadata columns it added or
# changed, and the items it added without listing them (`undeclared`)
.cw_take <- function(out, before, writes, su, ft, items) {
    objs <- list()
    for (it in writes) {
        obj <- switch(it$kind,
            expression = GiottoClass::getExpression(out, values = it$name, spat_unit = su,
                feat_type = ft, output = "exprObj"),
            nn_network = GiottoClass::getNearestNetwork(out, spat_unit = su, feat_type = ft,
                nn_type = it$type, name = it$name, output = "nnNetObj"),
            spatial_network = GiottoClass::getSpatialNetwork(out, spat_unit = su,
                name = it$name, output = "spatialNetworkObj"),
            spatial_locs = GiottoClass::getSpatialLocations(out, spat_unit = su,
                name = it$name, output = "spatLocsObj"),
            spat_enrich = GiottoClass::getSpatialEnrichment(out, spat_unit = su, feat_type = ft,
                name = it$name, output = "spatEnrObj"),
            cell_group = , feat_meta = NULL,
            GiottoClass::getDimReduction(out, spat_unit = su, feat_type = ft,
                reduction_method = it$kind, name = it$name, output = "dimObj"))
        if (!is.null(obj)) objs[[length(objs) + 1L]] <- obj
    }
    changed <- function(a, b, id) {
        a <- as.data.frame(a)
        b <- as.data.frame(b)
        i <- match(b[[id]], a[[id]])
        cols <- Filter(function(k) !k %in% names(a) || !identical(a[[k]][i], b[[k]]),
            setdiff(names(b), id))
        if (length(cols)) b[c(id, cols)]
    }
    key <- function(its) vapply(its, function(x) paste(x$kind, x$name), "")
    new <- setdiff(key(items(out, su, ft, meta = FALSE)), key(items(before, su, ft, meta = FALSE)))
    list(objs = objs,
        cell_meta = changed(GiottoClass::pDataDT(before, spat_unit = su, feat_type = ft),
            GiottoClass::pDataDT(out, spat_unit = su, feat_type = ft), "cell_ID"),
        feat_meta = changed(GiottoClass::fDataDT(before, spat_unit = su, feat_type = ft),
            GiottoClass::fDataDT(out, spat_unit = su, feat_type = ft), "feat_ID"),
        undeclared = setdiff(new, key(writes)))
}

# `g` with what .cw_take() took set on it
.cw_put <- function(g, taken, su, ft) {
    for (obj in taken$objs) g <- GiottoClass::setGiotto(g, obj, verbose = FALSE)
    meta <- function(g, new, id, get) {
        if (is.null(new)) return(g)
        m <- get(g, spat_unit = su, feat_type = ft)
        d <- data.table::copy(m[])
        i <- match(d[[id]], new[[id]])
        for (k in setdiff(names(new), id)) data.table::set(d, j = k, value = new[[k]][i])
        m[] <- d
        GiottoClass::setGiotto(g, m, verbose = FALSE)
    }
    g <- meta(g, taken$cell_meta, "cell_ID", function(g, ...)
        GiottoClass::getCellMetadata(g, ..., output = "cellMetaObj"))
    meta(g, taken$feat_meta, "feat_ID", function(g, ...)
        GiottoClass::getFeatureMetadata(g, ..., output = "featMetaObj"))
}

# Set up the state for root key `root`, unless it is set up for it. Returns
# the items of the base object and whether its raw expression is on disk.
.cw_init <- function(g, root, spat_unit, feat_type, helpers, cap_mb = 4096, checks = list(),
                     state = NULL) {
    w <- state
    if (is.null(w)) {
        w <- get0(".lens_c", envir = globalenv(), inherits = FALSE)
        if (is.null(w)) {
            w <- new.env()
            assign(".lens_c", w, envir = globalenv())
        }
    }
    if (!identical(w$root, root)) {
        GiottoClass::instructions(g, "active_spat_unit", initialize = FALSE) <- spat_unit
        GiottoClass::instructions(g, "active_feat_type", initialize = FALSE) <- feat_type
        w$root <- root
        w$base <- g
        for (k in c("cache", "taken", "vars", "reports", "sizes")) w[[k]] <- list()
        w$order <- character()
    }
    for (n in names(helpers)) w[[n]] <- helpers[[n]]
    w$su <- spat_unit
    w$ft <- feat_type
    w$cap <- cap_mb * 2^20
    raw <- GiottoClass::getExpression(w$base, values = "raw", spat_unit = spat_unit,
        feat_type = feat_type, output = "exprObj")[]
    disk <- inherits(raw, "parquetExprStore")
    items <- w$items(w$base, spat_unit, feat_type)
    # The values of the object's group columns, for a step grouping them
    m <- tryCatch(as.data.frame(GiottoClass::pDataDT(w$base, spat_unit = spat_unit,
        feat_type = feat_type)), error = function(e) NULL)
    levels <- list()
    for (it in items) if (identical(it$kind, "cell_group") && !is.null(m[[it$name]])) {
        x <- m[[it$name]]
        levels[[it$name]] <- if (is.factor(x)) levels(droplevels(x))
            else as.character(sort(unique(x[!is.na(x)])))
    }
    list(items = items, disk = disk, levels = levels,
        n_feats = tryCatch(nrow(GiottoClass::fDataDT(w$base, spat_unit = spat_unit,
            feat_type = feat_type)), error = function(e) NA_integer_),
        dispatch = w$dispatch(checks, class(raw)[[1L]], disk))
}

# Whether each (generic, package, on, cls) check finds a method: the generic
# has one for class `on` ("expression": the raw expression's class) and param
# class `cls`, other than the generic's catch-all. On disk-backed expression a
# method defined for any class does not count either: it may read the store
# into memory. Named by `.check_key()`.
.cw_dispatch <- function(checks, expr_class, disk) {
    requireNamespace("Giotto", quietly = TRUE)
    if (disk) requireNamespace("GiottoDisk", quietly = TRUE)
    ok <- vapply(checks, function(ck) {
        on <- if (identical(ck$on, "expression")) expr_class else ck$on
        f <- tryCatch(methods::getGeneric(ck$generic, package = ck$package),
            error = function(e) NULL)
        if (is.null(f) || is.null(methods::getClassDef(ck$cls))) return(FALSE)
        m <- tryCatch(methods::selectMethod(f, c(on, ck$cls), optional = TRUE),
            error = function(e) NULL)
        if (is.null(m)) return(FALSE)
        def <- as.character(m@defined)
        if (identical(def[[2L]], "ANY")) return(FALSE)
        !(disk && identical(ck$on, "expression") && identical(def[[1L]], "ANY"))
    }, NA)
    stats::setNames(as.list(ok), vapply(checks, function(ck)
        paste(ck$generic, ck$on, ck$cls, sep = "|"), ""))
}

# The object of object key `okey` (the base for the root)
.cw_object <- function(g, okey, state = NULL) {
    w <- if (is.null(state)) get0(".lens_c", envir = globalenv(), inherits = FALSE) else state
    if (is.null(w)) stop("lens_missing_input")
    out <- if (identical(okey, w$root)) w$base else w$cache[[okey]]
    if (is.null(out)) stop("lens_missing_input")
    out
}

# One feature's `values` per cell in the object of object key `okey` (the
# object a step read): an item the viewer reads to colour the cells by a gene
# of a result
.cw_item <- function(g, okey, feat, values, spat_unit, feat_type, state = NULL) {
    w <- if (is.null(state)) get0(".lens_c", envir = globalenv(), inherits = FALSE) else state
    obj <- if (is.null(w)) NULL else if (identical(okey, w$root)) w$base else w$cache[[okey]]
    if (is.null(obj)) stop("the step this gene is read from is no longer held; run it again")
    if (!feat %in% GiottoClass::featIDs(obj, feat_type = feat_type))
        stop("'", feat, "' is not a feature of the object")
    d <- as.data.frame(suppressMessages(GiottoClass::spatValues(obj, feats = feat,
        spat_unit = spat_unit, feat_type = feat_type, expression_values = values)))
    data.frame(cell_ID = as.character(d$cell_ID), item = as.numeric(d[[feat]]))
}

# One step, on the object of object key `parent`. `code` is the filled chunk
# in a list (do.call() would evaluate it as an argument). A result step's
# vars and report are kept by `key`. An object step's object is kept by
# `okey`; with `rebase`, what it wrote is kept by `key`, and when that is
# held the step is not run again: it is put on the object of `parent`.
# `how`: "held" (nothing to do), "rebased" or "ran". A step that wrote items
# it did not list (`undeclared`) is kept under `alt`'s key and object key
# instead. The state keeps the `keep` keys and drops the least recently used
# others past its cap.
.cw_card <- function(g, code, object, report, key, okey, parent, p, writes, rebase, alt,
                     keep, state = NULL, inputs = list(), ext = list()) {
    w <- if (is.null(state)) get0(".lens_c", envir = globalenv(), inherits = FALSE) else state
    if (is.null(w)) stop("lens_missing_input")
    before <- if (identical(parent, w$root)) w$base else w$cache[[parent]]
    if (is.null(before)) stop("lens_missing_input")
    t0 <- proc.time()[["elapsed"]]
    touch <- function(k) w$order <- c(setdiff(w$order, k), k)
    size <- function(k, x) w$sizes[[k]] <- as.numeric(utils::object.size(x))
    how <- "held"
    undeclared <- character()
    res <- w$reports[[key]]
    # Other workflows' outputs it reads, taken from their objects, which the
    # worker holds, and put on the object it reads. One no longer held stops
    # the step: its workflow makes it again (`forget_source`)
    if (length(ext)) for (x in ext) {
        src <- if (identical(x$okey, w$root)) w$base else w$cache[[x$okey]]
        if (is.null(src)) stop("lens_missing_source: ", x$wf, " ", x$step)
        before <- w$put(before, w$take_items(src, list(x), w$su, w$ft), w$su, w$ft)
    }
    # What the code reads besides `g`: the cell IDs of saved selections
    run_env <- function() {
        env <- new.env(parent = globalenv())
        env$g <- before
        for (n in names(inputs)) assign(n, inputs[[n]], envir = env)
        env
    }
    kept <- function(env) mget(setdiff(ls(env), "g"), envir = env)
    if (!object && is.null(res)) {
        env <- run_env()
        eval(code[[1L]], env)
        w$vars[[key]] <- kept(env)
        how <- "ran"
    } else if (object && (is.null(w$cache[[okey]]) || is.null(res))) {
        if (rebase && !is.null(w$taken[[key]]) && !is.null(res)) {
            out <- w$put(before, w$taken[[key]], w$su, w$ft)
            how <- "rebased"
        } else {
            env <- run_env()
            eval(code[[1L]], env)
            out <- env$g
            if (!inherits(out, "giotto"))
                stop("the code left `g` as ", class(out)[[1L]], ", not a giotto object")
            w$vars[[key]] <- kept(env)
            if (rebase) {
                taken <- w$take(out, before, writes, w$su, w$ft, w$items)
                undeclared <- taken$undeclared
                if (length(undeclared)) {
                    w$vars[[alt$key]] <- w$vars[[key]]
                    w$vars[[key]] <- NULL
                    key <- alt$key
                    okey <- alt$okey
                } else {
                    w$taken[[key]] <- taken
                    size(key, taken)
                }
            }
            how <- "ran"
        }
        w$cache[[okey]] <- out
        size(okey, out)
    }
    if (how == "ran") {
        res <- if (is.function(report)) report(if (object) w$cache[[okey]] else before,
            w$vars[[key]], p, before) else list()
        w$reports[[key]] <- res
    }
    touch(key)
    if (object) touch(okey)
    old <- setdiff(w$order, keep)
    while (length(old) && sum(unlist(w$sizes)) > w$cap) {
        k <- old[[1L]]
        for (s in c("cache", "taken", "vars", "reports", "sizes")) w[[s]][[k]] <- NULL
        w$order <- setdiff(w$order, k)
        old <- old[-1L]
    }
    list(result = res, how = how, undeclared = undeclared,
        secs = proc.time()[["elapsed"]] - t0)
}

# The helpers .cw_init() gives the state, as the daemon runs them
# Items `items` of `g` as .cw_put() puts them: their objects, and cell or
# feature metadata columns
.cw_take_items <- function(g, items, su, ft) {
    objs <- list()
    cm <- NULL
    fm <- NULL
    col <- function(m, have, name, id) {
        m <- as.data.frame(m)
        if (!name %in% names(m)) stop("no column '", name, "' in the source object")
        if (is.null(have)) m[c(id, name)] else merge(have, m[c(id, name)], by = id, all = TRUE)
    }
    for (it in items) {
        if (identical(it$kind, "cell_group"))
            cm <- col(GiottoClass::pDataDT(g, spat_unit = su, feat_type = ft), cm, it$name, "cell_ID")
        else if (identical(it$kind, "feat_meta"))
            fm <- col(GiottoClass::fDataDT(g, spat_unit = su, feat_type = ft), fm, it$name, "feat_ID")
        else objs[[length(objs) + 1L]] <- switch(it$kind,
            expression = GiottoClass::getExpression(g, values = it$name, spat_unit = su,
                feat_type = ft, output = "exprObj"),
            nn_network = GiottoClass::getNearestNetwork(g, spat_unit = su, feat_type = ft,
                nn_type = it$type, name = it$name, output = "nnNetObj"),
            spatial_network = GiottoClass::getSpatialNetwork(g, spat_unit = su, name = it$name,
                output = "spatialNetworkObj"),
            spatial_locs = GiottoClass::getSpatialLocations(g, spat_unit = su, name = it$name,
                output = "spatLocsObj"),
            spat_enrich = GiottoClass::getSpatialEnrichment(g, spat_unit = su, feat_type = ft,
                name = it$name, output = "spatEnrObj"),
            GiottoClass::getDimReduction(g, spat_unit = su, feat_type = ft,
                reduction_method = it$kind, name = it$name, output = "dimObj"))
    }
    list(objs = objs, cell_meta = cm, feat_meta = fm)
}

.cw_helpers <- function() lapply(list(items = .cw_items, take = .cw_take, put = .cw_put,
    dispatch = .cw_dispatch, take_items = .cw_take_items),
    .job_fun)

# ── Runners: how a workflow calls the worker side ──────────────────────────────
#
# A runner calls `fun(g, <args>)` over the object: `call(fun, args, label)`
# waits and returns its value or an error; `start(fun, args, label, on_end)`
# returns at once and calls `on_end(list(result =) or list(error =))` later,
# returning an id `cancel(id)` takes.

# In this session, over `g`, with state of its own
.local_runner <- function(g) {
    state <- new.env()
    call <- function(fun, args, label = NULL)
        do.call(fun, c(list(g), args, list(state = state)), quote = TRUE)
    list(state = state, call = call,
        start = function(fun, args, label, on_end) {
            later::later(function() on_end(tryCatch(list(result = call(fun, args)),
                error = function(e) list(error = e))))
            NULL
        },
        cancel = function(id) invisible())
}

# As jobs of a viewer (adr/0025): `host` is the viewer's analysis host
.job_runner <- function(host) list(
    call = function(fun, args, label = "steps") {
        out <- NULL
        host$start_job(label, fun, args, on_end = function(r) out <<- .worker_out(r))
        while (is.null(out)) later::run_now(0.05)
        if (!is.null(out$error)) stop(conditionMessage(out$error), call. = FALSE)
        out$result
    },
    start = function(fun, args, label, on_end)
        host$start_job(label, fun, args, progress = TRUE, on_end = function(r)
            on_end(if (identical(r$state, "cancelled")) list(cancelled = TRUE) else .worker_out(r))),
    cancel = function(id) if (!is.null(id)) host$cancel(id, "cancelled by the workflow"))

# ── The workflow ───────────────────────────────────────────────────────────────

# An ordered list of steps over the object shown. Experimental: not exported,
# no viewer panel yet; `$run()` waits for the steps it runs. `steps`: steps
# (`.step()`) to offer besides the library's. In a set of workflows
# (`.LensWorkflowSet`): `sources()` the other workflows' outputs its item
# parameters may take, `default_for(kind)` the key a parameter of that kind
# takes when empty, `source_ready(wf, step)` whether that step is done and its
# object held, `run_source(wf, step, then)` runs it (`then` NULL: waiting for
# it), and `forget_source(wf, step)` tells that workflow the worker no longer
# holds that step's object.
.LensWorkflow <- R6::R6Class(".LensWorkflow",
    public = list(
        initialize = function(runner, root, spat_unit = "cell", feat_type = "rna",
                              steps = list(), on_change = NULL,
                              cap_mb = getOption("GiottoLens.analysis_cache_mb", 4096),
                              selections = function() list(),
                              sources = function() list(), default_for = function(kind) NULL,
                              source_ready = function(wf, step) TRUE, run_source = NULL,
                              forget_source = function(wf, step) NULL) {
            private$runner <- runner
            private$sources <- sources
            private$default_for <- default_for
            private$source_ready <- source_ready
            private$run_source <- run_source
            private$forget_source <- forget_source
            private$on_change <- on_change
            private$selections <- selections
            private$root <- root
            private$spat_unit <- spat_unit
            private$feat_type <- feat_type
            private$cap_mb <- cap_mb
            private$lib <- .step_library()
            for (cd in steps) private$lib[[cd$id]] <- cd
            private$lib <- lapply(private$lib, .step_help)
            private$ops <- .operation_library()
        },

        # The steps that can be added: id, label, kind, object, declared, brief,
        # and the methods offered on the object shown
        library = function() {
            private$init()
            data.frame(
            id = names(private$lib),
            label = vapply(private$lib, `[[`, "", "label"),
            kind = vapply(private$lib, `[[`, "", "kind"),
            methods = vapply(private$lib, function(cd) if (is.null(cd$methods)) ""
                else paste(private$offered(cd$methods), collapse = ", "), ""),
            object = vapply(private$lib, `[[`, NA, "object"),
            declared = vapply(private$lib, function(cd) is.function(cd$reads), NA),
            brief = vapply(private$lib, `[[`, "", "brief"),
            row.names = NULL)
        },

        templates = function() {
            ps <- .step_templates()
            data.frame(id = names(ps), label = vapply(ps, `[[`, "", "label"),
                steps = vapply(ps, function(s) paste(vapply(s$steps, `[[`, "", "step"),
                    collapse = ", "), ""), row.names = NULL)
        },

        # Add step `step` at position `at` (default: the end) with parameter
        # values `params`, or with `group` to the end of that detached group
        # (made if new); returns its id in the workflow
        add = function(step, at = NULL, params = list(), group = NULL, views = TRUE) {
            private$init()
            if (!step %in% names(private$lib))
                stop("[LensWorkflow] no step '", step, "'; steps: ",
                    paste(names(private$lib), collapse = ", "), call. = FALSE)
            id <- private$new_id(step)
            inst <- list(id = id, step = step, values = private$defaults(private$lib[[step]]))
            if (!is.null(group)) {
                private$check_group(group, new = FALSE)
                private$loose[[id]] <- c(inst, list(group = group))
            } else {
                n <- length(private$spine)
                at <- min(max(as.integer(at %||% (n + 1L)), 1L), n + 1L)
                new <- append(private$spine, list(inst), after = at - 1L)
                names(new)[[at]] <- id
                private$spine <- new
            }
            if (length(params)) do.call(self$set, c(list(id), params))
            if (is.null(group) && is.null(params$name)) private$unique_name(id)
            # Its results drawn: each in its preset's view, else as a table
            if (isTRUE(views)) for (o in .step_results(private$lib[[step]], private$get(id)$values))
                private$new_view(id, o$id, o$preset$view %||% "table", o$preset$columns %||% list())
            private$notify()
            invisible(id)
        },

        # Add the steps of template `template` (or with `group`, as a detached
        # group); returns their ids
        add_template = function(template, at = NULL, group = NULL) {
            ps <- .step_templates()[[template]]
            if (is.null(ps)) stop("[LensWorkflow] no template '", template, "'; templates: ",
                paste(names(.step_templates()), collapse = ", "), call. = FALSE)
            at <- at %||% (length(private$spine) + 1L)
            ids <- character()
            for (k in seq_along(ps$steps)) {
                cd <- ps$steps[[k]]
                id <- self$add(cd$step, at = at + k - 1L, params = cd$params %||% list(),
                    group = group)
                for (st in cd$operations) self$add_operation(id, st$op, params = st$params %||% list())
                ids <- c(ids, id)
            }
            steps <- vapply(ps$steps, `[[`, "", "step")
            for (nd in ps$nodes) {
                name <- nd$name
                k <- 1L
                while (name %in% names(private$value_nodes)) name <- paste0(nd$name, "_", k <- k + 1L)
                self$add_node(name, value = nd$value, type = nd$type)
                if (!is.null(nd$from)) self$group_from(name, ids[[match(nd$from[[1L]], steps)]],
                    if (length(nd$from) > 1L) nd$from[[2L]])
                for (w in nd$wires) self$connect(name, ids[[match(w[[1L]], steps)]], w[[2L]])
            }
            invisible(ids)
        },

        # Move step `id` to position `to`
        move = function(id, to) {
            i <- private$index(id)
            ids <- names(private$spine)
            to <- min(max(as.integer(to), 1L), length(ids))
            ord <- append(seq_along(ids)[-i], i, after = to - 1L)
            private$spine <- private$spine[ord]
            private$notify()
            invisible(self)
        },

        remove = function(id) {
            private[[private$home(id)]][[id]] <- NULL
            private$wire_list <- Filter(function(w) !identical(w$step, id), private$wire_list)
            private$view_list <- Filter(function(v) !identical(v$step, id), private$view_list)
            for (k in c("results", "held", "errors", "undeclared")) private[[k]][[id]] <- NULL
            private$notify()
            invisible(self)
        },

        # Take steps `ids` off the spine (or out of their detached groups) into
        # detached group `group` (default group_1, group_2, ...), in workflow
        # order. A detached step keeps its values and wires but does not run,
        # key or export until attached. Returns the group
        detach = function(ids, group = NULL) {
            ids <- private$in_order(ids)
            group <- group %||% private$new_group()
            private$check_group(group, new = TRUE)
            insts <- lapply(ids, private$get)
            private$spine <- private$spine[setdiff(names(private$spine), ids)]
            private$loose <- private$loose[setdiff(names(private$loose), ids)]
            for (inst in insts) private$loose[[inst$id]] <- c(inst[c("id", "step", "values")],
                list(group = group))
            private$notify()
            invisible(group)
        },

        # Put steps `ids`, from the spine or detached groups, into the spine
        # before the step now at position `at` (default: the end), in workflow
        # order
        attach = function(ids, at = NULL) {
            ids <- private$in_order(ids)
            sp <- names(private$spine)
            at <- min(max(as.integer(at %||% (length(sp) + 1L)), 1L), length(sp) + 1L)
            # The first step at or below `at` that stays where it is
            before <- setdiff(sp[seq_along(sp) >= at], ids)[1L]
            insts <- stats::setNames(lapply(ids, function(id) private$get(id)[c("id", "step", "values")]), ids)
            private$loose <- private$loose[setdiff(names(private$loose), ids)]
            rest <- private$spine[setdiff(sp, ids)]
            k <- if (is.na(before)) length(rest) else match(before, names(rest)) - 1L
            private$spine <- append(rest, insts, after = k)
            private$notify()
            invisible(self)
        },

        # The detached steps: group, id, step, label, in order
        detached = function() {
            ls <- unname(private$loose)
            data.frame(group = vapply(ls, `[[`, "", "group"), id = vapply(ls, `[[`, "", "id"),
                step = vapply(ls, `[[`, "", "step"),
                label = vapply(ls, function(e) private$lib[[e$step]]$label, ""))
        },

        # Copy steps `ids` and value nodes `nodes`, as they are now, for
        # `$paste()`: the steps' values, and their wires
        copy = function(ids = character(), nodes = character()) {
            ids <- private$in_order(ids)
            for (nm in nodes) private$node(nm)
            if (!length(ids) && !length(nodes))
                stop("[LensWorkflow] nothing to copy", call. = FALSE)
            private$clip <- list(steps = lapply(ids, function(id) private$get(id)[c("id", "step", "values")]),
                nodes = unname(private$value_nodes[nodes]),
                wires = Filter(function(w) w$step %in% ids, private$wire_list),
                views = unname(Filter(function(v) isTRUE(v$step %in% ids), private$view_list)))
            private$notify()
            invisible(self)
        },

        # Paste what `$copy()` took: the steps as a new detached group `group`
        # (default group_1, ...), the nodes under new names (`rename`: old name
        # = new, else <name>_2, ...). Wires among the copies join the copies;
        # wires from a node not copied still come from it. Returns the group
        paste = function(group = NULL, rename = list()) {
            cl <- private$clip
            if (is.null(cl)) stop("[LensWorkflow] nothing copied", call. = FALSE)
            renamed <- character()
            for (nd in cl$nodes) {
                to <- rename[[nd$name]] %||% {
                    n <- 1L
                    while ((to <- paste0(nd$name, "_", n <- n + 1L)) %in% names(private$value_nodes)) NULL
                    to
                }
                private$check_node_name(to)
                private$value_nodes[[to]] <- c(list(name = to), nd[c("type", "value")])
                renamed[[nd$name]] <- to
            }
            ids <- character()
            if (length(cl$steps)) {
                group <- group %||% private$new_group()
                private$check_group(group, new = TRUE)
                for (inst in cl$steps) {
                    id <- private$new_id(inst$step)
                    ids[[inst$id]] <- id
                    private$loose[[id]] <- list(id = id, step = inst$step, values = inst$values,
                        group = group)
                }
            } else group <- NULL
            for (v in cl$views) private$new_view(ids[[v$step]], v$result, v$view, v$columns)
            for (w in cl$wires) {
                node <- if (w$node %in% names(renamed)) renamed[[w$node]] else w$node
                if (is.null(private$value_nodes[[node]])) next
                private$wire_list[[length(private$wire_list) + 1L]] <- list(node = node,
                    step = ids[[w$step]], param = w$param, override = w$override)
            }
            private$notify()
            invisible(group)
        },

        # The operations that can go in an operations parameter: id, label, brief
        operations_library = function() data.frame(id = names(private$ops),
            label = vapply(private$ops, `[[`, "", "label"),
            brief = vapply(private$ops, `[[`, "", "brief"), row.names = NULL),

        # Add operation `op` to the operations of step `id` at position `at`
        # (default: the end), with field values `params`; returns its id
        add_operation = function(id, op, at = NULL, params = list()) {
            par <- private$ops_par(id)
            if (!op %in% par$accepts)
                stop("[LensWorkflow] step '", id, "' takes ", paste(par$accepts, collapse = ", "),
                    ", not '", op, "'", call. = FALSE)
            h <- private$home(id)
            ops <- private[[h]][[id]]$values[[par$id]] %||% list()
            ids <- vapply(ops, `[[`, "", "id")
            sid <- op
            n <- 1L
            while (sid %in% ids) sid <- paste0(op, "_", n <- n + 1L)
            vals <- private$defaults(private$ops[[op]])
            at <- min(max(as.integer(at %||% (length(ops) + 1L)), 1L), length(ops) + 1L)
            ops <- append(ops, list(list(id = sid, op = op, values = vals)), after = at - 1L)
            private[[h]][[id]]$values[[par$id]] <- ops
            if (length(params)) do.call(self$set_operation, c(list(id, sid), params))
            private$notify()
            invisible(sid)
        },

        # Move operation `op` of step `id` to position `to`
        move_operation = function(id, op, to) {
            par <- private$ops_par(id)
            h <- private$home(id)
            ops <- private[[h]][[id]]$values[[par$id]]
            i <- private$op_index(id, op)
            to <- min(max(as.integer(to), 1L), length(ops))
            private[[h]][[id]]$values[[par$id]] <- ops[append(seq_along(ops)[-i], i,
                after = to - 1L)]
            private$notify()
            invisible(self)
        },

        remove_operation = function(id, op) {
            par <- private$ops_par(id)
            i <- private$op_index(id, op)
            h <- private$home(id)
            private[[h]][[id]]$values[[par$id]] <- private[[h]][[id]]$values[[par$id]][-i]
            private$notify()
            invisible(self)
        },

        # Set field values of operation `op` of step `id`, by field
        set_operation = function(id, op, ...) {
            par <- private$ops_par(id)
            i <- private$op_index(id, op)
            h <- private$home(id)
            st <- private[[h]][[id]]$values[[par$id]][[i]]
            vals <- list(...)
            for (f in names(vals)) {
                q <- Find(function(x) identical(x$id, f), private$ops[[st$op]]$params)
                if (is.null(q)) stop("[LensWorkflow] operation '", op, "' has no field '", f, "'",
                    call. = FALSE)
                st$values[[f]] <- tryCatch(.param_key(q, vals[[f]], private$info$disk),
                    error = function(e) stop("[LensWorkflow] ", id, "/", op, "$", f, ": ",
                        conditionMessage(e), call. = FALSE))
            }
            private[[h]][[id]]$values[[par$id]][[i]] <- st
            private$notify()
            invisible(self)
        },

        # Set parameter values of step `id`, by parameter id
        set = function(id, ...) {
            h <- private$home(id)
            vals <- list(...)
            step <- private$lib[[private[[h]][[id]]$step]]
            for (pid in names(vals)) {
                par <- Find(function(q) identical(q$id, pid), step$params)
                if (is.null(par)) stop("[LensWorkflow] step '", id, "' has no parameter '", pid,
                    "'", call. = FALSE)
                v <- vals[[pid]]
                if (identical(par$type, "operations"))
                    stop("[LensWorkflow] ", id, "$", pid, ": set operations with add_operation(), ",
                        "set_operation(), move_operation() and remove_operation()", call. = FALSE)
                key <- if (par$type %in% c("item", "selection")) {
                    if (is.null(v)) "" else if (is.character(v) && length(v) == 1L) v
                        else stop("[LensWorkflow] ", id, "$", pid, " must be one item name",
                            call. = FALSE)
                } else tryCatch(.param_key(par, v, private$info$disk), error = function(e)
                    stop("[LensWorkflow] ", id, "$", pid, ": ", conditionMessage(e), call. = FALSE))
                private[[h]][[id]]$values[[pid]] <- key
                w <- private$wire_at(id, pid)
                if (!is.na(w)) private$wire_list[[w]]$override <- TRUE
            }
            private$notify()
            invisible(self)
        },

        # Add a value node named `name` (default value_1, value_2, ...) with
        # `value` of `type` ("range", "number" or "text"); both may wait for its
        # first wire. Returns its name
        add_node = function(name = NULL, value = NULL, type = NULL) {
            if (is.null(name)) {
                n <- length(private$value_nodes) + 1L
                while ((name <- paste0("value_", n)) %in% names(private$value_nodes)) n <- n + 1L
            }
            private$check_node_name(name)
            if (!is.null(type) && !type %in% .node_types)
                stop("[LensWorkflow] `type` must be one of: ", paste(.node_types, collapse = ", "),
                    call. = FALSE)
            if (!is.null(value) && is.null(type))
                stop("[LensWorkflow] a value needs its `type`", call. = FALSE)
            private$value_nodes[[name]] <- list(name = name, type = type,
                value = private$node_value(name, type, value))
            private$notify()
            invisible(name)
        },

        # Set the value of node `name`
        set_node = function(name, value) {
            nd <- private$node(name)
            if (is.null(nd$type)) stop("[LensWorkflow] node '", name, "' has no type until it is ",
                "wired to a parameter", call. = FALSE)
            private$value_nodes[[name]]$value <- private$node_value(name, nd$type, value)
            private$notify()
            invisible(self)
        },

        # Rename node `name` to `to`; its wires follow
        rename_node = function(name, to) {
            private$node(name)
            if (identical(name, to)) return(invisible(self))
            private$check_node_name(to)
            names(private$value_nodes)[names(private$value_nodes) == name] <- to
            private$value_nodes[[to]]$name <- to
            for (i in seq_along(private$wire_list))
                if (identical(private$wire_list[[i]]$node, name)) private$wire_list[[i]]$node <- to
            private$notify()
            invisible(self)
        },

        # Groups node `name` (a value node of type "groups") takes its input
        # groups from result `result` of step `id` (default: its first result
        # with a group column), each shown with its first genes. `id` NULL:
        # from nothing.
        group_from = function(name, id = NULL, result = NULL) {
            private$groups_node(name)
            private$value_nodes[[name]]["from"] <- list(if (!is.null(id))
                list(step = id, result = private$group_result(id, result)))
            private$notify()
            invisible(self)
        },
        # The methods below work on a grouping `name`: a groups node, or a
        # step's own grouping of its column as "<step>$<parameter>" (Cell
        # types: "cell_types$labels"), which editing takes over a wire into it.
        # Put input groups `groups` into output `output` (made when there is
        # none); without overlap they leave the others. `output` NULL: into
        # none.
        assign = function(name, groups, output = NULL) {
            v <- private$grouping(name)
            groups <- unique(as.character(groups))
            if (!length(groups) || anyNA(groups))
                stop("[LensWorkflow] `groups` must name input groups", call. = FALSE)
            outs <- v$outputs
            if (is.null(output) || !isTRUE(v$overlap))
                outs <- lapply(outs, function(o) { o$members <- setdiff(o$members, groups); o })
            if (!is.null(output)) {
                i <- match(output, vapply(outs, `[[`, "", "name"))
                if (is.na(i)) outs[[i <- length(outs) + 1L]] <- list(name = output, members = character())
                outs[[i]]$members <- union(outs[[i]]$members, groups)
            }
            private$set_groups(name, outs)
        },
        # Take input groups `groups` out of output `output` of groups node
        # `name` only
        take_out = function(name, groups, output) {
            v <- private$grouping(name)
            i <- private$output_index(name, v, output)
            v$outputs[[i]]$members <- setdiff(v$outputs[[i]]$members, as.character(groups))
            private$set_groups(name, v$outputs)
        },
        # Each input group of groups node `name` into an output of its own,
        # named as it is, in place of the outputs it has
        assign_all = function(name) {
            gs <- vapply(private$grouping_inputs(name), `[[`, "", "group")
            if (!length(gs)) stop("[LensWorkflow] groups '", name, "' has no input groups yet: ",
                "take them from a result that has run", call. = FALSE)
            private$set_groups(name, lapply(gs, function(g) list(name = g, members = g)))
        },
        # Add output `output` to groups node `name`, empty
        add_output = function(name, output) {
            v <- private$grouping(name)
            private$set_groups(name, c(v$outputs, list(list(name = output, members = character()))))
        },
        rename_output = function(name, output, to) {
            v <- private$grouping(name)
            i <- private$output_index(name, v, output)
            v$outputs[[i]]$name <- to
            private$set_groups(name, v$outputs)
        },
        # Remove output `output` (its groups go unassigned) or, `output` NULL,
        # every output
        remove_output = function(name, output = NULL) {
            v <- private$grouping(name)
            outs <- if (is.null(output)) list() else v$outputs[-private$output_index(name, v, output)]
            private$set_groups(name, outs)
        },
        # Whether an input group of groups node `name` may go to several
        # outputs; turned off, each keeps its first
        set_overlap = function(name, on) {
            v <- private$grouping(name)
            v$overlap <- isTRUE(on)
            if (!v$overlap) {
                seen <- character()
                for (i in seq_along(v$outputs)) {
                    v$outputs[[i]]$members <- setdiff(v$outputs[[i]]$members, seen)
                    seen <- c(seen, v$outputs[[i]]$members)
                }
            }
            private$put_grouping(name, v)
        },
        # What an input group of groups node `name` in no output becomes:
        # "na", "keep" (its own name) or "other"
        set_unassigned = function(name, how) {
            v <- private$grouping(name)
            v$unassigned <- how
            private$put_grouping(name, v)
        },
        # The input groups of groups node `name`: group, the outputs it is in,
        # and its first genes
        group_map = function(name) {
            v <- private$grouping(name)
            gs <- private$grouping_inputs(name)
            of <- function(g) vapply(Filter(function(o) g %in% o$members, v$outputs),
                `[[`, "", "name")
            data.frame(group = vapply(gs, `[[`, "", "group"),
                outputs = vapply(gs, function(x) paste(of(x$group), collapse = ", "), ""),
                feats = vapply(gs, function(x) paste(x$feats, collapse = ", "), ""))
        },

        # Remove node `name` and its wires
        remove_node = function(name) {
            private$node(name)
            private$value_nodes[[name]] <- NULL
            private$wire_list <- Filter(function(w) !identical(w$node, name), private$wire_list)
            private$notify()
            invisible(self)
        },

        # Wire node `node` into parameter `param` of step `id`, replacing a
        # wire there. A node without a type takes the parameter's, and without
        # a value the step's
        connect = function(node, id, param) {
            nd <- private$node(node)
            par <- private$port(id, param)
            if (!is.null(nd$type) && !nd$type %in% .bindable(par$type))
                stop("[LensWorkflow] node '", node, "' is a ", nd$type, "; ", id, "$", param,
                    " takes a ", par$type, call. = FALSE)
            if (is.null(nd$type)) private$value_nodes[[node]]$type <- par$type
            if (is.null(nd$value)) private$value_nodes[[node]]$value <-
                .param_r(par, private$get(id)$values[[param]])
            w <- private$wire_at(id, param)
            wire <- list(node = node, step = id, param = param, override = FALSE)
            if (is.na(w)) private$wire_list[[length(private$wire_list) + 1L]] <- wire
            else private$wire_list[[w]] <- wire
            private$notify()
            invisible(self)
        },

        # Remove the wire into parameter `param` of step `id`
        disconnect = function(id, param) {
            private$port(id, param)
            w <- private$wire_at(id, param)
            if (!is.na(w)) private$wire_list[[w]] <- NULL
            private$notify()
            invisible(self)
        },

        # Override the wire into `param` of step `id` (TRUE: the step takes its
        # own value) or use it again (FALSE)
        override = function(id, param, on = TRUE) {
            private$port(id, param)
            w <- private$wire_at(id, param)
            if (is.na(w)) stop("[LensWorkflow] no wire into ", id, "$", param, call. = FALSE)
            private$wire_list[[w]]$override <- isTRUE(on)
            private$notify()
            invisible(self)
        },

        # Add a view node drawing result `result` of step `id` (default: its
        # first) as `view` (a name of `.views`; default: the result's preset,
        # else a table) with `columns` by channel (the page picks those not
        # given from the table); without `id`, a view wired to nothing yet.
        # Returns its id
        add_view = function(id = NULL, result = NULL, view = NULL, columns = NULL) {
            if (is.null(id)) {
                view <- view %||% "table"
                columns <- columns %||% list()
                .check_view(view, columns)
                vid <- private$new_view(NULL, NULL, view, columns)
                private$notify()
                return(invisible(vid))
            }
            result <- private$view_result(id, result)
            step <- private$lib[[private$get(id)$step]]
            outs <- .step_results(step, private$get(id)$values)
            pre <- outs[[match(result, vapply(outs, `[[`, "", "id"))]]$preset
            if (is.null(view)) {
                view <- pre$view %||% "table"
                columns <- columns %||% pre$columns
            } else if (is.null(columns) && identical(view, pre$view)) columns <- pre$columns
            columns <- columns %||% list()
            .check_view(view, columns)
            vid <- private$new_view(id, result, view, columns)
            private$notify()
            invisible(vid)
        },

        # Wire result `result` of step `id` (default: its first) into view
        # `view`, in place of what it drew; its kind and columns stay
        connect_view = function(view, id, result = NULL) {
            if (is.null(private$view_list[[view]]))
                stop("[LensWorkflow] no view '", view, "'", call. = FALSE)
            result <- private$view_result(id, result)
            private$view_list[[view]][c("step", "result")] <- list(id, result)
            private$notify()
            invisible(self)
        },

        # Unwire view `view`: it stays, drawing nothing until wired again
        disconnect_view = function(view) {
            if (is.null(private$view_list[[view]]))
                stop("[LensWorkflow] no view '", view, "'", call. = FALSE)
            private$view_list[[view]]["step"] <- list(NULL)
            private$view_list[[view]]["result"] <- list(NULL)
            private$notify()
            invisible(self)
        },

        # Draw view `view` as `kind` (its columns then start again unless
        # given), or with `columns` by channel over those it has
        set_view = function(view, kind = NULL, columns = NULL) {
            v <- private$view_list[[view]]
            if (is.null(v)) stop("[LensWorkflow] no view '", view, "'", call. = FALSE)
            if (!is.null(kind) && !identical(kind, v$view)) {
                v$view <- kind
                v$columns <- list()
            }
            if (!is.null(columns)) v$columns <- utils::modifyList(v$columns, as.list(columns))
            v$columns <- Filter(function(x) !is.null(x) && nzchar(x), v$columns)
            .check_view(v$view, v$columns)
            private$view_list[[view]] <- v
            private$notify()
            invisible(self)
        },

        remove_view = function(view) {
            if (is.null(private$view_list[[view]]))
                stop("[LensWorkflow] no view '", view, "'", call. = FALSE)
            private$view_list[[view]] <- NULL
            private$notify()
            invisible(self)
        },

        # The view nodes: id, step and result ("" while wired to nothing), view,
        # and the columns set by channel ("x = logFC, y = ...")
        views = function() {
            vs <- unname(private$view_list)
            data.frame(id = vapply(vs, `[[`, "", "id"),
                step = vapply(vs, function(v) v$step %||% "", ""),
                result = vapply(vs, function(v) v$result %||% "", ""),
                view = vapply(vs, `[[`, "", "view"),
                columns = vapply(vs, function(v) if (!length(v$columns)) "" else
                    paste(names(v$columns), "=", unlist(v$columns), collapse = ", "), ""))
        },

        # The item key of feature `feat` as step `id` read it: its values in
        # the object the step read (its expression parameter's, else the
        # normalized values there, else the last made), for the viewer to
        # colour the cells by (`item_job()`)
        feature_item = function(id, feat) {
            e <- private$plan()[[id]]
            if (is.null(e)) stop("[LensWorkflow] step '", id, "' is not in the workflow",
                call. = FALSE)
            if (!is.null(e$blocked) || is.null(e$parent))
                stop("[LensWorkflow] step '", id, "' cannot run yet", call. = FALSE)
            par <- Find(function(q) identical(q$type, "item") && identical(q$kind, "expression"),
                private$lib[[e$step]]$params)
            values <- if (!is.null(par)) e$p[[par$id]]$name else {
                ex <- vapply(Filter(function(it) identical(it$kind, "expression"), e$avail),
                    `[[`, "", "name")
                if (!length(ex)) stop("[LensWorkflow] no expression values above '", id, "'",
                    call. = FALSE)
                if ("normalized" %in% ex) "normalized" else ex[[length(ex)]]
            }
            key <- .item_key("expression", private$feat_type, feat, name = values,
                method = paste0("workflow:", .key_hash(e$parent)))
            private$item_keys[[key]] <- list(okey = e$parent, feat = feat, values = values)
            key
        },

        # The job that reads an item key `feature_item()` made, or NULL
        item_job = function(key) {
            ref <- private$item_keys[[key]]
            if (is.null(ref)) return(NULL)
            list(label = paste("read", ref$feat), fun = .cw_item, args = list(okey = ref$okey,
                feat = ref$feat, values = ref$values, spat_unit = private$spat_unit,
                feat_type = private$feat_type))
        },

        # The value nodes: name, type, value (as code; "" without one), and the
        # ports they are wired to (`step$param`, comma-separated; overridden
        # ones in `overridden_by`)
        nodes = function() {
            nd <- unname(private$value_nodes)
            by <- function(n, ov) vapply(n, function(x) paste(unlist(lapply(Filter(function(w)
                identical(w$node, x) && identical(w$override, ov), private$wire_list),
                function(w) paste0(w$step, "$", w$param))), collapse = ", "), "")
            nms <- vapply(nd, `[[`, "", "name")
            data.frame(name = nms,
                type = vapply(nd, function(x) x$type %||% "", ""),
                value = vapply(nd, private$node_text, ""),
                used_by = by(nms, FALSE), overridden_by = by(nms, TRUE))
        },

        # The wires: node, step, param, override
        wires = function() data.frame(
            node = vapply(private$wire_list, `[[`, "", "node"),
            step = vapply(private$wire_list, `[[`, "", "step"),
            param = vapply(private$wire_list, `[[`, "", "param"),
            override = vapply(private$wire_list, `[[`, NA, "override")),

        # The workflow: per step its id, step, label, object, declared (its key
        # follows what it reads), status and message
        steps = function() {
            pl <- private$plan()
            st <- lapply(names(pl), private$status_of, pl = pl)
            data.frame(id = names(pl),
                step = vapply(pl, `[[`, "", "step"),
                label = vapply(pl, function(e) private$lib[[e$step]]$label, ""),
                kind = vapply(pl, function(e) private$lib[[e$step]]$kind, ""),
                object = vapply(pl, `[[`, NA, "object"),
                declared = vapply(pl, `[[`, NA, "declared"),
                status = vapply(st, `[[`, "", "status"),
                message = vapply(st, function(s) s$message %||% "", ""),
                row.names = NULL)
        },

        # The items the object has above position `at` (default: below the
        # last step): kind, name and the step that wrote it ("" for the object
        # shown)
        items = function(at = NULL) {
            pl <- private$plan()
            at <- at %||% (length(pl) + 1L)
            av <- if (at > length(pl)) private$avail_end else pl[[at]]$avail
            data.frame(kind = vapply(av, `[[`, "", "kind"), name = vapply(av, `[[`, "", "name"),
                by = vapply(av, function(it) it$by %||% "", ""))
        },

        # The workflow's inputs: what its steps read from the object, and
        # (`filled` FALSE) what they need that no step above them makes and the
        # object does not have; `used_by` the steps, comma-separated
        inputs = function() {
            inp <- private$inputs_of(private$plan())
            data.frame(kind = vapply(inp, `[[`, "", "kind"), name = vapply(inp, `[[`, "", "name"),
                filled = vapply(inp, `[[`, NA, "filled"),
                used_by = vapply(inp, function(x) paste(x$used_by, collapse = ", "), ""))
        },

        # The results the steps give (their outputs): step, result, label, the
        # columns playing each role (comma-separated) and the view it is drawn
        # in by default
        outputs = function() {
            pl <- private$plan()
            rows <- unlist(lapply(names(pl), function(id) lapply(pl[[id]]$results, function(o)
                data.frame(step = id, result = o$id, label = o$label,
                    cell = paste(o$roles$cell, collapse = ", "),
                    feat = paste(o$roles$feat, collapse = ", "),
                    group = paste(o$roles$group, collapse = ", "),
                    view = o$preset$view %||% "table"))), recursive = FALSE)
            if (!length(rows)) return(data.frame(step = character(), result = character(),
                label = character(), cell = character(), feat = character(),
                group = character(), view = character()))
            do.call(rbind, rows)
        },

        # The keys of the steps (NA when blocked)
        keys = function() vapply(private$plan(), function(e) e$key %||% NA_character_, ""),

        # Run the stale steps down to step `through` (default: all), in order;
        # waits for them
        run = function(through = NULL) {
            private$init()
            if (!is.null(through)) private$index(through)
            for (tries in seq_len(3L * (length(private$spine) + 1L))) {
                private$init()
                e <- private$next_entry(through)
                if (is.null(e)) break
                # What it reads from other workflows, made there first
                for (x in private$ext_pending(e)) private$run_source(x$wf, x$step, NULL)
                if (length(bad <- private$ext_pending(e))) {
                    private$errors[[e$id]] <- list(key = e$key, message = private$ext_text(bad))
                    next
                }
                label <- paste("step:", private$lib[[e$step]]$label)
                out <- tryCatch(list(result = private$runner$call(.cw_card,
                    private$job_args(e), label = label)), error = function(err) list(error = err))
                private$apply(e, out)
            }
            private$notify()
            invisible(self)
        },

        # Run as `$run()` does without waiting: one step at a time as jobs,
        # telling `on_change` as each starts and ends
        start = function(through = NULL) {
            if (!is.null(through)) private$index(through)
            private$want <- list(through = through, tries = 0L)
            private$pump()
            invisible(self)
        },

        # Stop the step running and the steps waiting to run
        cancel = function() {
            private$want <- NULL
            r <- private$running
            if (!is.null(r)) private$runner$cancel(r$job)
            invisible(self)
        },

        # Whether a step is running or waiting to
        busy = function() !is.null(private$running) || !is.null(private$want),

        # What the steps make that other workflows may read: the items their
        # object steps write (kind, name, type), with `src` their key, `okey`
        # their object key, `step`, `done` and `at` (when it ran, done)
        offers = function() {
            if (is.null(private$info)) return(list())
            pl <- private$plan()
            out <- list()
            for (id in names(pl)) {
                e <- pl[[id]]
                if (!isTRUE(e$object) || !is.null(e$blocked)) next
                r <- private$results[[id]]
                done <- identical(r$key, e$key)
                for (w in e$writes) out[[length(out) + 1L]] <- c(w[c("kind", "name",
                    if (!is.null(w$type)) "type")], list(src = e$key, okey = e$okey, step = id,
                    done = done, at = if (done) as.numeric(r$at %||% 0) else NA_real_))
            }
            out
        },

        # What the workflow's results are, as a string that changes with them:
        # the keys of its results, errors, held objects and undeclared writes
        # (the set keeps other workflows' offers until it changes)
        stamp = function() {
            keys <- function(x, f) paste(names(x), vapply(x, f, ""), sep = "=", collapse = ",")
            paste(keys(private$results, function(r) paste(r$key %||% "", r$at %||% "")),
                keys(private$errors, function(r) r$key %||% ""),
                keys(private$held, function(r) paste(unlist(r), collapse = " ")),
                paste(names(private$undeclared), collapse = ","), sep = "|")
        },

        # Whether step `id` is done at its current key
        done = function(id) {
            pl <- private$plan()
            !is.null(pl[[id]]$key) && identical(private$results[[id]]$key, pl[[id]]$key)
        },

        # Whether the worker holds the object of step `id` (TRUE for a step
        # that makes none); forget(id): it does not
        holds = function(id) {
            e <- private$plan()[[id]]
            is.null(e) || !isTRUE(e$object) || identical(private$held[[id]], e$okey)
        },
        forget = function(id) {
            private$held[[id]] <- NULL
            invisible(self)
        },

        # The worker's setup, shared by the workflows of a set over one object
        worker_info = function() private$info,
        set_info = function(info) {
            if (is.null(private$info) && !is.null(info)) private$info <- info
            invisible(self)
        },

        # What step `id` reported at its current key, or NULL
        result = function(id) {
            private$index(id)
            r <- private$results[[id]]
            if (!is.null(r) && identical(r$key, private$plan()[[id]]$key)) r$res
        },

        # The workflow for the page: its steps with their parameters, status and
        # result tables; the library and templates; per gap between steps (and
        # below the last) the items the object has there
        state = function() {
            lib <- function(disk) unname(lapply(private$lib, function(cd) list(id = cd$id,
                label = cd$label, kind = cd$kind, fun = cd$fun, brief = cd$brief,
                object = cd$object, declared = is.function(cd$reads),
                changes_cells = cd$changes_cells, requires = .step_requires(cd, disk, private$info),
                makes = .step_makes(cd, disk),
                methods = if (!is.null(cd$methods) && !is.null(private$info))
                    private$offered_labels(cd$methods))))
            templates <- private$template_list %||% (private$template_list <- unname(lapply(
                .step_templates(), function(ps) c(list(id = ps$id, label = ps$label,
                    brief = ps$brief, steps = vapply(ps$steps, `[[`, "", "step")),
                    .about_template(ps)))))
            ops <- unname(lapply(private$ops, function(sb) list(id = sb$id, label = sb$label,
                brief = sb$brief, ctor = paste0(sb$methods$ctor, "()"),
                methods = if (!is.null(private$info)) private$offered_labels(sb$methods))))
            if (is.null(private$info)) return(list(ready = FALSE, steps = list(),
                gaps = list(list()), busy = self$busy(), library = lib(FALSE),
                templates = templates, ops = ops))
            pl <- private$plan()
            disk <- private$info$disk
            sel_names <- names(private$selections()) %||% character()
            wire_of <- function(id, pid) {
                w <- private$wire_at(id, pid)
                if (is.na(w)) return(NULL)
                wr <- private$wire_list[[w]]
                nd <- private$value_nodes[[wr$node]]
                list(node = wr$node, override = wr$override, value = private$node_text(nd))
            }
            item_list <- function(av) unname(lapply(av, function(it)
                list(kind = it$kind, name = it$name, by = it$by %||% "")))
            op_offered <- lapply(private$ops, function(sb) private$offered(sb$methods))
            step_out <- function(id, e, st) {
                step <- private$lib[[e$step]]
                inst <- private$get(id)
                r <- private$results[[id]]
                res <- if (!is.null(e$key) && identical(r$key, e$key)) r$res
                roles <- function(o) lapply(o$roles, as.list)
                tabs <- Filter(Negate(is.null), lapply(e$results, function(o)
                    if (is.data.frame(res[[o$id]]))
                        c(.analysis_table(res[[o$id]], o$id, o$label, feat = o$roles$feat[1L]),
                            list(roles = roles(o)))))
                outputs <- lapply(e$results, function(o) list(id = o$id, label = o$label,
                    roles = roles(o), view = o$preset$view %||% "table",
                    columns = o$preset$columns %||% setNames(list(), character())))
                fx <- .kind_effects(step$kind)
                cols <- private$step_columns(id, res)
                list(id = id, step = e$step, label = step$label, fun = step$fun,
                    kind = step$kind, object = step$object, declared = e$declared,
                    method = if (!is.null(step$methods)) {
                        m <- step$methods$list[[inst$values$method]]
                        m$label %||% m$id
                    },
                    columns = as.list(cols), offer = fx$offer && length(cols) > 0L,
                    changes_cells = step$changes_cells, status = st$status,
                    message = st$message %||% "", elapsed = st$elapsed,
                    secs = if (identical(st$status, "done")) r$secs,
                    reads_from = as.list(e$from),
                    needs = lapply(e$needs, function(n) list(kind = n$kind, name = n$name,
                        below = n$below)),
                    params = lapply(step$params, function(par) {
                        sc <- .step_param_schema(par, inst$values[[par$id]], e$avail, disk, private$ops,
                            offered = if (identical(par$type, "operations")) op_offered
                                else if (!is.null(step$methods)) private$offered(step$methods),
                            wire = wire_of(id, par$id), selections = sel_names,
                            default = if (identical(par$type, "item")) private$default_for(par$kind))
                        # A name left empty shows the name it writes under
                        if (identical(par$id, "name") && identical(par$type, "text") &&
                                !nzchar(inst$values$name %||% "") && is.character(e[["p"]]$name))
                            sc$placeholder <- e[["p"]]$name
                        # A grouping's input groups, each with its first genes
                        gi <- e$groups_in[[par$id]]
                        if (identical(par$type, "labels")) sc <- c(sc, list(
                            groups = lapply(gi$groups, function(x) list(group = x$group,
                                feats = as.list(x$feats))), dups = gi$dups %||% list(),
                            problem = isTRUE(gi$problem)))
                        sc
                    }),
                    outputs = unname(outputs), tables = unname(tabs))
            }
            steps <- unname(lapply(names(pl), function(id) {
                e <- pl[[id]]
                st <- private$status_of(id, pl)
                if (identical(private$running$id, id) && identical(private$running$key, e$key))
                    st <- list(status = "running", message = "",
                        elapsed = as.numeric(difftime(Sys.time(), private$running$t0,
                            units = "secs")))
                step_out(id, e, st)
            }))
            # Detached steps, by group: their menus offer what the spine's end has
            loose <- lapply(private$groups(), function(g) {
                ids <- names(Filter(function(x) identical(x$group, g), private$loose))
                list(group = g, steps = unname(lapply(ids, function(id) {
                    step <- private$lib[[private$loose[[id]]$step]]
                    step_out(id, list(step = step$id, declared = is.function(step$reads),
                        avail = private$avail_end, from = character(), needs = list(),
                        results = .step_results(step, private$loose[[id]]$values)),
                        list(status = "detached", message = ""))
                })))
            })
            gaps <- c(lapply(pl, function(e) item_list(e$avail)), list(item_list(private$avail_end)))
            list(ready = TRUE, steps = steps, loose = loose, clip = private$clip_size(),
                gaps = unname(gaps), busy = self$busy(),
                inputs = lapply(private$inputs_of(pl), function(x)
                    c(x[c("kind", "name", "filled", "from", "key")], list(used_by = as.list(x$used_by),
                        uses = x$uses, choices = x$choices %||% list()))),
                disk = disk, library = lib(disk), templates = templates, ops = ops,
                nodes = unname(lapply(private$value_nodes, function(nd) c(list(name = nd$name,
                    type = nd$type, value = private$node_text(nd)),
                    if (identical(nd$type, "groups")) {
                        v <- nd$value %||% .groups_value(list())
                        out <- private$node_out(nd)
                        list(from = nd$from, overlap = v$overlap, unassigned = v$unassigned,
                            outputs = lapply(v$outputs, function(o) list(name = o$name,
                                members = as.list(o$members))),
                            dups = as.list(attr(out, "dups")),
                            groups = lapply(private$node_groups(nd), function(x)
                                list(group = x$group, feats = as.list(x$feats))))
                    }))),
                wires = lapply(private$wire_list, function(w) w[c("node", "step", "param", "override")]),
                views = unname(lapply(private$view_list, function(v) c(list(id = v$id,
                    step = v$step, result = v$result, view = v$view), list(columns = if (length(v$columns)) v$columns
                        else stats::setNames(list(), character()))))))
        },

        # Whether there is anything to keep: steps, value nodes or views
        has_work = function() length(private$spine) + length(private$loose) +
            length(private$value_nodes) + length(private$view_list) > 0L,

        # What a Lens save keeps (state.json's `workflow`, adr/0026): the steps
        # with their values, detached groups, value nodes, wires, views, and
        # each step's last result with its key. A result's tables are named by
        # file, `result_tables()` gives them to write; the objects the worker
        # held are not kept, so a step that needs one runs the steps above it
        # again.
        snapshot = function() {
            inst <- function(i) list(id = i$id, step = i$step, values = i$values)
            list(version = 1L,
                spine = unname(lapply(private$spine, inst)),
                loose = unname(lapply(private$loose, function(i) c(inst(i), list(group = i$group)))),
                nodes = unname(lapply(private$value_nodes, function(n)
                    list(name = n$name, type = n$type, value = if (identical(n$type, "groups"))
                        list(outputs = lapply(n$value$outputs, function(o) list(name = o$name,
                            members = as.list(o$members))), overlap = n$value$overlap,
                            unassigned = n$value$unassigned) else n$value, from = n$from))),
                wires = private$wire_list,
                views = unname(lapply(private$view_list, function(v) list(id = v$id, step = v$step,
                    result = v$result, view = v$view, columns = v$columns))),
                view_seq = private$view_seq,
                results = lapply(private$results, function(r) list(key = r$key, secs = r$secs,
                    at = r$at,
                    fields = Filter(function(x) is.atomic(x) && length(x) == 1L, r$res),
                    tables = private$table_files(r))))
        },
        # The results' tables as list(file, table), for snapshot()'s files
        result_tables = function() unlist(unname(lapply(private$results, function(r) {
            fs <- private$table_files(r)
            lapply(names(fs), function(t) list(file = fs[[t]], table = r$res[[t]]))
        })), recursive = FALSE),

        # Rebuild what snapshot() gave, read back from a save. Others may write
        # to the project, and values end up in the code steps run: each is
        # checked as set() checks it, and what does not check out is left out.
        # `read_table(file)` reads a result table, NULL when it cannot; a
        # result missing one is left out (the step shows as not run). Returns
        # what was left out, as text.
        restore = function(snap, read_table) {
            left <- character()
            lose <- function(what) left <<- c(left, what)
            one <- function(x) is.character(x) && length(x) == 1L && !is.na(x) && nzchar(x)
            disk <- isTRUE(private$info$disk)
            if (!is.list(snap) || !identical(as.integer(snap$version), 1L))
                return("the workflow (saved by another version)")
            inst <- function(s) {
                if (!is.list(s) || !one(s$id) || !grepl("^[A-Za-z][A-Za-z0-9_]*$", s$id) ||
                        !one(s$step) || is.null(private$lib[[s$step]])) {
                    lose("a step")
                    return(NULL)
                }
                step <- private$lib[[s$step]]
                vals <- .step_defaults(step, disk, private$info)
                for (par in step$params) {
                    v <- if (is.list(s$values)) s$values[[par$id]]
                    if (is.null(v)) next
                    key <- tryCatch(private$checked_value(par, v, disk), error = function(e) NULL)
                    if (is.null(key)) lose(paste0(s$id, "$", par$id)) else vals[par$id] <- list(key)
                }
                list(id = s$id, step = s$step, values = vals)
            }
            spine <- list()
            loose <- list()
            for (s in snap$spine %||% list()) {
                i <- inst(s)
                if (!is.null(i) && !i$id %in% names(spine)) spine[[i$id]] <- i
            }
            for (s in snap$loose %||% list()) {
                i <- inst(s)
                if (is.null(i) || i$id %in% c(names(spine), names(loose))) next
                if (!one(s$group)) { lose(i$id); next }
                loose[[i$id]] <- c(i, list(group = s$group))
            }
            private$spine <- spine
            private$loose <- loose
            private$value_nodes <- list()
            for (n in snap$nodes %||% list()) {
                ok <- is.list(n) && !inherits(tryCatch(private$check_node_name(n$name),
                    error = function(e) e), "error") &&
                    (is.null(n$type) || isTRUE(n$type %in% .node_types))
                raw <- if (ok && !identical(n$type, "groups")) unlist(n$value) else n$value
                val <- if (ok && !is.null(n$type)) tryCatch(list(.node_value(n$type, raw)),
                    error = function(e) NULL) else list(NULL)
                if (!ok || is.null(val)) { lose(paste("value", if (one(n$name)) n$name else "")); next }
                from <- NULL
                if (identical(n$type, "groups") && is.list(n$from)) {
                    f <- n$from
                    res <- if (one(f$step) && f$step %in% c(names(spine), names(loose)))
                        tryCatch(private$group_result(f$step, if (one(f$result)) f$result),
                            error = function(e) NULL)
                    if (is.null(res)) lose(paste("where", n$name, "takes its groups from"))
                    else from <- list(step = f$step, result = res)
                }
                private$value_nodes[[n$name]] <- list(name = n$name, type = n$type, value = val[[1L]],
                    from = from)
            }
            private$wire_list <- list()
            for (w in snap$wires %||% list()) {
                nd <- if (is.list(w) && one(w$node)) private$value_nodes[[w$node]]
                par <- if (!is.null(nd) && one(w$step) && w$step %in% c(names(spine), names(loose)) &&
                    one(w$param)) tryCatch(private$port(w$step, w$param), error = function(e) NULL)
                if (is.null(par) || (!is.null(nd$type) && !nd$type %in% .bindable(par$type)) ||
                        !is.na(private$wire_at(w$step, w$param))) { lose("a wire"); next }
                private$wire_list[[length(private$wire_list) + 1L]] <- list(node = w$node,
                    step = w$step, param = w$param, override = isTRUE(w$override))
            }
            private$view_list <- list()
            for (v in snap$views %||% list()) {
                cols <- if (is.list(v$columns)) Filter(one, v$columns) else list()
                if (!is.list(v) || !one(v$id) || !grepl("^view_[0-9]+$", v$id) ||
                        inherits(tryCatch(.check_view(v$view, cols), error = function(e) e), "error")) {
                    lose("a view")
                    next
                }
                step <- result <- NULL
                if (!is.null(v$step)) {
                    result <- if (one(v$step) && v$step %in% c(names(spine), names(loose)))
                        tryCatch(private$view_result(v$step, if (one(v$result)) v$result),
                            error = function(e) NULL)
                    if (is.null(result)) lose(paste("the wire into", v$id)) else step <- v$step
                }
                private$view_list[[v$id]] <- list(id = v$id, step = step, result = result,
                    view = v$view, columns = cols)
            }
            seqs <- as.integer(sub("^view_", "", names(private$view_list)))
            private$view_seq <- max(c(0L, seqs, suppressWarnings(as.integer(snap$view_seq))),
                na.rm = TRUE)
            private$results <- list()
            for (id in intersect(names(snap$results %||% list()), c(names(spine), names(loose)))) {
                r <- snap$results[[id]]
                if (!is.list(r) || !one(r$key)) next
                fields <- Filter(function(x) is.atomic(x) && length(x) == 1L, r$fields %||% list())
                res <- fields
                want <- private$table_files(list(key = r$key, res = r$tables %||% list()), names(r$tables))
                for (t in names(want)) {
                    tab <- if (identical(r$tables[[t]], want[[t]])) read_table(want[[t]])
                    if (!is.data.frame(tab)) { res <- NULL; break }
                    res[[t]] <- tab
                }
                if (is.null(res)) { lose(paste("the results of", id)); next }
                private$results[[id]] <- list(key = r$key, res = res,
                    secs = suppressWarnings(as.numeric(r$secs %||% NA)),
                    at = suppressWarnings(as.numeric(r$at %||% NA)))
            }
            private$held <- list()
            private$errors <- list()
            private$notify()
            unique(left)
        },

        # Columns steps of a colouring kind made by running since the last call
        # (not by reusing a result), to colour by: the last one is the one
        take_color = function() {
            ev <- private$color_events
            private$color_events <- character()
            if (length(ev)) ev[[length(ev)]]
        },

        # Whether the worker is set up: until then the workflow cannot change
        ready = function() !is.null(private$info),

        # Set the worker up without waiting (`$run()` and the others wait for
        # it); `on_change` hears when it is
        open = function() {
            if (is.null(private$info) && is.null(private$running)) {
                private$want <- private$want %||% list(through = NULL, tries = 0L, idle = TRUE)
                private$pump()
            } else private$notify()
            invisible(self)
        },

        # Cell metadata the done steps reported (`meta`), joined by cell_ID,
        # later steps' columns over earlier ones of the same name; NULL when none
        meta = function() {
            pl <- private$plan()
            out <- NULL
            for (id in names(pl)) {
                r <- private$results[[id]]
                m <- if (identical(r$key, pl[[id]]$key)) private$step_meta(id, r$res)
                if (is.null(m)) next
                if (is.null(out)) { out <- m; next }
                out <- out[setdiff(names(out), setdiff(names(m), "cell_ID"))]
                out <- merge(out, m, by = "cell_ID", all = TRUE, sort = FALSE)
            }
            out
        },

        # The object after the last object step, after running the workflow
        gobject = function() {
            self$run()
            pl <- Filter(function(e) e$object && is.null(e$blocked), private$plan())
            okey <- if (length(pl)) pl[[length(pl)]]$okey else private$root
            private$runner$call(.cw_object, list(okey = okey), label = "steps: object")
        },

        # The code of the workflow, as text: each step's filled chunk under its label
        code = function() {
            pl <- private$plan()
            out <- sprintf("# g: the object of %s", private$root)
            outs <- lapply(private$value_nodes, function(nd) {
                v <- private$node_out(nd)
                if (!is.null(v)) attr(v, "dups") <- NULL
                v
            })
            set <- Filter(function(v) length(v) > 0L, outs)
            if (length(set)) out <- c(out, "", "# Values", vapply(names(set), function(n)
                paste(n, "<-", .value_text(set[[n]])), ""))
            for (id in names(pl)) {
                e <- pl[[id]]
                lab <- private$lib[[e$step]]$label
                over <- vapply(Filter(function(w) identical(w$step, id) && w$override,
                    private$wire_list), function(w) sprintf("# %s: its own value, over %s",
                        w$param, w$node), "")
                out <- c(out, "", if (!is.null(e$blocked))
                    paste0("# ", lab, ": blocked (", paste(e$blocked, collapse = "; "), ")")
                    else c(paste0("# ", lab), over, .chunk_text(e$show %||% e$code)))
            }
            paste(out, collapse = "\n")
        },

        print = function(...) {
            d <- self$steps()
            cat("<LensWorkflow>", nrow(d), "steps over", private$root, "\n")
            for (i in seq_len(nrow(d)))
                cat(sprintf("  %d. %s%s [%s]%s\n", i, if (d$object[[i]]) "" else "  ↳ ",
                    d$label[[i]], d$status[[i]],
                    if (nzchar(d$message[[i]])) paste0(" ", d$message[[i]]) else ""))
            if (length(private$loose)) cat(" ", length(private$loose), "detached in",
                length(private$groups()), "groups\n")
            invisible(self)
        }
    ),

    private = list(
        runner = NULL, root = NULL, spat_unit = NULL, feat_type = NULL, cap_mb = NULL,
        sources = NULL, default_for = NULL, source_ready = NULL, run_source = NULL,
        forget_source = NULL,
        lib = NULL,
        ops = NULL,              # operations (.operation_library())
        info = NULL,             # .cw_init(): items of the base object, disk
        spine = list(),          # by id: list(id, step, values (keys by parameter))
        loose = list(),          # detached steps by id: as spine's, and group; in order
        clip = NULL,             # what $copy() took: list(steps, nodes, wires)
        selections = NULL,       # function() of the viewer's saved selections, by name:
                                 # list(key (its rules), cells = function() its cell IDs)
        value_nodes = list(),    # value nodes by name: list(name, type, value (R))
        view_list = list(),      # view nodes by id: list(id, step, result, view)
        view_seq = 0L,
        template_list = NULL,    # the templates as state() sends them, made once
        item_keys = list(),      # feature_item() keys: list(okey, feat, values)
        wire_list = list(),      # wires: list(node, step, param, override)
        results = list(),        # by id: list(key, res, secs): done at that key
        held = list(),           # by id: the object key the worker was last given
        errors = list(),         # by id: list(key, message)
        undeclared = list(),     # by id: items it wrote without listing them
        runs = list(),           # list(id, how) per job, in order
        color_events = character(),
        on_change = NULL,
        running = NULL,          # list(id, key, t0, job) of the step running
        want = NULL,             # list(through, tries) while an async run goes on
        recent = character(),
        hashes = list(),         # table_files(): key hashes by key
        avail_end = list(),

        # Result `result` of step `id` (default: its first with a group
        # column), checked to have one
        group_result = function(id, result = NULL) {
            outs <- .step_results(private$lib[[private$get(id)$step]], private$get(id)$values)
            grouped <- Filter(function(o) length(o$roles$group) > 0L, outs)
            ids <- vapply(grouped, `[[`, "", "id")
            if (!length(ids)) stop("[LensWorkflow] step '", id, "' gives no result with groups",
                call. = FALSE)
            result <- result %||% ids[[1L]]
            if (!result %in% ids) stop("[LensWorkflow] step '", id, "' gives no result '", result,
                "' with groups; results with groups: ", paste(ids, collapse = ", "), call. = FALSE)
            result
        },
        # Groups node `name`, checked to be one
        groups_node = function(name) {
            nd <- private$node(name)
            if (!identical(nd$type, "groups"))
                stop("[LensWorkflow] node '", name, "' is a ", nd$type %||% "node with no type",
                    ", not groups", call. = FALSE)
            if (is.null(nd$value)) nd$value <- .groups_value(list())
            nd
        },
        # Grouping `name`: list(node) for a groups node, list(id, par) for
        # "<step>$<parameter>", a step's labels parameter
        grouping_at = function(name) {
            if (!grepl("$", name, fixed = TRUE)) return(list(node = name))
            id <- sub("\\$.*$", "", name)
            pid <- sub("^[^$]*\\$", "", name)
            inst <- private$get(id)
            par <- Find(function(q) identical(q$id, pid), private$lib[[inst$step]]$params)
            if (is.null(par) || !identical(par$type, "labels"))
                stop("[LensWorkflow] ", id, "$", pid, " is not a grouping", call. = FALSE)
            list(id = id, par = par)
        },
        grouping = function(name) {
            at <- private$grouping_at(name)
            if (!is.null(at$node)) return(private$groups_node(name)$value)
            .param_r(at$par, private$get(at$id)$values[[at$par$id]])
        },
        put_grouping = function(name, v) {
            at <- private$grouping_at(name)
            if (!is.null(at$node)) private$value_nodes[[name]]$value <- private$node_value(name, "groups", v)
            else {
                h <- private$home(at$id)
                private[[h]][[at$id]]$values[[at$par$id]] <- .param_key(at$par, v)
                # Its own grouping edited: it takes it over a wire, as set() does
                w <- private$wire_at(at$id, at$par$id)
                if (!is.na(w)) private$wire_list[[w]]$override <- TRUE
            }
            private$notify()
            invisible(self)
        },
        # The input groups of grouping `name`, each with its first genes
        grouping_inputs = function(name) {
            at <- private$grouping_at(name)
            if (!is.null(at$node)) return(private$node_groups(private$groups_node(name)))
            private$plan()[[at$id]]$groups_in[[at$par$id]]$groups %||% list()
        },
        set_groups = function(name, outs) {
            v <- private$grouping(name)
            v$outputs <- outs
            private$put_grouping(name, v)
        },
        output_index = function(name, v, output) {
            i <- match(output, vapply(v$outputs, `[[`, "", "name"))
            if (is.na(i)) stop("[LensWorkflow] groups '", name, "' has no output '", output, "'",
                call. = FALSE)
            i
        },
        # The groups of column `col` as a step reads it (`reads`): its values
        # in the last result of the step that made it, or the object's. No
        # genes: a step reads only what it is wired to, so a group's genes
        # come through a groups node taking a result (Markers).
        column_groups = function(col, reads) {
            if (is.null(col) || !nzchar(col)) return(list())
            it <- Find(function(r) identical(r$kind, "cell_group") && identical(r$name, col), reads)
            lv <- if (!is.null(it$by)) {
                x <- private$results[[it$by]]$res$meta[[col]]
                if (is.factor(x)) levels(droplevels(x))
                else if (!is.null(x)) as.character(sort(unique(x[!is.na(x)])))
            } else private$info$levels[[col]]
            lapply(lv[.group_order(lv)], function(k) list(group = k, feats = character()))
        },
        # A groups node's input groups, from the last result of the step it takes
        # them from: list(group, feats (the first .label_feats genes of the
        # group, in the table's order)), in group order
        node_groups = function(nd) {
            from <- nd$from
            r <- if (!is.null(from)) private$results[[from$step]]
            t <- r$res[[from$result]]
            if (!is.data.frame(t)) return(list())
            inst <- tryCatch(private$get(from$step), error = function(e) NULL)
            if (is.null(inst)) return(list())
            o <- Find(function(o) identical(o$id, from$result),
                .step_results(private$lib[[inst$step]], inst$values))
            gcol <- o$roles$group[1L]
            fcol <- o$roles$feat[1L]
            if (is.null(gcol) || !gcol %in% names(t)) return(list())
            g <- as.character(t[[gcol]])
            lv <- unique(g[!is.na(g)])
            lv <- lv[.group_order(lv)]
            lapply(lv, function(k) list(group = k, feats = if (!is.null(fcol) && fcol %in% names(t))
                utils::head(as.character(t[[fcol]][!is.na(g) & g == k]), .label_feats) else character()))
        },
        # What a node gives the parameters wired from it: a groups node's
        # output name per input group (groups_out())
        node_out = function(nd) {
            if (!identical(nd$type, "groups")) return(nd$value)
            private$groups_out(nd$value %||% .groups_value(list()),
                vapply(private$node_groups(nd), `[[`, "", "group"))
        },
        # Grouping `v` over input groups `gs` (none known: those it names) as
        # an output name per input group, those in none as `unassigned` says
        # ("na": left out); inputs in several outputs are its "dups"
        groups_out = function(v, gs) {
            pairs <- unlist(lapply(v$outputs, function(o) {
                m <- if (length(gs)) intersect(o$members, gs) else o$members
                stats::setNames(rep(o$name, length(m)), m)
            }))
            out <- pairs[!duplicated(names(pairs))] %||% stats::setNames(character(), character())
            rest <- setdiff(gs, names(out))
            if (length(rest) && v$unassigned != "na")
                out[rest] <- if (v$unassigned == "keep") rest else "other"
            out <- out[.group_order(names(out))]
            dups <- unique(names(pairs)[duplicated(names(pairs))])
            if (length(dups)) attr(out, "dups") <- dups
            out
        },
        # A node's value as text
        node_text = function(nd) {
            if (identical(nd$type, "groups")) return(.groups_text(nd$value %||% .groups_value(list()),
                attr(private$node_out(nd), "dups")))
            if (is.null(nd$value)) "" else .value_text(nd$value)
        },

        # Result `r`'s tables (`tabs`: their names, default the data frames it
        # holds) by file: workflow/<hash of its key>-<table>.parquet
        table_files = function(r, tabs = names(Filter(is.data.frame, r$res))) {
            h <- private$hashes[[r$key]]
            if (is.null(h)) h <- private$hashes[[r$key]] <- .key_hash(r$key)
            tabs <- Filter(function(t) grepl("^[A-Za-z][A-Za-z0-9_]*$", t), tabs %||% character())
            stats::setNames(as.list(sprintf("workflow/%s-%s.parquet", h, tabs)), tabs)
        },
        # A saved value of parameter `par` as its key, checked as set() checks it
        checked_value = function(par, v, disk) {
            one <- function(x) is.character(x) && length(x) == 1L && !is.na(x)
            if (identical(par$type, "operations")) {
                ops <- list()
                for (st in v) {
                    if (!is.list(st) || !one(st$id) || !one(st$op) || !st$op %in% par$accepts ||
                            is.null(private$ops[[st$op]]) || st$id %in% vapply(ops, `[[`, "", "id"))
                        stop("not an operation")
                    def <- private$ops[[st$op]]
                    vals <- .step_defaults(def, disk, NULL)
                    for (q in def$params) {
                        x <- if (is.list(st$values)) st$values[[q$id]]
                        if (!is.null(x)) vals[q$id] <- list(private$checked_value(q, x, disk))
                    }
                    ops[[length(ops) + 1L]] <- list(id = st$id, op = st$op, values = vals)
                }
                return(ops)
            }
            if (!one(v)) stop("not a key")
            if (par$type %in% c("item", "selection")) return(v)
            .param_key(par, v, disk)
        },

        new_view = function(step, result, view, columns = list()) {
            private$view_seq <- private$view_seq + 1L
            id <- paste0("view_", private$view_seq)
            private$view_list[[id]] <- list(id = id, step = step, result = result, view = view,
                columns = as.list(columns))
            id
        },
        # Result `result` of step `id` (default: its first), checked
        view_result = function(id, result) {
            step <- private$lib[[private$get(id)$step]]
            ids <- vapply(.step_results(step, private$get(id)$values), `[[`, "", "id")
            if (!length(ids)) stop("[LensWorkflow] step '", id, "' gives no results", call. = FALSE)
            result <- result %||% ids[[1L]]
            if (!result %in% ids) stop("[LensWorkflow] step '", id, "' gives no result '", result,
                "'; results: ", paste(ids, collapse = ", "), call. = FALSE)
            result
        },

        init = function() {
            if (!is.null(private$info)) return(invisible())
            private$info <- private$runner$call(.cw_init, private$init_args(),
                label = "steps: set up")
            invisible()
        },

        # Step `id`'s cell metadata from its result `res`, with its kind's names
        step_meta = function(id, res) {
            m <- res$meta
            if (!is.data.frame(m) || !"cell_ID" %in% names(m)) return(NULL)
            m$cell_ID <- as.character(m$cell_ID)
            kind <- private$lib[[private$get(id)$step]]$kind
            if (.kind_effects(kind)$prefix) {
                k <- names(m) != "cell_ID"
                names(m)[k] <- paste0(id, "_", names(m)[k])
            }
            m
        },
        step_columns = function(id, res) {
            m <- if (!is.null(res)) private$step_meta(id, res)
            setdiff(names(m), "cell_ID")
        },

        # The operations parameter of step `id`
        ops_par = function(id) {
            par <- Find(function(q) identical(q$type, "operations"),
                private$lib[[private$get(id)$step]]$params)
            if (is.null(par)) stop("[LensWorkflow] step '", id, "' has no operations", call. = FALSE)
            par
        },
        op_index = function(id, op) {
            ops <- private$get(id)$values[[private$ops_par(id)$id]]
            i <- match(op, vapply(ops, `[[`, "", "id"))
            if (is.na(i)) stop("[LensWorkflow] step '", id, "' has no operation '", op, "'",
                call. = FALSE)
            i
        },

        init_args = function() {
            checks <- c(unlist(lapply(private$lib, function(cd) .method_checks(cd$methods)),
                recursive = FALSE), unlist(lapply(private$ops, function(sb)
                .method_checks(sb$methods)), recursive = FALSE))
            list(root = private$root, spat_unit = private$spat_unit,
                feat_type = private$feat_type, helpers = .cw_helpers(), cap_mb = private$cap_mb,
                checks = unname(checks[!duplicated(vapply(checks, function(ck)
                    .check_key(ck$generic, ck$on, ck$cls), ""))]))
        },

        # The method ids `m` offers on the object shown, and their labels
        offered = function(m) .methods_offered(m, private$info$dispatch),
        offered_labels = function(m) unname(lapply(private$offered(m), function(i)
            m$list[[i]]$label %||% i)),

        # Default values of `x` (a step or operation), its method the first offered
        defaults = function(x) {
            vals <- .step_defaults(x, private$info$disk, private$info)
            if (!is.null(x$methods)) {
                off <- private$offered(x$methods)
                if (length(off) && !vals$method %in% off) vals$method <- off[[1L]]
            }
            vals
        },

        # Why the method of values `vals` is not offered, or NULL
        method_problem = function(m, vals) {
            if (is.null(m) || vals$method %in% private$offered(m)) return(NULL)
            sprintf("method '%s' has no implementation for this object's expression%s",
                vals$method, if (isTRUE(private$info$disk)) " on disk" else "")
        },

        index = function(id) {
            i <- match(id, names(private$spine))
            if (is.na(i) && id %in% names(private$loose))
                stop("[LensWorkflow] step '", id, "' is detached; attach it to the spine first",
                    call. = FALSE)
            if (is.na(i)) stop("[LensWorkflow] no step '", id, "' in the workflow; steps: ",
                paste(names(private$spine), collapse = ", "), call. = FALSE)
            i
        },

        # Which list holds step `id`: "spine" or "loose" (detached)
        home = function(id) {
            if (!is.character(id) || length(id) != 1L) stop("[LensWorkflow] a step id is one string",
                call. = FALSE)
            if (id %in% names(private$spine)) return("spine")
            if (id %in% names(private$loose)) return("loose")
            stop("[LensWorkflow] no step '", id, "' in the workflow; steps: ",
                paste(c(names(private$spine), names(private$loose)), collapse = ", "), call. = FALSE)
        },
        get = function(id) private[[private$home(id)]][[id]],
        # Steps `ids` in workflow order: the spine's, then the detached ones
        in_order = function(ids) {
            ids <- unique(as.character(unlist(ids)))
            for (id in ids) private$home(id)
            intersect(c(names(private$spine), names(private$loose)), ids)
        },
        new_id = function(step) {
            taken <- c(names(private$spine), names(private$loose))
            id <- step
            n <- 1L
            while (id %in% taken) id <- paste0(step, "_", n <- n + 1L)
            id
        },
        clip_size = function() length(private$clip$steps) + length(private$clip$nodes),
        groups = function() unique(vapply(unname(private$loose), `[[`, "", "group")),
        new_group = function() {
            n <- 1L
            while ((g <- paste0("group_", n)) %in% private$groups()) n <- n + 1L
            g
        },
        check_group = function(group, new) {
            if (!is.character(group) || length(group) != 1L || !nzchar(group))
                stop("[LensWorkflow] a group is named by one string", call. = FALSE)
            if (new && group %in% private$groups())
                stop("[LensWorkflow] there is a group '", group, "' already", call. = FALSE)
        },

        # Per step, in order: its parameters' R values, filled code, key,
        # object key, the object key it reads (`parent`), the items above it,
        # and why it cannot run (`blocked`)
        plan = function() {
            private$init()
            sels <- private$selections()
            root <- private$root
            avail <- lapply(private$info$items, function(it) c(it, list(src = root)))
            # Other workflows' outputs, oldest first: the last is the newest
            ext <- private$sources()
            if (length(ext)) {
                at <- vapply(ext, function(it) it$ext$at %||% NA_real_, 0)
                avail <- c(avail, ext[order(!is.na(at), at)])
            }
            parent <- root
            cells <- root
            blocked_above <- NULL
            blocked_kinds <- character()   # what blocked steps above make: not a need of their own
            makes <- function(step) unlist(.step_makes(step, private$info$disk))
            out <- list()
            for (inst in private$spine) {
                step <- private$lib[[inst$step]]
                declared <- is.function(step$reads) && !length(private$undeclared[[inst$id]])
                e <- list(step = inst$step, object = step$object, declared = declared,
                    parent = parent, avail = avail)
                above <- if (!is.null(blocked_above)) paste0("'", blocked_above, "' above cannot run")
                why <- NULL
                # What it reads that nothing above it makes and the object does not have
                needs <- list()
                p <- list()
                reads <- list()
                bound <- list()
                shown_as <- list()   # by parameter: what the code shown has in its place
                selected <- list()   # by symbol: the saved selection the worker is given
                for (par in step$params) {
                    key <- inst$values[[par$id]]
                    # An item or selection another parameter hides is neither read nor needed
                    if (par$type %in% c("item", "selection") && !.param_shown(par, inst$values)) {
                        p[par$id] <- list(NULL)
                        if (identical(par$type, "selection")) p[[paste0(par$id, "_name")]] <- ""
                        next
                    }
                    if (identical(par$type, "selection")) {
                        named <- nzchar(key %||% "")
                        s <- if (named) sels[[key]]
                        p[[paste0(par$id, "_name")]] <- if (named) key else ""
                        if (!named) {
                            if (!isTRUE(par$optional))
                                why <- c(why, sprintf("pick a saved selection for %s", par$label))
                            p[par$id] <- list(NULL)
                        } else if (is.null(s)) why <- c(why, sprintf("no saved selection '%s'", key))
                        else {
                            sym <- paste0(".sel_", substr(.key_hash(key), 1L, 10L))
                            reads[[length(reads) + 1L]] <- .item("selection", key, src = s$key)
                            selected[[sym]] <- key
                            p[par$id] <- list(as.name(sym))
                            shown_as[[par$id]] <- bquote(viewer$selections(.(key)))
                        }
                    } else if (identical(par$type, "item")) {
                        it <- .pick_item(avail, par, key, private$default_for(par$kind))
                        if (!is.null(it) && is.null(it$by))
                            e$picked[[par$id]] <- list(kind = par$kind, key = .wf_item_key(it))
                        if (!is.null(it$ext)) e$ext[[length(e$ext) + 1L]] <- c(it[c("kind",
                            "name", "type")][!vapply(it[c("kind", "name", "type")], is.null, NA)],
                            it$ext[c("wf", "label", "step", "okey")])
                        if (is.null(it) && par$kind %in% blocked_kinds) next
                        if (is.null(it)) {
                            named <- nzchar(key %||% "")
                            needs[[length(needs) + 1L]] <- list(kind = par$kind,
                                name = if (named) key)
                            why <- c(why, if (named)
                                sprintf("no %s '%s' above it", .kind_label(par$kind), key)
                                else sprintf("needs a %s above it", .kind_label(par$kind)))
                        } else reads[[length(reads) + 1L]] <- it
                        p[par$id] <- list(it[setdiff(names(it), c("src", "by"))])
                    } else if (identical(par$type, "labels")) {
                        # An output name per group of its column: from its own
                        # grouping, or a groups node's wired in
                        w <- private$wire_at(inst$id, par$id)
                        wired <- !is.na(w) && !private$wire_list[[w]]$override
                        col <- p[[par$of]]$name
                        gin <- private$column_groups(col, reads)
                        nd <- NULL
                        if (wired) {
                            node <- private$wire_list[[w]]$node
                            nd <- private$value_nodes[[node]]
                            if (!identical(nd$type, "groups")) {
                                why <- c(why, sprintf("value '%s' is a %s, not groups", node,
                                    nd$type %||% "node with no type"))
                                next
                            }
                            val <- private$node_out(nd)
                            what <- sprintf("groups '%s'", node)
                        } else {
                            val <- private$groups_out(.param_r(par, key), vapply(gin, `[[`, "", "group"))
                            what <- step$label
                        }
                        dups <- attr(val, "dups")
                        e$groups_in[[par$id]] <- list(groups = gin, dups = as.list(dups))
                        # What keeps the step from running is its grouping
                        if (length(dups) || !length(val))
                            e$groups_in[[par$id]]$problem <- TRUE
                        if (length(dups)) {
                            why <- c(why, sprintf(paste("%s puts %s in more than one output; %s",
                                "takes one output per group: turn overlap off or move %s"), what,
                                paste(dups, collapse = ", "), step$label,
                                if (length(dups) == 1L) "it" else "them"))
                            next
                        }
                        if (!length(val)) {
                            why <- c(why, if (!length(gin) && !wired)
                                sprintf("the groups of %s show once the step making it has run",
                                    col %||% par$of)
                                else sprintf("%s puts no group in an output", what))
                            next
                        }
                        attr(val, "dups") <- NULL
                        if (wired) {
                            reads[[length(reads) + 1L]] <- c(.variable(node, nd$type, val),
                                list(src = paste("value", .value_text(val))))
                            bound[[par$id]] <- list(var = node)
                        }
                        p[par$id] <- list(val)
                    } else if (identical(par$type, "operations")) {
                        for (st in key %||% list()) why <- c(why, private$method_problem(
                            private$ops[[st$op]]$methods, st$values))
                        p[par$id] <- list(.operations_call(key %||% list(), private$ops))
                    } else if (!is.na(w <- private$wire_at(inst$id, par$id)) &&
                               !private$wire_list[[w]]$override) {
                        node <- private$wire_list[[w]]$node
                        nd <- private$value_nodes[[node]]
                        val <- private$node_out(nd)
                        bad <- if (is.null(val)) sprintf("value '%s' has no value", node)
                            else if (!nd$type %in% .bindable(par$type))
                                sprintf("value '%s' is a %s, not a %s", node, nd$type, par$type)
                            else tryCatch({ .param_key(par, val, private$info$disk); NULL },
                                error = function(err) sprintf("value '%s' does not fit %s: %s",
                                    node, par$label, conditionMessage(err)))
                        if (!is.null(bad)) { why <- c(why, bad); next }
                        reads[[length(reads) + 1L]] <- c(.variable(node, nd$type, val),
                            list(src = paste("value", .value_text(val))))
                        bound[[par$id]] <- list(var = node)
                        p[par$id] <- list(.param_r(par, .param_key(par, val, private$info$disk)))
                    } else p[par$id] <- list(.param_r(par, key))
                }
                why <- c(why, private$method_problem(step$methods, inst$values))
                # The values as the parameters give them, before what is made of them:
                # the code shown is made from these, with nodes and selections named
                p_raw <- p
                finish <- function(p) {
                    if (!is.null(step$methods)) p <- .method_fill(step$methods, step$params, p,
                        inst$values)
                    if (is.null(why) && is.function(step$prepare)) p <- step$prepare(p)
                    p
                }
                p <- finish(p)
                if (is.null(why) && is.function(step$check)) why <- step$check(p)
                if (is.null(why) && is.function(step$reads)) for (r in step$reads(p)) {
                    it <- .find_item(avail, r$kind, r$name)
                    if (is.null(it) && r$kind %in% blocked_kinds) next
                    if (is.null(it)) {
                        needs[[length(needs) + 1L]] <- list(kind = r$kind, name = r$name)
                        why <- c(why, sprintf("needs %s '%s' above it", .kind_label(r$kind), r$name))
                    } else reads[[length(reads) + 1L]] <- it
                }
                why <- c(above, why)
                e$results <- .step_results(step, p)
                e$needs <- needs
                e$inputs <- Filter(function(it) is.null(it$by) && !identical(it$kind, "variable"),
                    reads)
                # The steps that wrote what it reads (the object shown: none)
                e$from <- unique(unlist(lapply(reads, `[[`, "by")))
                e$bound <- bound
                if (is.null(why)) {
                    e$p <- p
                    e$code <- .fill_chunk(step$chunk, p)
                    # The code shown names the nodes wired into it
                    e$show <- e$code
                    e$selections <- selected
                    if (length(bound) || length(shown_as)) {
                        named <- function(ps) {
                            for (pid in names(bound)) ps[[pid]] <- as.name(bound[[pid]]$var)
                            for (pid in names(shown_as)) ps[pid] <- list(shown_as[[pid]])
                            ps
                        }
                        # A prepare() that computes with a value cannot take a name in
                        # its place: the names go into what it made instead
                        ps <- tryCatch(finish(named(p_raw)), error = function(err) {
                            ps <- named(p)
                            if (!is.null(step$methods))
                                ps <- .method_fill(step$methods, step$params, ps, inst$values)
                            ps
                        })
                        e$show <- .fill_chunk(step$chunk, ps)
                    }
                    # Parameters that do not apply (another method's) stay out of the key
                    shown <- Filter(function(q) .param_shown(q, inst$values) &&
                        is.null(bound[[q$id]]), step$params)
                    own <- c(inst$step, deparse(e$code), jsonlite::toJSON(
                        inst$values[intersect(names(inst$values),
                            vapply(shown, `[[`, "", "id"))], auto_unbox = TRUE))
                    key_on <- function(on)
                        paste0(inst$step, ":", .key_hash(paste(c(own, on), collapse = "\n")))
                    okey_of <- function(k)
                        paste0("object:", .key_hash(paste(k, parent, sep = "\n")))
                    # `alt`: the keys if it turns out to write what it does not list
                    e$alt <- list(key = key_on(paste("object", parent)))
                    e$key <- if (declared) key_on(c(paste("cells", cells),
                        vapply(reads, function(it) paste(it$kind, it$name, it$src), "")))
                        else e$alt$key
                    if (step$object) {
                        e$okey <- okey_of(e$key)
                        e$alt$okey <- okey_of(e$alt$key)
                        e$writes <- step$writes(p)
                        parent <- e$okey
                        avail <- c(avail, lapply(e$writes, function(it)
                            c(it, list(src = e$key, by = inst$id))))
                        # A step that does not declare its reads may drop cells too
                        if (step$changes_cells || !is.function(step$reads)) cells <- e$key
                    }
                } else {
                    e$blocked <- why
                    if (step$object) {
                        blocked_above <- blocked_above %||% inst$id
                        blocked_kinds <- union(blocked_kinds, makes(step))
                    }
                }
                out[[inst$id]] <- e
            }
            private$avail_end <- avail
            # A need a step below makes is the step's place, not an input
            ids <- names(out)
            for (i in seq_along(out)) for (j in seq_along(out[[i]]$needs)) {
                n <- out[[i]]$needs[[j]]
                for (k in seq_along(out)[-seq_len(i)]) if (if (!is.null(out[[k]]$writes))
                    any(vapply(out[[k]]$writes, function(w) identical(w$kind, n$kind) &&
                        (is.null(n$name) || identical(w$name, n$name)), NA))
                    else n$kind %in% makes(private$lib[[out[[k]]$step]])) {
                    out[[i]]$needs[[j]]$below <- ids[[k]]
                    break
                }
            }
            out
        },

        # What the workflow reads from the object, and what its steps need that
        # nothing above them makes and the object does not have (`filled`
        # FALSE): the workflow's inputs, in the order steps first read them
        # A filled input also has `from` (the workflow it comes from, "" the
        # object), `key` (the value that takes it), `uses` (the step and
        # parameter that took it) and `choices` (the items of its kind not made
        # in this workflow: value and label)
        inputs_of = function(pl) {
            out <- list()
            add <- function(kind, name, filled, id, it = NULL) {
                k <- paste(kind, if (!is.null(it)) .wf_item_key(it) else name %||% "", filled)
                if (is.null(out[[k]])) out[[k]] <<- list(kind = kind, name = name %||% "",
                    filled = filled, used_by = character(), from = it$ext$label %||% "",
                    key = if (!is.null(it)) .wf_item_key(it) else "", uses = list())
                out[[k]]$used_by <<- union(out[[k]]$used_by, id)
            }
            for (id in names(pl)) {
                for (it in pl[[id]]$inputs) add(it$kind, it$name, TRUE, id, it)
                for (n in pl[[id]]$needs) if (is.null(n$below)) add(n$kind, n$name, FALSE, id)
                for (par in names(pl[[id]]$picked)) {
                    pk <- pl[[id]]$picked[[par]]
                    k <- paste(pk$kind, pk$key, TRUE)
                    if (!is.null(out[[k]])) out[[k]]$uses[[length(out[[k]]$uses) + 1L]] <-
                        list(step = id, param = par)
                }
            }
            first <- if (length(pl)) pl[[1L]]$avail else private$avail_end
            for (k in names(out)) if (isTRUE(out[[k]]$filled)) {
                of <- Filter(function(it) identical(it$kind, out[[k]]$kind) && is.null(it$by), first)
                of <- of[!duplicated(vapply(of, .wf_item_key, ""), fromLast = TRUE)]
                out[[k]]$choices <- lapply(of, function(it) list(value = .wf_item_key(it),
                    label = .wf_item_label(it)))
            }
            unname(out)
        },

        node = function(name) {
            nd <- if (is.character(name) && length(name) == 1L) private$value_nodes[[name]]
            if (is.null(nd)) stop("[LensWorkflow] no value node '", name, "'", call. = FALSE)
            nd
        },
        check_node_name = function(name) {
            if (!is.character(name) || length(name) != 1L || !nzchar(name) ||
                !identical(make.names(name), name))
                stop("[LensWorkflow] '", name, "' is not a name for a value", call. = FALSE)
            if (identical(name, "g")) stop("[LensWorkflow] g is the giotto object; pick another name",
                call. = FALSE)
            if (name %in% names(private$value_nodes))
                stop("[LensWorkflow] there is a value '", name, "' already", call. = FALSE)
        },
        node_value = function(name, type, value) tryCatch(.node_value(type, value),
            error = function(e) stop("[LensWorkflow] value '", name, "': ", conditionMessage(e),
                call. = FALSE)),
        # Parameter `param` of step `id`, which must take a wire
        port = function(id, param) {
            step <- private$lib[[private$get(id)$step]]
            par <- Find(function(q) identical(q$id, param), step$params)
            if (is.null(par)) stop("[LensWorkflow] step '", id, "' has no parameter '", param, "'",
                call. = FALSE)
            if (!length(.bindable(par$type)))
                stop("[LensWorkflow] ", id, "$", param, " cannot take a wire", call. = FALSE)
            par
        },
        # The index of the wire into `param` of step `id`, or NA
        wire_at = function(id, param) {
            for (i in seq_along(private$wire_list)) {
                w <- private$wire_list[[i]]
                if (identical(w$step, id) && identical(w$param, param)) return(i)
            }
            NA_integer_
        },

        status_of = function(id, pl) {
            e <- pl[[id]]
            if (!is.null(e$blocked))
                return(list(status = "blocked", message = paste(e$blocked, collapse = "; ")))
            err <- private$errors[[id]]
            if (!is.null(err) && identical(err$key, e$key))
                return(list(status = "error", message = err$message))
            r <- private$results[[id]]
            if (identical(r$key, e$key)) return(list(status = "done", message = r$res$summary %||% ""))
            list(status = "stale")
        },

        # The first step down to `through` the worker does not hold, or NULL
        # when there is none or the steps left cannot run
        next_entry = function(through) {
            pl <- private$plan()
            upto <- if (is.null(through) || !through %in% names(pl)) length(pl)
                else match(through, names(pl))
            for (id in names(pl)[seq_len(upto)]) {
                e <- pl[[id]]
                if (!is.null(e$blocked)) {
                    if (e$object) return(NULL)
                    next
                }
                err <- private$errors[[id]]
                if (!is.null(err) && identical(err$key, e$key)) {
                    if (e$object) return(NULL)
                    next
                }
                done <- identical(private$results[[id]]$key, e$key)
                if (done && (!e$object || identical(private$held[[id]], e$okey))) next
                e$id <- id
                # Its steps' objects, and those of other workflows' outputs it reads
                e$keep <- unname(unlist(c(lapply(pl, function(x) c(x$key, x$okey)),
                    lapply(e$ext %||% list(), `[[`, "okey"))))
                return(e)
            }
            NULL
        },

        job_args = function(e) {
            step <- private$lib[[e$step]]
            report <- step$report
            if (is.function(report)) environment(report) <- globalenv()
            private$recent <- utils::tail(unique(c(private$recent, e$keep)), 80L)
            list(code = list(e$code), object = e$object, report = report, key = e$key,
                okey = e$okey, parent = e$parent, p = e$p, writes = e$writes,
                rebase = e$declared && !step$changes_cells, alt = e$alt,
                keep = unique(c(e$keep, private$recent)),
                inputs = lapply(e$selections, function(name) private$selections()[[name]]$cells()),
                ext = e$ext %||% list())
        },

        # Takes a job's end (list(result =) or list(error =)) for entry `e`
        apply = function(e, out) {
            id <- e$id
            if (!is.null(out$error)) {
                msg <- conditionMessage(out$error)
                if (grepl("lens_missing_input", msg, fixed = TRUE)) {
                    # The worker no longer holds the input: the step that made it again
                    pl <- private$plan()
                    up <- Find(function(k) identical(pl[[k]]$okey, e$parent), names(pl))
                    if (is.null(up)) private$info <- NULL
                    else private$held[[up]] <- NULL
                } else if (grepl("lens_missing_source: ", msg, fixed = TRUE)) {
                    # Another workflow's output it reads is no longer held: that
                    # workflow makes it again before this step runs again
                    x <- strsplit(sub(".*lens_missing_source: ", "", msg), " ", fixed = TRUE)[[1L]]
                    private$forget_source(x[[1L]], x[[2L]])
                } else if (!is.null(private$spine[[id]]))
                    private$errors[[id]] <- list(key = e$key, message = msg)
                return(invisible())
            }
            r <- out$result
            private$runs[[length(private$runs) + 1L]] <- list(id = id, how = r$how)
            if (is.null(private$spine[[id]])) return(invisible())
            if (length(r$undeclared)) {
                private$undeclared[[id]] <- r$undeclared
                e[c("key", "okey")] <- e$alt[c("key", "okey")]
            }
            bad <- .results_problem(e$results, r$result)
            if (!is.null(bad)) {
                private$errors[[id]] <- list(key = e$key, message = bad)
                return(invisible())
            }
            private$errors[[id]] <- NULL
            private$results[[id]] <- list(key = e$key, res = r$result, secs = r$secs,
                at = as.numeric(Sys.time()))
            if (e$object) private$held[[id]] <- e$okey
            kind <- private$lib[[private$spine[[id]]$step]]$kind
            if (identical(r$how, "ran") && .kind_effects(kind)$color)
                private$color_events <- c(private$color_events,
                    private$step_columns(id, r$result))
            invisible()
        },

        # Starts the next job of an async run, unless one is running; first
        # the worker's setup when it is not set up
        pump = function() {
            if (!is.null(private$running) || is.null(private$want)) return(invisible())
            if (is.null(private$info)) {
                private$running <- list(id = ".init")
                private$running$job <- private$runner$start(.cw_init, private$init_args(),
                    "steps: set up",
                    function(out) {
                        private$running <- NULL
                        if (!is.null(out$result)) private$info <- out$result
                        else {
                            private$want <- NULL
                            if (!is.null(out$error)) warning("[LensWorkflow] could not set up: ",
                                conditionMessage(out$error), call. = FALSE)
                        }
                        private$notify()
                        private$pump()
                    })
                return(invisible())
            }
            if (isTRUE(private$want$idle)) {
                private$want <- NULL
                return(invisible())
            }
            e <- private$next_entry(private$want$through)
            if (is.null(e) || private$want$tries > 3L * (length(private$spine) + 1L)) {
                private$want <- NULL
                private$notify()
                return(invisible())
            }
            private$want$tries <- private$want$tries + 1L
            # What it reads from other workflows, made there first (once per run)
            pend <- private$ext_pending(e)
            if (length(pend)) {
                tried <- vapply(pend, function(x) paste(x$wf, x$step) %in% private$want$sourced, NA)
                if (all(tried)) {
                    private$errors[[e$id]] <- list(key = e$key, message = private$ext_text(pend))
                    private$notify()
                    return(private$pump())
                }
                x <- pend[!tried][[1L]]
                private$want$sourced <- c(private$want$sourced, paste(x$wf, x$step))
                private$running <- list(id = ".source", t0 = Sys.time())
                private$notify()
                private$run_source(x$wf, x$step, function() {
                    private$running <- NULL
                    private$notify()
                    private$pump()
                })
                return(invisible())
            }
            label <- paste("step:", private$lib[[e$step]]$label)
            private$running <- list(id = e$id, key = e$key, t0 = Sys.time())
            private$notify()
            private$running$job <- private$runner$start(.cw_card, private$job_args(e), label,
                function(out) {
                    private$running <- NULL
                    if (!isTRUE(out$cancelled)) private$apply(e, out)
                    private$notify()
                    private$pump()
                })
            invisible()
        },

        # The other workflows' steps entry `e` reads from that are not done
        ext_pending = function(e) Filter(function(x) !isTRUE(private$source_ready(x$wf, x$step)),
            e$ext %||% list()),
        ext_text = function(xs) paste0("its input ", paste(vapply(xs, function(x)
            paste0(x$label, " \u203a ", x$name), ""), collapse = ", "), " could not be made"),

        # Name parameter `name` of step `id` set to <name>_2, ... when what it
        # writes under that name is an item of the same kind the object, another
        # workflow or another step of this one has
        unique_name = function(id) {
            if (!identical(private$home(id), "spine")) return(invisible())
            inst <- private$spine[[id]]
            step <- private$lib[[inst$step]]
            if (!any(vapply(step$params, function(q) identical(q$id, "name"), NA))) return(invisible())
            pl <- private$plan()
            e <- pl[[id]]
            nm <- e[["p"]]$name %||% inst$values$name
            if (is.null(e$writes) || !is.character(nm) || length(nm) != 1L || !nzchar(nm))
                return(invisible())
            kinds <- unique(vapply(Filter(function(w) identical(w$name, nm), e$writes), `[[`, "", "kind"))
            if (!length(kinds)) return(invisible())
            others <- unlist(lapply(names(pl)[names(pl) != id], function(k) pl[[k]]$writes),
                recursive = FALSE)
            taken <- unique(vapply(Filter(function(it) it$kind %in% kinds,
                c(e$avail, others)), `[[`, "", "name"))
            if (!nm %in% taken) return(invisible())
            k <- 2L
            while (paste0(nm, "_", k) %in% taken) k <- k + 1L
            private$spine[[id]]$values$name <- paste0(nm, "_", k)
            invisible()
        },

        notify = function() if (is.function(private$on_change)) private$on_change(self)
    )
)
