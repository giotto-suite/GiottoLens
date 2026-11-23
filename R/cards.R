# ── Analysis cards (experimental) ────────────────────────────────────────────
#
# A card is one chunk of R code over the giotto object `g`, with parameters.
# A chain is an ordered list of cards: each card reads the object the object
# cards above it made, rooted at the snapshot shown. Unlike the steps of
# LensAnalysis (adr/0021), a card names what it reads by item, chosen from
# what the object has at its place in the chain, never by the parameters of
# another card; so a card can go anywhere what it reads is made above it.
#
# `.card()` builds one:
#   id, label     : id (letters, digits, "_") and name
#   group         : "filter", "process", "reduce", "cluster", "spatial" or
#                   "analyze", where the card is listed
#   fun           : the Giotto function it calls, for help texts
#   brief         : one sentence
#   params        : as the steps' (analysis-steps.R), plus item parameters
#                   (`.item_param()`), whose R value is the item chosen:
#                   list(kind, name, ...) (`type` for an nn_network)
#   chunk         : the code, quoted. `.(x)` is filled with the R value of
#                   parameter `x` (bquote()); any expression of parameters may
#                   be used inside `.()`. The code filled in is what runs and
#                   what `$code()` shows. A chunk that assigns `g` is an object
#                   card: the `g` it leaves is the input of the cards below.
#                   Other cards are result cards: what they assign besides `g`
#                   is their result, and the cards below read the same object
#                   they did.
#   writes        : function(p) of the items an object card adds to the object
#                   (list of `.item()`); the menus of item parameters below it
#                   list them before anything runs. Cell and feature metadata
#                   columns are found when the card runs; others must be listed.
#   reads         : function(p) of the items the card reads besides its item
#                   parameters (list of `.item()`, often empty), which declares
#                   that these and the item parameters are all it reads. NULL
#                   (undeclared): it may read anything of the object.
#   prepare       : optional function(p) returning `p`, run before the chunk
#                   is filled, for values derived from others (default names)
#   report        : optional function(g, vars, p, before), run in the worker
#                   after the chunk: `g` the object after it (result cards: the
#                   one they read), `vars` what the chunk assigned besides `g`,
#                   `before` the object it read. Returns what is shown:
#                   `summary`, `meta` (cell metadata columns), tables.
#   changes_cells : TRUE when the card can drop cells (a filter)
#
# Keys (adr/0021 for the steps'). A declared card's key is its code, its
# parameter values, the keys of the cards that wrote the items it reads and
# the key of the last card above it that changes cells (the snapshot when
# none). An undeclared card's key is its code, its parameter values and the
# key of the object above it. An object card also has an object key: its key
# and the object key above it, the object after it. A change reruns the cards
# whose key changes; an object card whose key is the same but whose object
# key is not (something above changed that it does not read) is not run
# again: the worker copies what it wrote onto the new object (`.cw_put()`).
# A card found to write an item it did not list is treated as undeclared.
#
# Card definitions are functions named `.cardlib_<id>()`, presets (lists of
# cards with parameter values) `.cardset_<id>()`; both are found by name.
#
# Reports and chunks run in the jobs' daemon (adr/0025) as plain code: they
# call packages with `::` only.

.card <- function(id, label, chunk, group = "process", fun = "", brief = "",
                  params = list(), writes = NULL, reads = NULL, prepare = NULL,
                  report = NULL, changes_cells = FALSE) {
    if (!grepl("^[A-Za-z][A-Za-z0-9_]*$", id))
        stop("[.card] card id '", id, "' is not a name", call. = FALSE)
    if (!is.language(chunk)) stop("[.card] ", id, ": chunk must be quoted code", call. = FALSE)
    ids <- vapply(params, `[[`, "", "id")
    if (anyDuplicated(ids)) stop("[.card] ", id, ": duplicated parameter ids", call. = FALSE)
    used <- unique(unlist(lapply(.chunk_fills(chunk), .fill_vars)))
    bad <- setdiff(used, ids)
    if (length(bad)) stop("[.card] ", id, ": .() uses ", paste(bad, collapse = ", "),
        ", not parameters", call. = FALSE)
    object <- .assigns_g(chunk)
    if (object && is.null(writes)) writes <- function(p) list()
    list(id = id, label = label, group = group, fun = fun, brief = brief, params = params,
        chunk = chunk, object = object, writes = writes, reads = reads, prepare = prepare,
        report = report, changes_cells = isTRUE(changes_cells))
}

