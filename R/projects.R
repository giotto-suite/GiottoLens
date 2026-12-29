# ── Projects: opening one, listing its snapshots, recent ones (adr/0019) ─────

# A GiottoDisk project to open, as a gDirSource. Only an existing project:
# opening never creates one, from the page or the console.
.project_source <- function(path, site) {
    if (!is.character(path) || length(path) != 1L || is.na(path) || !nzchar(path))
        stop("[", site, "] `path` must be a directory path", call. = FALSE)
    path <- path.expand(path)
    if (!file.exists(file.path(path, "giottodir.json")))
        stop("[", site, "] not a GiottoDisk project (no giottodir.json): ", path,
            call. = FALSE)
    if (!requireNamespace("GiottoDisk", quietly = TRUE))
        stop("[", site, "] opening a project needs GiottoDisk", call. = FALSE)
    suppressMessages(GiottoDisk::gDirSource(normalizePath(path)))
}

# The live snapshots of `src`, newest first, as the start page lists them
# and draws their tree (adr/0039), with the spatial units and feature types
# each one's manifest.json records (none for a snapshot saved without one).
# `object`: the uid of the object it saved, which every state of that object
# shares (its lineage); null for a snapshot saved before it was recorded.
# `parents`: the live snapshots each was made from (.live_parents()).
# `bytes`: what it reaches, its folder included; `own_bytes`: what deleting
# it and pruning would free. `cells`, `features`: how many it has (its first
# spatial unit's, its RNA's); `dataset`: what the import read of the run
# (.dataset_facts()). A combined object (giottoMulti) is one snapshot with its
# `samples`' names: the parts GiottoDisk saves beside it are not listed, their
# sizes and cells are counted in its own, and a snapshot made from a part has
# the combined object as its parent (adr/0047).
.project_snapshots <- function(src) {
    all <- GiottoDisk::snapshotInfo(src, deleted = TRUE, sizes = TRUE)
    info <- all[!all$deleted, , drop = FALSE]
    info <- info[order(info$created, decreasing = TRUE), , drop = FALSE]
    parts <- .combined_parts(info)
    part_of <- stats::setNames(rep(names(parts), lengths(parts)), unlist(parts))
    parents_of <- function(tag) {
        up <- .live_parents(all, tag)
        # One saved without its samples' snapshots as parents: its parts name them
        if (!length(up)) up <- unlist(lapply(parts[[tag]], function(p) .live_parents(all, p)))
        up <- as.character(up)
        up <- ifelse(up %in% names(part_of), part_of[up], up)
        setdiff(unique(unname(up)), tag)
    }
    # A snapshot saved before snapshot.json existed has no creator, keep or
    # description: null to the page
    val <- function(v) if (!is.na(v)) v
    keys_of <- function(tag) .manifest_keys(file.path(src@path, "giottosave", tag,
        "manifest.json"))
    # A combined object has no manifest: its parts' cells
    cells_of <- function(tag, keys) {
        if (!length(parts[[tag]])) return(keys$cells)
        n <- lapply(parts[[tag]], function(p) keys_of(p)$cells)
        if (!any(vapply(n, is.null, NA))) sum(unlist(n))
    }
    lapply(which(!info$tag %in% names(part_of)), function(i) {
        own <- match(c(info$tag[[i]], parts[[info$tag[[i]]]]), info$tag)
        keys <- keys_of(info$tag[[i]])
        list(
            name        = info$name[[i]],
            tag         = info$tag[[i]],
            created     = val(format(info$created[[i]], "%Y-%m-%dT%H:%M:%SZ", tz = "UTC")),
            creator     = val(info$creator[[i]]),
            keep        = val(info$keep[[i]]),
            description = val(info$description[[i]]),
            spat_units  = as.list(keys$spat_units),
            feat_types  = as.list(keys$feat_types),
            object      = val(info$object[[i]]),
            parents     = as.list(parents_of(info$tag[[i]])),
            samples     = as.list(names(parts[[info$tag[[i]]]])),
            cells       = cells_of(info$tag[[i]], keys),
            features    = keys$features,
            dataset     = .dataset_facts(info$extra[[i]]),
            bytes       = sum(info$object_bytes[own], info$own_bytes[own], info$shared_bytes[own]),
            own_bytes   = sum(info$object_bytes[own], info$own_bytes[own])
        )
    })
}

# What an import recorded of the dataset in a snapshot's `extra`: its single
# values, by name (platform, region_name, ...); NULL for none
.dataset_facts <- function(extra) {
    out <- lapply(extra, function(v) if (is.atomic(v) && length(v) == 1L && !is.na(v)) as.character(v))
    out <- out[!vapply(out, is.null, NA) & nzchar(names(out) %||% character(length(out)))]
    if (length(out)) out
}

