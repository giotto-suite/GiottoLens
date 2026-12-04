# The catalog: what the viewer can pull for the cells shown with
# GiottoClass::spatValues(), one source per slot item (cell metadata of a
# feature type, an expression matrix, a spatial enrichment, a dim reduction)
# with the names it holds. Built at load from the object shown, so it lists
# the snapshot's contents; kept until the next load. Pulls run as jobs over
# the object the jobs' daemon holds (adr/0025) and add columns to the
# viewer's metadata, not to the object. A field that shows one item (the
# page's color-by) names it by its item key instead (.item_key()); its values
# are read on their own into the session's items/ folder (adr/0024).

# Sources for spatial unit `spat_unit` of giotto object `x`: a list of
# list(id, slot, feat_type, name, method, items). Names only: nothing here
# reads values.
.lens_catalog <- function(x, spat_unit) {
    sources <- list()
    add <- function(slot, feat_type, items, name = NULL, method = NULL) {
        items <- setdiff(as.character(items), "cell_ID")
        if (!length(items)) return()
        sources[[length(sources) + 1L]] <<- list(id = length(sources) + 1L, slot = slot,
            feat_type = feat_type, name = name, method = method, items = items)
    }
    cm <- GiottoClass::list_cell_metadata(x, spat_unit = spat_unit)
    for (ft in unique(cm$feat_type))
        add("cell_metadata", ft, colnames(GiottoClass::getCellMetadata(x,
            spat_unit = spat_unit, feat_type = ft, output = "cellMetaObj", copy_obj = FALSE)))
    ex <- GiottoClass::list_expression(x, spat_unit = spat_unit)
    for (i in seq_len(NROW(ex)))
        add("expression", ex$feat_type[[i]], GiottoClass::featIDs(GiottoClass::getExpression(x,
            spat_unit = spat_unit, feat_type = ex$feat_type[[i]], values = ex$name[[i]],
            output = "exprObj")), name = ex$name[[i]])
    en <- GiottoClass::list_spatial_enrichments(x, spat_unit = spat_unit)
    for (i in seq_len(NROW(en)))
        add("spatial_enrichment", en$feat_type[[i]], colnames(GiottoClass::getSpatialEnrichment(x,
            spat_unit = spat_unit, feat_type = en$feat_type[[i]], name = en$name[[i]],
            output = "spatEnrObj", copy_obj = FALSE)[]), name = en$name[[i]])
    dr <- GiottoClass::list_dim_reductions(x, data_type = "cells", spat_unit = spat_unit)
    for (i in seq_len(NROW(dr)))
        add("dimension_reduction", dr$feat_type[[i]], colnames(GiottoClass::getDimReduction(x,
            spat_unit = spat_unit, feat_type = dr$feat_type[[i]], reduction = "cells",
            reduction_method = dr$dim_type[[i]], name = dr$name[[i]], output = "dimObj")[]),
            name = dr$name[[i]], method = dr$dim_type[[i]])
    list(spat_unit = spat_unit, sources = sources)
}

# The page's copy. Expression matrices of one feature type usually share
# their features: a source whose items are an earlier one's says `same_as`
# instead of repeating a gene list.
.catalog_payload <- function(cat) {
    srcs <- cat$sources
    out <- lapply(seq_along(srcs), function(i) {
        s <- srcs[[i]]
        p <- Filter(Negate(is.null), s[c("id", "slot", "feat_type", "name", "method")])
        same <- Find(function(o) identical(o$items, s$items), srcs[seq_len(i - 1L)])
        if (is.null(same)) p$items <- as.list(s$items) else p$same_as <- same$id
        p
    })
    list(spat_unit = cat$spat_unit, sources = out)
}

