# ── Card library (experimental, see cards.R) ────────────────────────────────
#
# Ported from the Preprocessing and Spatial interactions steps: the same Giotto
# calls and parameters, with what a step read from the steps above it
# (.pre_names(), .values_of()) turned into item parameters. Each declares what
# it reads (`reads`), so a change above that it does not read leaves it done.
# A card whose verb works by several methods offers them from a menu
# (`.methods()`); the methods are Giotto's param classes and their ids.

# `params` without those of ids `ids`
.drop_params <- function(params, ids) Filter(function(q) !q$id %in% ids, params)

# `params` with id `id` in front of them (a step's `method` first)
.pick_params <- function(params, ids) Filter(function(q) q$id %in% ids, params)

.cardlib_filter <- function() .card("filter", "QC filter", kind = "filter",
    fun = "filterGiotto", changes_cells = TRUE,
    brief = "Drops cells with few features detected and features detected in few cells.",
    params = .preprocess_params()$filter,
    reads = function(p) list(.item("expression", "raw")),
    chunk = quote(
        g <- Giotto::filterGiotto(g, expression_threshold = .(expression_threshold),
            feat_det_in_min_cells = .(feat_det_in_min_cells),
            min_det_feats_per_cell = .(min_det_feats_per_cell), verbose = FALSE)),
    report = function(g, vars, p, before) {
        ids <- as.character(GiottoClass::spatIDs(before))
        kept <- as.character(GiottoClass::spatIDs(g))
        list(meta = data.frame(cell_ID = ids, pass = ifelse(ids %in% kept, "pass", "removed")),
            summary = sprintf("%d of %d cells, %d of %d features", length(kept), length(ids),
                length(GiottoClass::featIDs(g)), length(GiottoClass::featIDs(before))))
    })

# Expression values processed by Giotto param objects (processExpression()),
# in order: one step per param family, each with its method
.cardlib_process <- function() .card("process", "Process expression", kind = "process",
    fun = "processExpression",
    brief = "Expression values from others, by steps such as normalization and scaling.",
    params = list(
        .item_param("expression_values", "from", "expression", "raw"),
        .steps_param("param", "steps", c("normalize", "scale", "threshold")),
        .name_param("normalized", id = "name", label = "name")),
    reads = function(p) list(),
    check = function(p) if (length(p$param) < 2L) "add a step from the card library",
    chunk = quote(
        g <- Giotto::processExpression(g, param = .(param),
            expression_values = .(expression_values$name), name = .(name))),
    writes = function(p) list(.item("expression", p$name)),
    report = function(g, vars, p, before) list(summary = sprintf("writes %s from %s, %d step%s",
        p$name, p$expression_values$name, length(p$param) - 1L,
        if (length(p$param) == 2L) "" else "s")))

.process_verb <- c("processData", "GiottoClass")

.subcardlib_normalize <- function() .subcard("normalize", "Normalize",
    brief = "Library size, log and other normalizations (normParam).",
    .methods(ctor = "normParam", verb = .process_verb, list(
        .method("library", "library size", "libraryNormParam", ctor = "normParam",
            spec = list(scalefactor = list(label = "scale factor", slider = list(min = 100,
                max = 1e5, step = NULL, log = TRUE), min = 1))),
        .method("log", "log", "logNormParam", ctor = "normParam",
            spec = list(base = list(label = "log base", slider = list(min = 1.5, max = 10,
                step = 0.5, log = FALSE), min = 1.0001))),
        .method("pearson", "Pearson residuals", "pearsonResidNormParam", ctor = "normParam"),
        .method("osmfish", "osmFISH", "osmFISHNormParam", ctor = "normParam"),
        .method("quantile", "quantile", "quantileNormParam", ctor = "normParam"),
        .method("tf-idf", "TF-IDF", "tfidfNormParam", ctor = "normParam"),
        .method("l2", "L2", "l2NormParam", ctor = "normParam"),
        .method("arcsinh", "arcsinh", "arcsinhNormParam", ctor = "normParam",
            spec = list(c = list(label = "cofactor"))),
        .method("clr", "CLR", "clrNormParam", ctor = "normParam"))))

