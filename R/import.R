# ── Importing a dataset into a new GiottoDisk project (adr/0034) ─────────────
#
# The page asks R to detect a platform's output folder (`import_detect`): R
# creates Giotto's reader for it, without a backend, and answers a form, one
# field per argument of the platform's createGiotto*Object(), filled from the
# reader's paths and its create_gobject() defaults. The page sends the edited
# values back (`import_run`); R passes the reader only the arguments whose
# value differs from the reader's default, and runs the import as a job in a
# daemon of its own (.jw_import()). Every path from the page was picked in a
# dialog R opened (`browse`, R/projects.R) or is in the form R detected; R
# refuses any other before it reads it.

# Platforms: the reader's create function in Giotto, its folder argument, the
# form and the arguments from the form's values
.import_platforms <- function() list(
    xenium = list(label = "Xenium", fun = "createGiottoXeniumObject", dir_arg = "xenium_dir",
        form = .import_xenium_form, args = .import_xenium_args, steps = .import_xenium_steps),
    merscope = list(label = "MERSCOPE", fun = "createGiottoMerscopeObject",
        dir_arg = "merscope_dir", form = .import_merscope_form, args = .import_merscope_args,
        steps = .import_merscope_steps)
)

.import_spec <- function(platform, site) {
    p <- .import_platforms()
    if (!is.character(platform) || length(platform) != 1L || !platform %in% names(p))
        stop("[", site, "] `platform` must be one of ", paste0("\"", names(p), "\"", collapse = ", "),
            call. = FALSE)
    if (!requireNamespace("Giotto", quietly = TRUE) ||
            !requireNamespace("GiottoDisk", quietly = TRUE))
        stop("[", site, "] importing needs Giotto and GiottoDisk", call. = FALSE)
    c(list(platform = platform), p[[platform]])
}

# The dataset folder, absolute
.import_dir_check <- function(dir, site) {
    if (!is.character(dir) || length(dir) != 1L || is.na(dir) || !nzchar(dir))
        stop("[", site, "] `dir` must be a folder path", call. = FALSE)
    dir <- path.expand(dir)
    if (!dir.exists(dir)) stop("[", site, "] no folder ", dir, call. = FALSE)
    normalizePath(dir)
}

# A path as the page lists it: whether it exists, is a folder, a file's size
# in bytes
.import_path_info <- function(path) {
    path <- as.character(path %||% "")
    if (!length(path) || !nzchar(path[[1L]]))
        return(list(path = "", exists = FALSE, dir = FALSE, size = NULL))
    path <- path[[1L]]
    dir <- dir.exists(path)
    size <- if (!dir && file.exists(path)) file.size(path)
    list(path = path, exists = file.exists(path), dir = dir, size = size)
}

# The paths in `values` (by field key): path fields' and the path columns of
# rows fields, absolute
.import_value_paths <- function(form, values) {
    out <- character()
    for (f in form$fields) {
        v <- values[[f$key]]
        if (identical(f$type, "path") && is.character(v)) out <- c(out, v)
        if (identical(f$type, "rows") && is.list(v))
            for (r in v) for (k in intersect(c("path", "alignment"), unlist(f$columns)))
                if (is.list(r) && is.character(r[[k]])) out <- c(out, r[[k]])
    }
    out <- trimws(out[!is.na(out)])
    unique(normalizePath(path.expand(out[nzchar(out)]), mustWork = FALSE))
}

# The paths of `form`: its fields' values and defaults
.import_form_paths <- function(form) {
    keys <- vapply(form$fields, `[[`, "", "key")
    unique(c(.import_value_paths(form, stats::setNames(lapply(form$fields, `[[`, "value"), keys)),
        .import_value_paths(form, stats::setNames(lapply(form$fields, `[[`, "default"), keys))))
}

# ── Form ─────────────────────────────────────────────────────────────────────

# The form for `dir`: list(platform, dir, label, info, notes, fields,
# project, snapshot, code). `base`: the folder the default project goes in.
.import_detect <- function(platform, dir, base, site) {
    spec <- .import_spec(platform, site)
    dir <- .import_dir_check(dir, site)
    notes <- character()
    op <- options(giotto.no_python_warn = TRUE)
    on.exit(options(op), add = TRUE)
    form <- tryCatch(withCallingHandlers(spec$form(dir),
        warning = function(w) {
            notes <<- c(notes, trimws(conditionMessage(w)))
            invokeRestart("muffleWarning")
        },
        message = function(m) {
            notes <<- c(notes, trimws(gsub("\\s+", " ", conditionMessage(m))))
            invokeRestart("muffleMessage")
        }), error = function(e)
            stop("[", site, "] Giotto could not read ", dir, ": ", conditionMessage(e), call. = FALSE))
    project <- .import_default_project(dir, base)
    out <- c(list(platform = spec$platform, label = spec$label, dir = dir), form,
        list(notes = as.list(unique(notes)), project = project, snapshot = "imported"))
    # What stops an import with the values as detected
    args <- tryCatch(spec$args(out, list()), error = function(e) e)
    if (inherits(args, "error")) {
        out$problem <- conditionMessage(args)
        args <- list()
    }
    out$code <- .import_code(spec, dir, args, project, "imported", NULL)
    out
}

