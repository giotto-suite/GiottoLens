# ── Card library (experimental, see cards.R) ────────────────────────────────
#
# Ported from the Preprocessing and Spatial interactions steps: the same Giotto
# calls and parameters, with what a step read from the steps above it
# (.pre_names(), .values_of()) turned into item parameters. Each declares what
# it reads (`reads`), so a change above that it does not read leaves it done.

# `params` without those of ids `ids`
.drop_params <- function(params, ids) Filter(function(q) !q$id %in% ids, params)

.cardlib_filter <- function() .card("filter", "QC filter", group = "filter",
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
        list(meta = data.frame(cell_ID = ids,
                qc_pass = ifelse(ids %in% kept, "pass", "removed")),
            summary = sprintf("%d of %d cells, %d of %d features", length(kept), length(ids),
                length(GiottoClass::featIDs(g)), length(GiottoClass::featIDs(before))))
    })

.cardlib_normalize <- function() .card("normalize", "Normalize", group = "process",
    fun = "normalizeGiotto",
    brief = "Normalizes raw counts, optionally log-transformed and z-scored.",
    params = .preprocess_params()$normalize,
    reads = function(p) list(.item("expression", "raw")),
    chunk = quote(
        g <- Giotto::normalizeGiotto(g, norm_methods = .(norm_methods),
            library_size_norm = .(library_size_norm), scalefactor = .(scalefactor),
            log_norm = .(log_norm), logbase = .(logbase), scale_feats = .(scale),
            scale_cells = .(scale), scale_order = .(scale_order), theta = .(theta),
            verbose = FALSE)),
    writes = function(p) c(list(.item("expression", "normalized")),
        if (isTRUE(p$scale)) list(.item("expression", "scaled"))),
    report = function(g, vars, p, before) list(summary = paste0("writes ",
        if (isTRUE(p$scale)) "normalized and scaled" else "normalized", " values")))

.cardlib_hvf <- function() .card("hvf", "Highly variable features", group = "process",
    fun = "calculateHVF",
    brief = "Marks the features that vary most between cells.",
    params = c(list(.item_param("expression_values", "expression values", "expression",
        "normalized")), .drop_params(.preprocess_params()$hvf, "expression_values")),
    reads = function(p) list(),
    writes = function(p) list(.item("feat_meta", "hvf")),
    chunk = quote(
        g <- Giotto::calculateHVF(g, expression_values = .(expression_values$name),
            method = .(method), reverse_log_scale = .(reverse_log_scale), logbase = .(logbase),
            expression_threshold = .(expression_threshold),
            nr_expression_groups = .(nr_expression_groups),
            zscore_threshold = .(zscore_threshold), difference_in_cov = .(difference_in_cov),
            var_threshold = .(var_threshold), n_top_feats = .(n_top_feats), theta = .(theta),
            random_subset = .(random_subset), set_seed = .(set_seed),
            seed_number = .(seed_number), calc_gini = .(calc_gini),
            show_plot = FALSE, return_plot = FALSE, save_plot = FALSE)),
    report = function(g, vars, p, before) {
        fm <- as.data.frame(GiottoClass::fDataDT(g))
        list(summary = sprintf("%d of %d features", sum(fm$hvf == "yes"), nrow(fm)))
    })

