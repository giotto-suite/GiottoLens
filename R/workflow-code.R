# ── Code steps ───────────────────────────────────────────────────────────────
#
# A code step runs code given to it rather than a library step's chunk: the
# fallback, mostly for agents, for what no library step does, so that the
# workflow stays a complete record (PLAN_workflow.md, "The record: code steps
# and step notes"). It is step `code` (kind "code"), with its code, label, the
# items it writes and the tables it reports carried by the instance, never by a
# parameter: parameters are set from the page, and the page never sends code
# (SECURITY.md). It is always an object step, since whether code changes `g`
# cannot be read from its text, and never declares what it reads, so its key is
# its code (deparsed: comments and spacing do not count) and the object above.
#
# Trust. A library step's code is the package's; a code step's comes back from
# the project, where others may write. It runs only while the hash of its text
# is in the R user's accepted list, outside every project: code set from R is
# added; any other waits for `accept()` in R. Nothing in a project marks code
# accepted.

.code_step <- function() .step("code", "Code", kind = "code",
    brief = "R code set from R with add_code(): what no library step does.",
    chunk = quote(g <- g), report = .code_report)

# Code text as a code step keeps it: one string that parses, without
# library() or require() (it runs in the jobs' daemon: packages by `::`)
.code_text <- function(x, site) {
    if (!is.character(x) || !length(x) || anyNA(x))
        stop("[", site, "] `code` must be R code as text", call. = FALSE)
    x <- gsub("^([ \t\r]*\n)+|(\n[ \t\r]*)+$", "", paste(x, collapse = "\n"))
    ex <- tryCatch(parse(text = x, keep.source = FALSE), error = function(e)
        stop("[", site, "] the code does not parse: ", conditionMessage(e), call. = FALSE))
    if (!length(ex)) stop("[", site, "] the code is empty", call. = FALSE)
    bad <- intersect(c("library", "require"), all.names(ex))
    if (length(bad))
        stop("[", site, "] the code calls ", paste0(bad, "()", collapse = " and "),
            "; call packages with `::`", call. = FALSE)
    x
}

# The chunk a code step runs: its code as one block
.code_chunk <- function(x) as.call(c(as.name("{"), as.list(parse(text = x, keep.source = FALSE))))

.code_label <- function(x, site) {
    if (!is.character(x) || length(x) != 1L || is.na(x) || !nzchar(trimws(x)))
        stop("[", site, "] `label` must be one string", call. = FALSE)
    trimws(x)
}

# What a code step writes, for the menus of the steps below before it runs: a
# list of list(kind, name), with `type` for an nn_network
.code_writes <- function(x, site) {
    if (is.null(x)) return(list())
    if (!is.list(x)) stop("[", site, "] `writes` must be a list of list(kind, name)", call. = FALSE)
    lapply(x, function(it) {
        ok <- is.list(it) && is.character(it$kind) && length(it$kind) == 1L && nzchar(it$kind) &&
            is.character(it$name) && length(it$name) == 1L && nzchar(it$name) &&
            (is.null(it$type) || (is.character(it$type) && length(it$type) == 1L))
        if (!ok) stop("[", site, "] each of `writes` is list(kind, name)", call. = FALSE)
        it[intersect(c("kind", "name", "type"), names(it))]
    })
}

# The tables a code step reports: data frames its code assigns, by name, each
# with the columns that play a role (`cell`, `feat`, `group`; see .result()).
# A character vector names tables with no roles.
.code_results <- function(x, site) {
    if (is.null(x)) return(list())
    if (is.character(x)) x <- stats::setNames(rep(list(list()), length(x)), x)
    if (!is.list(x) || is.null(names(x)) || !all(grepl("^[A-Za-z][A-Za-z0-9_.]*$", names(x))) ||
            anyDuplicated(names(x)))
        stop("[", site, "] `results` must name the data frames the code makes", call. = FALSE)
    lapply(x, function(ro) {
        if (!is.list(ro) || !all(names(ro) %in% c("cell", "feat", "group")) ||
                !all(vapply(ro, function(v) is.character(v) && length(v) >= 1L, NA)))
            stop("[", site, "] a result's roles are list(cell =, feat =, group =) of column names",
                call. = FALSE)
        ro
    })
}

# What a code step's report says it made (`made`: one line per item, kind, name
# and type by tabs), as items
.code_made <- function(x) {
    if (!is.character(x) || length(x) != 1L || !nzchar(x)) return(list())
    lapply(strsplit(strsplit(x, "\n", fixed = TRUE)[[1L]], "\t", fixed = TRUE), function(f)
        c(list(kind = f[[1L]], name = f[[2L]]), if (length(f) > 2L) list(type = f[[3L]])))
}