# The reader's argument values from the page's `values` (by field key; a
# field left out keeps the form's value). Only arguments that differ from the
# reader's default.
.import_form_args <- function(form, values, site) {
    spec <- .import_spec(form$platform, site)
    if (!is.null(values) && !is.list(values))
        stop("[", site, "] `values` must be a list by field", call. = FALSE)
    spec$args(form, values %||% list())
}

# A field: `value` is what the form shows first, `default` the reader's own
.import_field <- function(key, label, group, type, value, default = value, help = NULL, ...) {
    c(list(key = key, label = label, group = group, type = type, value = value,
        default = default, help = help), list(...))
}

.import_rows_paths <- function(rows, keys = "path") {
    lapply(rows, function(r) {
        for (k in keys) r[[paste0(k, "_info")]] <- .import_path_info(r[[k]])
        r
    })
}

# ── Xenium ───────────────────────────────────────────────────────────────────

.import_xenium_form <- function(dir) {
    x <- Giotto::importXenium(dir)
    p <- x@paths
    fun <- x$create_gobject
    f <- formals(fun)
    def <- function(k) eval(f[[k]], environment(fun))
    first <- function(v) if (length(v)) as.character(v[[1L]]) else ""

    # `pick`: the dialogs that choose it, "file" and/or "folder"
    path_field <- function(key, label, value, help, pick = list("file")) {
        value <- first(value)
        .import_field(key, label, "files", "path", value, help = help,
            info = .import_path_info(value), pick = pick)
    }

    # Boundaries: the reader's names, each with the file it resolves to
    bnd <- def("load_bounds")
    resolved <- list(cell = first(p$cell_bound_path), nucleus = first(p$nuc_bound_path))
    bounds <- lapply(names(bnd), function(n) {
        path <- if (identical(bnd[[n]], n) && n %in% names(resolved)) resolved[[n]] else first(bnd[[n]])
        list(name = n, path = path, on = nzchar(path))
    })

    # Focus images: the files the reader loads for "focus"
    focus <- .import_xenium_focus(first(p$img_focus_path))
    images <- lapply(seq_along(focus), function(i)
        list(name = names(focus)[[i]], path = focus[[i]], on = TRUE))
    mip <- first(p$img_mip_path)
    if (nzchar(mip) && file.exists(mip))
        images <- c(images, list(list(name = "mip", path = mip, on = FALSE)))
    images_default <- if (identical(def("load_images"), "focus")) images[vapply(images, `[[`, NA, "on")]
        else list()

    aligned <- .import_find_aligned(dir)

    ft <- def("feat_type")
    sk <- def("split_keyword")
    feat <- c(list(list(feat_type = ft[[1L]], keywords = "")), lapply(seq_along(sk), function(i)
        list(feat_type = ft[[i + 1L]], keywords = paste(sk[[i]], collapse = ", "))))

    fields <- list(
        path_field("transcript_path", "Transcripts", p$tx_path,
            "Subcellular transcript detections (parquet, csv or zarr)", list("file", "folder")),
        .import_field("bounds_path", "Boundaries", "files", "rows",
            .import_rows_paths(bounds), columns = list("name", "path"),
            help = "Polygon sets, each loaded as a spatial unit of its name"),
        path_field("expression_path", "Expression matrix", def("expression_path"),
            "Cell feature matrix (h5, mtx folder or zarr)", list("file", "folder")),
        path_field("cell_metadata_path", "Cell metadata", def("metadata_path"),
            "Cell metadata (parquet, csv or zarr); loaded when Load cell metadata is on",
            list("file", "folder")),
        path_field("gene_panel_json_path", "Gene panel", def("gene_panel_json_path"),
            "Panel JSON with feature metadata; optional"),
        .import_field("load_images", "Images", "images", "rows", .import_rows_paths(images),
            default = images_default, columns = list("name", "path"),
            help = "Morphology images, each loaded under its name"),
        .import_field("load_aligned_images", "Aligned images", "images", "rows",
            .import_rows_paths(aligned, c("path", "alignment")), default = list(),
            columns = list("name", "path", "alignment"),
            help = "Images with an alignment matrix CSV, such as a post-Xenium H&E"),
        .import_field("load_transcripts", "Load transcripts", "loading", "bool",
            isTRUE(def("load_transcripts"))),
        .import_field("load_expression", "Load expression matrix", "loading", "bool",
            isTRUE(def("load_expression"))),
        .import_field("load_cellmeta", "Load cell metadata", "loading", "bool",
            isTRUE(def("load_cellmeta"))),
        .import_field("qv_threshold", "QV threshold", "loading", "number", as.numeric(x@qv),
            help = "Minimum Phred-scaled quality score of a transcript", min = 0),
        .import_field("feat_type", "Feature types", "loading", "rows", feat,
            columns = list("feat_type", "keywords"),
            help = paste("Transcripts whose name matches a row's keywords get its feature type;",
                "the first row takes the others"))
    )
    list(info = .import_xenium_info(first(p$experiment_info_path), x@micron), fields = fields)
}

