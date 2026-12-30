# ── Step parameters ──────────────────────────────────────────────────────────
#
# The parameters of the workflow's steps (R/workflow.R, R/workflow-library.R):
# what builds them, their values as keys, and the tables steps report.
#
# A menu parameter's `choices` are list(value = key, label, r = R value); the
# viewer sends the key. `disk = FALSE` choices are left out when the raw
# expression is a GiottoDisk parquetExprStore. A number parameter
# (`type = "number"`) takes any value in [min, max] (whole numbers when
# `integer`); `slider` is the slider's range, `log` a log10 slider. `auto`
# allows an empty value (R `NULL`). A range parameter (`type = "range"`) takes
# consecutive whole numbers `from:to`, at most the PCA components.
# A text parameter (`type = "text"`) takes any string; `.text_list()` splits
# one on commas.
#
# A parameter marked by `.advanced()` is shown under the step's Advanced
# settings, collapsed by default. One with `show_if = list(<param> = <values>)`
# applies only when the named parameter of the same step has one of those
# values: the viewer hides it otherwise and it is left out of the step's key.

.ch <- function(r, label = NULL, value = NULL, disk = TRUE) {
    list(value = value %||% paste(deparse(r), collapse = ""),
        label = label %||% paste(format(r), collapse = " "), r = r, disk = disk)
}

.param <- function(id, label, choices, default) {
    keys <- vapply(choices, `[[`, "", "value")
    if (!default %in% keys) stop("default '", default, "' is not a choice of ", id)
    list(id = id, label = label, type = "choice", choices = choices, default = default)
}

.num_str <- function(x) format(x, scientific = FALSE, digits = 15, trim = TRUE)

.num <- function(id, label, default, slider, min = 0, max = NULL, integer = FALSE,
                 auto = FALSE, step = if (integer) 1 else NULL, log = FALSE) {
    list(id = id, label = label, type = "number", choices = list(),
        default = if (identical(default, "auto")) "auto" else .num_str(default),
        min = min, max = max, integer = integer, auto = auto,
        slider = list(min = slider[[1L]], max = slider[[2L]], step = step, log = log))
}

.text_param <- function(id, label, default = "", placeholder = "") {
    list(id = id, label = label, type = "text", choices = list(), default = default,
        placeholder = placeholder)
}

# A text value as a character vector: comma-separated, trimmed, empty dropped
.text_list <- function(x) {
    x <- trimws(unlist(strsplit(as.character(x %||% ""), ",", fixed = TRUE)))
    x[nzchar(x)]
}

.values_param <- function(prefer = "normalized", id = "expression_values",
                          label = "expression values") {
    list(id = id, label = label, type = "values", choices = list(), default = "",
        prefer = prefer)
}

# The name a step stores its result under (`type = "text"`); empty takes
# Giotto's default, shown as `placeholder`
.name_param <- function(default = "", placeholder = default, id = "name", label = "name")
    .text_param(id, label, default = default, placeholder = placeholder)

.pcs <- function(id, label, default = c(1L, 10L)) {
    list(id = id, label = label, type = "range", choices = list(),
        default = paste0(default[[1L]], ":", default[[2L]]),
        min = 1, max = NULL, integer = TRUE,
        slider = list(min = 1, max = 30, step = 1, log = FALSE))
}

# A logical parameter
.yes_no <- function(id, label, default = TRUE)
    .param(id, label, list(.ch(TRUE, "yes"), .ch(FALSE, "no")),
        if (isTRUE(default)) "TRUE" else "FALSE")

# set_seed and seed_number, advanced
.seed_params <- function() list(
    .advanced(.yes_no("set_seed", "set seed")),
    .advanced(.num("seed_number", "seed", 1234, c(1, 10000), min = 0, integer = TRUE)))