# An item of the object: a kind ("expression", a dimension reduction method
# such as "pca" or "umap", "nn_network", "spatial_network", "spatial_locs",
# "cell_group" (a categorical cell metadata column), "feat_meta" (a feature
# metadata column)) and a name
.item <- function(kind, name, ...) c(list(kind = kind, name = name), list(...))

# A parameter naming an item of `kind`; empty takes the first of `prefer`
# the object has, else the last made above the card
.item_param <- function(id, label, kind, prefer = character()) {
    list(id = id, label = label, type = "item", kind = kind, prefer = prefer,
        choices = list(), default = "")
}

.kind_label <- function(kind) switch(kind,
    expression = "expression values", pca = "PCA", umap = "UMAP",
    nn_network = "nearest network", spatial_network = "spatial network",
    spatial_locs = "spatial locations", cell_group = "categorical cell column",
    feat_meta = "feature metadata column", kind)

# The arguments of the .() calls in a chunk
.chunk_fills <- function(x) {
    if (!is.call(x)) return(list())
    if (identical(x[[1L]], as.name(".")) && length(x) == 2L) return(list(x[[2L]]))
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

# The chunk with its .() filled from `p`
.fill_chunk <- function(chunk, p) {
    env <- list2env(p, parent = environment(.fill_chunk))
    do.call(bquote, list(chunk, where = env))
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
    for (it in rev(avail)) if (identical(it$kind, kind) && identical(it$name, name)) return(it)
    NULL
}

# The item an item parameter takes among `avail`, or NULL
.pick_item <- function(avail, par, key) {
    of <- Filter(function(it) identical(it$kind, par$kind), avail)
    if (!length(of)) return(NULL)
    names <- vapply(of, `[[`, "", "name")
    if (nzchar(key %||% "")) {
        i <- match(key, rev(names))
        return(if (is.na(i)) NULL else rev(of)[[i]])
    }
    for (pr in par$prefer) {
        i <- match(pr, rev(names))
        if (!is.na(i)) return(rev(of)[[i]])
    }
    of[[length(of)]]
}

# Every card, by id
.card_library <- function() {
    env <- environment(.card_library)
    fns <- ls(env, pattern = "^\\.cardlib_", all.names = TRUE)
    cards <- lapply(fns, function(f) get(f, envir = env)())
    names(cards) <- vapply(cards, `[[`, "", "id")
    cards
}

# Every preset, by id: list(id, label, brief, cards = list(list(card, params)))
.card_presets <- function() {
    env <- environment(.card_presets)
    fns <- ls(env, pattern = "^\\.cardset_", all.names = TRUE)
    sets <- lapply(fns, function(f) get(f, envir = env)())
    names(sets) <- vapply(sets, `[[`, "", "id")
    sets
}


# ── Worker side (runs in the jobs' daemon, or in-process for a local runner) ──
#
# The chain's state is the daemon's global `.lens_c`, or `state` when given
# (the local runner's): the base object (the snapshot's, with the chain's
# spatial unit and feature type active), objects by object key, and by key
# what each card wrote (`taken`), assigned (`vars`) and reported. These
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

# What an object card wrote in `out` over `before`: the objects of the items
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
.cw_init <- function(g, root, spat_unit, feat_type, helpers, cap_mb = 4096, state = NULL) {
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
    list(items = w$items(w$base, spat_unit, feat_type),
        disk = inherits(raw, "parquetExprStore"))
}

# The object of object key `okey` (the base for the root)
.cw_object <- function(g, okey, state = NULL) {
    w <- if (is.null(state)) get0(".lens_c", envir = globalenv(), inherits = FALSE) else state
    if (is.null(w)) stop("lens_missing_input")
    out <- if (identical(okey, w$root)) w$base else w$cache[[okey]]
    if (is.null(out)) stop("lens_missing_input")
    out
}

# One card, on the object of object key `parent`. `code` is the filled chunk
# in a list (do.call() would evaluate it as an argument). A result card's
# vars and report are kept by `key`. An object card's object is kept by
# `okey`; with `rebase`, what it wrote is kept by `key`, and when that is
# held the card is not run again: it is put on the object of `parent`.
# `how`: "held" (nothing to do), "rebased" or "ran". A card that wrote items
# it did not list (`undeclared`) is kept under `alt`'s key and object key
# instead. The state keeps the `keep` keys and drops the least recently used
# others past its cap.
.cw_card <- function(g, code, object, report, key, okey, parent, p, writes, rebase, alt,
                     keep, state = NULL) {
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
    if (!object && is.null(res)) {
        env <- new.env(parent = globalenv())
        env$g <- before
        eval(code[[1L]], env)
        w$vars[[key]] <- mget(setdiff(ls(env), "g"), envir = env)
        how <- "ran"
    } else if (object && (is.null(w$cache[[okey]]) || is.null(res))) {
        if (rebase && !is.null(w$taken[[key]]) && !is.null(res)) {
            out <- w$put(before, w$taken[[key]], w$su, w$ft)
            how <- "rebased"
        } else {
            env <- new.env(parent = globalenv())
            env$g <- before
            eval(code[[1L]], env)
            out <- env$g
            if (!inherits(out, "giotto"))
                stop("the code left `g` as ", class(out)[[1L]], ", not a giotto object")
            w$vars[[key]] <- mget(setdiff(ls(env), "g"), envir = env)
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
.cw_helpers <- function() lapply(list(items = .cw_items, take = .cw_take, put = .cw_put),
    .job_fun)

# ── Runners: how a chain calls the worker side ──────────────────────────────
#
# A runner is function(fun, args, label) calling `fun(g, <args>)` over the
# object and returning its value, or an error.

# In this session, over `g`, with state of its own
.local_runner <- function(g) {
    state <- new.env()
    function(fun, args, label = NULL)
        do.call(fun, c(list(g), args, list(state = state)), quote = TRUE)
}

# As jobs of a viewer (adr/0025): `host` is the viewer's analysis host
.job_runner <- function(host) function(fun, args, label = "cards") {
    out <- NULL
    host$start_job(label, fun, args, on_end = function(r) out <<- .worker_out(r))
    while (is.null(out)) later::run_now(0.05)
    if (!is.null(out$error)) stop(conditionMessage(out$error), call. = FALSE)
    out$result
}

# ── The chain ───────────────────────────────────────────────────────────────

# An ordered list of cards over the object shown. Experimental: not exported,
# no viewer panel yet; `$run()` waits for the cards it runs. `cards`: cards
# (`.card()`) to offer besides the library's.
.LensChain <- R6::R6Class(".LensChain",
    public = list(
        initialize = function(runner, root, spat_unit = "cell", feat_type = "rna",
                              cards = list(),
                              cap_mb = getOption("GiottoLens.analysis_cache_mb", 4096)) {
            private$runner <- runner
            private$root <- root
            private$spat_unit <- spat_unit
            private$feat_type <- feat_type
            private$cap_mb <- cap_mb
            private$lib <- .card_library()
            for (cd in cards) private$lib[[cd$id]] <- cd
        },

        # The cards that can be added: id, label, group, object, declared, brief
        library = function() data.frame(
            id = names(private$lib),
            label = vapply(private$lib, `[[`, "", "label"),
            group = vapply(private$lib, `[[`, "", "group"),
            object = vapply(private$lib, `[[`, NA, "object"),
            declared = vapply(private$lib, function(cd) is.function(cd$reads), NA),
            brief = vapply(private$lib, `[[`, "", "brief"),
            row.names = NULL),

        presets = function() {
            ps <- .card_presets()
            data.frame(id = names(ps), label = vapply(ps, `[[`, "", "label"),
                cards = vapply(ps, function(s) paste(vapply(s$cards, `[[`, "", "card"),
                    collapse = ", "), ""), row.names = NULL)
        },

        # Add card `card` at position `at` (default: the end) with parameter
        # values `params`; returns its id in the chain
        add = function(card, at = NULL, params = list()) {
            private$init()
            if (!card %in% names(private$lib))
                stop("[LensChain] no card '", card, "'; cards: ",
                    paste(names(private$lib), collapse = ", "), call. = FALSE)
            ids <- names(private$chain)
            id <- card
            n <- 1L
            while (id %in% ids) id <- paste0(card, "_", n <- n + 1L)
            vals <- .default_values(list(x = private$lib[[card]]), private$info$disk)$x
            inst <- list(id = id, card = card, values = vals)
            at <- min(max(as.integer(at %||% (length(ids) + 1L)), 1L), length(ids) + 1L)
            new <- append(private$chain, list(inst), after = at - 1L)
            names(new)[[at]] <- id
            private$chain <- new
            if (length(params)) do.call(self$set, c(list(id), params))
            invisible(id)
        },

        # Add the cards of preset `preset`; returns their ids
        add_preset = function(preset, at = NULL) {
            ps <- .card_presets()[[preset]]
            if (is.null(ps)) stop("[LensChain] no preset '", preset, "'; presets: ",
                paste(names(.card_presets()), collapse = ", "), call. = FALSE)
            at <- at %||% (length(private$chain) + 1L)
            ids <- character()
            for (k in seq_along(ps$cards)) ids <- c(ids, self$add(ps$cards[[k]]$card,
                at = at + k - 1L, params = ps$cards[[k]]$params %||% list()))
            invisible(ids)
        },

        # Move card `id` to position `to`
        move = function(id, to) {
            i <- private$index(id)
            ids <- names(private$chain)
            to <- min(max(as.integer(to), 1L), length(ids))
            ord <- append(seq_along(ids)[-i], i, after = to - 1L)
            private$chain <- private$chain[ord]
            invisible(self)
        },

        remove = function(id) {
            private$index(id)
            private$chain[[id]] <- NULL
            for (k in c("results", "held", "errors", "undeclared")) private[[k]][[id]] <- NULL
            invisible(self)
        },

        # Set parameter values of card `id`, by parameter id
        set = function(id, ...) {
            private$index(id)
            vals <- list(...)
            card <- private$lib[[private$chain[[id]]$card]]
            for (pid in names(vals)) {
                par <- Find(function(q) identical(q$id, pid), card$params)
                if (is.null(par)) stop("[LensChain] card '", id, "' has no parameter '", pid,
                    "'", call. = FALSE)
                v <- vals[[pid]]
                key <- if (identical(par$type, "item")) {
                    if (is.null(v)) "" else if (is.character(v) && length(v) == 1L) v
                        else stop("[LensChain] ", id, "$", pid, " must be one item name",
                            call. = FALSE)
                } else tryCatch(.param_key(par, v, private$info$disk), error = function(e)
                    stop("[LensChain] ", id, "$", pid, ": ", conditionMessage(e), call. = FALSE))
                private$chain[[id]]$values[[pid]] <- key
            }
            invisible(self)
        },

        # The chain: per card its id, card, label, object, declared (its key
        # follows what it reads), status and message
        cards = function() {
            pl <- private$plan()
            st <- lapply(names(pl), private$status_of, pl = pl)
            data.frame(id = names(pl),
                card = vapply(pl, `[[`, "", "card"),
                label = vapply(pl, function(e) private$lib[[e$card]]$label, ""),
                object = vapply(pl, `[[`, NA, "object"),
                declared = vapply(pl, `[[`, NA, "declared"),
                status = vapply(st, `[[`, "", "status"),
                message = vapply(st, function(s) s$message %||% "", ""),
                row.names = NULL)
        },

        # The items the object has above position `at` (default: below the
        # last card): kind, name and the card that wrote it ("" for the object
        # shown)
        items = function(at = NULL) {
            pl <- private$plan()
            at <- at %||% (length(pl) + 1L)
            av <- if (at > length(pl)) private$avail_end else pl[[at]]$avail
            data.frame(kind = vapply(av, `[[`, "", "kind"), name = vapply(av, `[[`, "", "name"),
                by = vapply(av, function(it) it$by %||% "", ""))
        },

        # The keys of the cards (NA when blocked)
        keys = function() vapply(private$plan(), function(e) e$key %||% NA_character_, ""),

        # Run the stale cards down to card `through` (default: all), in order;
        # waits for them
        run = function(through = NULL) {
            private$init()
            if (!is.null(through)) private$index(through)
            for (tries in seq_len(3L * (length(private$chain) + 1L))) {
                if (!private$run_pass(through)) break
            }
            invisible(self)
        },

        # What card `id` reported at its current key, or NULL
        result = function(id) {
            private$index(id)
            r <- private$results[[id]]
            if (!is.null(r) && identical(r$key, private$plan()[[id]]$key)) r$res
        },

        # The object after the last object card, after running the chain
        gobject = function() {
            self$run()
            pl <- Filter(function(e) e$object && is.null(e$blocked), private$plan())
            okey <- if (length(pl)) pl[[length(pl)]]$okey else private$root
            private$runner(.cw_object, list(okey = okey), label = "cards: object")
        },

        # The code of the chain, as text: each card's filled chunk under its label
        code = function() {
            pl <- private$plan()
            out <- sprintf("# g: the object of %s", private$root)
            for (e in pl) {
                lab <- private$lib[[e$card]]$label
                out <- c(out, "", if (!is.null(e$blocked))
                    paste0("# ", lab, ": blocked (", paste(e$blocked, collapse = "; "), ")")
                    else c(paste0("# ", lab), .chunk_text(e$code)))
            }
            paste(out, collapse = "\n")
        },

        print = function(...) {
            d <- self$cards()
            cat("<LensChain>", nrow(d), "cards over", private$root, "\n")
            for (i in seq_len(nrow(d)))
                cat(sprintf("  %d. %s%s [%s]%s\n", i, if (d$object[[i]]) "" else "  ↳ ",
                    d$label[[i]], d$status[[i]],
                    if (nzchar(d$message[[i]])) paste0(" ", d$message[[i]]) else ""))
            invisible(self)
        }
    ),

    private = list(
        runner = NULL, root = NULL, spat_unit = NULL, feat_type = NULL, cap_mb = NULL,
        lib = NULL,
        info = NULL,             # .cw_init(): items of the base object, disk
        chain = list(),          # by id: list(id, card, values (keys by parameter))
        results = list(),        # by id: list(key, res, secs): done at that key
        held = list(),           # by id: the object key the worker was last given
        errors = list(),         # by id: list(key, message)
        undeclared = list(),     # by id: items it wrote without listing them
        runs = list(),           # list(id, how) per job, in order
        recent = character(),
        avail_end = list(),

        init = function() {
            if (!is.null(private$info)) return(invisible())
            private$info <- private$runner(.cw_init, list(root = private$root,
                spat_unit = private$spat_unit, feat_type = private$feat_type,
                helpers = .cw_helpers(), cap_mb = private$cap_mb), label = "cards: set up")
            invisible()
        },

        index = function(id) {
            i <- match(id, names(private$chain))
            if (is.na(i)) stop("[LensChain] no card '", id, "' in the chain; cards: ",
                paste(names(private$chain), collapse = ", "), call. = FALSE)
            i
        },

        # Per card, in order: its parameters' R values, filled code, key,
        # object key, the object key it reads (`parent`), the items above it,
        # and why it cannot run (`blocked`)
        plan = function() {
            private$init()
            root <- private$root
            avail <- lapply(private$info$items, function(it) c(it, list(src = root)))
            parent <- root
            cells <- root
            blocked_above <- NULL
            out <- list()
            for (inst in private$chain) {
                card <- private$lib[[inst$card]]
                declared <- is.function(card$reads) && !length(private$undeclared[[inst$id]])
                e <- list(card = inst$card, object = card$object, declared = declared,
                    parent = parent, avail = avail)
                why <- if (!is.null(blocked_above)) paste0("'", blocked_above, "' above cannot run")
                p <- list()
                reads <- list()
                for (par in card$params) {
                    key <- inst$values[[par$id]]
                    if (identical(par$type, "item")) {
                        it <- .pick_item(avail, par, key)
                        if (is.null(it)) why <- c(why, if (nzchar(key %||% ""))
                            sprintf("no %s '%s' above it", .kind_label(par$kind), key)
                            else sprintf("needs a %s above it", .kind_label(par$kind)))
                        else reads[[length(reads) + 1L]] <- it
                        p[par$id] <- list(it[setdiff(names(it), c("src", "by"))])
                    } else p[par$id] <- list(.param_r(par, key))
                }
                if (is.null(why) && is.function(card$prepare)) p <- card$prepare(p)
                if (is.null(why) && is.function(card$reads)) for (r in card$reads(p)) {
                    it <- .find_item(avail, r$kind, r$name)
                    if (is.null(it)) why <- c(why, sprintf("needs %s '%s' above it",
                        .kind_label(r$kind), r$name))
                    else reads[[length(reads) + 1L]] <- it
                }
                if (is.null(why)) {
                    e$p <- p
                    e$code <- .fill_chunk(card$chunk, p)
                    own <- c(inst$card, deparse(e$code),
                        jsonlite::toJSON(inst$values, auto_unbox = TRUE))
                    key_on <- function(on)
                        paste0(inst$card, ":", .key_hash(paste(c(own, on), collapse = "\n")))
                    okey_of <- function(k)
                        paste0("object:", .key_hash(paste(k, parent, sep = "\n")))
                    # `alt`: the keys if it turns out to write what it does not list
                    e$alt <- list(key = key_on(paste("object", parent)))
                    e$key <- if (declared) key_on(c(paste("cells", cells),
                        vapply(reads, function(it) paste(it$kind, it$name, it$src), "")))
                        else e$alt$key
                    if (card$object) {
                        e$okey <- okey_of(e$key)
                        e$alt$okey <- okey_of(e$alt$key)
                        e$writes <- card$writes(p)
                        parent <- e$okey
                        avail <- c(avail, lapply(e$writes, function(it)
                            c(it, list(src = e$key, by = inst$id))))
                        # A card that does not declare its reads may drop cells too
                        if (card$changes_cells || !is.function(card$reads)) cells <- e$key
                    }
                } else {
                    e$blocked <- why
                    if (card$object) blocked_above <- blocked_above %||% inst$id
                }
                out[[inst$id]] <- e
            }
            private$avail_end <- avail
            out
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

        # Runs the first card down to `through` the worker does not hold;
        # FALSE when there is none or the cards left cannot run
        run_pass = function(through) {
            pl <- private$plan()
            upto <- if (is.null(through)) length(pl) else match(through, names(pl))
            keys <- unname(unlist(lapply(pl, function(e) c(e$key, e$okey))))
            for (id in names(pl)[seq_len(upto)]) {
                e <- pl[[id]]
                if (!is.null(e$blocked)) {
                    if (e$object) return(FALSE)
                    next
                }
                err <- private$errors[[id]]
                if (!is.null(err) && identical(err$key, e$key)) {
                    if (e$object) return(FALSE)
                    next
                }
                done <- identical(private$results[[id]]$key, e$key)
                if (done && (!e$object || identical(private$held[[id]], e$okey))) next
                card <- private$lib[[e$card]]
                report <- card$report
                if (is.function(report)) environment(report) <- globalenv()
                private$recent <- utils::tail(unique(c(private$recent, keys)), 80L)
                r <- tryCatch(private$runner(.cw_card, list(code = list(e$code),
                    object = e$object, report = report, key = e$key, okey = e$okey,
                    parent = e$parent, p = e$p, writes = e$writes,
                    rebase = e$declared && !card$changes_cells, alt = e$alt,
                    keep = unique(c(keys, private$recent))),
                    label = paste("card:", card$label)), error = function(err) err)
                if (inherits(r, "error")) {
                    msg <- conditionMessage(r)
                    if (grepl("lens_missing_input", msg, fixed = TRUE)) {
                        # The worker no longer holds the input: the card that made it again
                        up <- Find(function(k) identical(pl[[k]]$okey, e$parent), names(pl))
                        if (is.null(up)) private$info <- NULL
                        else private$held[[up]] <- NULL
                        private$init()
                        return(TRUE)
                    }
                    private$errors[[id]] <- list(key = e$key, message = msg)
                    return(TRUE)
                }
                private$runs[[length(private$runs) + 1L]] <- list(id = id, how = r$how)
                if (length(r$undeclared)) {
                    private$undeclared[[id]] <- r$undeclared
                    e[c("key", "okey")] <- e$alt[c("key", "okey")]
                }
                private$errors[[id]] <- NULL
                private$results[[id]] <- list(key = e$key, res = r$result, secs = r$secs)
                if (e$object) private$held[[id]] <- e$okey
                return(TRUE)
            }
            FALSE
        }
    )
)