.subcardlib_scale <- function() .subcard("scale", "Scale",
    brief = "Z-scores per feature or per cell (scaleParam).",
    .methods(ctor = "scaleParam", verb = .process_verb, list(
        .method("zscore", "z-score", "zscoreScaleParam", ctor = "scaleParam",
            spec = list(MARGIN = .param("MARGIN", "per", list(
                .ch(1, "feature", value = "1"), .ch(2, "cell", value = "2")), "2"))),
        .method("default", "features and cells", "defaultScaleParam", ctor = "scaleParam",
            spec = list(verbose = NULL)))))

.subcardlib_threshold <- function() .subcard("threshold", "Threshold",
    brief = "1 where a value passes a threshold, else 0 (thresholdParam).",
    .methods(ctor = "thresholdParam", verb = .process_verb, list(
        .method("binarize", "binarize", "binarizeThreshParam", ctor = "thresholdParam",
            spec = list(n_bins = list(label = "histogram bins", slider = list(min = 16,
                max = 4096, step = 1, log = TRUE), min = 2))),
        .method("minmax", "min-max", "minmaxThreshParam", ctor = "thresholdParam"))))

.cardlib_hvf <- function() {
    par <- .preprocess_params()$hvf
    only <- function(ids) .pick_params(par, ids)
    .card("hvf", "Highly variable features", kind = "analyze", fun = "calculateHVF",
    brief = "Marks the features that vary most between cells.",
    methods = .methods(verb = c("analyzeData", "GiottoClass"), list(
        .method("cov_groups", "cov groups", "covGroupsParam",
            fields = only(c("zscore_threshold", "nr_expression_groups", "expression_threshold"))),
        .method("cov_loess", "cov loess", "covLoessParam",
            fields = only(c("difference_in_cov", "expression_threshold"))),
        .method("var_p_resid", "Pearson residual variance", "varParam",
            fields = only(c("var_threshold", "theta"))))),
    params = c(list(.item_param("expression_values", "expression values", "expression",
        "normalized")), .drop_params(par, c("expression_values", "method", "zscore_threshold",
        "nr_expression_groups", "expression_threshold", "difference_in_cov", "var_threshold",
        "theta"))),
    reads = function(p) list(),
    writes = function(p) list(.item("feat_meta", "hvf")),
    chunk = quote(
        g <- Giotto::calculateHVF(g, expression_values = .(expression_values$name),
            method = .(method), ..(method_args), reverse_log_scale = .(reverse_log_scale),
            logbase = .(logbase), n_top_feats = .(n_top_feats), random_subset = .(random_subset),
            set_seed = .(set_seed), seed_number = .(seed_number), calc_gini = .(calc_gini),
            show_plot = FALSE, return_plot = FALSE, save_plot = FALSE)),
    report = function(g, vars, p, before) {
        fm <- as.data.frame(GiottoClass::fDataDT(g))
        list(summary = sprintf("%d of %d features", sum(fm$hvf == "yes"), nrow(fm)))
    })
}

# Features above which a new PCA card takes the HVFs (the HVF card's
# n_top_feats default)
.pca_hvf_above <- 2000L

.cardlib_pca <- function() .card("pca", "PCA", kind = "reduce", fun = "runPCA",
    brief = "Principal components of the expression of each cell.",
    methods = .methods(verb = c("reduceData", "GiottoClass"), list(
        .method("auto", "auto", "autoPcaParam"), .method("random", "randomized", "randomPcaParam"),
        .method("irlba", "irlba", "irlbaPcaParam"), .method("exact", "exact", "exactPcaParam"))),
    params = c(list(.item_param("expression_values", "expression values", "expression",
        c("scaled", "normalized"))),
        .drop_params(.preprocess_params()$pca, c("expression_values", "rev", "method"))),
    reads = function(p) if (identical(p$feats_to_use, "hvf")) list(.item("feat_meta", "hvf")),
    # A targeted panel is read whole: HVFs pay only above what the HVF card keeps
    defaults = function(info) if (isTRUE(info$n_feats <= .pca_hvf_above))
        list(feats_to_use = "all"),
    chunk = quote(
        g <- Giotto::runPCA(g, expression_values = .(expression_values$name),
            feats_to_use = .(feats_to_use), center = .(center), scale_unit = .(scale_unit),
            ncp = .(ncp), method = .(method), set_seed = .(set_seed),
            seed_number = .(seed_number), name = .(name))),
    writes = function(p) list(.item("pca", p$name)),
    report = function(g, vars, p, before) {
        d <- GiottoClass::getDimReduction(g, reduction_method = "pca", name = p$name,
            output = "dimObj")
        ev <- d@misc$eigenvalues
        list(elbow = data.frame(PC = seq_along(ev), variance = ev / sum(ev)),
            summary = sprintf("%d components", length(ev)))
    })