# The combined objects (giottoMulti) among the snapshots `info`
# (snapshotInfo()): tag -> the tags of its parts, named by sample. Saving one,
# GiottoDisk first saves each sample as `<name>_<sample>`, whose tag keeps the
# sample's data from a prune, and records them as its `members`. A member that
# is deleted is left out.
.combined_parts <- function(info) {
    info <- info[!info$deleted, , drop = FALSE]
    parts <- lapply(info$members, function(m) m[m %in% info$tag])
    names(parts) <- info$tag
    parts[lengths(parts) > 0L]
}

# The live snapshots `tag` was made from, main line first. A deleted parent
# keeps its sidecar, so the line goes on through it to the live ones it was
# made from; a parent whose folder is gone ends it.
.live_parents <- function(all, tag) {
    out <- character()
    seen <- tag
    walk <- function(t) {
        for (p in as.character(unlist(all$parents[[match(t, all$tag)]]))) {
            if (p %in% seen) next
            seen <<- c(seen, p)
            i <- match(p, all$tag)
            if (is.na(i)) next
            if (all$deleted[[i]]) walk(p) else out <<- c(out, p)
        }
    }
    walk(tag)
    out
}

# A project's disk use for the start page, from GiottoDisk::sourceInfo():
# the vault and snapshot folders, and what sourcePrune() would free now
# (`prunable`, with when the newest of it was written) or keeps for deleted
# snapshots in their grace period (`graced`)
.project_disk <- function(src) {
    s <- GiottoDisk::sourceInfo(src)
    newest <- s$prunable$newest
    list(
        vault     = s$bytes[["vault"]],
        snapshots = s$bytes[["snapshots"]],
        prunable  = list(n = s$prunable$n, bytes = s$prunable$bytes,
            newest = if (length(newest) && !is.na(newest))
                format(newest, "%Y-%m-%dT%H:%M:%SZ", tz = "UTC")),
        graced    = list(n = s$graced$n, bytes = s$graced$bytes)
    )
}

# The platform recorded at import (`extra$platform`, .jw_import()) on
# snapshot `tag` of `src` or the nearest snapshot it was made from; NULL when
# none has one
.snapshot_platform <- function(src, tag) {
    all <- GiottoDisk::snapshotInfo(src, deleted = TRUE)
    seen <- character()
    todo <- tag
    while (length(todo)) {
        t <- todo[[1L]]
        todo <- todo[-1L]
        if (t %in% seen) next
        seen <- c(seen, t)
        i <- match(t, all$tag)
        if (is.na(i)) next
        p <- all$extra[[i]]$platform
        if (is.character(p) && length(p) == 1L && nzchar(p)) return(p)
        todo <- c(todo, as.character(unlist(all$parents[[i]])))
    }
    NULL
}

# What the info button and object_info() show of snapshot `tag` of `src`,
# read from its sidecars without loading it: snapshot.json (who saved it, why,
# from what) and manifest.json (what the object holds). `save` is the row of
# .lens_saves() for the Lens save open, if any. A snapshot without a manifest
# has NULL `object`, `counts` and `contents`.
.object_info <- function(src, tag, save = NULL) {
    all <- GiottoDisk::snapshotInfo(src, deleted = TRUE)
    s <- all[all$tag == tag, , drop = FALSE]
    if (!nrow(s)) stop("[LensViewer] no snapshot '", tag, "' in ", src@path, call. = FALSE)
    val <- function(v) if (length(v) && !is.na(v[[1L]])) v[[1L]]
    iso <- function(t) val(format(t, "%Y-%m-%dT%H:%M:%SZ", tz = "UTC"))
    # A field GiottoDisk does not have (an owner, say) is kept in `extra`
    extra <- s$extra[[1L]]
    text <- function(v) if (is.atomic(v)) paste(v, collapse = ", ") else
        as.character(jsonlite::toJSON(v, auto_unbox = TRUE))
    parents <- unlist(s$parents[[1L]])
    parent_names <- vapply(parents, function(p) {
        n <- all$name[all$tag == p]
        if (length(n)) n[[1L]] else p
    }, "", USE.NAMES = FALSE)
    m <- file.path(src@path, "giottosave", tag, "manifest.json")
    m <- if (file.exists(m)) jsonlite::fromJSON(m, simplifyVector = FALSE)
    list(
        project  = src@path,
        snapshot = list(
            name = s$name[[1L]], tag = tag, created = iso(s$created),
            creator = val(s$creator), owner = if (!is.null(extra$owner)) text(extra$owner),
            keep = val(s$keep), description = val(s$description),
            labels = as.list(unlist(s$labels[[1L]])), parents = as.list(parent_names),
            session = val(s$session), object = val(s$object),
            extra = lapply(extra[setdiff(names(extra), "owner")], text)),
        save = if (!is.null(save) && nrow(save)) list(
            name = save$name[[1L]], updated = iso(save$updated),
            description = val(save$description),
            labels = if (nzchar(save$labels[[1L]])) as.list(strsplit(save$labels[[1L]], ", ")[[1L]])
                else list()),
        object = if (!is.null(m)) list(class = m$object$class, uid = m$object$uid,
            written_by = m$generated_by, history_steps = m$summary$n_history_steps),
        counts = if (!is.null(m)) list(cells = m$summary$n_cells, features = m$summary$n_features),
        contents = if (!is.null(m)) .manifest_contents(m$slots)
    )
}