# Focus image files by name, as the reader loads them for "focus": the
# OME-TIFFs of the focus folder named by their channel, DAPI first; a single
# focus file as "dapi"
.import_xenium_focus <- function(path) {
    if (!nzchar(path) || !file.exists(path)) return(list())
    if (!dir.exists(path)) return(list(dapi = path))
    files <- list.files(path, pattern = "\\.ome\\.tif$", full.names = TRUE)
    if (!length(files)) files <- list.files(path, pattern = "\\.tif$", full.names = TRUE)
    files <- files[!dir.exists(files)]
    if (!length(files)) return(list())
    nm <- sub("^ch\\d+_", "", sub("(\\.ome)?\\.tiff?$", "", basename(files), ignore.case = TRUE))
    dapi <- grepl("dapi", nm, ignore.case = TRUE)
    nm[dapi] <- "dapi"
    ord <- c(which(dapi), which(!dapi))
    stats::setNames(as.list(files[ord]), make.unique(nm[ord], sep = "_"))
}

# Images with an alignment CSV in `dir` or its parent: `<prefix>_imagealignment.csv`
# beside `<prefix>_image.ome.tif` or `<prefix>.ome.tif` (or .tif), named "he"
# for a `<prefix>` ending in `_he`
.import_find_aligned <- function(dir) {
    out <- list()
    for (d in unique(c(dir, dirname(dir)))) {
        csv <- list.files(d, pattern = "_imagealignment\\.csv$", full.names = TRUE)
        for (a in csv) {
            prefix <- sub("_imagealignment\\.csv$", "", a)
            img <- paste0(prefix, rep(c("_image", ""), each = 4L),
                c(".ome.tif", ".ome.tiff", ".tif", ".tiff"))
            img <- img[file.exists(img)]
            if (!length(img)) next
            name <- if (grepl("_he$", prefix)) "he" else basename(prefix)
            out[[length(out) + 1L]] <- list(name = name, path = img[[1L]], alignment = a, on = TRUE)
        }
    }
    nm <- make.unique(vapply(out, `[[`, "", "name"), sep = "_")
    for (i in seq_along(out)) out[[i]]$name <- nm[[i]]
    out
}

# What experiment.xenium says about the run, for the page to show
.import_xenium_info <- function(file, micron) {
    out <- list()
    add <- function(label, value)
        if (length(value) == 1L && !is.na(value) && nzchar(as.character(value)))
            out[[length(out) + 1L]] <<- list(label = label, value = as.character(value))
    if (nzchar(file) && file.exists(file)) {
        e <- tryCatch(jsonlite::fromJSON(file), error = function(e) list())
        add("Run", e$run_name)
        add("Region", e$region_name)
        add("Panel", e$panel_name)
        add("Cells", if (is.numeric(e$num_cells)) format(e$num_cells, big.mark = ","))
        add("Software", e$analysis_sw_version)
    }
    add("Pixel size", if (length(micron)) paste(micron, "\u00b5m"))
    out
}