.cardlib_umap <- function() .card("umap", "UMAP", kind = "reduce", fun = "runUMAP",
    brief = "A 2D embedding of the cells from their principal components.",
    params = c(list(.item_param("pca", "PCA", "pca")), .preprocess_params()$umap),
    reads = function(p) list(),
    chunk = quote(
        g <- Giotto::runUMAP(g, dim_reduction_to_use = "pca", dim_reduction_name = .(pca$name),
            dimensions_to_use = .(dimensions_to_use), n_neighbors = .(n_neighbors),
            n_components = .(n_components), n_epochs = .(n_epochs), min_dist = .(min_dist),
            spread = .(spread), init = .(init), method = .(method), batch = .(batch),
            nn_engine = .(nn_engine), set_seed = .(set_seed), seed_number = .(seed_number),
            name = .(name))),
    writes = function(p) list(.item("umap", p$name)),
    report = function(g, vars, p, before) {
        m <- GiottoClass::getDimReduction(g, reduction_method = "umap", name = p$name,
            output = "matrix")
        meta <- data.frame(cell_ID = rownames(m), m[, 1L], m[, 2L])
        names(meta)[2:3] <- paste0(p$name, c("_1", "_2"))
        list(meta = meta)
    })

.cardlib_nn_network <- function() {
    par <- .preprocess_params()$network
    snn <- .pick_params(par, c("minimum_shared", "top_shared", "keep_knn"))
    .card("nn_network", "Nearest network", kind = "network", fun = "createNearestNetwork",
    brief = "Links each cell to the cells most like it in PCA space.",
    methods = .methods(list(.method("sNN", "sNN", fields = snn), .method("kNN", "kNN"))),
    params = c(list(.item_param("pca", "PCA", "pca")),
        .drop_params(par, c("type", "minimum_shared", "top_shared", "keep_knn"))),
    reads = function(p) list(),
    prepare = function(p) {
        if (!nzchar(p$name %||% "")) p$name <- paste0(p$method, ".", p$pca$name)
        p
    },
    chunk = quote(
        g <- Giotto::createNearestNetwork(g, type = .(method), dim_reduction_to_use = "pca",
            dim_reduction_name = .(pca$name), dimensions_to_use = .(dimensions_to_use),
            k = .(k), ..(method_args), engine = .(engine), ef = .(ef), name = .(name))),
    # keep_knn keeps the kNN network an sNN network is made from. Listed first:
    # an empty network parameter below takes the last made, the network named
    writes = function(p) c(
        if (identical(p$method, "sNN") && isTRUE(p$method_args$keep_knn))
            list(.item("nn_network", paste0("kNN.", p$pca$name), type = "kNN")),
        list(.item("nn_network", p$name, type = p$method))))
}

# Clusters of a nearest network by clusterData(), whose methods are the
# network clustering params of clusterParam()
.cardlib_cluster <- function() .card("cluster", "Clusters", kind = "cluster",
    fun = "clusterData",
    brief = "Clusters the cells on a nearest network (Leiden, Louvain).",
    methods = .methods(ctor = "clusterParam", verb = c("clusterData", "GiottoClass"),
        on = "igraph", list(
        .method("leiden_igraph", "Leiden", "LeidenIgraphClusParam", ctor = "clusterParam",
            spec = list(weights = NULL, initial_membership = NULL,
                resolution = list(slider = list(min = 0.01, max = 5, step = NULL, log = TRUE),
                    min = 0.001),
                n_iterations = list(label = "iterations", integer = TRUE, min = 1),
                beta = list(label = "randomness (beta)", advanced = TRUE),
                objective_function = .param("objective_function", "objective function",
                    list(.ch("modularity", value = "modularity"), .ch("CPM", value = "CPM")),
                    "modularity"))),
        .method("louvain_community", "Louvain", "LouvainCommunityClusParam",
            ctor = "clusterParam",
            spec = list(resolution = list(slider = list(min = 0.01, max = 5, step = NULL,
                log = TRUE), min = 0.001), louv_random = list(label = "random order",
                advanced = TRUE))))),
    params = c(list(.item_param("network", "nearest network", "nn_network")), .seed_params(),
        list(.name_param("", "the method, e.g. leiden_clus"))),
    reads = function(p) list(),
    prepare = function(p) {
        if (!nzchar(p$name %||% "")) p$name <- paste0(sub("_.*$", "", p$method), "_clus")
        p
    },
    chunk = quote(
        g <- GiottoClass::clusterData(g, param = .(method_call), name = .(name),
            nn_network_to_use = .(network$type), network_name = .(network$name),
            set_seed = .(set_seed), seed_number = .(seed_number))),
    writes = function(p) list(.item("cell_group", p$name)),
    report = function(g, vars, p, before) {
        cm <- as.data.frame(GiottoClass::pDataDT(g))
        cl <- as.character(cm[[p$name]])
        lv <- unique(cl[!is.na(cl)])
        num <- suppressWarnings(as.numeric(lv))
        lv <- if (!anyNA(num)) lv[order(num)] else sort(lv)
        meta <- data.frame(cell_ID = as.character(cm$cell_ID))
        meta[[p$name]] <- factor(cl, levels = lv)
        list(meta = meta, summary = sprintf("%d clusters", length(lv)))
    })