# The key for a value given in R or typed in the viewer; an error if invalid.
# `max_pcs` caps range parameters.
.param_key <- function(par, value, disk = FALSE, max_pcs = NULL) {
    if (identical(par$type, "range")) return(.range_key(value, max_pcs))
    if (identical(par$type, "labels")) return(.groups_key(value))
    if (identical(par$type, "text")) {
        if (is.null(value)) return("")
        if (!is.character(value) && !is.numeric(value)) stop("must be text", call. = FALSE)
        return(trimws(paste(as.character(value), collapse = ", ")))
    }
    if (identical(par$type, "values")) {
        if (is.null(value)) return("")
        if (!is.character(value) || length(value) != 1L || is.na(value))
            stop("must be one expression name", call. = FALSE)
        return(trimws(value))
    }
    if (!identical(par$type, "number")) {
        key <- .value_key(value)
        keys <- vapply(.offered(par$choices, disk), `[[`, "", "value")
        if (!key %in% keys)
            stop("must be one of: ", paste(keys, collapse = ", "), call. = FALSE)
        return(key)
    }
    if (is.null(value) || (is.character(value) && value %in% c("", "auto"))) {
        if (isTRUE(par$auto)) return("auto")
        stop("needs a number", call. = FALSE)
    }
    x <- suppressWarnings(as.numeric(value))
    if (length(x) != 1L || !is.finite(x)) stop("needs a number", call. = FALSE)
    if (isTRUE(par$integer) && x != round(x)) stop("needs a whole number", call. = FALSE)
    if (!is.null(par$min) && x < par$min)
        stop("must be at least ", .num_str(par$min), call. = FALSE)
    if (!is.null(par$max) && x > par$max)
        stop("must be at most ", .num_str(par$max), call. = FALSE)
    .num_str(x)
}

# A grouping (a groups value, `.groups_value()`, or its key) as its key: JSON
# of its outputs, overlap and unassigned
.groups_key <- function(value) {
    if (is.character(value) && length(value) == 1L && is.null(names(value)))
        value <- if (!nzchar(value)) list() else tryCatch(
            jsonlite::fromJSON(value, simplifyVector = FALSE),
            error = function(e) stop("must be a grouping", call. = FALSE))
    v <- .groups_value(value)
    as.character(jsonlite::toJSON(list(outputs = lapply(v$outputs, function(o)
        list(name = o$name, members = I(o$members))), overlap = v$overlap,
        unassigned = v$unassigned), auto_unbox = TRUE))
}
# Groups in order: by number when every one is a number
.group_order <- function(g) {
    num <- suppressWarnings(as.numeric(g))
    if (!anyNA(num)) order(num) else order(g)
}

# PCs as "from:to"; one number n is 1:n
.range_key <- function(value, max_pcs = NULL) {
    if (is.character(value) && length(value) == 1L) {
        parts <- strsplit(trimws(value), ":", fixed = TRUE)[[1L]]
        value <- suppressWarnings(as.numeric(parts))
    }
    if (!is.numeric(value) || !length(value) || anyNA(value) || any(value != round(value)))
        stop("needs whole numbers from:to", call. = FALSE)
    if (length(value) == 1L) value <- c(1, value)
    if (length(value) > 2L) {
        if (any(diff(value) != 1)) stop("needs consecutive PCs", call. = FALSE)
        value <- range(value)
    }
    from <- value[[1L]]; to <- value[[2L]]
    if (from < 1) stop("starts at PC 1 or later", call. = FALSE)
    if (to <= from) stop("needs at least 2 PCs (from < to)", call. = FALSE)
    if (!is.null(max_pcs) && to > max_pcs)
        stop("ends after the last PC (", max_pcs, ")", call. = FALSE)
    paste0(.num_str(from), ":", .num_str(to))
}

# The R value behind a key
.param_r <- function(par, key) {
    if (identical(par$type, "labels"))
        return(.groups_value(if (nzchar(key %||% "")) jsonlite::fromJSON(key, simplifyVector = FALSE)))
    if (identical(par$type, "range")) {
        b <- as.integer(strsplit(key, ":", fixed = TRUE)[[1L]])
        return(seq.int(b[[1L]], b[[2L]]))
    }
    if (par$type %in% c("text", "values")) return(key)
    if (!identical(par$type, "number"))
        return(Find(function(c) identical(c$value, key), par$choices)$r)
    if (identical(key, "auto")) return(NULL)
    x <- as.numeric(key)
    if (isTRUE(par$integer)) as.integer(x) else x
}