# The reader's arguments from `form` and the page's `values`
.import_xenium_args <- function(form, values) {
    fields <- stats::setNames(form$fields, vapply(form$fields, `[[`, "", "key"))
    unknown <- setdiff(names(values), names(fields))
    if (length(unknown))
        stop("unknown field: ", paste(unknown, collapse = ", "), call. = FALSE)
    val <- function(k) if (k %in% names(values)) values[[k]] else fields[[k]]$value
    out <- list()

    flag <- function(k) {
        v <- val(k)
        if (!isTRUE(v) && !isFALSE(v)) stop("`", k, "` must be true or false", call. = FALSE)
        v
    }
    loads <- c(transcript_path = "load_transcripts", expression_path = "load_expression",
        cell_metadata_path = "load_cellmeta")
    for (k in loads) {
        v <- flag(k)
        if (!identical(v, fields[[k]]$default)) out[[k]] <- v
    }

    for (k in c("transcript_path", "expression_path", "cell_metadata_path", "gene_panel_json_path")) {
        v <- .import_str(val(k), k)
        used <- if (k %in% names(loads)) flag(loads[[k]]) else nzchar(v)
        if (used && !nzchar(v) && k != "gene_panel_json_path")
            stop("`", k, "`: no file; give one or turn off `", loads[[k]], "`", call. = FALSE)
        if (used && nzchar(v) && !file.exists(v))
            stop("`", k, "`: no file ", v, call. = FALSE)
        if (!identical(v, fields[[k]]$default) && (used || k == "gene_panel_json_path"))
            out[[k]] <- v
    }

    q <- val("qv_threshold")
    if (!is.numeric(q) || length(q) != 1L || is.na(q) || q < 0)
        stop("`qv_threshold` must be a number of at least 0", call. = FALSE)
    if (!isTRUE(all.equal(q, fields$qv_threshold$default))) out$qv_threshold <- q

    # Boundaries: the reader's name keywords where the path is the one it finds
    b <- .import_rows(val("bounds_path"), c("name", "path"), "bounds_path")
    b <- b[vapply(b, function(r) isTRUE(r$on), NA)]
    if (!identical(.import_canon(b), .import_canon(Filter(function(r) isTRUE(r$on),
            fields$bounds_path$default)))) {
        detected <- stats::setNames(lapply(fields$bounds_path$default, `[[`, "path"),
            vapply(fields$bounds_path$default, `[[`, "", "name"))
        out["bounds_path"] <- list(if (length(b)) .import_named(b, function(r) {
            if (!file.exists(r$path)) stop("`bounds_path`: no file ", r$path, call. = FALSE)
            if (identical(detected[[r$name]], r$path) && r$name %in% c("cell", "nucleus")) r$name
            else r$path
        }, "bounds_path"))
    }

    im <- .import_rows(val("load_images"), c("name", "path"), "load_images")
    im <- im[vapply(im, function(r) isTRUE(r$on), NA)]
    if (!length(im)) out["load_images"] <- list(NULL)
    else if (!identical(.import_canon(im), .import_canon(fields$load_images$default)))
        out$load_images <- .import_named(im, function(r) {
            if (!file.exists(r$path)) stop("`load_images`: no file ", r$path, call. = FALSE)
            r$path
        }, "load_images")

    al <- .import_rows(val("load_aligned_images"), c("name", "path", "alignment"),
        "load_aligned_images")
    al <- al[vapply(al, function(r) isTRUE(r$on), NA)]
    if (length(al))
        out$load_aligned_images <- .import_named(al, function(r) {
            for (p in c(r$path, r$alignment)) if (!file.exists(p))
                stop("`load_aligned_images`: no file ", p, call. = FALSE)
            c(r$path, r$alignment)
        }, "load_aligned_images")

    ft <- .import_rows(val("feat_type"), c("feat_type", "keywords"), "feat_type")
    if (!length(ft)) stop("`feat_type`: at least one row", call. = FALSE)
    kw <- lapply(ft, function(r) trimws(strsplit(r$keywords, ",", fixed = TRUE)[[1L]]))
    kw <- lapply(kw, function(k) k[nzchar(k)])
    types <- vapply(ft, `[[`, "", "feat_type")
    if (any(!nzchar(types)) || anyDuplicated(types))
        stop("`feat_type`: each row needs a name of its own", call. = FALSE)
    if (length(kw[[1L]])) stop("`feat_type`: the first row takes no keywords", call. = FALSE)
    if (length(ft) > 1L && any(lengths(kw[-1L]) == 0L))
        stop("`feat_type`: each row after the first needs keywords", call. = FALSE)
    pick <- function(rows) lapply(rows, function(r) r[c("feat_type", "keywords")])
    if (!identical(pick(ft), pick(fields$feat_type$default))) {
        out$feat_type <- types
        out$split_keyword <- kw[-1L]
    }
    out
}

# ── MERSCOPE ─────────────────────────────────────────────────────────────────