# A code step's report, run in the jobs' daemon as plain code (`::` only): what
# the code changed, as its summary; the cell metadata columns it added or
# changed (shown in the viewer); the items it made (`made`, offered to the
# steps below); and the tables `p$results` names
.code_report <- function(g, vars, p, before) {
    su <- GiottoClass::instructions(g, "active_spat_unit")
    ft <- GiottoClass::instructions(g, "active_feat_type")
    man <- function(x) {
        m <- as.data.frame(GiottoClass::objManifest(x, output = "data.table"))
        m[m$slot %in% c("expression", "dimension_reduction", "nn_network", "spatial_network",
            "spatial_enrichment", "spatial_locs") & (is.na(m$spat_unit) | m$spat_unit == su) &
            (is.na(m$feat_type) | m$feat_type == ft), , drop = FALSE]
    }
    a <- man(before)
    b <- man(g)
    key <- function(m) paste(m$slot, m$reduction_method, m$nn_type, m$name)
    new <- b[!key(b) %in% key(a), , drop = FALSE]
    items <- lapply(seq_len(nrow(new)), function(i) {
        r <- new[i, ]
        switch(r$slot,
            expression = c("expression", r$name),
            dimension_reduction = c(r$reduction_method, r$name),
            nn_network = c("nn_network", r$name, r$nn_type),
            spatial_network = c("spatial_network", r$name),
            spatial_enrichment = c("spat_enrich", r$name),
            spatial_locs = c("spatial_locs", r$name))
    })
    pa <- as.data.frame(GiottoClass::pDataDT(before))
    pb <- as.data.frame(GiottoClass::pDataDT(g))
    i <- match(pb$cell_ID, pa$cell_ID)
    cols <- Filter(function(k) !k %in% names(pa) || !identical(pa[[k]][i], pb[[k]]),
        setdiff(names(pb), "cell_ID"))
    # The columns of a few categories are groups for the steps below
    groups <- Filter(function(k) {
        x <- pb[[k]]
        cat <- is.character(x) || is.factor(x) || is.logical(x) ||
            (is.numeric(x) && all(x == round(x), na.rm = TRUE))
        cat && length(unique(x[!is.na(x)])) %in% 2:200
    }, cols)
    feats <- setdiff(names(GiottoClass::fDataDT(g)), names(GiottoClass::fDataDT(before)))
    made <- c(items, lapply(groups, function(k) c("cell_group", k)),
        lapply(feats, function(k) c("feat_meta", k)))
    n0 <- length(GiottoClass::spatIDs(before))
    n1 <- length(GiottoClass::spatIDs(g))
    num <- function(n) format(n, big.mark = ",")
    said <- c(
        if (n1 != n0) sprintf("%s of %s cells", num(n1), num(n0)),
        if (length(cols)) paste("cell columns:", paste(cols, collapse = ", ")),
        if (length(feats)) paste("feature columns:", paste(feats, collapse = ", ")),
        if (length(items)) paste("made:", paste(vapply(items, function(m)
            paste0(m[[1L]], " ", m[[2L]]), ""), collapse = ", ")))
    out <- list(summary = if (length(said)) paste(said, collapse = "; ") else "no change to the object",
        made = paste(vapply(made, paste, "", collapse = "\t"), collapse = "\n"))
    if (length(cols)) out$meta <- pb[c("cell_ID", cols)]
    for (r in p$results) {
        t <- vars[[r]]
        if (!is.data.frame(t)) stop("the code made no data frame '", r, "'")
        out[[r]] <- as.data.frame(t)
    }
    out
}

# ── The accepted list ─────────────────────────────────────────────────────────

.code_accepted_file <- function() getOption("GiottoLens.accepted_code",
    file.path(tools::R_user_dir("GiottoLens", "data"), "accepted_code.json"))

.accepted_env <- new.env(parent = emptyenv())

# The hashes in the accepted list, read again when the file changed
.accepted_hashes <- function() {
    f <- .code_accepted_file()
    mt <- if (file.exists(f)) file.mtime(f)
    if (!identical(.accepted_env$file, f) || !identical(.accepted_env$mtime, mt)) {
        .accepted_env$hashes <- if (!is.null(mt))
            as.character(unlist(jsonlite::read_json(f))) else character()
        .accepted_env$file <- f
        .accepted_env$mtime <- mt
    }
    .accepted_env$hashes
}

.code_hash <- function(x) .key_hash(x)

.code_accepted <- function(x) .code_hash(x) %in% .accepted_hashes()

# Add code `x` to the accepted list; returns its hash
.accept_code <- function(x) {
    h <- .code_hash(x)
    have <- .accepted_hashes()
    if (h %in% have) return(invisible(h))
    f <- .code_accepted_file()
    dir.create(dirname(f), recursive = TRUE, showWarnings = FALSE)
    .write_json_atomic(as.list(c(have, h)), f)
    .accepted_env$hashes <- c(have, h)
    .accepted_env$mtime <- file.mtime(f)
    invisible(h)
}
