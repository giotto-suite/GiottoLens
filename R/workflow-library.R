# ── Step library (experimental, see workflow.R) ─────────────────────────────
#
# Ported from the Preprocessing and Spatial interactions analyses (LensAnalysis
# steps): the same Giotto calls and parameters, with what one read from those above it
# (.pre_names(), .values_of()) turned into item parameters. Each declares what
# it reads (`reads`), so a change above that it does not read leaves it done.
# A step whose verb works by several methods offers them from a menu
# (`.methods()`); the methods are Giotto's param classes and their ids.

# `params` without those of ids `ids`
.drop_params <- function(params, ids) Filter(function(q) !q$id %in% ids, params)

# `params` with id `id` in front of them (a step's `method` first)
.pick_params <- function(params, ids) Filter(function(q) q$id %in% ids, params)

.steplib_filter <- function() .step("filter", "QC filter", kind = "filter",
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
# in order: one operation per param family, each with its method
.steplib_process <- function() .step("process", "Process expression", kind = "process",
    fun = "processExpression",
    brief = "Expression values from others, by operations such as normalization and scaling.",
    params = list(
        .item_param("expression_values", "from", "expression", "raw"),
        .operations_param("param", "operations", c("normalize", "scale", "threshold")),
        .name_param("normalized", id = "name", label = "name")),
    reads = function(p) list(),
    check = function(p) if (length(p$param) < 2L) "add an operation from the library",
    chunk = quote(
        g <- Giotto::processExpression(g, param = .(param),
            expression_values = .(expression_values$name), name = .(name))),
    writes = function(p) list(.item("expression", p$name)),
    report = function(g, vars, p, before) list(summary = sprintf("writes %s from %s, %d operation%s",
        p$name, p$expression_values$name, length(p$param) - 1L,
        if (length(p$param) == 2L) "" else "s")))

.process_verb <- c("processData", "GiottoClass")

.oplib_normalize <- function() .operation("normalize", "Normalize",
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

.oplib_scale <- function() .operation("scale", "Scale",
    brief = "Z-scores per feature or per cell (scaleParam).",
    .methods(ctor = "scaleParam", verb = .process_verb, list(
        .method("zscore", "z-score", "zscoreScaleParam", ctor = "scaleParam",
            spec = list(MARGIN = .param("MARGIN", "per", list(
                .ch(1, "feature", value = "1"), .ch(2, "cell", value = "2")), "2"))),
        .method("default", "features and cells", "defaultScaleParam", ctor = "scaleParam",
            spec = list(verbose = NULL)))))

.oplib_threshold <- function() .operation("threshold", "Threshold",
    brief = "1 where a value passes a threshold, else 0 (thresholdParam).",
    .methods(ctor = "thresholdParam", verb = .process_verb, list(
        .method("binarize", "binarize", "binarizeThreshParam", ctor = "thresholdParam",
            spec = list(n_bins = list(label = "histogram bins", slider = list(min = 16,
                max = 4096, step = 1, log = TRUE), min = 2))),
        .method("minmax", "min-max", "minmaxThreshParam", ctor = "thresholdParam"))))

.steplib_hvf <- function() {
    par <- .preprocess_params()$hvf
    only <- function(ids) .pick_params(par, ids)
    .step("hvf", "Highly variable features", kind = "analyze", fun = "calculateHVF",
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

# Features above which a new PCA step takes the HVFs (the HVF step's
# n_top_feats default)
.pca_hvf_above <- 2000L

.steplib_pca <- function() .step("pca", "PCA", kind = "reduce", fun = "runPCA",
    brief = "Principal components of the expression of each cell.",
    methods = .methods(verb = c("reduceData", "GiottoClass"), list(
        .method("auto", "auto", "autoPcaParam"), .method("random", "randomized", "randomPcaParam"),
        .method("irlba", "irlba", "irlbaPcaParam"), .method("exact", "exact", "exactPcaParam"))),
    params = c(list(.item_param("expression_values", "expression values", "expression",
        c("scaled", "normalized"))),
        .drop_params(.preprocess_params()$pca, c("expression_values", "rev", "method"))),
    reads = function(p) if (identical(p$feats_to_use, "hvf")) list(.item("feat_meta", "hvf")),
    # A targeted panel is read whole: HVFs pay only above what the HVF step keeps
    defaults = function(info) if (isTRUE(info$n_feats <= .pca_hvf_above))
        list(feats_to_use = "all"),
    chunk = quote(
        g <- Giotto::runPCA(g, expression_values = .(expression_values$name),
            feats_to_use = .(feats_to_use), center = .(center), scale_unit = .(scale_unit),
            ncp = .(ncp), method = .(method), set_seed = .(set_seed),
            seed_number = .(seed_number), name = .(name))),
    writes = function(p) list(.item("pca", p$name)),
    results = list(.result("elbow", "variance explained",
        preset = .preset("bar", x = "PC", y = "variance"))),
    report = function(g, vars, p, before) {
        d <- GiottoClass::getDimReduction(g, reduction_method = "pca", name = p$name,
            output = "dimObj")
        ev <- d@misc$eigenvalues
        list(elbow = data.frame(PC = seq_along(ev), variance = ev / sum(ev),
                cumulative = cumsum(ev) / sum(ev)),
            summary = sprintf("%d components", length(ev)))
    })

.steplib_umap <- function() .step("umap", "UMAP", kind = "reduce", fun = "runUMAP",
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

.steplib_nn_network <- function() {
    par <- .preprocess_params()$network
    snn <- .pick_params(par, c("minimum_shared", "top_shared", "keep_knn"))
    .step("nn_network", "Nearest network", kind = "network", fun = "createNearestNetwork",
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
.steplib_cluster <- function() .step("cluster", "Clusters", kind = "cluster",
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
        .method("louvain_igraph", "Louvain", "LouvainIgraphClusParam",
            ctor = "clusterParam",
            spec = list(weights = NULL, resolution = list(slider = list(min = 0.01, max = 5,
                step = NULL, log = TRUE), min = 0.001))))),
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

# Names the groups of a column from a groups node wired in, which takes its
# input groups from a result (Markers: one per cluster with its first genes)
.steplib_cell_types <- function() .step("cell_types", "Cell types", kind = "cluster",
    fun = "annotateGiotto",
    brief = "Names the groups of a column, such as clusters, by the outputs of a groups node.",
    params = list(
        .item_param("cluster_column", "groups", "cell_group"),
        .labels_param("labels", "labels"),
        .name_param("cell_type")),
    reads = function(p) list(),
    prepare = function(p) {
        if (!nzchar(p$name %||% "")) p$name <- "cell_type"
        p
    },
    check = function(p) if (!length(p$labels)) "wire a groups node into labels",
    chunk = quote(
        g <- Giotto::annotateGiotto(g, annotation_vector = .(labels),
            cluster_column = .(cluster_column$name), name = .(name))),
    writes = function(p) list(.item("cell_group", p$name)),
    report = function(g, vars, p, before) {
        cm <- as.data.frame(GiottoClass::pDataDT(g))
        v <- as.character(cm[[p$name]])
        lv <- unique(unname(p$labels))
        lv <- c(lv, setdiff(sort(unique(v[!is.na(v)])), lv))
        meta <- data.frame(cell_ID = as.character(cm$cell_ID))
        meta[[p$name]] <- factor(v, levels = lv)
        n_na <- sum(is.na(v))
        list(meta = meta, summary = sprintf("%d cell types over %d groups%s",
            length(unique(v[!is.na(v)])), length(p$labels),
            if (n_na) sprintf("; %d cells in groups not labelled", n_na) else ""))
    })

.steplib_spatial_network <- function() .step("spatial_network", "Spatial network",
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

.steplib_proximity <- function() .step("proximity", "Proximity enrichment", kind = "analyze",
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
    results = list(.result("enrichment", "enrichment by pair", group = c("type_a", "type_b"),
        preset = .preset("heatmap", row = "type_a", column = "type_b", value = "enrichm"))),
    report = function(g, vars, p, before) {
        e <- as.data.frame(vars$cpe$enrichm_res)
        ab <- strsplit(as.character(e$unified_int), "--", fixed = TRUE)
        tab <- data.frame(pair = as.character(e$unified_int),
            type_a = vapply(ab, `[`, "", 1L), type_b = vapply(ab, `[`, "", 2L),
            enrichm = e$enrichm, p_adj_higher = e$p.adj_higher, p_adj_lower = e$p.adj_lower)
        # Each pair both ways round, for a heatmap of every type by every type
        n <- nrow(tab)
        back <- tab[tab$type_a != tab$type_b, , drop = FALSE]
        back[c("type_a", "type_b")] <- back[c("type_b", "type_a")]
        tab <- rbind(tab, back)
        list(enrichment = tab,
            summary = sprintf("%d pairs: %d enriched, %d depleted (p < 0.05)",
                n, sum(tab$p_adj_higher[seq_len(n)] < 0.05),
                sum(tab$p_adj_lower[seq_len(n)] < 0.05)))
    })

# ── Spatial patterns ───────────────────────────────────────────────────────

# Genes whose expression is spatially autocorrelated over a spatial network:
# Moran's I, Geary's C or binSpect, by Giotto's spatAutoCorParam (on disk none:
# Giotto has no method for disk-backed expression yet). Their scores go into
# the feature metadata (`<method>.z`, `.p`, `.padj`), where Co-expression
# modules picks its genes.
.steplib_spatial_genes <- function() .step("spatial_genes", "Spatial genes", kind = "analyze",
    fun = "analyzeData", derived = "feats_call",
    brief = "The genes expressed in spatial patterns across the tissue, ranked.",
    methods = local({
        adjust <- .advanced(.param("adjust_method", "p-value adjustment", lapply(
            c("fdr", "BH", "BY", "holm", "hochberg", "hommel", "bonferroni", "none"),
            function(m) .ch(m, value = m)), "fdr"))
        autocor <- list(
            null = .param("null", "null model", list(
                .ch("permutation", value = "permutation"),
                .ch("covariate", "covariate groups", value = "covariate")), "permutation"),
            adjust_method = adjust)
        covariate <- list(
            .advanced(utils::modifyList(.text_param("covariate", "covariate", default = "libsize",
                placeholder = "libsize or a cell metadata column"),
                list(show_if = list(null = "covariate")))),
            .advanced(utils::modifyList(.num("n_groups", "covariate groups", 10, c(2, 50),
                min = 2, integer = TRUE), list(show_if = list(null = "covariate")))))
        .methods(verb = c("analyzeData", "GiottoClass"), ctor = "spatAutoCorParam", list(
            .method("moran", "Moran's I", "moranParam", ctor = "spatAutoCorParam",
                spec = autocor, fields = covariate),
            .method("geary", "Geary's C", "gearyParam", ctor = "spatAutoCorParam",
                spec = autocor, fields = covariate),
            .method("binspect", "binSpect", "binSpectParam", ctor = "spatAutoCorParam",
                spec = list(null = NULL, weighted = NULL, adjust_method = adjust,
                    bin_method = .param("bin_method", "binarize by", list(
                        .ch("kmeans", "k-means", value = "kmeans"),
                        .ch("rank", "rank", value = "rank")), "kmeans")))))
    }),
    params = list(
        .item_param("expression_values", "expression values", "expression",
            c("normalized", "scaled")),
        .item_param("network", "spatial network", "spatial_network"),
        .param("feats", "genes", list(.ch("all", "all", value = "all"),
            .ch("hvf", "highly variable", value = "hvf")), "all"),
        .num("top", "rows shown", 100, c(10, 1000), min = 1, integer = TRUE)),
    reads = function(p) if (identical(p$feats, "hvf")) list(.item("feat_meta", "hvf")),
    prepare = function(p) {
        p["feats_call"] <- list(if (identical(p$feats, "hvf"))
            quote(GiottoClass::fDataDT(g)[hvf == "yes", feat_ID]))
        p
    },
    chunk = quote(
        g <- Giotto::analyzeData(g, param = .(method_call),
            expression_values = .(expression_values$name),
            spatial_network_name = .(network$name), feats = .(feats_call),
            return_gobject = TRUE)),
    writes = function(p) lapply(paste0(p$method, c(".z", ".p", ".padj")),
        function(n) .item("feat_meta", n)),
    results = list(.result("spatial_genes", "spatial genes", feat = "feat",
        preset = .preset("bar", x = "feat", y = "z"))),
    report = function(g, vars, p, before) {
        fm <- as.data.frame(GiottoClass::fDataDT(g))
        col <- function(s) fm[[paste0(p$method, s)]]
        t <- data.frame(feat = as.character(fm$feat_ID), z = col(".z"), p_value = col(".p"),
            padj = col(".padj"))
        t <- t[!is.na(t$padj), , drop = FALSE]
        t <- t[order(t$padj, -t$z), , drop = FALSE]
        rownames(t) <- NULL
        list(spatial_genes = utils::head(t, p$top),
            summary = sprintf("%d genes, %d at adjusted p < 0.05 (%s)", nrow(t),
                sum(t$padj < 0.05, na.rm = TRUE), p$method))
    })

# Modules of spatially co-expressed genes: the genes a Spatial genes step
# scored best, correlated after smoothing over the network, clustered. Each
# cell's score per module is a spatial enrichment, shown as cell columns. The
# number of modules is set here; picking it from the silhouette curve, as the
# catalog's did, is a decision node's (phase 4).
.steplib_coexpression <- function() .step("coexpression", "Co-expression modules",
    kind = "analyze", fun = "spatialCoexpression", derived = "feats_call",
    brief = "Groups the spatial genes into modules expressed together across the tissue.",
    params = list(
        .item_param("expression_values", "expression values", "expression",
            c("normalized", "scaled")),
        .item_param("network", "spatial network", "spatial_network"),
        .param("scores", "spatial genes by", list(.ch("binspect", "binSpect", value = "binspect"),
            .ch("moran", "Moran's I", value = "moran"), .ch("geary", "Geary's C", value = "geary")),
            "binspect"),
        .num("padj", "adj. p below", 0.05, c(1e-10, 0.1), min = 0, max = 1, log = TRUE),
        .num("n", "genes (at most)", 80, c(10, 500), min = 3, max = 2000, integer = TRUE),
        .num("n_modules", "modules", 6, c(2, 30), min = 2, max = 100, integer = TRUE),
        .num("smoothing", "neighbor weight", "auto", c(0, 1), min = 0, max = 1, auto = TRUE,
            step = 0.05),
        .param("cor_method", "correlation", list(.ch("pearson", value = "pearson"),
            .ch("spearman", value = "spearman")), "pearson"),
        .param("score_stat", "module score", list(.ch("mean", value = "mean"),
            .ch("zmean", value = "zmean")), "mean"),
        .advanced(.num("hops", "neighbor hops", 1, c(1, 5), min = 1, max = 20, integer = TRUE)),
        .advanced(.param("weighted", "use link weights", list(.ch(FALSE, "no"),
            .ch(TRUE, "yes")), "FALSE")),
        .advanced(.param("cluster_method", "clustering linkage", lapply(c("ward.D", "ward.D2",
            "complete", "average", "single", "mcquitty", "median", "centroid"),
            function(m) .ch(m, value = m)), "ward.D")),
        .name_param("spatial_module", id = "name", label = "name")),
    reads = function(p) list(.item("feat_meta", paste0(p$scores, ".padj")),
        .item("feat_meta", paste0(p$scores, ".z"))),
    # The genes: those scored best, below the adjusted p-value
    prepare = function(p) {
        padj <- as.name(paste0(p$scores, ".padj"))
        z <- as.name(paste0(p$scores, ".z"))
        p$feats_call <- bquote(utils::head(GiottoClass::fDataDT(g)[order(.(padj), -.(z))][
            .(padj) < .(p$padj), feat_ID], .(p$n)))
        p
    },
    chunk = quote(
        g <- Giotto::spatialCoexpression(g, expression_values = .(expression_values$name),
            spatial_network_name = .(network$name), feats = .(feats_call),
            smoothing = .(smoothing), weighted = .(weighted), hops = .(hops),
            cor_method = .(cor_method), n_modules = .(n_modules),
            cluster_method = .(cluster_method), score_stat = .(score_stat), name = .(name))),
    writes = function(p) list(.item("feat_meta", p$name), .item("spat_enrich", p$name)),
    results = list(.result("genes", "genes by module", feat = "gene", group = "module")),
    report = function(g, vars, p, before) {
        fm <- as.data.frame(GiottoClass::fDataDT(g))
        fm <- fm[!is.na(fm[[p$name]]), , drop = FALSE]
        genes <- data.frame(gene = as.character(fm$feat_ID), module = as.integer(fm[[p$name]]),
            module_cor = fm[[paste0(p$name, "_cor")]])
        genes <- genes[order(genes$module, -genes$module_cor), , drop = FALSE]
        rownames(genes) <- NULL
        e <- as.data.frame(GiottoClass::getSpatialEnrichment(g, name = p$name,
            output = "data.table"))
        mods <- setdiff(names(e), "cell_ID")
        meta <- data.frame(cell_ID = as.character(e$cell_ID))
        for (k in mods) meta[[paste0(p$name, "_", k)]] <- e[[k]]
        list(meta = meta, genes = genes,
            summary = sprintf("%d genes in %d modules", nrow(genes), length(mods)))
    })

# Genes whose expression in a cell type changes next to another cell type
.steplib_icf <- function() .step("icf", "Interaction-changed genes", kind = "analyze",
    fun = "findInteractionChangedFeats", derived = "feats",
    brief = "Genes whose expression in one cell type changes next to another cell type.",
    params = list(
        .item_param("expression_values", "expression values", "expression",
            c("normalized", "scaled")),
        .item_param("groups", "cell types", "cell_group", c("cell_type", "leiden_clus")),
        .item_param("network", "spatial network", "spatial_network"),
        .param("diff_test", "test", list(.ch("permutation", value = "permutation"),
            .ch("limma", value = "limma", disk = FALSE), .ch("t.test", value = "t.test",
            disk = FALSE), .ch("wilcox", value = "wilcox", disk = FALSE)), "permutation"),
        .num("nr_permutations", "permutations", 1000, c(10, 10000), min = 1, integer = TRUE,
            log = TRUE),
        .param("adjust_method", "p-value adjustment", lapply(c("fdr", "bonferroni", "BH",
            "holm", "hochberg", "hommel", "BY", "none"), function(m) .ch(m, value = m)), "fdr"),
        .advanced(.text_param("selected_feats", "genes to test", placeholder = "all genes")),
        .advanced(.num("minimum_unique_cells", "min cells of the cell type", 1, c(1, 50),
            min = 1, integer = TRUE)),
        .advanced(.num("minimum_unique_int_cells", "min cells of the neighbor type", 1,
            c(1, 50), min = 1, integer = TRUE)),
        .advanced(.param("exclude_selected_cells_from_test",
            "exclude neighbor-linked cells from other",
            list(.ch(TRUE, "yes"), .ch(FALSE, "no")), "TRUE")),
        .advanced(.num("seed_number", "seed", 1234, c(1, 10000), min = 0, integer = TRUE))),
    reads = function(p) list(),
    prepare = function(p) {
        f <- trimws(strsplit(p$selected_feats %||% "", ",", fixed = TRUE)[[1L]])
        p["feats"] <- list(if (length(f <- f[nzchar(f)])) f)
        p
    },
    # Giotto's test lives in edgeicg, which is not on CRAN
    check = function(p) if (!requireNamespace("edgeicg", quietly = TRUE))
        "needs the edgeicg package: devtools::install_github(\"drieslab/edgeicg\")",
    chunk = quote(
        icf <- Giotto::findInteractionChangedFeats(g,
            expression_values = .(expression_values$name), selected_feats = .(feats),
            cluster_column = .(groups$name), spatial_network_name = .(network$name),
            minimum_unique_cells = .(minimum_unique_cells),
            minimum_unique_int_cells = .(minimum_unique_int_cells), diff_test = .(diff_test),
            nr_permutations = .(nr_permutations), adjust_method = .(adjust_method),
            exclude_selected_cells_from_test = .(exclude_selected_cells_from_test),
            do_parallel = FALSE, seed_number = .(seed_number))),
    results = list(.result("icf", "interaction-changed genes", feat = "gene",
        group = c("cell_type", "neighbor_type"))),
    report = function(g, vars, p, before) {
        s <- as.data.frame(vars$icf$ICFscores)
        t <- data.frame(gene = as.character(s$feats), cell_type = as.character(s$cell_type),
            neighbor_type = as.character(s$int_cell_type), cells = s$nr_select,
            neighbor_cells = s$int_nr_select, sel = s$sel, other = s$other,
            log2fc = s$log2fc, p_adj = s$p.adj)
        t <- t[order(t$p_adj, -abs(t$log2fc)), , drop = FALSE]
        rownames(t) <- NULL
        list(icf = utils::head(t, 2000L), summary = sprintf(
            "%d gene x cell type pairs tested, %d at adjusted p < 0.05", nrow(t),
            sum(t$p_adj < 0.05, na.rm = TRUE)))
    })

# ── Niches ─────────────────────────────────────────────────────────────────

# Per cell, the share of each group among its spatial neighbors
.steplib_composition <- function() .step("composition", "Neighborhood composition",
    kind = "analyze", fun = "calculateLabelProportions",
    brief = "For each cell, the share of each cell type among its spatial neighbors.",
    params = list(
        .item_param("network", "spatial network", "spatial_network"),
        .item_param("groups", "groups", "cell_group", c("cell_type", "leiden_clus")),
        .name_param("proportions", id = "name", label = "name")),
    reads = function(p) list(),
    chunk = quote(
        g <- GiottoClass::calculateLabelProportions(g, labels = .(groups$name),
            group_method = "spatialnetwork", spatial_network_name = .(network$name),
            name = .(name), output = "gobject")),
    writes = function(p) list(.item("spat_enrich", p$name)),
    report = function(g, vars, p, before) {
        e <- GiottoClass::getSpatialEnrichment(g, name = p$name, output = "data.table")
        list(summary = sprintf("%d cells, %d groups", nrow(e), ncol(e) - 1L))
    })

# Cells grouped by their neighborhood composition, by k-means: niche 1 the
# largest. k is set here; picking it from the silhouette curve, as the
# catalog's Niches did, is a decision node's (phase 4).
.steplib_niches <- function() .step("niches", "Niche clusters", kind = "cluster",
    fun = "kmeans",
    brief = "Groups the cells by the mix of cell types around them.",
    params = list(
        .item_param("proportions", "composition", "spat_enrich"),
        .num("k", "niches (k)", 6, c(2, 20), min = 2, integer = TRUE),
        .advanced(.num("iter_max", "max iterations", 1000, c(10, 5000), min = 1,
            integer = TRUE, log = TRUE)),
        .advanced(.num("nstart", "random starts", 100, c(1, 500), min = 1, integer = TRUE,
            log = TRUE)),
        .advanced(.param("algorithm", "k-means algorithm", lapply(c("Hartigan-Wong",
            "Lloyd", "Forgy", "MacQueen"), function(m) .ch(m, value = m)), "Hartigan-Wong")),
        .advanced(.num("seed", "seed", 1234, c(1, 10000), min = 0, integer = TRUE)),
        .name_param("niche", id = "name", label = "name")),
    reads = function(p) list(),
    chunk = quote({
        prop <- as.data.frame(GiottoClass::getSpatialEnrichment(g, name = .(proportions$name),
            output = "data.table"))
        set.seed(.(seed))
        km <- stats::kmeans(as.matrix(prop[setdiff(names(prop), "cell_ID")]), centers = .(k),
            iter.max = .(iter_max), nstart = .(nstart), algorithm = .(algorithm))
        g <- GiottoClass::addCellMetadata(g, new_metadata = stats::setNames(data.frame(
            prop$cell_ID, paste("niche", match(km$cluster, order(-km$size)))),
            c("cell_ID", .(name))), by_column = TRUE, column_cell_ID = "cell_ID")
    }),
    writes = function(p) list(.item("cell_group", p$name)),
    results = list(.result("composition", "composition by niche",
        group = c("niche", "cell_type"),
        preset = .preset("heatmap", row = "niche", column = "cell_type", value = "proportion"))),
    report = function(g, vars, p, before) {
        prop <- vars$prop
        types <- setdiff(names(prop), "cell_ID")
        cm <- as.data.frame(GiottoClass::pDataDT(g))
        niche <- as.character(cm[[p$name]])
        lv <- paste("niche", sort(unique(as.integer(sub("niche ", "", niche[!is.na(niche)],
            fixed = TRUE)))))
        at <- niche[match(prop$cell_ID, cm$cell_ID)]
        comp <- do.call(rbind, lapply(lv, function(k) {
            rows <- which(at == k)
            data.frame(niche = k, cell_type = types, cells = length(rows),
                proportion = unname(colMeans(as.matrix(prop[rows, types, drop = FALSE]))))
        }))
        meta <- data.frame(cell_ID = as.character(cm$cell_ID))
        meta[[p$name]] <- factor(niche, levels = lv)
        sizes <- table(factor(niche, levels = lv))
        list(meta = meta, composition = comp,
            summary = paste0(length(lv), " niches: ",
                paste(sprintf("%s %d", names(sizes), as.integer(sizes)), collapse = ", ")))
    })

# ── Selections (the viewer's saved selections, adr/0029) ────────────────────

.steplib_subset <- function() .step("subset", "Subset to a selection", kind = "filter",
    fun = "subsetGiotto", changes_cells = TRUE,
    brief = "Keeps the cells of a saved selection, for the steps below.",
    params = list(.selection_param("selection", "selection")),
    reads = function(p) list(),
    chunk = quote(
        g <- GiottoClass::subsetGiotto(g,
            cell_ids = intersect(.(selection), GiottoClass::spatIDs(g)), verbose = FALSE)),
    report = function(g, vars, p, before) {
        ids <- as.character(GiottoClass::spatIDs(before))
        kept <- as.character(GiottoClass::spatIDs(g))
        list(meta = data.frame(cell_ID = ids, pass = ifelse(ids %in% kept, "pass", "removed")),
            summary = sprintf("%d of %d cells", length(kept), length(ids)))
    })

# Markers of one group of cells against another: a table of genes by group,
# in rank order, with the columns Giotto's method gives
.markers_table <- function(m) {
    m <- as.data.frame(m)
    names(m) <- gsub(".", "_", names(m), fixed = TRUE)
    names(m)[names(m) == "feats"] <- "feat"
    names(m)[names(m) == "cluster"] <- "group"
    if ("summary_logFC" %in% names(m)) {
        m <- m[!startsWith(names(m), "logFC")]
        names(m)[names(m) == "summary_logFC"] <- "logFC"
    }
    if ("comb_score" %in% names(m)) m <- m[is.finite(m$comb_score), , drop = FALSE]
    rank <- intersect(c("Top", "comb_rank", "ranking"), names(m))
    if (nrow(m)) {
        m$group <- as.character(m$group)
        m <- m[order(m$group, if (length(rank)) m[[rank[[1L]]]] else seq_len(nrow(m))), ,
            drop = FALSE]
    }
    m <- m[c(intersect(c("group", "feat"), names(m)), setdiff(names(m), c("group", "feat")))]
    rownames(m) <- NULL
    m
}

# Markers: each group of a column against the rest (one table per group), or
# one set of cells against another, the second else the rest: groups of a
# column, or saved selections. One step, as all three are findMarkers()
# family calls by the same methods.
.steplib_markers <- function() {
    par <- .preprocess_params()$markers
    only <- function(ids) .pick_params(par, ids)
    when <- function(pars, modes) lapply(pars, utils::modifyList,
        list(show_if = list(compare = modes)))
    .step("markers", "Markers", kind = "analyze", fun = "findMarkers_one_vs_all",
    derived = "call",
    brief = "The genes that tell groups of cells apart: each group from the rest, or one set from another.",
    methods = .methods(verb = c("analyzeData", "GiottoClass"), list(
        .method("scran", "scran", "scranMarkersParam",
            fields = when(only(c("pval", "logFC")), "each")),
        .method("gini", "Gini", "giniMarkersParam",
            fields = only(c("min_expression", "min_detection"))))),
    params = c(list(
        .param("compare", "compare", list(
            .ch("each", "each group vs rest", value = "each"),
            .ch("groups", "group vs group", value = "groups"),
            .ch("selections", "selection vs selection", value = "selections")), "each"),
        .item_param("expression_values", "expression values", "expression",
            c("scaled", "normalized"))),
        when(list(.item_param("cluster_column", "groups", "cell_group")), c("each", "groups")),
        when(list(
            .text_param("group_1", "group 1", placeholder = "group names, comma-separated"),
            .text_param("group_2", "group 2", placeholder = "empty: all other groups")),
            "groups"),
        when(list(
            .selection_param("a", "selection"),
            .selection_param("b", "against", optional = TRUE)), "selections"),
        when(only(c("top", "min_feats")), "each")),
    reads = function(p) list(),
    # The call for the comparison picked; a pair's second side, when empty, is
    # every other group of the column, or every other cell
    prepare = function(p) {
        vals <- p$expression_values$name
        if (p$compare == "each") {
            p$call <- bquote(Giotto::findMarkers_one_vs_all(g, expression_values = .(vals),
                cluster_column = .(p$cluster_column$name), method = .(p$method),
                ..(p$method_args), min_feats = .(p$min_feats), verbose = FALSE), splice = TRUE)
            return(p)
        }
        if (p$compare == "groups") {
            p$g1 <- .text_list(p$group_1)
            g2 <- .text_list(p$group_2)
            p$g1_label <- paste(p$g1, collapse = ", ")
            p$g2_label <- if (length(g2)) paste(g2, collapse = ", ") else "rest"
            col <- p$cluster_column$name
            p$g2 <- if (length(g2)) g2 else bquote(setdiff(
                unique(stats::na.omit(GiottoClass::pDataDT(g)[[.(col)]])), .(p$g1)))
            gg <- quote(g)
        } else {
            # The cells of `a` and of `b` (else every other cell), those in both left out
            ids <- quote(GiottoClass::spatIDs(g))
            p$g1 <- p$g1_label <- p$a_name
            p$g2 <- p$g2_label <- if (nzchar(p$b_name)) p$b_name else "rest"
            labels <- if (nzchar(p$b_name))
                bquote(ifelse(.(ids) %in% setdiff(.(p$a), .(p$b)), .(p$a_name),
                    ifelse(.(ids) %in% setdiff(.(p$b), .(p$a)), .(p$b_name), NA)))
                else bquote(ifelse(.(ids) %in% .(p$a), .(p$a_name), "rest"))
            col <- "lens_compare"
            gg <- bquote(GiottoClass::addCellMetadata(g, new_metadata = data.frame(
                cell_ID = GiottoClass::spatIDs(g), lens_compare = .(labels)),
                by_column = TRUE, column_cell_ID = "cell_ID"))
        }
        p$call <- bquote(Giotto::findMarkers(.(gg), expression_values = .(vals),
            cluster_column = .(col), method = .(p$method), ..(p$method_args),
            group_1 = .(p$g1), group_2 = .(p$g2), group_1_name = .(p$g1_label),
            group_2_name = .(p$g2_label)), splice = TRUE)
        p
    },
    check = function(p) switch(p$compare,
        groups = {
            both <- intersect(p$g1, if (is.character(p$g2)) p$g2)
            if (!length(p$g1)) "name the groups of group 1"
            else if (length(both)) paste("in group 1 and group 2:", paste(both, collapse = ", "))
        },
        selections = if (identical(p$a_name, p$b_name)) "compare two different selections"),
    chunk = quote(markers <- .(call)),
    # scran gives a fold change for a pair: a volcano
    results = function(p) list(.result("markers", "markers", feat = "feat", group = "group",
        preset = if (p$compare != "each" && p$method == "scran")
            .preset("scatter", x = "logFC", y = "neg_log10_FDR", colour = "direction"))),
    report = function(g, vars, p, before) {
        if (p$compare == "each") {
            m <- as.data.frame(vars$markers)
            rank_col <- if (p$method == "gini") "comb_rank" else "Top"
            score_col <- if (p$method == "gini") "comb_score" else "logFC"
            m <- m[order(m$cluster, m[[rank_col]]), ]
            m <- do.call(rbind, lapply(split(m, m$cluster), utils::head, p$top))
            return(list(markers = data.frame(group = as.character(m$cluster),
                    feat = as.character(m$feats), score = m[[score_col]]),
                summary = sprintf("%d markers in %d groups", nrow(m),
                    length(unique(m$cluster)))))
        }
        m <- vars$markers
        if (!is.data.frame(m)) m <- m[[1L]]
        m <- .markers_table(m)
        if (all(c("logFC", "FDR") %in% names(m))) {
            m$neg_log10_FDR <- -log10(pmax(m$FDR, 1e-300))
            m$direction <- ifelse(!is.na(m$FDR) & m$FDR < 0.05,
                ifelse(m$logFC > 0, paste("higher in", p$g1_label),
                    paste("higher in", p$g2_label)), "not significant")
        }
        list(markers = m, summary = sprintf("%d genes, %s vs %s (%s)", nrow(m), p$g1_label,
            p$g2_label, p$method))
    })
}

# ── Templates ─────────────────────────────────────────────────────────────────
#
# A template's step may give `params` and, for a step with operations,
# `operations`: a list of list(op, params). A template's `nodes` are value
# nodes, each list(name, wires = list of c(step, parameter)): the node takes
# the value of the first parameter it is wired to (another name when taken).

# UMAP last: an object step's change reruns the object steps below it, and
# nothing here reads the UMAP. Normalized values as normalizeGiotto()'s
# standard method makes them.
.template_preprocess <- function() list(id = "preprocess", label = "Preprocessing",
    brief = "QC, normalization, PCA, clusters, their markers and UMAP.",
    steps = c(list(list(step = "filter"), list(step = "process", operations = list(
            list(op = "normalize", params = list(method = "library")),
            list(op = "normalize", params = list(method = "log"))))),
        lapply(c("hvf", "pca", "nn_network", "cluster", "markers", "umap", "cell_types"),
            function(k) list(step = k))),
    # The PCs the network and UMAP use, set once for both; the clusters
    # grouped into cell types by their markers (a cluster in none keeps its
    # number until it is)
    nodes = list(list(name = "pcs", wires = list(c("nn_network", "dimensions_to_use"),
        c("umap", "dimensions_to_use"))),
        list(name = "cell_groups", type = "groups", value = list(unassigned = "keep"),
            from = c("markers", "markers"), wires = list(c("cell_types", "labels")))))

.template_interactions <- function() list(id = "interactions", label = "Spatial interactions",
    brief = "Which groups of cells are neighbors more or less often than by chance.",
    steps = lapply(c("spatial_network", "proximity"), function(k) list(step = k)))

# The catalog's other analyses, as templates added below Preprocessing (or on
# an object that has clusters or cell types already)
.template_spatial_genes <- function() list(id = "spatial_genes", label = "Spatial genes",
    brief = "Which genes are expressed in spatial patterns across the tissue.",
    steps = lapply(c("spatial_network", "spatial_genes"), function(k) list(step = k)))

.template_coexpression <- function() list(id = "coexpression",
    label = "Spatial co-expression modules",
    brief = "Modules of spatial genes expressed together, and where each module is high.",
    steps = list(list(step = "spatial_network"),
        list(step = "spatial_genes", params = list(method = "binspect")),
        list(step = "coexpression")))

.template_niches <- function() list(id = "niches", label = "Niches",
    brief = "Groups the cells by the mix of cell types around them.",
    steps = lapply(c("spatial_network", "composition", "niches"), function(k) list(step = k)))

.template_icf <- function() list(id = "icf", label = "Interaction-changed genes",
    brief = "Genes whose expression in one cell type changes next to another cell type.",
    steps = lapply(c("spatial_network", "icf"), function(k) list(step = k)))