# The form for a MERSCOPE region folder (the one holding
# detected_transcripts.*): the reader's paths, its create_gobject()
# defaults, the mosaic images, and experiment.json from the region folder or
# the one above it
.import_merscope_form <- function(dir) {
    has <- function(...) any(file.exists(file.path(dir, c(...))))
    if (!has("detected_transcripts.parquet", "detected_transcripts.csv", "cell_by_gene.csv")) {
        regions <- list.dirs(dir, recursive = FALSE, full.names = FALSE)
        regions <- regions[grepl("^region_", regions)]
        if (length(regions))
            stop("choose a region folder: ", paste(regions, collapse = ", "), call. = FALSE)
    }
    x <- Giotto::importMerscope(dir)
    p <- x@paths
    fun <- x$create_gobject
    f <- formals(fun)
    def <- function(k) eval(f[[k]], environment(fun))
    path <- function(v) if (length(v) && !is.na(v[[1L]])) as.character(v[[1L]]) else ""

    path_field <- function(key, label, value, help, pick = list("file")) {
        value <- path(value)
        .import_field(key, label, "files", "path", value, help = help,
            info = .import_path_info(value), pick = pick)
    }
    bounds <- if (nzchar(path(p$cell_bound_path))) p$cell_bound_path else p$cell_bound_dir

    imgs <- .import_merscope_images(path(p$image_dir))
    images <- lapply(seq_along(imgs), function(i)
        list(name = names(imgs)[[i]], path = imgs[[i]], on = FALSE))

    fields <- list(
        path_field("transcript_path", "Transcripts", p$tx_path,
            "Transcript detections (detected_transcripts.parquet or .csv)"),
        path_field("bounds_path", "Cell boundaries", bounds,
            "cell_boundaries.parquet, or the cell_boundaries folder of per-FOV HDF5 files",
            list("file", "folder")),
        path_field("expression_path", "Cell by gene", p$expr_path,
            "Cell by gene matrix (cell_by_gene.csv)"),
        path_field("cell_metadata_path", "Cell metadata", p$cell_meta_path,
            "Cell metadata (cell_metadata.csv); loaded when Load cell metadata is on"),
        .import_field("load_images", "Images", "images", "rows", .import_rows_paths(images),
            default = list(), columns = list("name", "path"),
            help = "Mosaic images, each loaded under its name; placed with micron_to_mosaic_pixel_transform.csv"),
        .import_field("load_transcripts", "Load transcripts", "loading", "bool",
            isTRUE(def("load_transcripts"))),
        .import_field("load_expression", "Load cell by gene", "loading", "bool",
            isTRUE(def("load_expression"))),
        .import_field("load_cellmeta", "Load cell metadata", "loading", "bool",
            isTRUE(def("load_cellmeta"))),
        .import_field("score_threshold", "Score threshold", "loading", "number",
            if (!is.null(x@score_threshold)) as.numeric(x@score_threshold),
            help = "Minimum transcript_score of a transcript; empty loads all", min = 0,
            optional = TRUE),
        .import_field("split_keyword", "Negative control keywords", "loading", "text",
            paste(unlist(def("split_keyword")), collapse = ", "),
            help = paste("Features whose name holds a keyword get their own feature type",
                "(\"Blank\" as neg_probe); comma-separated"))
    )
    list(info = .import_merscope_info(dir, length(imgs)), fields = fields)
}

# Mosaic images by name: images/mosaic_<name>.tif
.import_merscope_images <- function(image_dir) {
    if (!nzchar(image_dir) || !dir.exists(image_dir)) return(list())
    files <- list.files(image_dir, pattern = "^mosaic_.*\\.tiff?$", full.names = TRUE)
    if (!length(files)) return(list())
    nm <- sub("^mosaic_", "", sub("\\.tiff?$", "", basename(files), ignore.case = TRUE))
    stats::setNames(as.list(files), make.unique(nm, sep = "_"))
}

# What experiment.json says about the run, for the page to show
.import_merscope_info <- function(dir, n_images) {
    out <- list()
    add <- function(label, value)
        if (length(value) == 1L && !is.na(value) && nzchar(as.character(value)))
            out[[length(out) + 1L]] <<- list(label = label, value = as.character(value))
    add("Region", basename(dir))
    file <- file.path(c(dir, dirname(dir)), "experiment.json")
    file <- file[file.exists(file)]
    if (length(file)) {
        e <- tryCatch(jsonlite::fromJSON(file[[1L]]), error = function(e) list())
        add("Experiment", e$experimentName)
        add("Panel", e$panelName)
        add("FOVs", if (is.numeric(e$fovCount)) format(e$fovCount, big.mark = ","))
        add("Chemistry", e$chemistryVersion)
        add("Software", e$softwareVersion)
    }
    add("Images", if (n_images) n_images)
    out
}

# The reader's arguments from `form` and the page's `values`. The boundaries'
# format follows the path: a folder is HDF5, a file parquet.
.import_merscope_args <- function(form, values) {
    fields <- stats::setNames(form$fields, vapply(form$fields, `[[`, "", "key"))
    unknown <- setdiff(names(values), names(fields))
    if (length(unknown))
        stop("unknown field: ", paste(unknown, collapse = ", "), call. = FALSE)
    val <- function(k) if (k %in% names(values)) values[[k]] else fields[[k]]$value
    out <- list()

    flag <- function(k) {
        v <- val(k)
        if (!isTRUE(v) && !isFALSE(v)) stop("`", k, "` must be true or false", call. = FALSE)
        v
    }
    loads <- c(transcript_path = "load_transcripts", expression_path = "load_expression",
        cell_metadata_path = "load_cellmeta")
    for (k in loads) {
        v <- flag(k)
        if (!identical(v, fields[[k]]$default)) out[[k]] <- v
    }
    for (k in names(loads)) {
        v <- .import_str(val(k), k)
        if (!flag(loads[[k]])) next
        if (!nzchar(v)) stop("`", k, "`: no file; give one or turn off `", loads[[k]], "`",
            call. = FALSE)
        if (!file.exists(v)) stop("`", k, "`: no file ", v, call. = FALSE)
        if (!identical(v, fields[[k]]$default)) out[[k]] <- v
    }
    if (!flag("load_transcripts") && !flag("load_expression"))
        stop("load the transcripts or the cell by gene matrix", call. = FALSE)

    b <- .import_str(val("bounds_path"), "bounds_path")
    if (!nzchar(b)) stop("`bounds_path`: no cell boundaries; give a file or folder", call. = FALSE)
    if (!file.exists(b)) stop("`bounds_path`: no file ", b, call. = FALSE)
    hdf5 <- dir.exists(b)
    if (hdf5) out$polygon_format <- "hdf5"
    found <- file.path(form$dir, if (hdf5) "cell_boundaries" else "cell_boundaries.parquet")
    if (!file.exists(found) || !identical(normalizePath(b), normalizePath(found)))
        out$bounds_path <- b

    s <- val("score_threshold")
    if (length(s)) {
        if (!is.numeric(s) || length(s) != 1L || is.na(s) || s < 0)
            stop("`score_threshold` must be empty or a number of at least 0", call. = FALSE)
        out$score_threshold <- s
    }

    kw <- trimws(strsplit(.import_str(val("split_keyword"), "split_keyword"), ",",
        fixed = TRUE)[[1L]])
    kw <- kw[nzchar(kw)]
    if (!length(kw)) stop("`split_keyword`: at least one keyword", call. = FALSE)
    def_kw <- trimws(strsplit(fields$split_keyword$default, ",", fixed = TRUE)[[1L]])
    if (!identical(kw, def_kw)) out$split_keyword <- kw

    im <- .import_rows(val("load_images"), c("name", "path"), "load_images")
    im <- im[vapply(im, function(r) isTRUE(r$on), NA)]
    if (length(im))
        out$load_images <- .import_named(im, function(r) {
            if (!file.exists(r$path)) stop("`load_images`: no file ", r$path, call. = FALSE)
            r$path
        }, "load_images")
    out
}