# A manifest's slots for reading: slot -> list of groups {on, items}, `on`
# the keys a group's records share ("cell / rna", "" for none), each item a
# {name, detail}. Metadata items are its columns, the ID column left out, and
# a record with no other column is left out. cell_ID and feat_ID are in the
# counts instead.
.manifest_contents <- function(slots) {
    item <- function(name, detail = NULL) list(name = name, detail = detail)
    one <- function(slot, r) {
        k <- r$keys
        if (slot %in% c("cell_metadata", "feat_metadata")) {
            cols <- setdiff(names(r$columns), c("cell_ID", "feat_ID"))
            if (!length(cols)) return(NULL)
            return(list(on = paste(unlist(k), collapse = " / "),
                items = lapply(cols, function(c) item(c, r$columns[[c]]$dtype))))
        }
        on <- unlist(k[setdiff(names(k), c("name", "reduction_method", "nn_type", "reduction"))])
        name <- k$name %||% k$feat_type
        detail <- switch(slot,
            expression = r$dtype,
            spatial_info = if (length(r$overlaps_computed))
                paste("overlaps:", paste(unlist(r$overlaps_computed), collapse = ", ")),
            feat_info = if (!identical(r$class, "giottoPoints")) r$class,
            dimension_reduction = paste(c(
                if (!identical(k$reduction_method, k$name)) k$reduction_method,
                if (identical(k$reduction, "feats")) "over features"), collapse = ", "),
            nn_network = k$nn_type,
            images = r$class,
            NULL)
        if (identical(detail, "")) detail <- NULL
        if (slot == "feat_info") on <- NULL
        list(on = paste(on, collapse = " / "), items = list(item(name, detail)))
    }
    slots <- slots[setdiff(names(slots), c("cell_ID", "feat_ID"))]
    out <- lapply(names(slots), function(slot) {
        recs <- Filter(Negate(is.null), lapply(slots[[slot]], function(r) one(slot, r)))
        on <- vapply(recs, `[[`, "", "on")
        lapply(unique(on), function(g) list(on = g,
            items = do.call(c, lapply(recs[on == g], `[[`, "items"))))
    })
    names(out) <- names(slots)
    Filter(length, out)
}

# Spatial units with cells (polygons or spatial locations) and feature types
# with points, from a snapshot's manifest.json; NULL fields if it has none.
# First come "cell" if it has expression, the other units with expression,
# then "cell" / "rna": the page's pickers open on the first. `cells`: how many
# the first spatial unit has; `features`: how many RNA features, else of the
# first feature type.
.manifest_keys <- function(file) {
    if (!file.exists(file)) return(list())
    all <- jsonlite::fromJSON(file, simplifyVector = FALSE)
    m <- all$slots
    key <- function(slot, k) unique(unlist(lapply(m[[slot]], function(r) r$keys[[k]])))
    first <- function(have, lead) if (length(have)) union(intersect(lead, have), have)
    units <- first(unique(c(key("spatial_info", "name"), key("spatial_locs", "spat_unit"))),
        c(.units_with_expression(key("expression", "spat_unit")), "cell"))
    n <- all$summary$n_features
    list(
        spat_units = units,
        feat_types = first(key("feat_info", "feat_type"), "rna"),
        cells = if (length(units)) all$summary$n_cells[[units[[1L]]]],
        features = n$rna %||% if (length(n)) n[[1L]]
    )
}