.cardlib_markers <- function() {
    par <- .preprocess_params()$markers
    only <- function(ids) .pick_params(par, ids)
    .card("markers", "Markers", kind = "analyze", fun = "findMarkers_one_vs_all",
    brief = "The genes that tell each group of cells from the others.",
    methods = .methods(verb = c("analyzeData", "GiottoClass"), list(
        .method("scran", "scran", "scranMarkersParam", fields = only(c("pval", "logFC"))),
        .method("gini", "Gini", "giniMarkersParam",
            fields = only(c("min_expression", "min_detection"))))),
    params = c(list(
        .item_param("expression_values", "expression values", "expression",
            c("scaled", "normalized")),
        .item_param("cluster_column", "groups", "cell_group")),
        only(c("top", "min_feats"))),
    reads = function(p) list(),
    chunk = quote(
        markers <- Giotto::findMarkers_one_vs_all(g,
            expression_values = .(expression_values$name),
            cluster_column = .(cluster_column$name), method = .(method), ..(method_args),
            min_feats = .(min_feats), verbose = FALSE)),
    report = function(g, vars, p, before) {
        m <- as.data.frame(vars$markers)
        rank_col <- if (p$method == "gini") "comb_rank" else "Top"
        score_col <- if (p$method == "gini") "comb_score" else "logFC"
        m <- m[order(m$cluster, m[[rank_col]]), ]
        m <- do.call(rbind, lapply(split(m, m$cluster), utils::head, p$top))
        list(markers = data.frame(cluster = as.character(m$cluster),
                feat = as.character(m$feats), score = m[[score_col]]),
            summary = sprintf("%d markers in %d groups", nrow(m), length(unique(m$cluster))))
    })
}

.cardlib_spatial_network <- function() .card("spatial_network", "Spatial network",
    kind = "network", fun = "createSpatialNetwork",
    brief = "Links each cell to its spatial neighbors.",
    methods = .methods(list(
        .method("kNN", "k nearest", fields = list(
            .num("k", "k", 20, c(2, 50), min = 1, integer = TRUE),
            .advanced(.num("maximum_distance_knn", "max distance", "auto", c(1, 200),
                min = 0, auto = TRUE)))),
        .method("Delaunay", "Delaunay", fields = list(
            .advanced(.num("maximum_distance_delaunay", "max distance", "auto", c(1, 200),
                min = 0, auto = TRUE)))))),
    params = list(
        .advanced(.num("minimum_k", "minimum neighbors", 0, c(0, 20), min = 0,
            integer = TRUE)),
        .name_param("", "method_network, e.g. kNN_network")),
    reads = function(p) list(.item("spatial_locs", "raw")),
    prepare = function(p) {
        if (!nzchar(p$name %||% "")) p$name <- paste0(p$method, "_network")
        p
    },
    chunk = quote(
        g <- Giotto::createSpatialNetwork(g, method = .(method), ..(method_args),
            minimum_k = .(minimum_k), name = .(name), verbose = FALSE)),
    writes = function(p) list(.item("spatial_network", p$name)),
    report = function(g, vars, p, before) {
        n <- GiottoClass::getSpatialNetwork(g, name = p$name, output = "networkDT")
        list(summary = sprintf("%s: %d links, median length %.1f", p$name, nrow(n),
            if (nrow(n)) stats::median(n$distance) else NA_real_))
    })