# Parameters of the steps of the Preprocessing template, by Giotto call
.preprocess_params <- function() {
    factominer <- requireNamespace("FactoMineR", quietly = TRUE)
    nndescent <- requireNamespace("rnndescent", quietly = TRUE)
    list(
        filter = list(
            .num("min_counts_per_cell", "min counts per cell", 10, c(0, 200), integer = TRUE),
            .num("expression_threshold", "expression threshold", 1, c(0, 10), step = 0.5),
            .num("feat_det_in_min_cells", "feature in min cells", 1, c(0, 500),
                integer = TRUE),
            .num("min_det_feats_per_cell", "min features per cell", 1, c(0, 300),
                integer = TRUE)
        ),
        hvf = c(list(
            .values_param("normalized"),
            .param("method", "method", list(.ch("cov_groups", value = "cov_groups"),
                .ch("cov_loess", value = "cov_loess"),
                .ch("var_p_resid", value = "var_p_resid")), "cov_groups"),
            .num("zscore_threshold", "z-score threshold", 1.5, c(0, 5), step = 0.1),
            .num("difference_in_cov", "difference in cov", 0.1, c(0, 1), step = 0.01),
            .num("var_threshold", "variance threshold", 1, c(0, 5), step = 0.1),
            .advanced(.num("n_top_feats", "max features", 2000, c(10, 5000), min = 1,
                integer = TRUE, log = TRUE)),
            .advanced(.num("expression_threshold", "detection threshold", 0, c(0, 5),
                step = 0.1)),
            .advanced(.num("nr_expression_groups", "expression groups", 20, c(2, 50),
                min = 1, integer = TRUE)),
            .advanced(.num("theta", "theta", 100, c(1, 1000), min = 0.001, log = TRUE)),
            .advanced(.param("reverse_log_scale", "reverse log scale",
                list(.ch(TRUE, "yes", disk = FALSE), .ch(FALSE, "no")), "FALSE")),
            .advanced(.num("logbase", "log base", 2, c(1.5, 10), min = 1.0001, step = 0.5)),
            .advanced(.num("random_subset", "random subset of cells", "auto", c(100, 100000),
                min = 2, integer = TRUE, auto = TRUE, log = TRUE)),
            .advanced(.yes_no("calc_gini", "Gini index", FALSE))),
            .seed_params()),
        pca = c(list(
            .values_param(c("scaled", "normalized")),
            .param("feats_to_use", "features",
                list(.ch("hvf", "highly variable", value = "hvf"),
                     .ch(NULL, "all", value = "all")), "hvf"),
            .num("ncp", "components", 100, c(2, 100), min = 2, integer = TRUE),
            .param("scale_unit", "scale features",
                list(.ch(TRUE, "yes"), .ch(FALSE, "no")), "TRUE"),
            .advanced(.yes_no("center", "center features")),
            .advanced(.param("method", "method", c(list(
                .ch("auto", value = "auto"), .ch("irlba", value = "irlba", disk = FALSE),
                .ch("exact", value = "exact", disk = FALSE), .ch("random", value = "random")),
                if (factominer) list(.ch("factominer", value = "factominer"))), "auto"))),
            if (factominer) list(.advanced(.yes_no("rev", "reverse PCA", FALSE))),
            .seed_params(), list(.name_param("pca"))),
        umap = c(list(
            .pcs("dimensions_to_use", "PCs for UMAP"),
            .num("n_neighbors", "neighbors", "auto", c(2, 100), min = 2,
                integer = TRUE, auto = TRUE),
            .num("min_dist", "min dist", 0.05, c(0, 1), step = 0.01),
            .advanced(.num("spread", "spread", 1, c(0.1, 5), min = 0.01, step = 0.1)),
            .advanced(.num("n_epochs", "epochs", "auto", c(50, 2000), min = 1, integer = TRUE,
                auto = TRUE, log = TRUE)),
            .advanced(.param("init", "initialization", lapply(c("auto", "spectral", "pca",
                "spca", "agspectral", "laplacian", "random", "lvrandom"),
                function(m) .ch(if (m == "auto") NULL else m, value = m, label = m)), "auto")),
            .advanced(.num("n_components", "components", 2, c(2, 10), min = 2,
                integer = TRUE)),
            .advanced(.param("nn_engine", "neighbor search", lapply(c("giotto", "uwot", "fnn",
                "annoy", "hnsw", if (nndescent) "nndescent"),
                function(m) .ch(m, value = m)), "giotto")),
            .advanced(.param("method", "UMAP engine", list(.ch("umap2", value = "umap2"),
                .ch("umap", value = "umap")), "umap2")),
            .advanced(.yes_no("batch", "batch optimizer"))),
            .seed_params(), list(.name_param("umap"))),
        network = list(
            .param("type", "type", list(.ch("sNN", value = "sNN"),
                .ch("kNN", value = "kNN")), "sNN"),
            .pcs("dimensions_to_use", "PCs for network"),
            .num("k", "k", 30, c(2, 100), min = 2, integer = TRUE),
            utils::modifyList(.advanced(.param("engine", "engine", list(
                .ch("dbscan", "dbscan (exact)", value = "dbscan"),
                .ch("hnsw", "hnsw (approximate)", value = "hnsw")), "hnsw")),
                list(code_default = "dbscan")),
            .advanced(.num("minimum_shared", "minimum shared", 5, c(0, 30), min = 0,
                integer = TRUE)),
            .advanced(.num("top_shared", "top shared", 3, c(0, 30), min = 0, integer = TRUE)),
            .advanced(.num("ef", "search width (hnsw)", 200, c(10, 1000), min = 1,
                integer = TRUE, log = TRUE)),
            .advanced(.yes_no("keep_knn", "keep kNN")),
            .name_param("", "type.pca, e.g. sNN.pca")
        ),
        markers = list(
            .values_param(c("scaled", "normalized")),
            .param("method", "method", list(.ch("scran", value = "scran"),
                .ch("gini", value = "gini")), "scran"),
            .num("top", "markers shown", 5, c(1, 20), min = 1, max = 50, integer = TRUE),
            .advanced(.text_param("subset_clusters", "clusters", placeholder = "all clusters")),
            .advanced(.num("min_feats", "min markers per cluster", 10, c(1, 50), min = 0,
                integer = TRUE)),
            .advanced(.num("pval", "max p-value", 0.01, c(1e-6, 1), min = 0, max = 1,
                log = TRUE)),
            .advanced(.num("logFC", "min log fold change", 0.5, c(0, 5), min = 0, step = 0.1)),
            .advanced(.num("min_expression", "min expression", 0.5, c(0, 5), min = 0,
                step = 0.1)),
            .advanced(.num("min_detection", "min detection", 0.5, c(0, 1), min = 0, max = 1,
                step = 0.05)),
            .advanced(.num("min_expression_gini", "min expression Gini", "auto", c(0, 1),
                min = -1, max = 1, step = 0.01, auto = TRUE)),
            .advanced(.num("min_detection_gini", "min detection Gini", "auto", c(0, 1),
                min = -1, max = 1, step = 0.01, auto = TRUE)),
            .advanced(.num("detection_threshold", "detection threshold", 0, c(0, 5), min = 0,
                step = 0.1)),
            .advanced(.num("min_length", "Gini padding length", 0, c(0, 50), min = 0,
                integer = TRUE)),
            .advanced(.num("rank_score", "max rank", "auto", c(1, 20), min = 1,
                integer = TRUE, auto = TRUE))
        )
    )
}