# ── Steps ────────────────────────────────────────────────────────────────────
# The import's checklist, from the form and the reader's arguments: list of
# list(id, label) with the ids of GiottoDisk's `giottodisk_step` conditions

.import_step_list <- function() {
    out <- list()
    list(add = function(id, label) out[[length(out) + 1L]] <<- list(id = id, label = label),
        get = function() out)
}

.import_xenium_steps <- function(form, args) {
    fields <- stats::setNames(form$fields, vapply(form$fields, `[[`, "", "key"))
    arg <- function(k, default) if (k %in% names(args)) args[[k]] else default
    on <- function(rows) Filter(function(r) !isFALSE(r$on), rows)
    s <- .import_step_list()
    if (isTRUE(arg("load_transcripts", fields$load_transcripts$default)))
        s$add("transcripts", "Transcripts")
    bounds <- if ("bounds_path" %in% names(args)) names(args$bounds_path)
        else vapply(on(fields$bounds_path$default), `[[`, "", "name")
    for (b in bounds) s$add(paste0("polygons:", b), paste("Polygons:", b))
    if (isTRUE(arg("load_expression", fields$load_expression$default)))
        s$add("expression", "Expression matrix")
    panel <- arg("gene_panel_json_path", fields$gene_panel_json_path$default)
    if (length(panel) && nzchar(panel[[1L]])) s$add("featmeta", "Gene panel")
    if (isTRUE(arg("load_cellmeta", fields$load_cellmeta$default)))
        s$add("cellmeta", "Cell metadata")
    images <- if ("load_images" %in% names(args)) names(args$load_images)
        else vapply(on(fields$load_images$default), `[[`, "", "name")
    for (i in images) s$add(paste0("image:", i), paste("Image:", i))
    for (i in names(args$load_aligned_images)) s$add(paste0("aligned:", i), paste("Aligned image:", i))
    if (!length(bounds)) s$add("spatlocs", "Cell centers")
    s$get()
}

.import_merscope_steps <- function(form, args) {
    fields <- stats::setNames(form$fields, vapply(form$fields, `[[`, "", "key"))
    arg <- function(k, default) if (k %in% names(args)) args[[k]] else default
    s <- .import_step_list()
    if (isTRUE(arg("load_transcripts", fields$load_transcripts$default)))
        s$add("transcripts", "Transcripts")
    s$add("polygons:cell", "Polygons: cell")
    if (isTRUE(arg("load_expression", fields$load_expression$default)))
        s$add("expression", "Cell by gene")
    if (isTRUE(arg("load_cellmeta", fields$load_cellmeta$default)))
        s$add("cellmeta", "Cell metadata")
    for (i in names(args$load_images)) s$add(paste0("image:", i), paste("Image:", i))
    s$get()
}

# Rows from the page: a list of lists with character `cols`, and `on`
.import_rows <- function(rows, cols, key) {
    if (is.null(rows)) return(list())
    if (!is.list(rows)) stop("`", key, "` must be a list of rows", call. = FALSE)
    lapply(rows, function(r) {
        if (!is.list(r)) stop("`", key, "` must be a list of rows", call. = FALSE)
        out <- lapply(stats::setNames(cols, cols), function(k) .import_str(r[[k]], key))
        out$on <- if (is.null(r$on)) TRUE else isTRUE(r$on)
        out
    })
}