# Spatial units with expression, "cell" first
.units_with_expression <- function(units) {
    units <- unique(as.character(units))
    c(intersect("cell", units), setdiff(units, "cell"))
}

# The spatial unit and feature type to show of `x` when not given (NA): the
# first of `prefer`, then "cell" if it has expression, then the other units
# with expression, then "cell" / "rna", then the object's defaults (its active
# ones, else those of its first expression), that it has cells or points for;
# else its first, else NULL. Given ones (NULL included) are kept. The start
# page orders the units of a manifest the same way (.manifest_keys()), so both
# ways of opening a snapshot agree.
.default_keys <- function(x, spat_unit = NA, feat_type = NA, prefer_unit = NULL,
                          prefer_feat = NULL) {
    if (.is_multi(x)) return(.default_multi_keys(x, spat_unit, feat_type, prefer_unit,
        prefer_feat))
    auto <- function(key) is.atomic(key) && length(key) == 1L && is.na(key)
    pick <- function(have, prefer) {
        hit <- intersect(prefer, have)
        if (length(hit)) hit[[1L]] else if (length(have)) have[[1L]]
    }
    quiet <- function(expr) tryCatch(suppressWarnings(expr), error = function(e) NULL)
    if (auto(spat_unit))
        spat_unit <- pick(union(names(x@spatial_info), names(x@spatial_locs)),
            c(prefer_unit, .units_with_expression(names(x@expression)), "cell",
                quiet(GiottoClass::set_default_spat_unit(gobject = x))))
    if (auto(feat_type))
        feat_type <- pick(names(x@feat_info), c(prefer_feat, "rna",
            quiet(GiottoClass::set_default_feat_type(gobject = x, spat_unit = spat_unit))))
    list(spat_unit = spat_unit, feat_type = feat_type)
}

# ── Recent projects ──────────────────────────────────────────────────────────
# One list per user, newest first, in R's user data directory (or
# getOption("GiottoLens.recent_projects"), a file path)

.lens_recent_max <- 10L

.recent_file <- function() {
    getOption("GiottoLens.recent_projects",
        file.path(tools::R_user_dir("GiottoLens", "data"), "recent_projects.json"))
}

# data.frame of path, opened (ISO 8601 UTC)
.recent_projects <- function(file = .recent_file()) {
    r <- if (file.exists(file)) jsonlite::fromJSON(file)
    if (!is.data.frame(r) || !nrow(r))
        return(data.frame(path = character(), opened = character()))
    r[c("path", "opened")]
}

.add_recent <- function(path, file = .recent_file()) {
    path <- normalizePath(path)
    r <- .recent_projects(file)
    r <- rbind(data.frame(path = path,
        opened = format(Sys.time(), "%Y-%m-%dT%H:%M:%SZ", tz = "UTC")), r[r$path != path, ])
    dir.create(dirname(file), recursive = TRUE, showWarnings = FALSE)
    jsonlite::write_json(utils::head(r, .lens_recent_max), file)
    invisible(path)
}

# ── Folder and file dialogs ──────────────────────────────────────────────────
# A dialog on the screen of the person running R: RStudio's, through
# rstudioapi; else the operating system's: osascript on macOS, PowerShell on
# Windows, zenity or kdialog on Linux. Option GiottoLens.dialog, a
# function(kind, caption, path) returning a path or NULL, takes their place.
# None in an R session without a screen (R over SSH): the page then offers
# recent projects and a path box only, and no import.

.dialog_tool <- function() {
    if (is.function(getOption("GiottoLens.dialog"))) return("option")
    if (!interactive()) return(NULL)
    if (requireNamespace("rstudioapi", quietly = TRUE) && rstudioapi::isAvailable() &&
            rstudioapi::hasFun("selectDirectory") && rstudioapi::hasFun("selectFile"))
        return("rstudio")
    sys <- Sys.info()[["sysname"]]
    if (identical(sys, "Darwin"))
        return(if (nzchar(Sys.which("osascript")) && !nzchar(Sys.getenv("SSH_CONNECTION"))) "osascript")
    if (identical(sys, "Windows")) return(if (nzchar(Sys.which("powershell"))) "powershell")
    if (!nzchar(Sys.getenv("DISPLAY")) && !nzchar(Sys.getenv("WAYLAND_DISPLAY"))) return(NULL)
    if (nzchar(Sys.which("zenity"))) return("zenity")
    if (nzchar(Sys.which("kdialog"))) return("kdialog")
    NULL
}

.can_browse <- function() !is.null(.dialog_tool())

# The folder a dialog last picked from in this session (the folder holding
# what was picked)
.dialog_last <- new.env(parent = emptyenv())