# Whether a parameter applies, given the keys of its step's parameters
.param_shown <- function(par, values) {
    for (ctrl in names(par$show_if))
        if (!isTRUE(values[[ctrl]] %in% as.character(par$show_if[[ctrl]]))) return(FALSE)
    TRUE
}

# A parameter shown under Advanced settings
.advanced <- function(par) {
    par$advanced <- TRUE
    par
}

# A job's end as a workflow reads it: list(result =) or list(error =)
.worker_out <- function(r) {
    if (identical(r$state, "done")) list(result = r$result)
    else list(error = simpleError(r$message %||% r$state))
}

# A short hash of a step key, for item keys
.key_hash <- function(key) {
    f <- tempfile()
    on.exit(unlink(f))
    writeLines(key, f, useBytes = TRUE)
    substr(unname(tools::md5sum(f)), 1L, 16L)
}

.offered <- function(choices, disk) Filter(function(c) !disk || isTRUE(c$disk), choices)

.default_values <- function(steps, disk) {
    lapply(steps, function(st) {
        v <- list()
        for (par in st$params) {
            if (!identical(par$type, "choice")) { v[[par$id]] <- par$default; next }
            ch <- .offered(par$choices, disk)
            keys <- vapply(ch, `[[`, "", "value")
            v[[par$id]] <- if (par$default %in% keys) par$default else keys[[1L]]
        }
        v
    })
}

.value_key <- function(x) {
    if (is.null(x)) return("auto")
    if (is.character(x) && length(x) == 1L) return(x)
    if (is.numeric(x) && length(x) > 1L && all(x == seq_along(x)))
        return(paste0("1:", length(x)))
    paste(deparse(x), collapse = "")
}

# A result table for the page: rows sorted by `sort`, at most `max_rows`;
# `feat` names the column whose values are genes (a click colors the cells)
.analysis_table <- function(data, id, title, feat = NULL, sort = NULL, decreasing = TRUE,
                            note = NULL, max_rows = 5000L) {
    data <- as.data.frame(data)
    n <- nrow(data)
    if (!is.null(sort) && sort %in% names(data))
        data <- data[order(data[[sort]], decreasing = decreasing, na.last = TRUE), , drop = FALSE]
    if (n > max_rows) data <- data[seq_len(max_rows), , drop = FALSE]
    cols <- lapply(data, function(x) {
        if (is.factor(x)) x <- as.character(x)
        if (is.numeric(x)) x <- signif(x, 4)
        lapply(x, function(v) if (is.na(v) || (is.numeric(v) && !is.finite(v))) NULL else v)
    })
    list(id = id, title = title, columns = as.list(names(data)), data = unname(cols),
        feat = feat, n = n, shown = nrow(data), note = note)
}