# Rows by name, through `value`; names must be given and differ
.import_named <- function(rows, value, key) {
    nm <- vapply(rows, `[[`, "", "name")
    if (any(!nzchar(nm)) || anyDuplicated(nm))
        stop("`", key, "`: each row needs a name of its own", call. = FALSE)
    stats::setNames(lapply(rows, value), nm)
}

# Rows without what the page adds (path info), to compare
.import_canon <- function(rows) lapply(rows, function(r)
    r[intersect(c("name", "path", "alignment", "feat_type", "keywords", "on"), names(r))])

.import_str <- function(v, key) {
    if (is.null(v)) return("")
    if (!is.character(v) || length(v) != 1L || is.na(v))
        stop("`", key, "` must be text", call. = FALSE)
    trimws(v)
}

# ── Project ──────────────────────────────────────────────────────────────────

# Paths of cloud-synced folders a project must not go in
.cloud_synced <- function(path) {
    grepl(paste0("(/Library/CloudStorage/|/Library/Mobile Documents/|[/\\\\]OneDrive",
        "|[/\\\\]Dropbox[/\\\\]|[/\\\\]Google Drive[/\\\\]|[/\\\\]iCloud Drive[/\\\\])"),
        paste0(path, "/"), ignore.case = TRUE)
}

# The folder imported projects go in: preference `import_dir`, else
# `fallback`; NULL for neither
.import_base <- function(fallback = NULL) {
    pref <- .lens_pref("import_dir")
    if (nzchar(pref)) return(path.expand(pref))
    fallback
}

# A project name from the dataset folder: the folder's name, or its parent's
# for a folder named `outs`, in letters, digits, '.', '_' and '-'
.import_project_name <- function(dir) {
    name <- basename(dir)
    if (tolower(name) == "outs") name <- basename(dirname(dir))
    name <- gsub("^[._-]+|_+$", "", gsub("[^A-Za-z0-9._-]+", "_", name))
    if (nzchar(name)) name else "giotto_project"
}

# `<base>/<project name>`, with `_2`, `_3`... when taken; "" without `base`
.import_default_project <- function(dir, base) {
    if (is.null(base)) return("")
    name <- .import_project_name(dir)
    path <- file.path(base, name)
    i <- 1L
    while (file.exists(path) && length(list.files(path, all.files = TRUE, no.. = TRUE))) {
        i <- i + 1L
        path <- file.path(base, paste0(name, "_", i))
    }
    path
}

# The project a dataset is imported into: absolute; a new folder, an empty
# one or a GiottoDisk project without snapshots, that can be written; not
# cloud-synced. `empty`: only a new or empty folder.
.import_project_check <- function(path, site, empty = FALSE) {
    if (is.character(path) && length(path) == 1L && !is.na(path) && !nzchar(trimws(path)))
        stop("[", site, "] give a folder for the new project, or set preference `import_dir` ",
            "(lens_preferences(import_dir = ) or the viewer's Preferences)", call. = FALSE)
    if (!is.character(path) || length(path) != 1L || is.na(path))
        stop("[", site, "] `project` must be a folder path", call. = FALSE)
    path <- normalizePath(path.expand(trimws(path)), mustWork = FALSE)
    if (.cloud_synced(path))
        stop("[", site, "] ", path, " is in a cloud-synced folder; choose a local one",
            call. = FALSE)
    if (file.exists(path)) {
        if (!dir.exists(path)) stop("[", site, "] ", path, " is a file", call. = FALSE)
        if (length(list.files(path, all.files = TRUE, no.. = TRUE))) {
            if (empty || !file.exists(file.path(path, "giottodir.json")))
                stop("[", site, "] ", path, " is not empty; choose a new or empty folder",
                    call. = FALSE)
            if (length(.project_snapshots(.project_source(path, site))))
                stop("[", site, "] ", path, " already holds a dataset; one dataset per ",
                    "project for now", call. = FALSE)
        }
        if (file.access(path, 2L) != 0L) stop("[", site, "] cannot write in ", path, call. = FALSE)
        return(path)
    }
    parent <- dirname(path)
    if (!dir.exists(parent)) stop("[", site, "] no folder ", parent, call. = FALSE)
    if (file.access(parent, 2L) != 0L)
        stop("[", site, "] cannot write in ", parent, call. = FALSE)
    path
}

.import_snapshot_check <- function(name, site) {
    if (!is.character(name) || length(name) != 1L || is.na(name) ||
            !grepl("^[A-Za-z0-9][A-Za-z0-9._-]*$", name))
        stop("[", site, "] `snapshot` must be a name of letters, digits, '.', '_' or '-'",
            call. = FALSE)
    name
}