.cardlib_proximity <- function() .card("proximity", "Proximity enrichment", kind = "analyze",
    fun = "cellProximityEnrichment",
    brief = "Which groups of cells are neighbors more or less often than by chance.",
    params = c(list(
        .item_param("network", "spatial network", "spatial_network"),
        .item_param("cell_types", "groups", "cell_group"),
        .num("number_of_simulations", "simulations", 1000, c(10, 10000), min = 1,
            integer = TRUE, log = TRUE),
        .param("adjust_method", "p-value adjustment", lapply(c("none", "fdr",
            "bonferroni", "BH", "holm", "hochberg", "hommel", "BY"),
            function(m) .ch(m, value = m)), "none")),
        .seed_params()),
    reads = function(p) list(),
    chunk = quote(
        cpe <- Giotto::cellProximityEnrichment(g, spatial_network_name = .(network$name),
            cluster_column = .(cell_types$name),
            number_of_simulations = .(number_of_simulations),
            adjust_method = .(adjust_method), set_seed = .(set_seed),
            seed_number = .(seed_number))),
    report = function(g, vars, p, before) {
        e <- as.data.frame(vars$cpe$enrichm_res)
        ab <- strsplit(as.character(e$unified_int), "--", fixed = TRUE)
        tab <- data.frame(pair = as.character(e$unified_int),
            type_a = vapply(ab, `[`, "", 1L), type_b = vapply(ab, `[`, "", 2L),
            enrichm = e$enrichm, p_adj_higher = e$p.adj_higher, p_adj_lower = e$p.adj_lower)
        list(enrichment = tab,
            summary = sprintf("%d pairs: %d enriched, %d depleted (p < 0.05)",
                nrow(tab), sum(tab$p_adj_higher < 0.05), sum(tab$p_adj_lower < 0.05)))
    })

# A variable set by hand: the cards below can take its value for parameters of
# its type (`$bind()`). Nothing runs; the code shown assigns it.
.cardlib_set_value <- function() .card("set_value", "Set value", kind = "decide",
    fun = "", local = TRUE, derived = c("sym", "value"),
    brief = "A value cards below can use, such as the PCs for UMAP and the network.",
    params = list(
        .text_param("name", "variable", default = "pcs"),
        .param("type", "type", list(.ch("range", "PCs (from:to)", value = "range"),
            .ch("number", "number", value = "number"), .ch("text", "text", value = "text")),
            "range"),
        utils::modifyList(.pcs("value_range", "value", default = c(1L, 10L)),
            list(show_if = list(type = "range"))),
        utils::modifyList(.num("value_number", "value", 1, c(0, 100), min = NULL),
            list(show_if = list(type = "number"))),
        utils::modifyList(.text_param("value_text", "value"),
            list(show_if = list(type = "text")))),
    check = function(p) {
        if (!nzchar(p$name) || !identical(make.names(p$name), p$name))
            return(paste0("'", p$name, "' is not a variable name"))
        if (identical(p$name, "g")) "g is the giotto object; pick another name"
    },
    prepare = function(p) {
        p$value <- switch(p$type, range = p$value_range, number = p$value_number,
            text = p$value_text)
        p$sym <- as.name(if (nzchar(p$name)) p$name else "x")
        p
    },
    reads = function(p) list(),
    variables = function(p) list(.variable(p$name, p$type, p$value)),
    chunk = quote(.(sym) <- .(value)))

# ── Presets ─────────────────────────────────────────────────────────────────
#
# A preset's card may give `params` and, for a steps card, `steps`: a list of
# list(sub, params).

# UMAP last: an object card's change reruns the object cards below it, and
# nothing here reads the UMAP. Normalized values as normalizeGiotto()'s
# standard method makes them.
.cardset_preprocess <- function() list(id = "preprocess", label = "Preprocessing",
    brief = "QC, normalization, PCA, clusters, their markers and UMAP.",
    cards = c(list(list(card = "filter"), list(card = "process", steps = list(
            list(sub = "normalize", params = list(method = "library")),
            list(sub = "normalize", params = list(method = "log"))))),
        lapply(c("hvf", "pca", "nn_network", "cluster", "markers", "umap"),
            function(k) list(card = k))))

.cardset_interactions <- function() list(id = "interactions", label = "Spatial interactions",
    brief = "Which groups of cells are neighbors more or less often than by chance.",
    cards = lapply(c("spatial_network", "proximity"), function(k) list(card = k)))