# One row per source and item, as viewer$catalog() returns it
.catalog_table <- function(cat) {
    rows <- lapply(cat$sources, function(s) data.frame(source = s$id, slot = s$slot,
        feat_type = s$feat_type, name = s$name %||% NA_character_, item = s$items,
        key = vapply(s$items, function(i) .item_key(s$slot, s$feat_type, i, name = s$name,
            method = s$method), "", USE.NAMES = FALSE)))
    if (!length(rows))
        return(data.frame(source = integer(), slot = character(), feat_type = character(),
            name = character(), item = character(), key = character()))
    do.call(rbind, rows)
}

# What to pull, as a data.frame of source, item and type (NA: as the values
# are). `x`: rows of the catalog table (`source` and `item` columns, and
# `type` if given), or item names, which must each be in one source only.
# `types`: item -> type, for items whose rows give none.
.pull_items <- function(cat, x, types = NULL, site = "LensViewer$pull") {
    tbl <- .catalog_table(cat)
    if (is.character(x)) {
        hit <- tbl[tbl$item %in% x, , drop = FALSE]
        miss <- setdiff(x, hit$item)
        if (length(miss))
            stop("[", site, "] not in the catalog: ", paste(miss, collapse = ", "), call. = FALSE)
        many <- unique(hit$item[duplicated(hit$item)])
        if (length(many))
            stop("[", site, "] in more than one source: ", paste(many, collapse = ", "),
                "; pass rows of viewer$catalog() to pick one", call. = FALSE)
        x <- hit[c("source", "item")]
    } else if (is.data.frame(x) && all(c("source", "item") %in% names(x))) {
        key <- paste(x$source, x$item)
        bad <- !key %in% paste(tbl$source, tbl$item)
        if (any(bad))
            stop("[", site, "] not in the catalog: ",
                paste0(x$item[bad], " (source ", x$source[bad], ")", collapse = ", "), call. = FALSE)
    } else {
        stop("[", site, "] `x` must be item names or rows of viewer$catalog()", call. = FALSE)
    }
    if (!nrow(x)) stop("[", site, "] nothing to pull", call. = FALSE)
    type <- if ("type" %in% names(x)) as.character(x$type) else rep(NA_character_, nrow(x))
    type[type %in% c("", "auto")] <- NA_character_
    given <- .parse_col_types(types)
    use <- is.na(type) & x$item %in% names(given)
    type[use] <- given[x$item[use]]
    set <- !is.na(type)
    if (any(set)) type[set] <- unname(.parse_col_types(
        stats::setNames(as.list(type[set]), x$item[set])))
    out <- data.frame(source = as.integer(x$source), item = as.character(x$item), type = type)
    out[!duplicated(out[c("source", "item")]), , drop = FALSE]
}

# One svkey per source in `items` (from .pull_items()) and the viewer column
# each item becomes. spatValues() prefixes an item pulled from more than one
# source with its key's label; dim reduction axes are named
# <reduction>_<axis>, as push_metadata() names them, since every reduction
# calls its axes Dim.1, Dim.2, ...
.pull_plan <- function(cat, items) {
    ids <- unique(items$source)
    srcs <- cat$sources[ids]
    labels <- vapply(srcs, function(s) s$name %||% "meta", "")
    dup <- labels %in% labels[duplicated(labels)]
    labels[dup] <- paste0(vapply(srcs[dup], `[[`, "", "feat_type"), "_", labels[dup])
    labels <- make.unique(labels, sep = "_")
    shared <- unique(items$item[duplicated(items$item)])
    keys <- list()
    cols <- list()
    for (k in seq_along(srcs)) {
        s <- srcs[[k]]
        rows <- items[items$source == s$id, , drop = FALSE]
        args <- list(feats = rows$item, spat_unit = cat$spat_unit, feat_type = s$feat_type)
        args <- c(args, switch(s$slot,
            cell_metadata       = list(slot = "cell_metadata"),
            expression          = list(expression_values = s$name),
            spatial_enrichment  = list(spat_enr_name = s$name),
            dimension_reduction = list(dim_reduction_to_use = s$method,
                dim_reduction_name = s$name)))
        keys[[labels[[k]]]] <- do.call(GiottoClass::svkey, args)
        result <- ifelse(rows$item %in% shared, paste0(labels[[k]], "_", rows$item), rows$item)
        column <- if (s$slot == "dimension_reduction")
            paste0(s$name, "_", match(rows$item, s$items)) else result
        cols[[k]] <- data.frame(result = result, column = .meta_name(column), type = rows$type)
    }
    list(keys = keys, cols = do.call(rbind, cols))
}