# A path picked in a dialog: `kind` "folder" or "file", starting in folder
# `path` when it exists, else in the folder last picked from, else the home
# folder. NULL when the dialog is cancelled.
.browse <- function(kind = c("folder", "file"), caption, path = NULL) {
    kind <- match.arg(kind)
    tool <- .dialog_tool()
    if (is.null(tool)) stop("no folder dialog in this R session", call. = FALSE)
    for (p in c(path, .dialog_last$dir, path.expand("~"))) if (dir.exists(p)) break
    path <- p
    out <- switch(tool,
        option = getOption("GiottoLens.dialog")(kind, caption, path),
        rstudio = {
            fun <- if (kind == "folder") rstudioapi::selectDirectory else rstudioapi::selectFile
            if (is.null(path)) fun(caption = caption) else fun(caption = caption, path = path)
        },
        .dialog_run(tool, kind, caption, path))
    if (!is.character(out) || length(out) != 1L || is.na(out) || !nzchar(trimws(out))) return(NULL)
    out <- trimws(out)
    if (nchar(out) > 1L) out <- sub("[/\\\\]+$", "", out)
    out <- normalizePath(out, mustWork = FALSE)
    .dialog_last$dir <- dirname(out)
    out
}

.browse_folder <- function(caption = "Open a GiottoDisk project") .browse("folder", caption)

# The operating system's dialog, run as a command; its output is the path
.dialog_run <- function(tool, kind, caption, path) {
    folder <- kind == "folder"
    cmd <- switch(tool,
        osascript = {
            js <- paste(
                "function run(argv) {",
                "ObjC.import('AppKit');",
                "var folder = argv[1] === 'folder';",
                "var app = $.NSApplication.sharedApplication;",
                "app.setActivationPolicy(1);",
                "var p = $.NSOpenPanel.openPanel;",
                "p.message = argv[0];",
                "p.canChooseDirectories = folder;",
                "p.canChooseFiles = !folder;",
                "p.canCreateDirectories = true;",
                "p.allowsMultipleSelection = false;",
                "if (argv[2]) p.directoryURL = $.NSURL.fileURLWithPathIsDirectory(argv[2], true);",
                "app.activateIgnoringOtherApps(true);",
                "if (p.runModal != 1) return '';",
                "return ObjC.unwrap(p.URL.path);",
                "}")
            list("osascript", shQuote(c("-l", "JavaScript", "-e", js, caption, kind, path %||% "")))
        },
        powershell = {
            q <- function(s) paste0("'", gsub("'", "''", s), "'")
            ps <- c("Add-Type -AssemblyName System.Windows.Forms",
                "[Console]::OutputEncoding = [Text.Encoding]::UTF8",
                if (folder) c("$d = New-Object System.Windows.Forms.FolderBrowserDialog",
                    paste0("$d.Description = ", q(caption)),
                    if (!is.null(path)) paste0("$d.SelectedPath = ", q(path)),
                    "if ($d.ShowDialog() -eq 'OK') { $d.SelectedPath }")
                else c("$d = New-Object System.Windows.Forms.OpenFileDialog",
                    paste0("$d.Title = ", q(caption)),
                    if (!is.null(path)) paste0("$d.InitialDirectory = ", q(path)),
                    "if ($d.ShowDialog() -eq 'OK') { $d.FileName }"))
            enc <- jsonlite::base64_enc(iconv(paste(ps, collapse = "; "), to = "UTF-16LE",
                toRaw = TRUE)[[1L]])
            list("powershell", c("-NoProfile", "-STA", "-EncodedCommand", gsub("\\s", "", enc)))
        },
        zenity = list("zenity", c("--file-selection", if (folder) "--directory",
            paste0("--title=", shQuote(caption)),
            if (!is.null(path)) paste0("--filename=", shQuote(paste0(path, "/"))))),
        kdialog = list("kdialog", c(if (folder) "--getexistingdirectory" else "--getopenfilename",
            shQuote(path %||% path.expand("~")), "--title", shQuote(caption))))
    out <- suppressWarnings(system2(cmd[[1L]], cmd[[2L]], stdout = TRUE, stderr = TRUE))
    status <- attr(out, "status") %||% 0L
    if (status != 0L) {
        msg <- paste(out, collapse = " ")
        if (tool == "osascript" && !grepl("-128", msg, fixed = TRUE))
            stop("the folder dialog failed: ", msg, call. = FALSE)
        return(NULL)
    }
    out <- out[nzchar(trimws(out))]
    if (length(out)) out[[length(out)]]
}