.cardlib_pca <- function() .card("pca", "PCA", group = "reduce", fun = "runPCA",
    brief = "Principal components of the expression of each cell.",
    params = c(list(.item_param("expression_values", "expression values", "expression",
        c("scaled", "normalized"))),
        .drop_params(.preprocess_params()$pca, c("expression_values", "rev"))),
    reads = function(p) if (identical(p$feats_to_use, "hvf")) list(.item("feat_meta", "hvf")),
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

.cardlib_umap <- function() .card("umap", "UMAP", group = "reduce", fun = "runUMAP",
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

.cardlib_nn_network <- function() .card("nn_network", "Nearest network", group = "cluster",
    fun = "createNearestNetwork",
    brief = "Links each cell to the cells most like it in PCA space.",
    params = c(list(.item_param("pca", "PCA", "pca")), .preprocess_params()$network),
    reads = function(p) list(),
    prepare = function(p) {
        if (!nzchar(p$name %||% "")) p$name <- paste0(p$type, ".", p$pca$name)
        p
    },
    chunk = quote(
        g <- Giotto::createNearestNetwork(g, type = .(type), dim_reduction_to_use = "pca",
            dim_reduction_name = .(pca$name), dimensions_to_use = .(dimensions_to_use),
            k = .(k), minimum_shared = .(minimum_shared), top_shared = .(top_shared),
            engine = .(engine), ef = .(ef), keep_knn = .(keep_knn), name = .(name))),
    # keep_knn keeps the kNN network an sNN network is made from
    writes = function(p) c(list(.item("nn_network", p$name, type = p$type)),
        if (identical(p$type, "sNN") && isTRUE(p$keep_knn))
            list(.item("nn_network", paste0("kNN.", p$pca$name), type = "kNN"))))

.cardlib_leiden <- function() .card("leiden", "Leiden clusters", group = "cluster",
    fun = "doLeidenCluster",
    brief = "Clusters the cells on a nearest network.",
    params = c(list(.item_param("network", "nearest network", "nn_network")),
        .preprocess_params()$leiden),
    reads = function(p) list(),
    chunk = quote(
        g <- Giotto::doLeidenCluster(g, nn_network_to_use = .(network$type),
            network_name = .(network$name), objective_function = .(objective_function),
            weights = .(weights), resolution = .(resolution), beta = .(beta),
            n_iterations = .(n_iterations), set_seed = .(set_seed),
            seed_number = .(seed_number), name = .(name))),
    writes = function(p) list(.item("cell_group", p$name)),
    report = function(g, vars, p, before) {
        cm <- as.data.frame(GiottoClass::pDataDT(g))
        cl <- as.character(cm[[p$name]])
        lv <- as.character(sort(unique(as.integer(cl))))
        meta <- data.frame(cell_ID = as.character(cm$cell_ID))
        meta[[p$name]] <- factor(cl, levels = lv)
        list(meta = meta, summary = sprintf("%d clusters", length(lv)))
    })

.cardlib_markers <- function() .card("markers", "Markers", group = "analyze",
    fun = "findMarkers_one_vs_all",
    brief = "The genes that tell each group of cells from the others.",
    params = c(list(
        .item_param("expression_values", "expression values", "expression",
            c("scaled", "normalized")),
        .item_param("cluster_column", "groups", "cell_group")),
        Filter(function(q) q$id %in% c("method", "top", "pval", "logFC", "min_feats",
            "min_expression", "min_detection"), .preprocess_params()$markers)),
    reads = function(p) list(),
    chunk = quote(
        markers <- Giotto::findMarkers_one_vs_all(g,
            expression_values = .(expression_values$name),
            cluster_column = .(cluster_column$name), method = .(method), pval = .(pval),
            logFC = .(logFC), min_feats = .(min_feats), min_expression = .(min_expression),
            min_detection = .(min_detection), verbose = FALSE)),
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

.cardlib_spatial_network <- function() .card("spatial_network", "Spatial network",
    group = "spatial", fun = "createSpatialNetwork",
    brief = "Links each cell to its spatial neighbors.",
    params = list(
        .param("method", "method", list(.ch("kNN", value = "kNN"),
            .ch("Delaunay", value = "Delaunay")), "kNN"),
        .num("k", "k (kNN)", 20, c(2, 50), min = 1, integer = TRUE),
        .advanced(.num("maximum_distance_knn", "max distance (kNN)", "auto", c(1, 200),
            min = 0, auto = TRUE)),
        .advanced(.num("minimum_k", "minimum neighbors", 0, c(0, 20), min = 0,
            integer = TRUE)),
        .name_param("", "method_network, e.g. kNN_network")),
    reads = function(p) list(.item("spatial_locs", "raw")),
    prepare = function(p) {
        if (!nzchar(p$name %||% "")) p$name <- paste0(p$method, "_network")
        p
    },
    chunk = quote(
        g <- Giotto::createSpatialNetwork(g, method = .(method), k = .(k),
            maximum_distance_knn = .(maximum_distance_knn), minimum_k = .(minimum_k),
            name = .(name), verbose = FALSE)),
    writes = function(p) list(.item("spatial_network", p$name)),
    report = function(g, vars, p, before) {
        n <- GiottoClass::getSpatialNetwork(g, name = p$name, output = "networkDT")
        list(summary = sprintf("%s: %d links, median length %.1f", p$name, nrow(n),
            if (nrow(n)) stats::median(n$distance) else NA_real_))
    })

.cardlib_proximity <- function() .card("proximity", "Proximity enrichment", group = "analyze",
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

# ── Presets ─────────────────────────────────────────────────────────────────

# UMAP last: an object card's change reruns the object cards below it, and
# nothing here reads the UMAP
.cardset_preprocess <- function() list(id = "preprocess", label = "Preprocessing",
    brief = "QC, normalization, PCA, clusters, their markers and UMAP.",
    cards = lapply(c("filter", "normalize", "hvf", "pca", "nn_network", "leiden", "markers",
        "umap"), function(k) list(card = k)))

.cardset_interactions <- function() list(id = "interactions", label = "Spatial interactions",
    brief = "Which groups of cells are neighbors more or less often than by chance.",
    cards = lapply(c("spatial_network", "proximity"), function(k) list(card = k)))