# Arguments given to import_dataset(): names of the reader's arguments
.import_args_check <- function(spec, args, site) {
    if (!length(args)) return(list())
    ok <- setdiff(names(formals(getExportedValue("Giotto", spec$fun))),
        c(spec$dir_arg, "backend", "verbose"))
    nm <- names(args)
    if (is.null(nm) || any(!nzchar(nm)))
        stop("[", site, "] the reader's arguments must be named", call. = FALSE)
    bad <- setdiff(nm, ok)
    if (length(bad))
        stop("[", site, "] not an argument of Giotto::", spec$fun, "(): ",
            paste(bad, collapse = ", "), call. = FALSE)
    args
}

# The R code of an import; "<project folder>" while none is given
.import_code <- function(spec, dir, args, project, snapshot, description) {
    r <- function(v) paste(deparse(v, width.cutoff = 500L), collapse = "")
    if (!nzchar(project)) project <- "<project folder>"
    a <- c(sprintf("%s = %s", spec$dir_arg, r(dir)),
        if (length(args)) sprintf("%s = %s", names(args), vapply(args, r, "")),
        "backend = src")
    paste(c(
        sprintf("GiottoDisk::setArtifactDumpDir(%s)", r(project)),
        sprintf("src <- GiottoDisk::sourceCreate(%s)", r(project)),
        sprintf("g <- Giotto::%s(\n    %s\n)", spec$fun, paste(a, collapse = ",\n    ")),
        sprintf("GiottoDisk::snapshotSave(src, g, name = %s%s%s)", r(snapshot),
            if (!is.null(description)) paste0(", description = ", r(description)) else "",
            if (!is.null(spec$platform)) paste0(", extra = list(platform = ", r(spec$platform), ")")
            else "")
    ), collapse = "\n")
}

# What a project folder holds before an import: NULL for a folder the import
# creates; else its entries and the bytes of its giottodir.json
.import_project_state <- function(path) {
    if (!dir.exists(path)) return(NULL)
    json <- file.path(path, "giottodir.json")
    list(files = list.files(path, all.files = TRUE, no.. = TRUE),
        json = if (file.exists(json)) readBin(json, "raw", file.size(json)))
}

# After a failed or cancelled import: the project folder it created, or what
# it added to the folder it was given (`before`, .import_project_state()),
# with giottodir.json as it was
.import_cleanup <- function(path, before) {
    if (!dir.exists(path)) return(invisible())
    if (is.null(before)) {
        unlink(path, recursive = TRUE)
        return(invisible())
    }
    added <- setdiff(list.files(path, all.files = TRUE, no.. = TRUE), before$files)
    unlink(file.path(path, added), recursive = TRUE)
    if (!is.null(before$json)) writeBin(before$json, file.path(path, "giottodir.json"))
    invisible()
}

# ── Daemon side (a job in a daemon of its own, jobs.R) ───────────────────────

# Import into the project at `project`: a checklist of `steps` (list of
# list(id, label), the reader's), between "Create the project" and "Save the
# snapshot". GiottoDisk's `giottodisk_step` conditions start and end the
# reader's steps; tilework's progressr updates count the running step's
# tiles; the reader's messages are the log and the job's progress text.
.jw_import <- function(fun, args, project, snapshot, description, threads, method,
                       steps = list(), platform = NULL) {
    options(giotto.cores = threads, giotto.no_python_warn = TRUE, progressr.enable = TRUE)
    tr <- .lens_step_tracker(c(list(list(id = "project", label = "Create the project")), steps,
        list(list(id = "snapshot", label = "Save the snapshot"))))
    n <- 0L
    note <- function(text) {
        text <- trimws(gsub("\\s+", " ", text))
        n <<- n + 1L
        .lens_progress(n, 0, text)
        tr$log(text)
    }
    if (requireNamespace("progressr", quietly = TRUE)) {
        counter <- function(...) {
            update <- function(config, state, progression, ...) tr$count(state$step, config$max_steps)
            progressr::make_progression_handler("lens", list(initiate = update, update = update,
                finish = update), intrusiveness = 0, ...)
        }
        progressr::handlers(counter)
    }
    withCallingHandlers({
        tr$set("project", state = "running")
        GiottoDisk::setArtifactDumpDir(project, verbose = FALSE)
        src <- GiottoDisk::sourceCreate(project)
        tr$set("project", state = "done")
        reader <- getExportedValue("Giotto", fun)
        g <- withCallingHandlers(do.call(reader, c(args, list(backend = src, verbose = TRUE))),
            giottodisk_step = function(s) tr$step(s$id, s$label, s$state),
            message = function(m) {
                note(conditionMessage(m))
                invokeRestart("muffleMessage")
            })
        tr$set("snapshot", state = "running")
        suppressMessages(GiottoDisk::snapshotSave(src, g, name = snapshot, keep = TRUE,
            creator = "GiottoLens", description = description, method = method,
            extra = if (!is.null(platform)) list(platform = platform), verbose = FALSE))
        tr$set("snapshot", state = "done")
    }, error = function(e) tr$finish(FALSE))
    tr$finish(TRUE)
    list(path = normalizePath(project), name = snapshot)
}