# A job's `fun` (R/jobs.R): a plan's values, read in the jobs' daemon
.plan_values <- function(g, keys) {
    as.data.frame(suppressMessages(GiottoClass::spatValues(g, svkey = keys, verbose = FALSE)))
}

# An item's key: `@` and slot, feature type, source name, method and item,
# each percent-encoded (every byte but letters, digits and `_.~-`) and joined
# by `/`. itemKey() in data/items.ts writes the same; change both together.
# For an item in the object, everything before the item is the
# GiottoClass::gkey() string form of its source, so GiottoClass::getGiotto()
# reads it; test-catalog.R holds the two together. The method part also
# carries values gkey() has no key for, such as an analysis result's id.
# Metadata column names never start with `@` (.meta_name()).
.item_key <- function(slot, feat_type, item, name = NULL, method = NULL) {
    enc <- function(s) {
        b <- as.integer(charToRaw(enc2utf8(as.character(s %||% ""))))
        keep <- (b >= 48L & b <= 57L) | (b >= 65L & b <= 90L) | (b >= 97L & b <= 122L) |
            b %in% c(45L, 46L, 95L, 126L)
        paste(ifelse(keep, vapply(b, intToUtf8, ""), sprintf("%%%02X", b)), collapse = "")
    }
    paste0("@", paste(vapply(list(slot, feat_type, name, method, item), enc, ""), collapse = "/"))
}

.is_item_key <- function(x) is.character(x) && length(x) == 1L && !is.na(x) && startsWith(x, "@")

# list(slot, feat_type, name, method, item) from a key; NULL parts are empty
.parse_item_key <- function(key, site) {
    bad <- function() stop("[", site, "] '", key, "' is not an item key", call. = FALSE)
    if (!.is_item_key(key)) bad()
    p <- strsplit(substring(key, 2L), "/", fixed = TRUE)[[1L]]
    if (length(p) != 5L) bad()
    p <- vapply(p, function(x) {
        x <- utils::URLdecode(x)
        Encoding(x) <- "UTF-8"
        x
    }, "", USE.NAMES = FALSE)
    slots <- c("cell_metadata", "expression", "spatial_enrichment", "dimension_reduction")
    if (!p[[1L]] %in% slots || !nzchar(p[[5L]])) bad()
    list(slot = p[[1L]], feat_type = p[[2L]], name = if (nzchar(p[[3L]])) p[[3L]],
        method = if (nzchar(p[[4L]])) p[[4L]], item = p[[5L]])
}

# The catalog source an item key names, with the item in it
.catalog_source_for <- function(cat, ref, site) {
    s <- Find(function(s) identical(s$slot, ref$slot) && identical(s$feat_type, ref$feat_type) &&
        identical(s$name, ref$name) && identical(s$method, ref$method), cat$sources)
    if (is.null(s) || !ref$item %in% s$items)
        stop("[", site, "] the object has no '", ref$item, "' in ",
            paste(c(ref$slot, ref$feat_type, ref$name, ref$method), collapse = " "), call. = FALSE)
    s
}

# Item keys for rows of the catalog table (`source` and `item` columns)
.item_keys <- function(cat, rows) {
    vapply(seq_len(nrow(rows)), function(i) {
        s <- cat$sources[[as.integer(rows$source[[i]])]]
        .item_key(s$slot, s$feat_type, rows$item[[i]], name = s$name, method = s$method)
    }, "")
}
