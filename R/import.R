# ── Importing a dataset into a GiottoDisk project (adr/0035, adr/0038) ─────
#
# The page asks R to detect a platform's output folder (`import_detect`): R
# creates Giotto's reader for it, without a backend, and answers a form, one
# field per argument of the platform's createGiotto*Object() (or of its
# import*() and create_gobject()), filled from the reader's paths and its
# create_gobject() defaults. The page sends the edited
# values back (`import_run`); R passes the reader only the arguments whose
# value differs from the reader's default, and runs the import as a job in a
# daemon of its own (.jw_import()). Every path from the page was picked in a
# dialog R opened (`browse`, R/projects.R) or is in the form R detected; R
# refuses any other before it reads it.

# Platforms: the reader's create function in Giotto, its folder argument, the
# form and the arguments from the form's values. `reader`: Giotto's import
# function, called with `backend` and the arguments in `reader_args`; the
# others go to its create_gobject(). Used instead of `fun`.
.import_platforms <- function() list(
    xenium = list(label = "Xenium", fun = "createGiottoXeniumObject", dir_arg = "xenium_dir",
        form = .import_xenium_form, args = .import_xenium_args, steps = .import_xenium_steps),
    merscope = list(label = "MERSCOPE", fun = "createGiottoMerscopeObject",
        dir_arg = "merscope_dir", form = .import_merscope_form, args = .import_merscope_args,
        steps = .import_merscope_steps),
    atera = list(label = "Atera", fun = "createGiottoAteraObject", dir_arg = "atera_dir",
        form = .import_atera_form, args = .import_xenium_args, steps = .import_no_steps),
    cosmx = list(label = "CosMx", fun = "createGiottoCosMxObject", dir_arg = "cosmx_dir",
        form = .import_cosmx_form, args = .import_cosmx_args, steps = .import_no_steps),
    visium = list(label = "Visium", reader = "importVisium", dir_arg = "visium_dir",
        reader_args = c("expression_source", "feature_id_type"),
        dir = .import_visium_dir, form = .import_visium_form, args = .import_visium_args,
        steps = .import_no_steps),
    visiumhd = list(label = "Visium HD", reader = "importVisiumHD", dir_arg = "visiumhd_dir",
        reader_args = c("bin", "expression_source", "tissue_only"),
        dir = .import_visiumhd_dir, form = .import_visiumhd_form, args = .import_visiumhd_args, steps = .import_no_steps),
    stereoseq = list(label = "Stereo-seq", reader = "importStereoSeq", dir_arg = "stereoseq_dir",
        reader_args = c("type", "bin_size"),
        form = .import_stereoseq_form, args = .import_stereoseq_args, steps = .import_no_steps)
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
# `into`: the project imported into, whose snapshot names the default
# snapshot name avoids; NULL for a new project.
.import_detect <- function(platform, dir, base, site, options = NULL, into = NULL) {
    spec <- .import_spec(platform, site)
    dir <- .import_dir_check(dir, site)
    if (is.function(spec$dir)) dir <- spec$dir(dir)
    options <- .import_options_check(spec, options, site)
    notes <- character()
    op <- options(giotto.no_python_warn = TRUE)
    on.exit(options(op), add = TRUE)
    form <- tryCatch(withCallingHandlers(do.call(spec$form, c(list(dir), options)),
        warning = function(w) {
            notes <<- c(notes, trimws(conditionMessage(w)))
            invokeRestart("muffleWarning")
        },
        message = function(m) {
            notes <<- c(notes, trimws(gsub("\\s+", " ", conditionMessage(m))))
            invokeRestart("muffleMessage")
        }), error = function(e)
            stop("[", site, "] Giotto could not read ", dir, ": ", conditionMessage(e), call. = FALSE))
    sample <- .import_sample(spec$platform, dir)
    project <- .import_default_project(dir, base, sample$name)
    out <- c(list(platform = spec$platform, label = spec$label, dir = dir, options = options), form,
        list(notes = as.list(unique(notes)), name = sample$name, name_source = sample$source,
            description = sample$description, details = sample$details, project = project,
            snapshot = .import_snapshot_default(into)))
    # What stops an import with the values as detected
    args <- tryCatch(spec$args(out, list()), error = function(e) e)
    if (inherits(args, "error")) {
        out$problem <- conditionMessage(args)
        args <- list()
    }
    out$code <- .import_code(spec, dir, args, into %||% project, out$snapshot, NULL,
        new = is.null(into))
    out
}

# The detection options for `spec`'s form: named values of the form's
# arguments after `dir`, each one string, number or logical. An empty named
# list for none.
.import_options_check <- function(spec, options, site) {
    if (is.null(options) || !length(options)) return(stats::setNames(list(), character()))
    ok <- setdiff(names(formals(spec$form)), "dir")
    if (!is.list(options) || is.null(names(options)) || !all(names(options) %in% ok))
        stop("[", site, "] `options` must be named by the form's options: ",
            if (length(ok)) paste(ok, collapse = ", ") else "none", call. = FALSE)
    for (k in names(options)) {
        v <- options[[k]]
        if (!is.atomic(v) || length(v) != 1L || is.na(v))
            stop("[", site, "] option `", k, "` must be one value", call. = FALSE)
    }
    options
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

# A choice field's choices from `x`, labels named by their values
.import_choices <- function(x) lapply(names(x), function(v) list(value = v, label = x[[v]]))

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

    for (k in intersect(c("transcript_path", "expression_path", "cell_metadata_path",
            "gene_panel_json_path"), names(fields))) {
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

    c(out, .import_feat_type_args(val("feat_type"), fields$feat_type$default))
}

# `feat_type` and `split_keyword` from the rows of a feature types field, when
# they differ from `default`
.import_feat_type_args <- function(rows, default) {
    ft <- .import_rows(rows, c("feat_type", "keywords"), "feat_type")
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
    if (identical(pick(ft), pick(default))) return(list())
    list(feat_type = types, split_keyword = kw[-1L])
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

# ── Shared by Atera, CosMx, Visium HD and Stereo-seq ─────────────────────────

# A GiottoDisk project at `path`, for a reader that needs a backend
.import_detect_backend <- function(path) suppressMessages(GiottoDisk::sourceCreate(path))

# A path field: the first of `value`, with its status
.import_path_field <- function(key, label, value, help, pick = list("file"), group = "files") {
    value <- if (length(value) && !is.na(value[[1L]])) as.character(value[[1L]]) else ""
    .import_field(key, label, group, "path", value, help = help,
        info = .import_path_info(value), pick = pick)
}

# Run details for the page: list(label, value) from pairs; empty values dropped
.import_info <- function(...) {
    x <- list(...)
    out <- list()
    for (k in names(x)) {
        v <- x[[k]]
        if (length(v) == 1L && !is.na(v) && nzchar(as.character(v)))
            out[[length(out) + 1L]] <- list(label = k, value = as.character(v))
    }
    out
}

# The arguments of the path, bool, number, choice and text fields of `form` from the
# page's `values`, where they differ from the field's default. A path is
# checked when given; `need`: the path fields that must be given.
.import_scalar_args <- function(form, values, need = character()) {
    fields <- stats::setNames(form$fields, vapply(form$fields, `[[`, "", "key"))
    unknown <- setdiff(names(values), names(fields))
    if (length(unknown))
        stop("unknown field: ", paste(unknown, collapse = ", "), call. = FALSE)
    out <- list()
    for (f in fields) {
        k <- f$key
        v <- if (k %in% names(values)) values[[k]] else f$value
        switch(f$type,
            bool = if (!isTRUE(v) && !isFALSE(v))
                stop("`", k, "` must be true or false", call. = FALSE),
            number = if (!is.numeric(v) || length(v) != 1L || is.na(v) ||
                    (!is.null(f$min) && v < f$min))
                stop("`", k, "` must be a number", if (!is.null(f$min))
                    paste(" of at least", f$min), call. = FALSE),
            choice = {
                ok <- unlist(lapply(f$choices, `[[`, "value"))
                if (length(v) != 1L || !isTRUE(v %in% ok))
                    stop("`", k, "` must be one of ", paste(ok, collapse = ", "), call. = FALSE)
            },
            text = v <- .import_str(v, k),
            path = {
                v <- .import_str(v, k)
                if (!nzchar(v) && k %in% need)
                    stop("`", k, "`: no file; give one", call. = FALSE)
                if (nzchar(v) && !file.exists(v)) stop("`", k, "`: no file ", v, call. = FALSE)
            },
            next)
        if (!identical(v, f$default) && !(is.numeric(v) && isTRUE(all.equal(v, f$default))))
            out[[k]] <- v
    }
    out
}

# Rows of named paths, as given to a reader: a row's `keyword` where its path
# is the one detected for it, else its path. NULL for none on.
.import_named_paths <- function(rows, detected, key) {
    rows <- .import_rows(rows, c("name", "path"), key)
    rows <- rows[vapply(rows, function(r) isTRUE(r$on), NA)]
    if (!length(rows)) return(NULL)
    .import_named(rows, function(r) {
        if (!file.exists(r$path)) stop("`", key, "`: no file ", r$path, call. = FALSE)
        if (identical(detected[[r$name]], r$path)) r$name else r$path
    }, key)
}

.import_no_steps <- function(form, args) list()

# ── Atera ────────────────────────────────────────────────────────────────────

# The form for an Atera output folder: the reader's paths and
# createGiottoAteraObject()'s defaults, as the Xenium form
.import_atera_form <- function(dir) {
    tmp <- tempfile("lens_detect")
    on.exit(unlink(tmp, recursive = TRUE), add = TRUE)
    x <- Giotto::importAtera(dir, backend = .import_detect_backend(tmp))
    p <- x@paths
    fun <- Giotto::createGiottoAteraObject
    f <- formals(fun)
    def <- function(k) eval(f[[k]], environment(fun))

    cells <- p$cells_path %||% ""
    bounds <- lapply(names(def("bounds_path")), function(n)
        list(name = n, path = cells, on = nzchar(cells)))
    imgs <- p$img_paths %||% list()
    images <- lapply(seq_along(imgs), function(i)
        list(name = names(imgs)[[i]], path = imgs[[i]], on = TRUE))
    images_default <- if (identical(def("load_images"), "focus")) images else list()

    ft <- def("feat_type")
    sk <- def("split_keyword")
    feat <- c(list(list(feat_type = ft[[1L]], keywords = "")), lapply(seq_along(sk), function(i)
        list(feat_type = ft[[i + 1L]], keywords = paste(sk[[i]], collapse = ", "))))

    fields <- list(
        .import_path_field("transcript_path", "Transcripts", p$tx_path,
            "Transcript detections (transcripts.zarr.zip)", list("file", "folder")),
        .import_field("bounds_path", "Boundaries", "files", "rows",
            .import_rows_paths(bounds), columns = list("name", "path"),
            help = "Polygon sets from cells.zarr.zip, each loaded as a spatial unit of its name"),
        .import_path_field("expression_path", "Expression matrix", p$expr_path,
            "Cell feature matrix (cell_feature_matrix.zarr.zip)", list("file", "folder")),
        .import_path_field("cell_metadata_path", "Cell metadata", cells,
            "Cell metadata (cells.zarr.zip); loaded when Load cell metadata is on",
            list("file", "folder")),
        .import_field("load_images", "Images", "images", "rows", .import_rows_paths(images),
            default = images_default, columns = list("name", "path"),
            help = "Morphology images (morphology_2d), each loaded under its name"),
        .import_field("load_aligned_images", "Aligned images", "images", "rows",
            .import_rows_paths(.import_find_aligned(dir), c("path", "alignment")),
            default = list(), columns = list("name", "path", "alignment"),
            help = "Images with an alignment matrix CSV, such as a post-run H&E"),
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
    list(info = .import_atera_info(p$experiment_path %||% "", x@micron), fields = fields)
}

# What experiment.spatial says about the run, for the page to show
.import_atera_info <- function(file, micron) {
    e <- if (nzchar(file) && file.exists(file))
        tryCatch(jsonlite::fromJSON(file), error = function(e) list()) else list()
    num <- function(v) if (is.numeric(v) && length(v) == 1L) format(v, big.mark = ",")
    .import_info(Run = e$run_name, Region = e$region_name, Chemistry = e$chemistry_version,
        Targets = num(e$total_num_targets), Cells = num(e$num_cells),
        Software = e$analysis_sw_version,
        `Pixel size` = if (length(micron)) paste(signif(micron, 4), "\u00b5m"))
}

# ── CosMx ────────────────────────────────────────────────────────────────────

# The form for a CosMx flat file export: the reader's paths and
# createGiottoCosMxObject()'s defaults, with the expression matrix loaded.
# The feature types are set from the control probe names in the expression
# matrix's header.
.import_cosmx_form <- function(dir) {
    x <- Giotto::importCosMx(dir)
    p <- x@paths
    fun <- Giotto::createGiottoCosMxObject
    f <- formals(fun)
    def <- function(k) eval(f[[k]], environment(fun))

    imgs <- list(composite = p$composite_img_dir, overlay = p$overlay_img_dir)
    imgs <- imgs[vapply(imgs, function(v) length(v) == 1L && dir.exists(v), NA)]
    images <- lapply(names(imgs), function(n) list(name = n, path = imgs[[n]], on = TRUE))

    ft <- def("feat_type")
    sk <- def("split_keyword")
    row <- function(type, kw) list(feat_type = type, keywords = paste(kw, collapse = ", "))
    feat_default <- c(list(row(ft[[1L]], "")),
        lapply(seq_along(sk), function(i) row(ft[[i + 1L]], sk[[i]])))
    feat <- .import_cosmx_feat(path = p$expr_path %||% "", default = feat_default)

    fields <- list(
        .import_path_field("transcript_path", "Transcripts", p$tx_path,
            "Transcript detections (*_tx_file.csv.gz)"),
        .import_path_field("expression_path", "Expression matrix", p$expr_path,
            "Cell by feature matrix (*_exprMat_file.csv.gz)"),
        .import_path_field("metadata_path", "Cell metadata", p$meta_path,
            "Cell metadata (*_metadata_file.csv.gz); loaded when Load cell metadata is on"),
        .import_field("load_images", "Images", "images", "rows", .import_rows_paths(images),
            columns = list("name", "path"),
            help = "CellComposite and CellOverlay image folders, each loaded under its name"),
        .import_field("load_transcripts", "Load transcripts", "loading", "bool",
            isTRUE(def("load_transcripts"))),
        .import_field("load_expression", "Load expression matrix", "loading", "bool",
            TRUE, default = isTRUE(def("load_expression")),
            help = "The exprMat_file, as the cells' raw expression"),
        .import_field("load_cellmeta", "Load cell metadata", "loading", "bool",
            isTRUE(def("load_cellmeta"))),
        .import_field("version", "Version", "loading", "choice", def("version"),
            help = "Export format of the files; Legacy for the NSCLC dataset",
            choices = .import_choices(c(default = "Default", v6 = "v6", legacy = "Legacy"))),
        .import_field("feat_type", "Feature types", "loading", "rows", feat,
            default = feat_default, columns = list("feat_type", "keywords"),
            help = paste("Features whose name matches a row's keywords get its feature type;",
                "the first row takes the others"))
    )
    fov <- p$shifts_path %||% ""
    n_fov <- if (nzchar(fov) && file.exists(fov))
        tryCatch(length(readLines(fov, warn = FALSE)) - 1L, error = function(e) NULL)
    list(info = .import_info(Slide = x@slide, FOVs = n_fov,
        Polygons = if (length(p$poly_path)) basename(p$poly_path)), fields = fields)
}

# Feature type rows from the control probe names in the header of the
# expression matrix at `path`: negprobes for "Negative" or "NegPrb",
# falsecode for "SystemControl" or "FalseCode"; `default` when none
.import_cosmx_feat <- function(path, default) {
    if (!nzchar(path) || !file.exists(path)) return(default)
    head <- tryCatch(strsplit(readLines(path, n = 1L, warn = FALSE), ",", fixed = TRUE)[[1L]],
        error = function(e) character())
    has <- function(prefix) any(startsWith(head, prefix))
    neg <- c("Negative", "NegPrb")[c(has("Negative"), has("NegPrb"))]
    false <- c("SystemControl", "FalseCode")[c(has("SystemControl"), has("FalseCode"))]
    if (!length(neg) && !length(false)) return(default)
    row <- function(type, kw) list(feat_type = type, keywords = paste(kw, collapse = ", "))
    c(list(row("rna", "")), if (length(neg)) list(row("negprobes", neg)),
        if (length(false)) list(row("falsecode", false)))
}

# The reader's arguments from `form` and the page's `values`
.import_cosmx_args <- function(form, values) {
    fields <- stats::setNames(form$fields, vapply(form$fields, `[[`, "", "key"))
    val <- function(k) if (k %in% names(values)) values[[k]] else fields[[k]]$value
    scalar <- form
    scalar$fields <- Filter(function(f) f$type != "rows", form$fields)
    out <- .import_scalar_args(scalar, values[setdiff(names(values),
        c("load_images", "feat_type"))])
    loads <- c(transcript_path = "load_transcripts", expression_path = "load_expression",
        metadata_path = "load_cellmeta")
    for (k in names(loads)) {
        v <- .import_str(val(k), k)
        if (isTRUE(val(loads[[k]])) && !nzchar(v))
            stop("`", k, "`: no file; give one or turn off `", loads[[k]], "`", call. = FALSE)
        if (!isTRUE(val(loads[[k]]))) out[[k]] <- NULL
    }
    if (!isTRUE(val("load_transcripts")) && !isTRUE(val("load_expression")))
        stop("load the transcripts or the expression matrix", call. = FALSE)

    detected <- stats::setNames(lapply(fields$load_images$value, `[[`, "path"),
        vapply(fields$load_images$value, `[[`, "", "name"))
    im <- .import_named_paths(val("load_images"), detected, "load_images")
    if (!identical(im, .import_named_paths(fields$load_images$value, detected, "load_images")))
        out["load_images"] <- list(im)
    c(out, .import_feat_type_args(val("feat_type"), fields$feat_type$default))
}

# ── Visium ───────────────────────────────────────────────────────────────────

# The Visium folder read: `dir`, or its `outs` folder when `dir` has no
# `spatial` folder and `outs` has one
.import_visium_dir <- function(dir) {
    outs <- file.path(dir, "outs")
    if (!dir.exists(file.path(dir, "spatial")) && dir.exists(file.path(outs, "spatial")))
        return(normalizePath(outs))
    dir
}

# The form for a Visium Space Ranger `outs` folder: importVisium()'s arguments
# and its create_gobject() defaults
.import_visium_form <- function(dir) {
    tmp <- tempfile("lens_detect")
    on.exit(unlink(tmp, recursive = TRUE), add = TRUE)
    x <- Giotto::importVisium(dir, backend = .import_detect_backend(tmp))
    fun <- x$create_gobject
    f <- formals(fun)
    def <- function(k) eval(f[[k]], environment(fun))
    imp <- formals(Giotto::importVisium)

    bool <- function(key, label, help = NULL)
        .import_field(key, label, "loading", "bool", isTRUE(def(key)), help = help)
    fields <- list(
        .import_field("expression_source", "Expression", "loading", "choice",
            x@expression_source, default = eval(imp$expression_source)[[1L]],
            help = "raw_feature_bc_matrix (every spot) or filtered_feature_bc_matrix (spots under tissue)",
            choices = .import_choices(c(raw = "Raw", filtered = "Filtered"))),
        .import_field("feature_id_type", "Feature IDs", "loading", "choice",
            x@feature_id_type, default = eval(imp$feature_id_type)[[1L]],
            help = "Gene names or Ensembl IDs as feature IDs",
            choices = .import_choices(c(symbol = "Gene symbols", ensembl = "Ensembl IDs"))),
        bool("load_expression", "Load expression matrix"),
        bool("load_metadata", "Load spot metadata", "in_tissue, array_row and array_col"),
        bool("load_image", "Load image", "The hires tissue image"),
        bool("load_polygons", "Spot polygons",
            "A circle of the spot diameter per spot; without them spots are drawn as hexagons")
    )
    list(info = .import_visium_info(dir, x@paths), fields = fields)
}

# What the run's files say, for the page to show: metrics_summary.csv and the
# spot positions
.import_visium_info <- function(dir, paths) {
    m <- file.path(dir, "metrics_summary.csv")
    m <- if (file.exists(m)) tryCatch(utils::read.csv(m, check.names = FALSE),
        error = function(e) NULL)
    val <- function(k) if (!is.null(m) && k %in% names(m)) m[[k]][[1L]]
    num <- function(v) if (is.numeric(v) && length(v) == 1L) format(round(v), big.mark = ",")
    pos <- paths$positions_path
    n <- if (length(pos) && file.exists(pos))
        tryCatch(length(readLines(pos, warn = FALSE)) - 1L, error = function(e) NULL)
    .import_info(Sample = val("Sample ID"), Spots = num(n),
        `Spots under tissue` = num(val("Number of Spots Under Tissue")),
        `Median genes per spot` = num(val("Median Genes per Spot")),
        `Median UMIs per spot` = num(val("Median UMI Counts per Spot")))
}

.import_visium_args <- function(form, values) .import_scalar_args(form, values)

# ── Visium HD ────────────────────────────────────────────────────────────────

# The Visium HD folder read: `binned_outputs` in `dir` or in its `outs`
# folder, else `dir`
.import_visiumhd_dir <- function(dir) {
    bo <- file.path(c(dir, file.path(dir, "outs")), "binned_outputs")
    bo <- bo[dir.exists(bo)]
    if (length(bo)) normalizePath(bo[[1L]]) else dir
}

# The form for a Visium HD folder (`binned_outputs` or one `square_*um`
# folder; .import_visiumhd_dir()): importVisiumHD()'s arguments and its
# create_gobject() defaults
.import_visiumhd_form <- function(dir) {
    tmp <- tempfile("lens_detect")
    on.exit(unlink(tmp, recursive = TRUE), add = TRUE)
    x <- Giotto::importVisiumHD(dir, backend = .import_detect_backend(tmp))
    fun <- x$create_gobject
    f <- formals(fun)
    def <- function(k) eval(f[[k]], environment(fun))
    imp <- formals(Giotto::importVisiumHD)

    bool <- function(key, label, help = NULL)
        .import_field(key, label, "loading", "bool", isTRUE(def(key)), help = help)
    sizes <- sort(union(.import_visiumhd_sizes(dir), as.integer(x@bin)))
    fields <- list(
        .import_field("bin", "Bin size", "loading", "choice", as.numeric(x@bin),
            default = as.numeric(eval(imp$bin)),
            help = "The square_<size>um folder read",
            choices = lapply(sizes, function(s) list(value = s, label = paste(s, "\u00b5m")))),
        .import_field("expression_source", "Expression", "loading", "choice",
            x@expression_source, default = eval(imp$expression_source),
            help = "raw_feature_bc_matrix or filtered_feature_bc_matrix of the bin folder",
            choices = .import_choices(c(raw = "Raw", filtered = "Filtered"))),
        .import_field("tissue_only", "Tissue only", "loading", "bool", isTRUE(x@tissue_only),
            default = isTRUE(eval(imp$tissue_only)), help = "Only bins under tissue"),
        bool("load_expression", "Load expression matrix"),
        bool("load_image", "Load image", "The hires tissue image"),
        bool("load_transcripts", "Load transcripts",
            "2 \u00b5m bins as points, one per transcript count; not shown in the viewer"),
        bool("create_tessellated_polys", "Hexagon polygons",
            "A hexagon grid over the bins, as its own spatial unit")
    )
    binpath <- if (length(x@paths$binpath)) as.character(x@paths$binpath[[1L]]) else ""
    list(info = .import_visiumhd_info(dir, binpath), fields = fields)
}

# The bin sizes of the square_<size>um folders in `dir`'s binned_outputs
# (.import_visiumhd_dir()); 2, 8 and 16 when there are none
.import_visiumhd_sizes <- function(dir) {
    bins <- list.files(.import_visiumhd_dir(dir), pattern = "^square_\\d+um$")
    if (!length(bins)) return(c(2L, 8L, 16L))
    sort(as.integer(sub("^square_0*(\\d+)um$", "\\1", bins)))
}

# The bin folders found and the bin folder read, for the page to show. `dir`:
# `binned_outputs`, the outs folder, the output folder holding it, or a bin
# folder's parent
.import_visiumhd_info <- function(dir, binpath) {
    bo <- .import_visiumhd_dir(dir)
    dir <- if (basename(bo) == "binned_outputs") dirname(bo) else bo
    bins <- list.files(bo, pattern = "^square_\\d+um$")
    sf <- file.path(binpath, "spatial", "scalefactors_json.json")
    s <- if (nzchar(binpath) && file.exists(sf))
        tryCatch(jsonlite::fromJSON(sf), error = function(e) list()) else list()
    sizes <- sort(as.integer(sub("^square_0*(\\d+)um$", "\\1", bins)))
    .import_info(Bins = if (length(sizes)) paste(paste(sizes, collapse = ", "), "\u00b5m"),
        Folder = if (nzchar(binpath)) basename(binpath),
        `Microns per pixel` = if (is.numeric(s$microns_per_pixel))
            signif(s$microns_per_pixel, 4),
        Segmentation = if (dir.exists(file.path(dir, "segmented_outputs"))) "segmented_outputs")
}

.import_visiumhd_args <- function(form, values) {
    out <- .import_scalar_args(form, values)
    if ("bin" %in% names(out)) out$bin <- as.integer(out$bin)
    out
}

# ── Stereo-seq ───────────────────────────────────────────────────────────────

# The form for a Stereo-seq SAW output folder: importStereoSeq()'s arguments
# and its create_gobject() defaults, for `type` ("bin" or "cell"; the
# reader's default when the folder has its .gef, else the type it has)
.import_stereoseq_form <- function(dir, type = NULL) {
    tmp <- tempfile("lens_detect")
    on.exit(unlink(tmp, recursive = TRUE), add = TRUE)
    imp <- formals(Giotto::importStereoSeq)
    type_default <- eval(imp$type)[[1L]]
    types <- .import_stereoseq_types(dir)
    if (is.null(type))
        type <- if (type_default %in% types || !length(types)) type_default else types[[1L]]
    if (!type %in% c("bin", "cell"))
        stop("`type` must be \"bin\" or \"cell\"", call. = FALSE)
    x <- Giotto::importStereoSeq(dir, type = type, backend = .import_detect_backend(tmp))
    p <- x@paths
    fun <- x$create_gobject
    f <- formals(fun)
    def <- function(k) eval(f[[k]], environment(fun))
    bin <- identical(x@type, "bin")

    bool <- function(key, label, help = NULL)
        .import_field(key, label, "loading", "bool", isTRUE(def(key)), help = help)
    type_labels <- c(bin = "Square bins", cell = "Cell bins")
    fields <- list(
        .import_path_field("gef_path", "Expression", p$gef_path,
            if (bin) "Binned .gef (feature_expression/)" else "Cell bin .gef (feature_expression/)"),
        .import_path_field("image_path", "Image", p$image_dir,
            "Registered image (*_regist.tif)", group = "images"),
        if (bin) .import_path_field("mask_path", "Tissue mask", p$mask_path,
            "Tissue mask (*_mask.tif)", group = "images"),
        .import_field("type", "Type", "loading", "choice", x@type, default = type_default,
            help = "Square bins of the binned .gef, or SAW's cells of the cell bin .gef",
            choices = lapply(union(types, x@type), function(t)
                list(value = t, label = type_labels[[t]])),
            redetect = TRUE),
        if (bin) .import_field("bin_size", "Bin size", "loading", "choice", x@bin_size,
            default = eval(imp$bin_size), help = "The .gef's bin level read",
            choices = .import_stereoseq_sizes(p$gef_path, x@bin_size)),
        bool("load_expression", "Load expression matrix"),
        if (!bin) bool("load_polygons", "Load polygons", "Cell outlines of the cell bin .gef"),
        bool("load_image", "Load image"),
        if (bin) bool("load_mask", "Load tissue mask"),
        if ("load_transcripts" %in% names(f))
            .import_field("load_transcripts", "Load transcripts", "loading", "bool", TRUE,
                default = isTRUE(def("load_transcripts")),
                help = "bin1 spots as points, one per spot and gene, with its count")
    )
    fields <- Filter(Negate(is.null), fields)
    gef <- if (length(p$gef_path)) basename(p$gef_path) else ""
    list(info = .import_info(Chip = sub("\\..*$", "", gef), Expression = gef), fields = fields)
}

# The types of the .gef files in `dir` or its feature_expression folder:
# "bin" for a binned .gef, "cell" for a cell bin .gef
.import_stereoseq_types <- function(dir) {
    gef <- list.files(c(dir, file.path(dir, "feature_expression")), pattern = "\\.gef$")
    cell <- grepl("cellbin\\.gef$", gef)
    c("bin", "cell")[c(any(!cell), any(cell))]
}

.import_stereoseq_args <- function(form, values) {
    .import_scalar_args(form, values, need = "gef_path")
}

# The bin levels of the .gef at `gef` (its geneExp groups) and `current`, as
# choices: value "bin<N>", labelled with the bin's side in µm when the .gef
# gives the spot resolution. bin1 to bin200 when the .gef has none.
.import_stereoseq_sizes <- function(gef, current = character()) {
    levels <- character()
    res <- NA_real_
    gef <- if (length(gef)) as.character(gef[[1L]]) else ""
    if (nzchar(gef) && file.exists(gef) && requireNamespace("rhdf5", quietly = TRUE)) {
        l <- tryCatch(rhdf5::h5ls(gef, recursive = 2L), error = function(e) NULL)
        if (!is.null(l))
            levels <- l$name[l$group == "/geneExp" & grepl("^bin\\d+$", l$name)]
        if (length(levels)) {
            a <- tryCatch(rhdf5::h5readAttributes(gef,
                paste0("geneExp/", levels[[1L]], "/expression")), error = function(e) list())
            if (is.numeric(a$resolution) && length(a$resolution)) res <- as.numeric(a$resolution[[1L]])
        }
    }
    if (!length(levels)) levels <- paste0("bin", c(1, 5, 10, 20, 50, 100, 150, 200))
    levels <- union(levels, current[grepl("^bin\\d+$", current)])
    n <- as.numeric(sub("^bin", "", levels))
    levels <- levels[order(n)]
    n <- sort(n)
    lapply(seq_along(levels), function(i) list(value = levels[[i]], label = if (is.na(res))
        levels[[i]] else paste0(levels[[i]], " (", format(n[[i]] * res / 1000,
            trim = TRUE, drop0trailing = TRUE), " \u00b5m)")))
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
# ── Sample names ─────────────────────────────────────────────────────────────

# A name for the dataset in `dir` read from the platform's output: `name`
# (.import_clean_name()), `source` (the file and field read), `description`
# (MERSCOPE's experiment description, else NULL) and `details` (the run's
# details: a named list of strings, recorded on the snapshot). Without a
# name in the output, the dataset folder's name (.import_project_name()).
.import_sample <- function(platform, dir) {
    s <- tryCatch(switch(platform,
        xenium = .import_sample_10x(dir, "experiment.xenium"),
        atera = .import_sample_10x(dir, "experiment.spatial"),
        merscope = .import_sample_merscope(dir),
        cosmx = .import_sample_cosmx(dir),
        visium = .import_sample_spaceranger(dir),
        visiumhd = .import_sample_spaceranger(dir),
        stereoseq = .import_sample_stereoseq(dir),
        list()), error = function(e) list())
    name <- .import_clean_name(s$name %||% "")
    desc <- s$description
    desc <- if (is.character(desc) && length(desc) == 1L && !is.na(desc) && nzchar(trimws(desc)))
        trimws(desc)
    details <- .import_details(s$details)
    if (!nzchar(name)) return(list(name = .import_project_name(dir), source = "folder name",
        description = desc, details = details))
    list(name = name, source = s$source, description = desc, details = details)
}

# The values of `x` that are single non-empty strings or numbers, as strings
.import_details <- function(x) {
    ok <- vapply(x, function(v) (is.character(v) || is.numeric(v)) && length(v) == 1L &&
        !is.na(v) && nzchar(trimws(as.character(v))), NA)
    lapply(x[ok], function(v) trimws(as.character(v)))
}

# The fields `keys` of `e` present, named `names(keys)` (else the key)
.import_pick <- function(e, keys) {
    nm <- if (is.null(names(keys))) keys else ifelse(nzchar(names(keys)), names(keys), keys)
    stats::setNames(lapply(keys, function(k) e[[k]]), nm)
}

# The first of `files` in `dirs` that exists, else NULL
.import_first_file <- function(dirs, files) {
    p <- as.vector(outer(dirs, files, file.path))
    p <- p[file.exists(p)]
    if (length(p)) p[[1L]]
}

# One string: the values of `x` that are single non-empty strings, joined
# by '_', repeats dropped
.import_join <- function(...) {
    v <- Filter(function(x) is.character(x) && length(x) == 1L && !is.na(x) && nzchar(trimws(x)),
        list(...))
    paste(unique(trimws(unlist(v))), collapse = "_")
}

# Xenium (`experiment.xenium`) and Atera (`experiment.spatial`): region_name,
# else run_name; the run's name, start time, slide, cassette, preparation,
# instrument and panel
.import_sample_10x <- function(dir, file) {
    f <- .import_first_file(c(dir, file.path(dir, "outs")), file)
    if (is.null(f)) return(list())
    e <- jsonlite::fromJSON(f)
    key <- if (nzchar(.import_join(e$region_name))) "region_name" else "run_name"
    list(name = e[[key]], source = paste0(file, ": ", key),
        details = .import_pick(e, c("run_name", "region_name", "run_start_time", "slide_id",
            "slide_name", "cassette_name", "preservation_method", "sample_type", "instrument_sn",
            "panel_name")))
}

# MERSCOPE: experimentName of experiment.json (in the region folder or the
# folder above) and the region folder's name; experimentDescription; the
# experiment's start time and panel
.import_sample_merscope <- function(dir) {
    f <- .import_first_file(c(dir, dirname(dir)), "experiment.json")
    if (is.null(f)) return(list())
    e <- jsonlite::fromJSON(f)
    region <- if (grepl("^region_", basename(dir))) basename(dir)
    list(name = .import_join(e$experimentName, region),
        source = paste0("experiment.json: experimentName", if (!is.null(region)) " + region"),
        description = e$experimentDescription,
        details = c(.import_pick(e, c(experiment_name = "experimentName",
            run_start_time = "startDateTime", panel_name = "panelName")),
            list(region_name = region)))
}

# CosMx: Run_Tissue_name, else Run_name, of the cell metadata file's first
# row; the run, tissue and slide
.import_sample_cosmx <- function(dir) {
    f <- list.files(dir, pattern = "metadata_file\\.csv(\\.gz)?$", full.names = TRUE)
    if (!length(f)) return(list())
    con <- if (grepl("\\.gz$", f[[1L]])) gzfile(f[[1L]]) else file(f[[1L]])
    lines <- readLines(con, n = 2L, warn = FALSE)
    close(con)
    if (length(lines) < 2L) return(list())
    m <- utils::read.csv(text = lines, check.names = FALSE, colClasses = "character")
    col <- intersect(c("Run_Tissue_name", "Run_name"), names(m))
    if (!length(col)) return(list())
    first <- function(k) if (k %in% names(m)) m[[k]][[1L]]
    list(name = m[[col[[1L]]]][[1L]], source = paste0(basename(f[[1L]]), ": ", col[[1L]]),
        details = list(run_name = first("Run_name"), tissue_name = first("Run_Tissue_name"),
            slide_id = first("slide_ID")))
}

# Visium and Visium HD: Sample ID of metrics_summary.csv (or
# <sample>_metrics_summary.csv), in the folder or its outs folder; for
# `binned_outputs`, in the folder holding it
.import_sample_spaceranger <- function(dir) {
    if (basename(dir) == "binned_outputs") dir <- dirname(dir)
    dirs <- c(dir, file.path(dir, "outs"))
    f <- .import_first_file(dirs, "metrics_summary.csv") %||%
        list.files(dirs, pattern = "_metrics_summary\\.csv$", full.names = TRUE)[1L]
    if (is.null(f) || is.na(f)) return(list())
    m <- utils::read.csv(f, check.names = FALSE, colClasses = "character", nrows = 1L)
    if (!"Sample ID" %in% names(m)) return(list())
    list(name = m[["Sample ID"]][[1L]], source = paste0(basename(f), ": Sample ID"),
        details = list(sample_id = m[["Sample ID"]][[1L]]))
}

# Stereo-seq: the chip's serial number, the start of the .gef file names
.import_sample_stereoseq <- function(dir) {
    gef <- list.files(c(file.path(dir, "feature_expression"), dir), pattern = "\\.gef$")
    if (!length(gef)) return(list())
    chip <- sub("\\..*$", "", gef[[1L]])
    list(name = chip, source = "chip serial number (.gef file name)", details = list(chip_id = chip))
}

# What an import records on its snapshot (`extra`): the platform and the
# run's details (.import_sample())
.import_extra <- function(spec, dir) {
    c(if (!is.null(spec$platform)) list(platform = spec$platform),
        if (!is.null(spec$platform)) .import_sample(spec$platform, dir)$details)
}

.cloud_synced <- function(path) {
    grepl(paste0("(/Library/CloudStorage/|/Library/Mobile Documents/|[/\\\\]OneDrive",
        "|[/\\\\]Dropbox[/\\\\]|[/\\\\]Google Drive[/\\\\]|[/\\\\]iCloud Drive[/\\\\])"),
        paste0(path, "/"), ignore.case = TRUE)
}

# The folder new projects go in when preference `import_dir` is not set:
# GiottoLens in the home folder (USERPROFILE on Windows)
.default_projects_dir <- function() {
    home <- Sys.getenv("USERPROFILE")
    if (.Platform$OS.type != "windows" || !nzchar(home)) home <- path.expand("~")
    file.path(home, "GiottoLens")
}

# A project name checked: letters, digits, '.', '_' and '-', starting with a
# letter or digit
.import_name_check <- function(name, site) {
    if (!is.character(name) || length(name) != 1L || is.na(name) ||
            !grepl("^[A-Za-z0-9][A-Za-z0-9._-]*$", name))
        stop("[", site, "] the project name must be letters, digits, '.', '_' or '-'",
            call. = FALSE)
    name
}

# The folder imported projects go in: preference `import_dir`, else
# `fallback`; NULL for neither
.import_base <- function(fallback = NULL) {
    pref <- .lens_pref("import_dir")
    if (nzchar(pref)) return(path.expand(pref))
    fallback
}

# `x` in letters, digits, '.', '_' and '-': other characters become '_';
# "" for none
.import_clean_name <- function(x) {
    if (!is.character(x) || length(x) != 1L || is.na(x)) return("")
    gsub("^[._-]+|[._-]+$", "", gsub("[^A-Za-z0-9._-]+", "_", trimws(x)))
}

# A project name from the dataset folder: the folder's name, or its parent's
# for a folder named `outs` or `binned_outputs` (the one above `outs` for
# `outs/binned_outputs`), in letters, digits, '.', '_' and '-'
.import_project_name <- function(dir) {
    if (basename(dir) == "binned_outputs") dir <- dirname(dir)
    name <- basename(dir)
    if (tolower(name) == "outs") name <- basename(dirname(dir))
    name <- .import_clean_name(name)
    if (nzchar(name)) name else "giotto_project"
}

# `<base>/<name>` (by default the dataset folder's name), with `_2`, `_3`...
# when taken; "" without `base`
.import_default_project <- function(dir, base, name = .import_project_name(dir)) {
    if (is.null(base)) return("")
    path <- file.path(base, name)
    i <- 1L
    while (file.exists(path) && length(.folder_entries(path))) {
        i <- i + 1L
        path <- file.path(base, paste0(name, "_", i))
    }
    path
}

# The project a dataset is imported into: absolute; a new folder, an empty
# one or a GiottoDisk project, that can be written; not cloud-synced.
# `empty`: only a new or empty folder.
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
        if (.import_making(path))
            stop("[", site, "] an import is making the project ", path, "; wait for it to end",
                call. = FALSE)
        if (length(.folder_entries(path)) &&
                (empty || !file.exists(file.path(path, "giottodir.json"))))
            stop("[", site, "] ", path, " is not empty; choose a new or empty folder",
                call. = FALSE)
        if (file.access(path, 2L) != 0L) stop("[", site, "] cannot write in ", path, call. = FALSE)
        return(path)
    }
    parent <- dirname(path)
    if (!dir.exists(parent)) stop("[", site, "] no folder ", parent, call. = FALSE)
    if (file.access(parent, 2L) != 0L)
        stop("[", site, "] cannot write in ", parent, call. = FALSE)
    path
}

# A snapshot name checked, and not taken in `project` (a folder that may not
# be a project yet)
.import_snapshot_check <- function(name, site, project = NULL) {
    if (!is.character(name) || length(name) != 1L || is.na(name) ||
            !grepl("^[A-Za-z0-9][A-Za-z0-9._-]*$", name))
        stop("[", site, "] `snapshot` must be a name of letters, digits, '.', '_' or '-'",
            call. = FALSE)
    if (name %in% .import_snapshot_names(project))
        stop("[", site, "] ", project, " already has a snapshot named ", name,
            "; choose another name", call. = FALSE)
    name
}

# The names of the snapshots in `project`; none for a folder that is not a
# project
.import_snapshot_names <- function(project) {
    if (is.null(project) || !nzchar(project) ||
            !file.exists(file.path(project, "giottodir.json"))) return(character())
    as.character(GiottoDisk::snapshotInfo(.project_source(project, "LensViewer"))$name)
}

# The snapshot name an import into `project` takes by default: "imported",
# else "imported_2", "imported_3"... the first not taken
.import_snapshot_default <- function(project = NULL, name = "imported") {
    taken <- .import_snapshot_names(project)
    out <- name
    i <- 1L
    while (out %in% taken) {
        i <- i + 1L
        out <- paste0(name, "_", i)
    }
    out
}

# Arguments given to import_dataset(): names of the reader's arguments. With
# `spec$reader`: its arguments and those of its create_gobject() for `dir`.
.import_args_check <- function(spec, args, site, dir = NULL) {
    if (!length(args)) return(list())
    ok <- if (is.null(spec$reader)) names(formals(getExportedValue("Giotto", spec$fun))) else {
        tmp <- tempfile("lens_detect")
        on.exit(unlink(tmp, recursive = TRUE), add = TRUE)
        x <- suppressWarnings(suppressMessages(getExportedValue("Giotto", spec$reader)(dir,
            backend = .import_detect_backend(tmp))))
        c(names(formals(getExportedValue("Giotto", spec$reader))), names(formals(x$create_gobject)))
    }
    ok <- setdiff(ok, c(spec$dir_arg, "backend", "verbose", "gobject"))
    nm <- names(args)
    if (is.null(nm) || any(!nzchar(nm)))
        stop("[", site, "] the reader's arguments must be named", call. = FALSE)
    bad <- setdiff(nm, ok)
    if (length(bad))
        stop("[", site, "] not an argument of Giotto::", spec$fun %||% spec$reader, "(): ",
            paste(bad, collapse = ", "), call. = FALSE)
    args
}

# The R code of an import; "<project folder>" while none is given. `new`: the
# project is made (sourceCreate()), else opened (gDirSource()).
.import_code <- function(spec, dir, args, project, snapshot, description, new = TRUE) {
    r <- function(v) paste(deparse(v, width.cutoff = 500L), collapse = "")
    if (!nzchar(project)) project <- "<project folder>"
    arg <- function(a) if (length(a)) sprintf("%s = %s", names(a), vapply(a, r, "")) else character()
    create <- if (is.null(spec$reader)) {
        a <- c(sprintf("%s = %s", spec$dir_arg, r(dir)), arg(args), "backend = src")
        sprintf("g <- Giotto::%s(\n    %s\n)", spec$fun, paste(a, collapse = ",\n    "))
    } else {
        split <- .import_reader_split(spec, args)
        a <- c(sprintf("%s = %s", spec$dir_arg, r(dir)), arg(split$reader), "backend = src")
        c(sprintf("x <- Giotto::%s(\n    %s\n)", spec$reader, paste(a, collapse = ",\n    ")),
            if (length(split$create))
                sprintf("g <- x$create_gobject(\n    %s\n)", paste(arg(split$create),
                    collapse = ",\n    "))
            else "g <- x$create_gobject()")
    }
    paste(c(
        sprintf("src <- GiottoDisk::%s(%s)", if (new) "sourceCreate" else "gDirSource", r(project)),
        "GiottoDisk::setArtifactDumpDir(src)",
        create,
        sprintf("g <- GiottoClass::saveGiotto(g, name = %s%s%s)", r(snapshot),
            if (!is.null(description)) paste0(", description = ", r(description)) else "",
            if (length(extra <- .import_extra(spec, dir))) paste0(", extra = ", r(extra)) else "")
    ), collapse = "\n")
}

# The arguments of a `spec$reader` platform: list(reader, create), those of
# the import function (`spec$reader_args`) and those of its create_gobject()
.import_reader_split <- function(spec, args) {
    r <- names(args) %in% spec$reader_args
    list(reader = args[r], create = args[!r])
}

# Files an operating system puts in folders, left out when a folder is
# checked for being empty
.os_files <- c(".DS_Store", "Thumbs.db", "desktop.ini")

# The entries of folder `path`, without the operating system's files
.folder_entries <- function(path) {
    setdiff(list.files(path, all.files = TRUE, no.. = TRUE), .os_files)
}

# ── Daemon side (a job in a daemon of its own, jobs.R) ───────────────────────

# Import into the project at `project` as R code would: the project made
# (`new`, sourceCreate()) or opened (gDirSource()), the vault as the artifact
# dump, the reader with `backend = src`, then saveGiotto(). What a failed or cancelled import wrote
# into a project that was there stays; no snapshot refers to it, so
# sourcePrune() removes it. A new project is marked with `token` until its
# snapshot is saved: the viewer removes one left marked
# (.import_undo_project(), adr/0049). A checklist of
# `steps` (list of list(id, label), the reader's), between "Create the
# project" and "Save the snapshot". GiottoDisk's `giottodisk_step` conditions
# start and end the reader's steps; tilework's progressr updates count the
# running step's tiles; the reader's messages are the log and the job's
# progress text. `method`: saveGiotto()'s, "RDS" or "qs2".
.jw_import <- function(fun, args, project, snapshot, description, threads, method,
                       steps = list(), platform = NULL, reader = NULL, reader_args = character(),
                       extra = NULL, new = FALSE, token = NULL) {
    if (!new && !file.exists(file.path(project, "giottodir.json")))
        stop("[import] not a GiottoDisk project: ", project, call. = FALSE)
    options(giotto.cores = threads, giotto.no_python_warn = TRUE, progressr.enable = TRUE)
    # tilework spreads the reader's tiles over future's plan, sequential unless set
    if (threads > 1L) {
        # plan() takes the strategy as a function, not an expression giving one
        strategy <- if (requireNamespace("future.mirai", quietly = TRUE))
            future.mirai::mirai_multisession else future::multisession
        future::plan(strategy, workers = threads)
        on.exit(future::plan("sequential"), add = TRUE)
    }
    tr <- .lens_step_tracker(c(list(list(id = "project",
        label = if (new) "Create the project" else "Open the project")), steps,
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
    mark <- if (new && !is.null(token)) file.path(project, ".giottolens-import")
    withCallingHandlers({
        tr$set("project", state = "running")
        if (!is.null(mark)) {
            # Looked at again here: seconds have passed since the viewer did
            dir.create(project, showWarnings = FALSE)
            held <- setdiff(list.files(project, all.files = TRUE, no.. = TRUE),
                c(".DS_Store", "Thumbs.db", "desktop.ini"))
            if (length(held)) stop(project, " is no longer empty", call. = FALSE)
            writeLines(c(token, Sys.getpid()), mark)
        }
        src <- if (new) GiottoDisk::sourceCreate(project) else GiottoDisk::gDirSource(project)
        GiottoDisk::setArtifactDumpDir(src, verbose = FALSE)
        tr$set("project", state = "done")
        create <- if (is.null(reader)) function()
            do.call(getExportedValue("Giotto", fun), c(args, list(backend = src, verbose = TRUE)))
        else function() {
            r <- names(args) %in% reader_args
            x <- do.call(getExportedValue("Giotto", reader), c(args[r], list(backend = src)))
            do.call(x$create_gobject, c(args[!r], list(verbose = TRUE)))
        }
        g <- withCallingHandlers(create(),
            giottodisk_step = function(s) tr$step(s$id, s$label, s$state),
            message = function(m) {
                note(conditionMessage(m))
                invokeRestart("muffleMessage")
            })
        tr$set("snapshot", state = "running")
        g <- suppressMessages(GiottoClass::saveGiotto(g, name = snapshot, keep = TRUE,
            creator = "GiottoLens", description = description, method = method,
            extra = extra %||% if (!is.null(platform)) list(platform = platform), verbose = FALSE))
        if (!is.null(mark)) unlink(mark)
        tr$set("snapshot", state = "done")
    }, error = function(e) tr$finish(FALSE))
    tr$finish(TRUE)
    list(path = normalizePath(project), name = snapshot)
}

# Several datasets at once (ui/import-batch.ts) ----------------------------

# The technology of the dataset in `dir`, from the files only its output
# has; NULL for a folder that is not a dataset
.import_scan_platform <- function(dir) {
    f <- list.files(dir, all.files = FALSE, no.. = TRUE)
    sub <- function(d, x) x %in% list.files(file.path(dir, d))
    if ("experiment.xenium" %in% f) return("xenium")
    if ("experiment.spatial" %in% f) return("atera")
    if (any(c("detected_transcripts.parquet", "detected_transcripts.csv", "cell_by_gene.csv") %in% f))
        return("merscope")
    if (any(grepl("_fov_positions_file\\.csv(\\.gz)?$|_tx_file\\.csv(\\.gz)?$", f))) return("cosmx")
    if ("binned_outputs" %in% f || ("outs" %in% f && sub("outs", "binned_outputs"))) return("visiumhd")
    if (("spatial" %in% f && any(grepl("feature_bc_matrix", f))) ||
            ("outs" %in% f && sub("outs", "spatial"))) return("visium")
    if (any(grepl("\\.(gef|gem)(\\.gz)?$", f)) ||
            ("feature_expression" %in% f && any(grepl("\\.gef$", list.files(file.path(dir, "feature_expression"))))))
        return("stereoseq")
    NULL
}

# The datasets in `dir`: `dir` itself when it is one, else those in its
# folders, `depth` levels down at most; a dataset's own folders are not
# looked in. Each with its technology and, where it can be read, its name;
# folders as normalizePath() gives them, links followed.
.import_scan <- function(dir, site, depth = 3L) {
    dir <- .import_dir_check(dir, site)
    found <- list()
    look <- dir
    for (level in 0:depth) {
        nxt <- character()
        for (d in look) {
            p <- .import_scan_platform(d)
            if (!is.null(p)) {
                name <- tryCatch(.import_sample(p, d)$name, error = function(e) NULL)
                # As R checks it later (.import_dir_check()): links followed
                found[[length(found) + 1L]] <- list(dir = normalizePath(d), platform = p, name = name)
            } else {
                kids <- list.dirs(d, recursive = FALSE, full.names = TRUE)
                nxt <- c(nxt, kids[!startsWith(basename(kids), ".")])
            }
        }
        look <- head(nxt, 2000L)
        if (!length(look)) break
    }
    list(dir = dir, datasets = found)
}

# Datasets combined into one object (giottoMulti, adr/0047) ----------------

# The snapshots of `project` to combine, checked, named by sample: two or
# more, distinct, each in the project and of one dataset; and `name`, the
# combined snapshot's, with the names snapshotSave() gives its samples' parts
# (`<name>_<sample>`), free. A sample not named takes its object's name (its
# first snapshot's), so its cell IDs do not depend on the version combined.
.combine_check <- function(project, snapshots, name, site) {
    if (!is.character(snapshots) || anyNA(snapshots) || length(unique(snapshots)) < 2L)
        stop("[", site, "] `snapshots` must name two or more snapshots", call. = FALSE)
    snapshots <- snapshots[!duplicated(snapshots)]
    if (!length(.import_snapshot_names(project)))
        stop("[", site, "] ", project, " is not a GiottoDisk project", call. = FALSE)
    src <- .project_source(project, site)
    info <- GiottoDisk::snapshotInfo(src)
    miss <- setdiff(snapshots, info$name)
    if (length(miss))
        stop("[", site, "] no snapshot ", paste(miss, collapse = ", "), " in ", project, call. = FALSE)
    parts <- .combined_parts(info)
    multi <- parts[info$tag[match(snapshots, info$name)]]
    multi <- multi[lengths(multi) > 0L]
    if (length(multi))
        stop("[", site, "] ", info$name[match(names(multi)[[1L]], info$tag)],
            " is combined already; combine the objects it was made from: ",
            paste(names(multi[[1L]]), collapse = ", "), call. = FALSE)

    own <- info[!info$tag %in% unlist(parts), , drop = FALSE]
    object_name <- function(s) {
        uid <- info$object[[match(s, info$name)]]
        same <- which(!is.na(own$object) & own$object == uid)
        if (is.na(uid) || !length(same)) s else own$name[[same[[which.min(own$created[same])]]]]
    }
    sample <- names(snapshots) %||% character(length(snapshots))
    blank <- is.na(sample) | !nzchar(sample)
    sample[blank] <- vapply(snapshots[blank], object_name, "")
    twice <- unique(sample[duplicated(sample)])
    if (length(twice))
        stop("[", site, "] ", paste(snapshots[sample == twice[[1L]]], collapse = " and "),
            " would both be sample ", twice[[1L]], "; combine one of them, or name each: ",
            "c(name = \"snapshot\")", call. = FALSE)
    bad <- grep("^[A-Za-z0-9][A-Za-z0-9._-]*$", sample, invert = TRUE, value = TRUE)
    if (length(bad))
        stop("[", site, "] a sample's name must be letters, digits, '.', '_' or '-': ",
            paste(bad, collapse = ", "), call. = FALSE)

    .import_snapshot_check(name, site, project)
    taken <- intersect(paste0(name, "_", sample), info$name)
    if (length(taken))
        stop("[", site, "] ", project, " already has a snapshot named ",
            paste(taken, collapse = ", "), "; choose another name", call. = FALSE)
    stats::setNames(as.character(snapshots), sample)
}

# The R code of a combine, shown with it
.combine_code <- function(project, snapshots, name, description = NULL) {
    r <- function(v) paste(deparse(v, width.cutoff = 500L), collapse = "")
    paste(c(
        sprintf("src <- GiottoDisk::gDirSource(%s)", r(project)),
        sprintf("objs <- lapply(%s, function(s)", r(snapshots)),
        sprintf("    GiottoClass::loadGiotto(%s, name = s))", r(project)),
        "m <- GiottoClass::createGiottoMulti(objs)",
        sprintf("m <- GiottoDisk::snapshotSave(src, m, name = %s%s)", r(name),
            if (!is.null(description)) paste0(", description = ", r(description)) else "")
    ), collapse = "\n")
}

# The combine job, in a daemon of its own: each snapshot of `snapshots`
# (named by sample) loaded, the objects combined (createGiottoMulti(), which
# records their snapshots as the parents), the result saved as snapshot
# `name`. Steps as .jw_import()'s; GiottoClass's warnings (features not
# shared across technologies) are logged.
.jw_combine <- function(project, snapshots, name, description = NULL, method = "rds") {
    load_id <- function(s) paste0("load:", s)
    tr <- .lens_step_tracker(c(
        lapply(unname(snapshots), function(s) list(id = load_id(s), label = paste("Load", s))),
        list(list(id = "combine", label = "Combine"),
            list(id = "snapshot", label = "Save the snapshot"))))
    n <- 0L
    note <- function(text) {
        text <- trimws(gsub("\\s+", " ", text))
        n <<- n + 1L
        .lens_progress(n, 0, text)
        tr$log(text)
    }
    quiet <- function(expr) withCallingHandlers(expr,
        message = function(m) {
            note(conditionMessage(m))
            invokeRestart("muffleMessage")
        },
        warning = function(w) {
            note(conditionMessage(w))
            invokeRestart("muffleWarning")
        })
    withCallingHandlers({
        src <- GiottoDisk::gDirSource(project)
        GiottoDisk::setArtifactDumpDir(src, verbose = FALSE)
        objs <- list()
        for (sample in names(snapshots)) {
            s <- snapshots[[sample]]
            tr$set(load_id(s), state = "running")
            # loadGiotto() finishes what snapshotLoad() reads: its images too
            objs[[sample]] <- quiet(GiottoClass::loadGiotto(project, name = s, verbose = FALSE))
            tr$set(load_id(s), state = "done")
        }
        tr$set("combine", state = "running")
        m <- quiet(GiottoClass::createGiottoMulti(objs))
        tr$set("combine", state = "done")
        tr$set("snapshot", state = "running")
        quiet(GiottoDisk::snapshotSave(src, m, name = name, description = description,
            creator = "GiottoLens", method = method))
        tr$set("snapshot", state = "done")
    }, error = function(e) tr$finish(FALSE))
    tr$finish(TRUE)
    list(path = normalizePath(project), name = name)
}

# Deletes what a combine that did not finish saved: its samples' parts are
# saved before the combined object, and would keep its name taken. Only
# snapshots GiottoLens saved under its names since it started (`since`).
.combine_undo <- function(project, snapshots, name, since) {
    src <- .project_source(project, "LensViewer")
    info <- GiottoDisk::snapshotInfo(src)
    left <- info$name[info$name %in% paste0(name, "_", names(snapshots)) &
        info$creator %in% "GiottoLens" & info$created >= since]
    for (s in left) GiottoDisk::snapshotDelete(src, s)
    invisible(left)
}

# Disk space ------------------------------------------------------------------

# Removing a new project ----------------------------------------------------

# The file marking a project an import is making: the import's token, then its
# process ID (.jw_import())
.import_mark <- ".giottolens-import"

# What an import into a new project writes in its folder. Anything else there
# is someone else's.
.import_entries <- c("giottodir.json", "registry", "artifacts", "giottosave", "_pending", "_tmp")

# Whether an import running now, of any viewer, is making `project`
.import_making <- function(project) {
    f <- file.path(project, .import_mark)
    if (!file.exists(f)) return(FALSE)
    m <- tryCatch(readLines(f, warn = FALSE), error = function(e) character())
    pid <- suppressWarnings(as.integer(m[2L]))
    !is.na(pid) && .pid_alive(pid)
}

# Why `project` is not to be removed as what the unfinished import `token` left
# (NULL: it may be): only a project that import marked and never finished, with
# no snapshot saved in it and nothing an import does not write. GiottoDisk
# writes a snapshot as `.staging_<tag>` and renames it when whole.
.import_undo_refused <- function(project, token, snapshot) {
    m <- tryCatch(readLines(file.path(project, .import_mark), n = 1L, warn = FALSE),
        error = function(e) character(), warning = function(w) character())
    saves <- list.files(file.path(project, "giottosave"), all.files = TRUE, no.. = TRUE)
    saves <- saves[!saves %in% .os_files & !startsWith(saves, paste0(".staging_", snapshot, "."))]
    other <- setdiff(.folder_entries(project), c(.import_mark, .import_entries))
    if (length(saves)) return(paste("a snapshot was saved in it:", saves[[1L]]))
    if (length(other)) return(paste("it holds other files:", paste(utils::head(other, 3L), collapse = ", ")))
    if (!identical(m, token)) return("it was not made by this import")
}

# Removes a new project its import did not finish, so the import can run again
# into the same folder: what the import wrote, by name, then the folder if the
# import made it (not `existed`) and it is empty. Returns why the project was
# left instead, or NULL.
.import_undo_project <- function(project, token, snapshot, existed) {
    if (!dir.exists(project)) return(NULL)
    if (length(.folder_entries(project))) {
        why <- .import_undo_refused(project, token, snapshot)
        if (!is.null(why)) return(why)
        unlink(file.path(project, .import_entries), recursive = TRUE)
        left <- setdiff(.folder_entries(project), .import_mark)
        if (length(left)) return(paste("not everything could be deleted:", left[[1L]]))
        unlink(file.path(project, .import_mark))
    }
    # `recursive` is what lets unlink() take a folder; it holds nothing now
    if (!existed && !length(.folder_entries(project))) unlink(project, recursive = TRUE)
    NULL
}

# Bytes free on the volume holding `path` (its nearest folder that exists);
# NA where `df` cannot tell
.free_bytes <- function(path) {
    p <- normalizePath(path.expand(path), mustWork = FALSE)
    while (!dir.exists(p) && dirname(p) != p) p <- dirname(p)
    out <- tryCatch(suppressWarnings(system2("df", c("-Pk", shQuote(p)), stdout = TRUE,
        stderr = FALSE)), error = function(e) character())
    if (length(out) < 2L) return(NA_real_)
    kb <- suppressWarnings(as.numeric(strsplit(trimws(out[[length(out)]]), "\\s+")[[1L]][4L]))
    kb * 1024
}

# The bytes of the files in `dir`
.dir_bytes <- function(dir) {
    f <- list.files(dir, recursive = TRUE, full.names = TRUE, all.files = TRUE)
    sum(file.size(f), na.rm = TRUE)
}

.fmt_bytes <- function(b) {
    if (is.na(b)) return("?")
    u <- c("B", "KB", "MB", "GB", "TB")
    i <- max(1L, min(length(u), floor(log(max(b, 1), 1024)) + 1L))
    sprintf(if (i >= 4L) "%.1f %s" else "%.0f %s", b / 1024^(i - 1L), u[[i]])
}

# An import's project takes about 1.3 times its dataset's files (Xenium
# 3.3 GB -> 4.2 GB): refused when the project's disk has less than
# `factor` times them free. Where the space cannot be told it runs.
.import_space_check <- function(dir, project, site, factor = 1.5) {
    free <- .free_bytes(project)
    if (is.na(free)) return(invisible())
    need <- factor * .dir_bytes(dir)
    if (free < need)
        stop("[", site, "] not enough disk space for ", basename(dir), ": it needs about ",
            .fmt_bytes(need), " and ", .fmt_bytes(free), " is free where ", project,
            " is. Free some space (empty the Trash) and retry", call. = FALSE)
    invisible()
}

# A job's error said in plain words when the disk filled up
.disk_full_message <- function(msg, project) {
    if (!is.character(msg) || !length(msg) ||
            !grepl("no space left|ENOSPC|disk (is )?full|not enough (disk )?space", msg[[1L]],
                ignore.case = TRUE))
        return(msg)
    paste0("the disk is full (", .fmt_bytes(.free_bytes(project)), " free where ", project,
        " is): free some space (empty the Trash) and retry. ", msg[[1L]])
}
