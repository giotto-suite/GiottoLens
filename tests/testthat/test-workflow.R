test_that("a step is an object step when its chunk assigns g", {
    obj <- .step("x", "X", quote(g <- f(g, a = .(a))), kind = "process",
        params = list(.text_param("a", "a")))
    res <- .step("y", "Y", quote(out <- f(g, a = .(a$name))), kind = "analyze",
        params = list(.item_param("a", "a", "pca")))
    expect_true(obj$object)
    expect_false(res$object)
    expect_error(.step("z", "Z", quote(g <- f(g, .(b))), kind = "process", params = list()),
        "uses b")
    expect_error(.step("z", "Z", quote(g <- f(g)), kind = "plot"), "kind must be")
    expect_identical(.chunk_text(.fill_chunk(obj$chunk, list(a = "p c"))),
        "g <- f(g, a = \"p c\")")
})

test_that("items name what a step reads; an empty one takes a preferred or the last", {
    av <- list(.item("expression", "raw"), .item("expression", "normalized"),
        .item("expression", "scaled"), .item("pca", "pca"), .item("pca", "pca2"))
    par <- .item_param("v", "v", "expression", c("scaled", "normalized"))
    expect_identical(.pick_item(av, par, "")$name, "scaled")
    expect_identical(.pick_item(av, par, "raw")$name, "raw")
    expect_null(.pick_item(av, par, "nope"))
    expect_identical(.pick_item(av, .item_param("p", "p", "pca"), "")$name, "pca2")
    expect_null(.pick_item(av, .item_param("n", "n", "nn_network"), ""))
})

# A workflow over the analysis fixture in this session, with steps `steps` besides
# the library's. `ran()` and `rebased()` list the steps the worker ran or put
# on a new object since `clear()`.
lens_workflow_local <- function(steps = list(), selections = NULL) {
    fx <- lens_analysis_fixture()
    run <- .local_runner(fx$mem)
    ch <- .LensWorkflow$new(run, root = "snapshot:test", steps = steps, selections = selections)
    priv <- get("private", ch$.__enclos_env__)
    from <- 0L
    how <- function(h) {
        runs <- priv$runs[seq_along(priv$runs) > from]
        vapply(Filter(function(r) r$how == h, runs), `[[`, "", "id")
    }
    list(ch = ch, priv = priv, state = run$state,
        ran = function() how("ran"), rebased = function() how("rebased"),
        clear = function() from <<- length(priv$runs))
}

# The Preprocessing template without its Cell types step, which its own
# tests cover
lens_workflow_preprocess <- function(ch) {
    ch$add_template("preprocess")
    ch$remove("cell_types")
    ch$remove("save")
    ch$set("filter", min_det_feats_per_cell = 10, feat_det_in_min_cells = 10)
    ch$set("pca", feats_to_use = "all", ncp = 10)
    ch
}

test_that("a workflow runs its steps in order and shows the code it ran", {
    r <- lens_workflow_local()
    ch <- lens_workflow_preprocess(r$ch)
    it <- ch$items()
    expect_true(all(c("normalized", "pca", "umap", "sNN.pca", "leiden_clus") %in% it$name))
    expect_identical(it$by[it$name == "sNN.pca"], "nn_network")
    expect_true(all(ch$steps()$status == "stale"))
    suppressMessages(ch$run())
    d <- ch$steps()
    expect_identical(d$status, rep("done", 8L))
    expect_identical(d$object, c(rep(TRUE, 6L), FALSE, TRUE))
    expect_true(all(d$declared))
    expect_match(d$message[d$id == "cluster"], "3 clusters")
    expect_identical(d$kind, c("filter", "process", "analyze", "reduce", "network", "cluster",
        "analyze", "reduce"))
    expect_setequal(unique(ch$result("markers")$markers$group), c("1", "2", "3"))
    code <- ch$code()
    expect_match(code, "min_det_feats_per_cell = 10L", fixed = TRUE)
    expect_match(code, "runUMAP(g, dim_reduction_to_use = \"pca\", dim_reduction_name = \"pca\"",
        fixed = TRUE)
    expect_match(code, "markers <- Giotto::findMarkers_one_vs_all", fixed = TRUE)
    expect_match(code, "cluster_column = \"leiden_clus\"", fixed = TRUE)
    # keep_knn also writes kNN.pca: Leiden still takes the sNN network
    expect_match(code, "nn_network_to_use = \"sNN\", network_name = \"sNN.pca\"", fixed = TRUE)
})

test_that("a Process step runs its steps as Giotto param objects", {
    r <- lens_workflow_local()
    ch <- lens_workflow_preprocess(r$ch)
    code <- gsub("\\s+", " ", ch$code())
    expect_match(code, paste0("g <- GiottoClass::processData(g, param = list(Giotto::normParam(",
        "\"library\", scalefactor = 6000), Giotto::normParam(\"log\", base = 2, offset = 1)), ",
        "key = GiottoClass::gkey(slot = \"expression\", name = \"raw\"), ",
        "name = \"normalized\")"), fixed = TRUE)
    suppressMessages(ch$run("process"))
    # As normalizeGiotto()'s standard method makes them
    fx <- lens_analysis_fixture()
    ref <- suppressMessages(Giotto::normalizeGiotto(Giotto::filterGiotto(fx$mem,
        expression_threshold = 1, feat_det_in_min_cells = 10, min_det_feats_per_cell = 10,
        verbose = FALSE), verbose = FALSE))
    val <- function(g) as.matrix(GiottoClass::getExpression(g, values = "normalized",
        output = "matrix"))
    g <- r$state$cache[[r$priv$plan()$process$okey]]
    expect_equal(val(g), val(ref))

    # The template's steps: two Normalize steps, by library size then log
    st <- r$priv$spine$process$values$param
    expect_identical(vapply(st, `[[`, "", "id"), c("normalize", "normalize_2"))
    expect_identical(vapply(st, function(x) x$values$method, ""), c("library", "log"))

    r$clear()
    ch$set_operation("process", "normalize_2", base = 10)
    expect_match(ch$code(), "Giotto::normParam(\"log\", base = 10, offset = 1)", fixed = TRUE)
    suppressMessages(ch$run("pca"))
    expect_identical(r$ran(), c("process", "hvf", "pca"))
    ch$move_operation("process", "normalize_2", 1L)
    expect_identical(ch$steps()$status[[2L]], "stale")
    # Another method: its own fields, the others' left out of the code
    ch$set_operation("process", "normalize", method = "pearson")
    expect_match(ch$code(), "Giotto::normParam(\"pearson\", theta = 100)", fixed = TRUE)
    expect_no_match(ch$code(), "normParam(\"pearson\", scalefactor", fixed = TRUE)
    ch$remove_operation("process", "normalize_2")
    ch$remove_operation("process", "normalize")
    expect_match(ch$steps()$message[[2L]], "add an operation")
    expect_error(ch$add_operation("process", "nope"), "takes normalize, scale, threshold")
    expect_error(ch$set("process", param = list()), "add_operation")
    expect_error(ch$set_operation("process", "nope", base = 2), "no operation 'nope'")
})

test_that("a method's fields come from its Giotto param class", {
    subs <- .operation_library()
    expect_setequal(names(subs), c("normalize", "scale", "threshold"))
    ids <- vapply(subs$normalize$params, `[[`, "", "id")
    expect_identical(ids[[1L]], "method")
    expect_true(all(c("scalefactor", "base", "offset", "theta") %in% ids))
    base <- Find(function(q) q$id == "base", subs$normalize$params)
    expect_identical(base$show_if$method, "log")
    cl <- .step_library()$cluster
    res <- Find(function(q) q$id == "resolution", cl$params)
    expect_setequal(res$show_if$method %||% c("leiden_igraph", "louvain_igraph"),
        c("leiden_igraph", "louvain_igraph"))
    obj <- Find(function(q) q$id == "objective_function", cl$params)
    expect_identical(obj$show_if$method, "leiden_igraph")
    p <- .method_fill(cl$methods, cl$params, list(method = "louvain_igraph", resolution = 2,
        n_iterations = 20), list(method = "louvain_igraph"))
    expect_identical(names(p$method_args), "resolution")
    expect_identical(deparse(p$method_call),
        "Giotto::clusterParam(\"louvain_igraph\", resolution = 2)")
})

test_that("the method menus list what the object's expression has a method for", {
    fx <- lens_analysis_fixture()
    menus <- function(g) {
        ch <- .LensWorkflow$new(.local_runner(g), root = paste0("snapshot:",
            unlist(g@versions$snapshot)[1L] %||% "test"))
        d <- ch$library()
        priv <- get("private", ch$.__enclos_env__)
        c(stats::setNames(strsplit(d$methods, ", "), d$id),
            lapply(priv$ops, function(sb) priv$offered(sb$methods)))
    }
    mem <- menus(fx$mem)
    expect_true(all(c("library", "log", "pearson", "quantile") %in% mem$normalize))
    expect_setequal(mem$markers, c("scran", "gini"))
    disk <- menus(fx$g)
    expect_setequal(disk$normalize, c("library", "log"))
    expect_setequal(disk$threshold, "binarize")
    # gini is defined for any class only: it may read the store into memory
    expect_identical(disk$markers, "scran")
    expect_setequal(disk$pca, c("auto", "random", "irlba", "exact"))
    expect_setequal(disk$cluster, c("leiden_igraph", "louvain_igraph"))

    # A method the object has none for blocks the step
    ch <- .LensWorkflow$new(.local_runner(fx$g), root = paste0("snapshot:",
        unlist(fx$g@versions$snapshot)[1L]))
    ch$add("process")
    ch$add_operation("process", "normalize", params = list(method = "quantile"))
    expect_match(ch$steps()$message, "method 'quantile' has no implementation .* on disk")
})

test_that("a change reruns the steps that read what it changed", {
    r <- lens_workflow_local()
    ch <- lens_workflow_preprocess(r$ch)
    ch$move("umap", 5L)
    suppressMessages(ch$run())
    leiden <- ch$result("cluster")

    # Nothing below reads the UMAP: the network and clusters are put on the new object
    r$clear()
    ch$set("umap", min_dist = 0.2)
    expect_identical(ch$steps()$status, c(rep("done", 4L), "stale", rep("done", 3L)))
    suppressMessages(ch$run())
    expect_identical(r$ran(), "umap")
    expect_identical(r$rebased(), c("nn_network", "cluster"))
    expect_identical(ch$result("cluster"), leiden)
    g <- ch$gobject()
    u <- GiottoClass::getDimReduction(g, reduction_method = "umap", name = "umap",
        output = "matrix")
    expect_equal(unname(u[, 1L]), ch$result("umap")$meta$umap_1)
    expect_setequal(GiottoClass::objManifest(g, slots = "nn_network",
        output = "data.table")$name, c("sNN.pca", "kNN.pca"))
    cm <- GiottoClass::pDataDT(g)
    expect_identical(as.character(cm$leiden_clus), as.character(leiden$meta$leiden_clus))

    r$clear()
    ch$set("cluster", resolution = 0.5)
    suppressMessages(ch$run())
    expect_identical(r$ran(), c("cluster", "markers"))
    # It ran from a change: the viewer colours by its column, once
    expect_identical(r$ch$take_color(), "leiden_clus")
    expect_null(r$ch$take_color())

    r$clear()
    ch$set("markers", top = 3)
    suppressMessages(ch$run())
    expect_identical(r$ran(), "markers")
    expect_length(r$rebased(), 0L)

    r$clear()
    ch$set("pca", ncp = 12)
    suppressMessages(ch$run())
    expect_identical(r$ran(), c("pca", "umap", "nn_network", "cluster", "markers"))

    # A filter changes the cells every step below works on
    r$clear()
    ch$set("filter", expression_threshold = 2)
    suppressMessages(ch$run())
    expect_identical(r$ran(), ch$steps()$id)
})

test_that("a step that does not declare its reads reruns on any change above", {
    tag <- .step("tag", "Tag", kind = "process", quote(g <- GiottoClass::addCellMetadata(g,
        new_metadata = data.frame(cell_ID = GiottoClass::spatIDs(g), tag = "x"),
        by_column = TRUE, column_cell_ID = "cell_ID")))
    r <- lens_workflow_local(list(tag))
    ch <- lens_workflow_preprocess(r$ch)
    ch$move("umap", 5L)
    ch$add("tag", at = 8L)
    expect_false(ch$steps()$declared[ch$steps()$id == "tag"])
    suppressMessages(ch$run())
    r$clear()
    ch$set("umap", min_dist = 0.2)
    suppressMessages(ch$run())
    # The markers below it read the cells it might have changed
    expect_identical(r$ran(), c("umap", "tag", "markers"))
    expect_identical(r$rebased(), c("nn_network", "cluster"))
})

test_that("a step that writes what it does not list is treated as undeclared", {
    extra <- .step("extra", "Extra PCA", kind = "reduce", reads = function(p) list(),
        quote(g <- Giotto::runPCA(g, expression_values = "normalized", feats_to_use = NULL,
            ncp = 5, name = "extra")))
    r <- lens_workflow_local(list(extra))
    ch <- lens_workflow_preprocess(r$ch)
    ch$move("umap", 5L)
    ch$add("extra", at = 6L)
    expect_true(ch$steps()$declared[ch$steps()$id == "extra"])
    suppressMessages(ch$run())
    d <- ch$steps()
    expect_false(d$declared[d$id == "extra"])
    expect_true(all(d$status == "done"))
    expect_identical(sum(r$ran() == "extra"), 1L)
    r$clear()
    ch$set("umap", min_dist = 0.2)
    suppressMessages(ch$run())
    expect_identical(r$ran(), c("umap", "extra"))
    expect_identical(r$rebased(), c("nn_network", "cluster"))
})

test_that("a step reading what nothing above makes is blocked until moved", {
    r <- lens_workflow_local()
    ch <- r$ch
    ch$add("cluster")
    # On a small panel PCA reads all features unless asked for the HVFs
    ch$add("pca")
    fu <- Filter(function(q) q$id == "feats_to_use", ch$state()$steps[[2L]]$params)[[1L]]
    expect_identical(fu$value, "all")
    ch$set("pca", feats_to_use = "hvf")
    ch$add("nn_network")
    d <- ch$steps()
    expect_identical(d$status, rep("blocked", 3L))
    expect_match(d$message[[1L]], "needs a nearest network above it")
    # An object step that cannot run blocks the steps below
    expect_match(d$message[[2L]], "'cluster' above cannot run")
    expect_identical(d$message[[3L]], "'cluster' above cannot run")
    # Its network is made below it: its place, not an input of the workflow
    expect_identical(ch$state()$steps[[1L]]$needs[[1L]]$below, "nn_network")
    # PCA reads raw expression from the object, and waits for HVFs it has not
    expect_identical(ch$inputs()$kind, c("expression", "feat_meta"))
    expect_identical(ch$inputs()$filled, c(TRUE, FALSE))
    expect_identical(ch$inputs()$used_by, c("pca", "pca"))
    expect_true(is.na(ch$keys()[["cluster"]]))
    ch$move("cluster", 3L)
    expect_identical(ch$steps()$id, c("pca", "nn_network", "cluster"))
    # PCA of the highly variable features needs them marked above it
    expect_match(ch$steps()$message[[1L]], "needs feature metadata column 'hvf' above it")
    ch$add("process", at = 1L)
    expect_match(ch$steps()$message[[1L]], "add an operation")
    ch$add_operation("process", "normalize")
    ch$add_operation("process", "normalize", params = list(method = "log"))
    ch$add("hvf", at = 2L)
    expect_identical(ch$steps()$status, rep("stale", 5L))

    ch$set("cluster", network = "nope")
    expect_match(ch$steps()$message[[5L]], "no nearest network 'nope' above it")
    ch$set("cluster", network = NULL)
    expect_identical(ch$steps()$status[[5L]], "stale")
    expect_error(ch$set("cluster", resolution = -1), "cluster\\$resolution")
    expect_error(ch$add("nope"), "no step 'nope'")
})

test_that("the workflow puts back what the worker no longer holds", {
    r <- lens_workflow_local()
    ch <- lens_workflow_preprocess(r$ch)
    suppressMessages(ch$run("pca"))
    r$state$cache[[r$priv$plan()$pca$okey]] <- NULL
    r$clear()
    suppressMessages(ch$run("nn_network"))
    expect_identical(r$rebased(), "pca")
    expect_identical(r$ran(), "nn_network")
    expect_identical(ch$steps()$status[ch$steps()$id == "nn_network"], "done")
})

test_that("steps run as jobs in the viewer's daemon", {
    skip_on_cran()
    # The fixture's expression is on disk: a list of params needs it
    skip_if_not(methods::existsMethod(GiottoClass::processData, c("ANY", "list")),
        "needs Giotto with processData(ANY, list)")
    fx <- lens_analysis_fixture()
    v <- suppressMessages(launch_lens(fx$g, feat_type = NULL, open = FALSE))
    lens_fresh_workflows(fx)
    on.exit(suppressMessages(v$close()), add = TRUE)
    priv <- get("private", v$.__enclos_env__)
    ch <- .LensWorkflow$new(.job_runner(priv$analysis_host()),
        root = paste0("snapshot:", priv$snapshot))
    for (k in c("process", "pca", "umap", "nn_network", "cluster")) ch$add(k)
    ch$add_operation("process", "normalize")
    ch$add_operation("process", "normalize", params = list(method = "log"))
    ch$set("pca", feats_to_use = "all", ncp = 10)
    ch$add_template("interactions")
    ch$set("proximity", number_of_simulations = 50, cell_types = "leiden_clus")
    ch$run()
    d <- ch$steps()
    expect_identical(d$status, rep("done", 7L))
    expect_match(d$message[d$id == "spatial_network"], "kNN_network")
    expect_setequal(unique(c(ch$result("proximity")$enrichment$type_a,
        ch$result("proximity")$enrichment$type_b)), c("1", "2", "3"))
    # Each pair both ways round: every type by every type
    e <- ch$result("proximity")$enrichment
    expect_identical(nrow(e), 9L)
    expect_setequal(paste(e$type_a, e$type_b), paste(e$type_b, e$type_a))
    cch <- get("private", ch$.__enclos_env__)
    n <- length(cch$runs)
    ch$set("umap", min_dist = 0.2)
    ch$run()
    how <- vapply(cch$runs[-seq_len(n)], function(x) paste0(x$id, ":", x$how), "")
    expect_identical(how, c("umap:ran", "nn_network:rebased", "cluster:rebased",
        "spatial_network:rebased"))
})

test_that("explore() shows the object a step made, from a kept snapshot, setting the work aside", {
    skip_on_cran()
    fx <- lens_analysis_fixture()
    td <- tempfile("lensproj_")
    on.exit(unlink(td, recursive = TRUE), add = TRUE)
    v <- suppressMessages(launch_lens(fx$mem, feat_type = NULL, open = FALSE, project = td))
    on.exit(suppressMessages(v$close(discard = TRUE)), add = TRUE)
    priv <- lens_priv(v)
    src <- priv$project
    home <- priv$snapshot
    ch <- v$workflow()
    ch$add("filter")
    ch$add("save", params = list(name = "filtered"))
    expect_error(v$explore("filter"), "has not run since it last changed")
    suppressMessages(ch$run())
    expect_true(isTRUE(ch$state()$steps[[1L]]$explorable))
    expect_true(isTRUE(ch$state()$steps[[2L]]$explorable))
    v$annotations <- list(here = "{}")

    # An object step: its checkpoint kept as a snapshot of its own
    name <- suppressMessages(v$explore("filter"))
    expect_identical(name, "qc_filter_explored")
    info <- GiottoDisk::snapshotInfo(src)
    row <- info[info$name == name, ]
    expect_true(row$keep)
    cp <- info$tag[startsWith(info$name, "wfc_") & endsWith(info$name, "_filter") & !info$deleted]
    expect_identical(row$extra[[1L]]$lens_explore, cp)
    expect_identical(priv$snapshot, row$tag)
    expect_length(v$annotations, 0L)
    # The work left is set aside with its snapshot; exploring again reuses the copy
    s <- .lens_saves(src, sessions = TRUE)
    expect_identical(nrow(s[s$kind == "session" & s$snapshot == home & !s$live, ]), 1L)
    expect_identical(suppressMessages(v$explore("filter")), name)
    expect_identical(sum(startsWith(GiottoDisk::snapshotInfo(src)$name, "qc_filter_explored")), 1L)

    # A Save step: the snapshot it wrote
    expect_identical(suppressMessages(v$explore("save")), "filtered")
    expect_identical(priv$snapshot, ch$result("save")$tag)
    expect_error(v$explore("nope"), "no step 'nope'")
})

test_that("a done step's explore button shows its object in the viewer", {
    skip_on_cran()
    fx <- lens_analysis_fixture()
    td <- tempfile("lensproj_")
    on.exit(unlink(td, recursive = TRUE), add = TRUE)
    v <- suppressMessages(launch_lens(fx$mem, feat_type = NULL, open = FALSE, project = td))
    on.exit(suppressMessages(v$close(discard = TRUE)), add = TRUE)
    br <- lens_browser(v$url, width = 1600, height = 900)
    on.exit(br$close(), add = TRUE)
    expect_true(pump_until(function() v$connected(), 30))
    ch <- v$workflow()
    expect_true(pump_until(function() ch$ready(), 60))
    ch$add("filter")
    br$js("document.querySelector('.wf-layouts [data-layout=compact]').click()")
    expect_true(browser_wait(br, "document.querySelectorAll('.wf-line').length === 1", 30))
    expect_false(br$js("!!document.querySelector('.wf-line[data-step=filter] .wf-explore')"))
    suppressMessages(ch$run())
    expect_true(browser_wait(br, "!!document.querySelector('.wf-line[data-step=filter] .wf-explore')", 30))
    home <- lens_priv(v)$snapshot
    br$js("document.querySelector('.wf-line[data-step=filter] .wf-explore').click()")
    expect_true(pump_until(function() !identical(lens_priv(v)$snapshot, home), 60))
    info <- GiottoDisk::snapshotInfo(lens_priv(v)$project)
    expect_identical(info$name[info$tag == lens_priv(v)$snapshot], "qc_filter_explored")
    expect_length(br$errors(), 0L)
})

test_that("a workflow project is written as it changes and opens with its results; steps load what they need from checkpoints", {
    skip_on_cran()
    skip_if_not(methods::existsMethod(GiottoClass::processData, c("ANY", "list")),
        "needs Giotto with processData(ANY, list)")
    fx <- lens_analysis_fixture()
    td <- tempfile("lensproj_")
    on.exit(unlink(td, recursive = TRUE), add = TRUE)
    v <- suppressMessages(launch_lens(fx$mem, feat_type = NULL, open = FALSE, project = td))
    on.exit(suppressMessages(v$close(discard = TRUE)), add = TRUE)
    ws <- v$workflows()
    # Nothing is written until it changes
    ws$write()
    expect_false(ws$info()$written)
    expect_false(dir.exists(.wp_root(td)))
    ch <- lens_workflow_preprocess(v$workflow())
    ch$set("cluster", resolution = 0.5)
    ch$add_node("n_feats", 25, "number")
    ch$add("hvf", group = "spare")
    vw <- ch$views()$id[ch$views()$step == "markers"]
    ch$set_view(vw, "bar")
    # Workflows are not the viewer's work: no save keeps them
    expect_null(lens_priv(v)$unsaved_work())
    suppressMessages(ch$run())
    expect_true(all(ch$steps()$status == "done"))
    code <- ch$code()
    markers <- ch$result("markers")$markers
    expect_true(ws$write())
    dir <- ws$info()$dir
    expect_identical(normalizePath(dirname(dir)), normalizePath(.wp_root(td)))
    expect_true(all(file.exists(file.path(dir, c("workflow.json", "lock.json")))))
    expect_true(any(grepl("^[0-9a-f]{16}-markers\\.parquet$", list.files(file.path(dir, "workflow")))))
    j <- jsonlite::fromJSON(file.path(dir, "workflow.json"), simplifyVector = FALSE)
    expect_identical(j$version, 4L)
    expect_identical(j$owner, Sys.info()[["user"]])
    expect_identical(j$object, lens_priv(v)$object_uid)
    # Each object step's object is a snapshot to continue from, not kept
    info <- GiottoDisk::snapshotInfo(GiottoDisk::gDirSource(td))
    cps <- info[startsWith(info$name, "wfc_"), , drop = FALSE]
    expect_setequal(sub(".*_", "", cps$name), c("filter", "process", "hvf", "pca", "network", "cluster", "umap"))
    expect_false(any(cps$keep))
    tag <- suppressMessages(v$save("wf"))
    st <- jsonlite::fromJSON(file.path(td, "lens", tag, "state.json"), simplifyVector = FALSE)
    expect_null(st$workflow)
    v$close()
    expect_false(file.exists(file.path(dir, "lock.json")))

    v2 <- suppressMessages(launch_lens(project = td, open = FALSE))
    on.exit(suppressMessages(v2$close(discard = TRUE)), add = TRUE, after = FALSE)
    suppressMessages(v2$open_save("wf"))
    # The workflow pane opens the one of yours changed last
    expect_identical(v2$workflow_projects()$id, basename(dir))
    ch2 <- v2$workflow()
    expect_identical(v2$workflows()$info()$id, basename(dir))
    expect_null(v2$workflows()$readonly())
    expect_identical(ch2$steps()$id, ch$steps()$id)
    expect_true(all(ch2$steps()$status == "done"))
    expect_identical(ch2$code(), code)
    expect_identical(ch2$detached(), ch$detached())
    expect_identical(ch2$nodes()$name, ch$nodes()$name)
    expect_identical(ch2$wires(), ch$wires())
    expect_identical(ch2$views(), ch$views())
    expect_equal(ch2$result("markers")$markers, markers, ignore_attr = TRUE)
    # A page that connects is sent it, its result tables included
    skip_if_not_installed("websocket")
    a <- ws_client(ws_url(v2), load = lens_priv(v2)$load_seq)
    on.exit(a$ws$close(), add = TRUE, after = FALSE)
    expect_true(pump_until(function() length(ws_msgs(a, "workflow_state")) > 0L))
    sent <- ws_msgs(a, "workflow_state")[[1L]]$data
    mk <- Find(function(x) identical(x$id, "markers"), sent$steps)
    expect_identical(mk$status, "done")
    expect_identical(mk$tables[[1L]]$id, "markers")
    expect_length(sent$views, nrow(ch$views()))
    expect_identical(sent$project$id, basename(dir))
    # A change below: the worker holds nothing, and the step reading the object
    # above loads it from its checkpoint instead of the steps above running
    p2 <- get("private", ch2$.__enclos_env__)
    n <- length(p2$runs)
    ch2$set("umap", min_dist = 0.2)
    suppressMessages(ch2$run())
    expect_true(all(ch2$steps()$status == "done"))
    ran <- vapply(p2$runs[seq_along(p2$runs) > n], `[[`, "", "id")
    expect_identical(ran, "umap")
})

test_that("Cell types groups its column's groups into named outputs; a groups node wired in takes over", {
    r <- lens_workflow_local()
    ch <- r$ch
    ch$add_template("preprocess")
    ch$remove("save")
    ch$set("filter", min_det_feats_per_cell = 10, feat_det_in_min_cells = 10)
    ch$set("pca", feats_to_use = "all", ncp = 10)
    lab <- "cell_types$labels"
    st <- ch$steps()
    expect_match(st$message[st$id == "cell_types"], "groups of leiden_clus show once the step making it has run")
    expect_error(ch$assign_all(lab), "no input groups yet")
    expect_error(ch$assign("cell_types$name", "1", "x"), "not a grouping")
    suppressMessages(ch$run())
    # Its inputs: the clusters, without genes (Markers is not wired into it)
    m <- ch$group_map(lab)
    expect_identical(m$group, c("1", "2", "3"))
    expect_identical(m$outputs, rep("", 3L))
    expect_identical(m$feats, rep("", 3L))
    # In no output, a group keeps its own name by default
    expect_setequal(as.character(ch$result("cell_types")$meta$cell_type), c("1", "2", "3"))
    # Two merged into one, renamed; the third on its own
    r$clear()
    ch$assign(lab, c("1", "2"), "lymphoid")
    ch$rename_output(lab, "lymphoid", "immune")
    suppressMessages(ch$run())
    expect_identical(r$ran(), "cell_types")
    expect_identical(as.vector(table(ch$result("cell_types")$meta$cell_type)[c("immune", "3")]), c(400L, 200L))
    expect_match(gsub("\\s+", " ", ch$code()), 'annotation_vector = c(`1` = "immune", `2` = "immune", `3` = "3")',
        fixed = TRUE)
    # Unassigned as NA
    ch$set_unassigned(lab, "na")
    suppressMessages(ch$run())
    expect_identical(sum(is.na(ch$result("cell_types")$meta$cell_type)), 200L)
    expect_error(ch$set_unassigned(lab, "drop"), "must be")
    # With overlap a group may be in two outputs; Cell types then waits, saying why
    ch$set_overlap(lab, TRUE)
    ch$assign(lab, "2", "B")
    expect_identical(ch$group_map(lab)$outputs[[2L]], "immune, B")
    st <- ch$steps()
    expect_identical(st$status[st$id == "cell_types"], "blocked")
    expect_match(st$message[st$id == "cell_types"], "puts 2 in more than one output; Cell types")
    # The page is told it is the grouping that keeps it from running
    labels_par <- function() Find(function(q) identical(q$id, "labels"),
        Find(function(x) identical(x$id, "cell_types"), ch$state()$steps)$params)
    expect_true(labels_par()$problem)
    # Turned off, each keeps its first
    ch$set_overlap(lab, FALSE)
    expect_identical(ch$group_map(lab)$outputs, c("immune", "immune", ""))
    expect_false(labels_par()$problem)
    ch$take_out(lab, "2", "immune")
    expect_identical(ch$group_map(lab)$outputs, c("immune", "", ""))
    ch$remove_output(lab, "B")
    ch$assign_all(lab)
    expect_identical(ch$group_map(lab)$outputs, c("1", "2", "3"))

    # A groups node takes its inputs from Markers; wired in, it takes over
    expect_error(ch$group_from("pcs", "markers"), "not groups")
    ch$add_node("types", type = "groups")
    expect_error(ch$group_from("types", "pca"), "gives no result with groups")
    ch$group_from("types", "markers")
    expect_length(strsplit(ch$group_map("types")$feats[[1L]], ", ")[[1L]], 5L)
    ch$assign("types", c("1", "3"), "T")
    expect_identical(ch$group_map("types")$outputs, c("T", "", "T"))
    expect_match(ch$nodes()$value[ch$nodes()$name == "types"], "^1 output$")
    ch$connect("types", "cell_types", "labels")
    suppressMessages(ch$run())
    expect_identical(as.vector(table(ch$result("cell_types")$meta$cell_type, useNA = "ifany")), c(400L, 200L))
    expect_match(ch$code(), 'types <- c("1" = "T", "3" = "T")', fixed = TRUE)
    # Its own grouping edited: it takes that over the wire
    ch$assign(lab, "2", "B")
    expect_true(ch$wires()$override[ch$wires()$step == "cell_types"])

    # Saved and read back: groupings, options and where a node's inputs come from
    snap <- jsonlite::fromJSON(.bundle_json(ch$snapshot()), simplifyVector = FALSE)
    r2 <- lens_workflow_local()
    # Without its tables only the results are left out
    expect_true(all(startsWith(r2$ch$restore(snap, function(f) NULL), "the results of")))
    p1 <- get("private", ch$.__enclos_env__)
    p2 <- get("private", r2$ch$.__enclos_env__)
    expect_identical(p2$value_nodes$types$value, p1$value_nodes$types$value)
    expect_identical(p2$value_nodes$types$from, list(step = "markers", result = "markers"))
    expect_identical(p2$spine$cell_types$values$labels, p1$spine$cell_types$values$labels)
    i <- match("types", vapply(snap$nodes, `[[`, "", "name"))
    bad <- snap
    bad$nodes[[i]]$from$step <- "pca"
    expect_true("where types takes its groups from" %in%
        lens_workflow_local()$ch$restore(bad, function(f) NULL))
    bad <- snap
    bad$nodes[[i]]$value$outputs[[2L]] <- bad$nodes[[i]]$value$outputs[[1L]]
    expect_true("value types" %in% lens_workflow_local()$ch$restore(bad, function(f) NULL))
})

test_that("in the editor a groups node takes a result's groups by a wire; groups are dragged onto outputs", {
    skip_on_cran()
    skip_if_not(methods::existsMethod(GiottoClass::processData, c("ANY", "list")),
        "needs Giotto with processData(ANY, list)")
    fx <- lens_analysis_fixture()
    v <- suppressMessages(launch_lens(fx$g, feat_type = NULL, open = FALSE))
    lens_fresh_workflows(fx)
    on.exit(suppressMessages(v$close()), add = TRUE)
    br <- lens_browser(v$url, width = 1600, height = 900)
    on.exit(br$close(), add = TRUE)
    expect_true(pump_until(function() v$connected(), 30))
    ch <- v$workflow()
    expect_true(pump_until(function() ch$ready(), 60))
    for (k in c("process", "pca", "nn_network", "cluster", "markers", "cell_types")) ch$add(k)
    ch$add_operation("process", "normalize")
    ch$add_operation("process", "normalize", params = list(method = "log"))
    ch$set("pca", feats_to_use = "all", ncp = 10)
    ch$add_node("types", type = "groups")
    suppressMessages(ch$run())
    expect_identical(ch$steps()$status[ch$steps()$id == "cell_types"], "done")

    br$js("document.querySelector('.drawer-head [data-wfmode=full]').click()")
    sp <- "[data-panel=workflow] .wf-space"
    node <- sprintf("%s .wf-vnode[data-node=types]", sp)
    expect_true(browser_wait(br, sprintf("!!document.querySelector('%s .wf-gsum')", node), 30))
    # Cell types groups its clusters itself, opened under its row
    br$js(sprintf("document.querySelector('%s .wf-step[data-step=cell_types] .wf-hd').click()", sp))
    own <- sprintf("%s .wf-step[data-step=cell_types]", sp)
    expect_true(browser_wait(br, sprintf("document.querySelector('%s .wf-grouping .wf-gsum').textContent.startsWith('3 groups → 0 outputs')", own), 30))
    expect_false(br$js(sprintf("document.querySelector('%s .wf-gopen').classList.contains('wf-gproblem')", own)))
    # Opened: a popover, solid over the workflow
    br$js(sprintf("document.querySelector('%s .wf-gopen').click()", own))
    expect_true(browser_wait(br, "document.querySelectorAll('.wf-gpop .wf-gin').length === 3", 30))
    expect_false(br$js("getComputedStyle(document.querySelector('.wf-gpop')).backgroundColor.endsWith(', 0)')"))
    br$js("[...document.querySelectorAll('.wf-gpop .wf-gtools button')].find(b => b.textContent === 'assign all').click()")
    expect_true(pump_until(function() identical(ch$group_map("cell_types$labels")$outputs, c("1", "2", "3")), 30))
    expect_true(browser_wait(br, "document.querySelectorAll('.wf-gpop .wf-gout[data-output]').length === 3", 30))
    # Cell types' labels has a port, which the node's output wires into
    port <- sprintf("%s .wf-step[data-step=cell_types] .wf-port[data-param=labels]", sp)
    expect_true(browser_wait(br, sprintf("(() => { const p = document.querySelector('%s');
        return !!p && p.getBoundingClientRect().width > 0; })()", port), 30))
    centre <- function(sel) unlist(br$js(sprintf("(() => { const r = document.querySelector('%s').getBoundingClientRect();
        return [r.x + r.width / 2, r.y + r.height / 2]; })()", sel)))
    input <- br$session$Input
    drag_to <- function(from, to) {
        input$dispatchMouseEvent(type = "mousePressed", x = from[[1]], y = from[[2]], button = "left", clickCount = 1)
        input$dispatchMouseEvent(type = "mouseMoved", x = (from[[1]] + to[[1]]) / 2, y = (from[[2]] + to[[2]]) / 2,
            button = "left", buttons = 1)
        input$dispatchMouseEvent(type = "mouseMoved", x = to[[1]], y = to[[2]], button = "left", buttons = 1)
        input$dispatchMouseEvent(type = "mouseReleased", x = to[[1]], y = to[[2]], button = "left", clickCount = 1)
    }
    drag_to(centre(sprintf("%s .wf-port-out", node)), centre(port))
    expect_true(pump_until(function() identical(ch$wires()$node[ch$wires()$step == "cell_types"], "types"), 30))
    # The node takes over: the step's own grouping closes
    expect_true(browser_wait(br, "!document.querySelector('.wf-gpop')", 30))
    # Markers' result dragged onto its input port
    res <- sprintf("%s .wf-step[data-step=markers] .wf-port-res[data-result=markers]", sp)
    drag_to(centre(res), centre(sprintf("%s .wf-port-groups", node)))
    expect_true(pump_until(function() identical(ch$group_map("types")$group, c("1", "2", "3")), 30))
    expect_true(browser_wait(br, sprintf("document.querySelector('%s .wf-gsum').textContent.startsWith('3 groups → 0 outputs')", node), 30))
    expect_true(browser_wait(br, sprintf("document.querySelectorAll('%s .wf-wires path[data-labels=types]').length === 1", sp), 30))
    # Opened: assign all, then group 1 dragged onto output 2
    br$js(sprintf("document.querySelector('%s .wf-gfold').click()", node))
    expect_true(browser_wait(br, sprintf("document.querySelectorAll('%s .wf-gin').length === 3", node), 30))
    expect_match(br$js(sprintf("document.querySelector('%s .wf-gin .wf-lfeats').textContent", node)), "^gene")
    br$js(sprintf("[...document.querySelectorAll('%s .wf-gtools button')].find(b => b.textContent === 'assign all').click()", node))
    expect_true(pump_until(function() identical(ch$group_map("types")$outputs, c("1", "2", "3")), 30))
    expect_true(browser_wait(br, sprintf("document.querySelectorAll('%s .wf-gout[data-output]').length === 3", node), 30))
    br$js(sprintf("(() => { const dt = new DataTransfer();
        const from = document.querySelector('%1$s .wf-gin[data-group=\"1\"]');
        const to = document.querySelector('%1$s .wf-gout[data-output=\"2\"]');
        from.dispatchEvent(new DragEvent('dragstart', { dataTransfer: dt, bubbles: true }));
        to.dispatchEvent(new DragEvent('dragover', { dataTransfer: dt, bubbles: true, cancelable: true }));
        to.dispatchEvent(new DragEvent('drop', { dataTransfer: dt, bubbles: true, cancelable: true })); })()", node))
    expect_true(pump_until(function() identical(ch$group_map("types")$outputs, c("2", "2", "3")), 30))
    suppressMessages(ch$run())
    expect_identical(as.vector(table(ch$result("cell_types")$meta$cell_type)[c("2", "3")]), c(400L, 200L))
    # The library offers groups nodes beside values
    expect_true(browser_wait(br, "!!document.querySelector('[data-panel=library] .wf-lib-item[data-node=groups]')", 30))
    expect_no_browser_errors(br)
})

test_that("a saved workflow's values are checked as set() checks them", {
    r <- lens_workflow_local()
    ch <- lens_workflow_preprocess(r$ch)
    ch$add_node("pcs_n", 1:8, "range")
    snap <- jsonlite::fromJSON(.bundle_json(ch$snapshot()), simplifyVector = FALSE)
    i <- match("pca", vapply(snap$spine, `[[`, "", "id"))
    snap$spine[[i]]$values$ncp <- "system('touch x')"
    j <- match("process", vapply(snap$spine, `[[`, "", "id"))
    snap$spine[[j]]$values$param[[1L]]$op <- "nothing"
    snap$spine[[length(snap$spine) + 1L]] <- list(id = "x;y", step = "pca", values = list())
    snap$wires[[length(snap$wires) + 1L]] <- list(node = "pcs_n", step = "umap", param = "nope")
    r2 <- lens_workflow_local()
    left <- r2$ch$restore(snap, function(f) NULL)
    expect_true(all(c("pca$ncp", "process$param", "a step", "a wire") %in% left))
    d <- r2$ch$steps()
    expect_identical(d$id, ch$steps()$id)
    expect_false(grepl("system", r2$ch$code()))
    expect_identical(r2$ch$nodes()$name, c("pcs", "pcs_n"))
    expect_identical(r2$ch$restore(list(version = 3L), function(f) NULL),
        "the workflow (saved by another version)")
})

test_that("the Steps view takes steps dragged in from the library and runs them", {
    skip_on_cran()
    fx <- lens_analysis_fixture()
    v <- suppressMessages(launch_lens(fx$g, feat_type = NULL, open = FALSE))
    lens_fresh_workflows(fx)
    on.exit(suppressMessages(v$close()), add = TRUE)
    br <- lens_browser(v$url, width = 1600, height = 900)
    on.exit(br$close(), add = TRUE)
    expect_true(pump_until(function() v$connected(), 30))
    priv <- get("private", v$.__enclos_env__)
    expect_true(browser_wait(br, "!!document.querySelector('.r-status.connected')"))
    br$js("document.querySelector('[data-panel=tools] [data-act=analysis]').click()")
    expect_true(browser_wait(br,
        "!!document.querySelector('#drawer.open [data-panel=analysis] [data-mode=workflow]')", 30))
    br$js("document.querySelector('[data-panel=analysis] [data-mode=workflow]').click()")
    expect_true(pump_until(function() !is.null(priv$lens_workflows) && priv$lens_workflows$ready(), 60))
    expect_true(browser_wait(br, "window.__giottolens.workflow()?.ready === true", 30))
    # The workflow project heads the pane; one tab to start with, continuing
    # from the snapshot shown
    expect_true(browser_wait(br, "!!document.querySelector('[data-panel=analysis] .wf-project .wf-project-name')", 30))
    expect_true(browser_wait(br, "document.querySelectorAll('[data-panel=analysis] .wf-tabs .wf-tab').length === 1", 30))
    expect_identical(br$js("document.querySelector('[data-panel=analysis] .wf-from-sel')?.value"),
        priv$lens_workflows$get()$input()$name)
    # + asks what to continue from, the snapshot shown first; the new tab is shown; a click goes back
    br$js("document.querySelector('[data-panel=analysis] .wf-tab-add').click()")
    expect_true(browser_wait(br, "!!document.querySelector('.wf-newtab .wf-project-item[data-snapshot]')", 10))
    br$js("document.querySelector('.wf-newtab .wf-project-item[data-snapshot]').click()")
    expect_true(pump_until(function() nrow(priv$lens_workflows$list()) == 2L, 10))
    expect_identical(priv$lens_workflows$list()$input[[2L]], priv$lens_workflows$list()$input[[1L]])
    expect_true(browser_wait(br, "window.__giottolens.workflow()?.active === 'wf2'", 10))
    br$js("document.querySelector('[data-panel=analysis] .wf-tab[data-wf=wf1]').click()")
    expect_true(pump_until(function() identical(priv$lens_workflows$active(), "wf1"), 10))
    priv$lens_workflows$remove("wf2")
    br$js("document.querySelector('[data-panel=analysis] .wf-libbtn').click()")
    expect_true(browser_wait(br, "!!document.querySelector('[data-panel=library-flyout] .wf-lib-item')"))

    # A drag from `src` onto `gap` (selectors): whether the gap took it
    drag <- function(src, gap) br$js(sprintf("(() => {
        const dt = new DataTransfer();
        const src = document.querySelector(%s);
        src.dispatchEvent(new DragEvent('dragstart', { dataTransfer: dt, bubbles: true }));
        return new Promise(r => requestAnimationFrame(() => requestAnimationFrame(() => {
          const gap = document.querySelector(%s);
          const over = new DragEvent('dragover', { dataTransfer: dt, bubbles: true, cancelable: true });
          gap.dispatchEvent(over);
          const res = { took: over.defaultPrevented, invalid: gap.classList.contains('wf-invalid') };
          if (res.took) gap.dispatchEvent(new DragEvent('drop', { dataTransfer: dt, bubbles: true,
            cancelable: true }));
          else src.dispatchEvent(new DragEvent('dragend', { dataTransfer: dt, bubbles: true }));
          r(res);
        })));
      })()", encodeString(src, quote = "'"), encodeString(gap, quote = "'")))
    n_cards <- function() length(br$js("window.__giottolens.workflow().steps"))

    # Nothing above makes a nearest network: the gap takes Leiden all the same,
    # which waits for one and offers the step that makes it
    res <- drag("[data-panel=library-flyout] .wf-lib-item[data-step=cluster]", ".wf-gap[data-at='0']")
    expect_true(res$took)
    expect_true(browser_wait(br, "window.__giottolens.workflow().steps.length === 1", 30))
    fix <- ".wf-step[data-step=cluster] .wf-fix-btn"
    expect_true(browser_wait(br, sprintf("document.querySelector('%s')?.textContent === 'add Nearest network above'", fix), 30))
    expect_true(browser_wait(br, "window.__giottolens.workflow().inputs.some(x => x.kind === 'nn_network' && !x.filled)"))
    expect_true(browser_wait(br, "document.querySelector('.wf-inputs .wf-input-missing')?.dataset.kind === 'nn_network'"))
    br$js(sprintf("document.querySelector('%s').click()", fix))
    ch <- v$workflow(open = FALSE)
    expect_true(pump_until(function() identical(ch$steps()$id, c("nn_network", "cluster")), 10))
    # The network now waits for a PCA; the cluster step for the network above it
    expect_identical(ch$inputs()$kind[!ch$inputs()$filled], "pca")
    ch$remove("cluster")
    ch$remove("nn_network")
    expect_true(browser_wait(br, "window.__giottolens.workflow().steps.length === 0", 30))

    # Templates are a tab of their own; hovered, one says what it does at length
    expect_false(br$js("!!document.querySelector('[data-panel=library-flyout] .wf-lib-item[data-template]')"))
    br$js("document.querySelector('.wf-flytab[data-flytab=templates]').click()")
    expect_true(browser_wait(br, "!!document.querySelector('[data-panel=library-flyout] .wf-lib-item[data-template=interactions]')"))
    br$js("document.querySelector('[data-panel=library-flyout] .wf-lib-item[data-template=interactions]').dispatchEvent(new MouseEvent('mouseenter'))")
    expect_match(br$js("document.querySelector('.wf-about .wf-about-desc')?.textContent"), "neighbors")
    expect_true(br$js("[...document.querySelectorAll('.wf-about .wf-about-h')].map(h => h.textContent).includes('outputs')"))
    br$js("document.querySelector('[data-panel=library-flyout] .wf-lib-item[data-template=interactions]').dispatchEvent(new MouseEvent('mouseleave'))")
    expect_false(br$js("!!document.querySelector('.wf-about')"))
    res <- drag("[data-panel=library-flyout] .wf-lib-item[data-template=interactions]", ".wf-gap[data-at='0']")
    expect_true(res$took)
    expect_true(browser_wait(br, "window.__giottolens.workflow().steps.length === 2", 30))
    br$js("document.querySelector('.wf-flytab[data-flytab=library]').click()")
    expect_true(browser_wait(br, "!!document.querySelector('[data-panel=library-flyout] .wf-lib-item[data-step=filter]')"))
    res <- drag("[data-panel=library-flyout] .wf-lib-item[data-step=filter]", ".wf-gap[data-at='0']")
    expect_true(res$took)
    expect_true(browser_wait(br, "window.__giottolens.workflow().steps.length === 3", 30))
    expect_identical(ch$steps()$id, c("filter", "spatial_network", "proximity"))
    ch$set("filter", min_det_feats_per_cell = 10, feat_det_in_min_cells = 10)
    ch$set("proximity", number_of_simulations = 50)
    expect_true(browser_wait(br, "!!document.querySelector('.wf-step.wf-result[data-step=proximity] .wf-chip-result')"))
    expect_true(browser_wait(br, "!!document.querySelector('.wf-step[data-step=filter] .wf-chip-cells')"))

    # Moved above the spatial network it needs, the proximity step waits and
    # offers to go back under it
    res <- drag(".wf-step[data-step=proximity] .wf-hd", ".wf-gap[data-at='0']")
    expect_true(res$took)
    expect_true(pump_until(function() identical(ch$steps()$id, c("proximity", "filter", "spatial_network")), 10))
    fix <- ".wf-step[data-step=proximity] .wf-fix-btn"
    expect_true(browser_wait(br, sprintf("document.querySelector('%s')?.textContent === 'move under Spatial network'", fix), 30))
    expect_false("spatial_network" %in% ch$inputs()$kind)
    br$js(sprintf("document.querySelector('%s').click()", fix))
    expect_true(pump_until(function() identical(ch$steps()$id, c("filter", "spatial_network", "proximity")), 10))

    br$js("document.querySelector('[data-panel=analysis] .wf-bar .an-run').click()")
    expect_true(pump_until(function() !ch$busy() && all(ch$steps()$status == "done"), 120))
    expect_true(browser_wait(br,
        "document.querySelectorAll('.wf-step.an-done').length === 3", 30))
    # The steps' cell metadata are columns of the viewer
    # The filter's pass column, named for the step, and its "colour by"
    expect_true("filter_pass" %in% priv$owned$workflow)
    expect_true(browser_wait(br, "window.__giottolens.state.metaInfo?.has('filter_pass')", 30))
    expect_true(browser_wait(br,
        "!document.querySelector('.wf-step[data-step=filter] .wf-color')?.disabled", 30))
    br$js("document.querySelector('.wf-step[data-step=filter] .wf-color').click()")
    expect_true(browser_wait(br, "window.__giottolens.store.getState().colorBy === 'filter_pass'"))
    expect_true(browser_wait(br, "!!document.querySelector('.wf-step[data-step=proximity] .an-table')"))
})

test_that("steps are dragged into a Process step and run on disk-backed expression", {
    skip_on_cran()
    skip_if_not(methods::existsMethod(GiottoClass::processData, c("ANY", "list")),
        "needs Giotto with processData(ANY, list)")
    fx <- lens_analysis_fixture()
    v <- suppressMessages(launch_lens(fx$g, feat_type = NULL, open = FALSE))
    lens_fresh_workflows(fx)
    on.exit(suppressMessages(v$close()), add = TRUE)
    br <- lens_browser(v$url, width = 1600, height = 900)
    on.exit(br$close(), add = TRUE)
    expect_true(pump_until(function() v$connected(), 30))
    expect_true(browser_wait(br, "!!document.querySelector('.r-status.connected')"))
    ch <- v$workflow()
    expect_true(pump_until(function() ch$ready(), 60))
    expect_true(browser_wait(br, "window.__giottolens.workflow()?.ready === true", 30))
    br$js("document.querySelector('[data-panel=analysis] .wf-libbtn').click()")
    expect_true(browser_wait(br, "!!document.querySelector('[data-panel=library-flyout] .wf-lib-item[data-op=normalize]')"))
    drag <- function(src, gap) br$js(sprintf("(() => {
        const dt = new DataTransfer();
        const src = document.querySelector(%s);
        src.dispatchEvent(new DragEvent('dragstart', { dataTransfer: dt, bubbles: true }));
        return new Promise(r => requestAnimationFrame(() => requestAnimationFrame(() => {
          const gap = document.querySelector(%s);
          const over = new DragEvent('dragover', { dataTransfer: dt, bubbles: true, cancelable: true });
          gap.dispatchEvent(over);
          const took = over.defaultPrevented;
          if (took) gap.dispatchEvent(new DragEvent('drop', { dataTransfer: dt, bubbles: true,
            cancelable: true }));
          else src.dispatchEvent(new DragEvent('dragend', { dataTransfer: dt, bubbles: true }));
          r(took);
        })));
      })()", encodeString(src, quote = "'"), encodeString(gap, quote = "'")))

    expect_true(drag("[data-panel=library-flyout] .wf-lib-item[data-step=process]", ".wf-gap[data-at='0']"))
    expect_true(browser_wait(br, "!!document.querySelector('.wf-step[data-step=process] .wf-opempty')", 30))
    expect_match(ch$steps()$message, "add an operation")
    # A step goes inside the step, not between steps
    norm <- "[data-panel=library-flyout] .wf-lib-item[data-op=normalize]"
    expect_false(drag(norm, ".wf-gap[data-at='1']"))
    expect_true(drag(norm, ".wf-opgap[data-step=process]"))
    expect_true(browser_wait(br, "!!document.querySelector('.wf-op[data-op=normalize]')", 30))
    expect_true(drag(norm, ".wf-opgap[data-step=process][data-at='1']"))
    expect_true(browser_wait(br, "document.querySelectorAll('.wf-step[data-step=process] .wf-op').length === 2", 30))
    # Its method from the step's menu, which lists the methods on disk only
    expect_setequal(unlist(br$js("[...document.querySelectorAll('.wf-op[data-op=normalize_2] select[data-param=method] option')].map(o => o.value)")),
        c("library", "log"))
    br$js("(() => { const s = document.querySelector('.wf-op[data-op=normalize_2] select[data-param=method]');
        s.value = 'log'; s.dispatchEvent(new Event('change')); })()")
    expect_true(pump_until(function() grepl(paste0("param = list(Giotto::normParam(\"library\", ",
        "scalefactor = 6000), Giotto::normParam(\"log\""), gsub("\\s+", " ", ch$code()),
        fixed = TRUE), 10))
    expect_true(browser_wait(br, "document.querySelector('.wf-op[data-op=normalize_2] .wf-method')?.textContent === 'log'", 10))
    # Moved by dragging: log first
    expect_true(drag(".wf-op[data-op=normalize_2] .wf-op-hd", ".wf-opgap[data-step=process][data-at='0']"))
    expect_true(pump_until(function() grepl("list(Giotto::normParam(\"log\"",
        gsub("\\s+", " ", ch$code()), fixed = TRUE), 10))
    ch$move_operation("process", "normalize", 1L)
    # The scale step needs a method for disk-backed expression it may not have
    expect_true(br$js("(() => { const s = document.querySelector('[data-panel=library-flyout] .wf-lib-item[data-op=scale]'); return !!s && (s.classList.contains('wf-none') === !window.__giottolens.workflow().ops.find(x => x.id === 'scale').methods.length); })()"))

    br$js("document.querySelector('[data-panel=analysis] .wf-bar .an-run').click()")
    expect_true(pump_until(function() !ch$busy() && identical(ch$steps()$status, "done"), 120))
    expect_match(ch$steps()$message, "writes normalized from raw, 2 operations")
    g <- ch$gobject()
    expect_s4_class(GiottoClass::getExpression(g, values = "normalized", output = "exprObj")[],
        "parquetExprStore")
})

test_that("a value node wired into parameters gives them its value, keyed by it", {
    r <- lens_workflow_local()
    ch <- lens_workflow_preprocess(r$ch)
    # The template's PCs: one value for the network and UMAP, theirs
    expect_identical(ch$nodes()[c("name", "type", "value", "used_by")], data.frame(name = "pcs",
        type = "range", value = "1:10", used_by = "nn_network$dimensions_to_use, umap$dimensions_to_use"),
        ignore_attr = TRUE)
    # Another template's take another name
    ch$add_template("preprocess", group = "g")
    expect_identical(ch$nodes()$name, c("pcs", "pcs_2"))
    for (id in ch$detached()$id) ch$remove(id)
    ch$remove_node("pcs_2")
    ch$remove_node("pcs")
    # Untyped until wired: the first wire gives it the port's type and the step's value
    ch$add_node("pcs")
    expect_identical(ch$nodes()$type, "")
    expect_error(ch$set_node("pcs", "1:8"), "no type until")
    ch$connect("pcs", "umap", "dimensions_to_use")
    expect_identical(ch$nodes()$type, "range")
    expect_identical(ch$nodes()$value, "1:10")
    ch$set_node("pcs", "1:8")
    ch$connect("pcs", "nn_network", "dimensions_to_use")
    n <- ch$nodes()
    expect_identical(n$value, "1:8")
    expect_identical(n$used_by, "umap$dimensions_to_use, nn_network$dimensions_to_use")
    code <- gsub("\\s+", " ", ch$code())
    expect_match(code, "# Values pcs <- 1:8 # QC filter", fixed = TRUE)
    expect_match(code, "createNearestNetwork(g, type = \"sNN\", dim_reduction_to_use = \"pca\", dim_reduction_name = \"pca\", dimensions_to_use = pcs,", fixed = TRUE)
    expect_match(code, "dimensions_to_use = pcs, n_neighbors", fixed = TRUE)
    suppressMessages(ch$run())
    expect_true(all(ch$steps()$status == "done"))
    g <- ch$gobject()
    expect_identical(ncol(GiottoClass::getDimReduction(g, reduction_method = "umap",
        name = "umap", output = "matrix")), 2L)

    # A new value: the steps wired to it and those reading what they made rerun
    r$clear()
    ch$set_node("pcs", 1:6)
    suppressMessages(ch$run())
    expect_identical(r$ran(), c("nn_network", "cluster", "markers", "umap"))
    # The same value again: what was run for it is reused
    r$clear()
    ch$set_node("pcs", "1:8")
    suppressMessages(ch$run())
    expect_length(r$ran(), 0L)

    # Typing a value of its own overrides the wire, which stays; the code says so
    ch$set("umap", dimensions_to_use = "1:9")
    expect_identical(ch$wires()$override, c(TRUE, FALSE))
    expect_identical(ch$nodes()$overridden_by, "umap$dimensions_to_use")
    code <- gsub("\\s+", " ", ch$code())
    expect_match(code, "# dimensions_to_use: its own value, over pcs g <- Giotto::runUMAP", fixed = TRUE)
    expect_match(code, "dimensions_to_use = 1:9", fixed = TRUE)
    r$clear()
    suppressMessages(ch$run())
    expect_identical(r$ran(), "umap")
    # Used again: the node's value, and its result
    r$clear()
    ch$override("umap", "dimensions_to_use", FALSE)
    suppressMessages(ch$run())
    expect_length(r$ran(), 0L)

    # A node of another type, and a value that does not fit
    ch$add_node("k", 15, "number")
    expect_error(ch$connect("k", "nn_network", "name"), "is a number")
    expect_error(ch$connect("pcs", "nn_network", "k"), "is a range")
    expect_error(ch$connect("k", "nn_network", "pca"), "cannot take a wire")
    ch$connect("k", "nn_network", "k")
    expect_match(gsub("\\s+", " ", ch$code()), "k = k,", fixed = TRUE)
    ch$set_node("k", 1)
    expect_match(ch$steps()$message[ch$steps()$id == "nn_network"], "value 'k' does not fit k: must be at least 2")
    ch$set_node("k", 15)
    # Renamed, its wires follow; removed, they go
    ch$rename_node("k", "neighbours")
    expect_match(gsub("\\s+", " ", ch$code()), "k = neighbours,", fixed = TRUE)
    ch$remove_node("neighbours")
    expect_identical(ch$wires()$node, c("pcs", "pcs"))
    ch$disconnect("umap", "dimensions_to_use")
    expect_identical(ch$wires()$step, "nn_network")
    ch$remove("nn_network")
    expect_identical(nrow(ch$wires()), 0L)
    expect_error(ch$add_node("g"), "giotto object")
    expect_error(ch$add_node("pcs"), "already")
    expect_error(ch$add_node("2x"), "not a name")
})

test_that("steps detach into groups that do not run, attach again, and copy and paste", {
    r <- lens_workflow_local()
    ch <- lens_workflow_preprocess(r$ch)
    ch$remove_node("pcs")
    ch$add_node("pcs")
    ch$connect("pcs", "umap", "dimensions_to_use")
    ch$connect("pcs", "nn_network", "dimensions_to_use")
    # Detached: out of the spine, the code and the keys; values and wires kept
    expect_identical(ch$detach(c("markers", "cluster")), "group_1")
    expect_identical(ch$steps()$id, c("filter", "process", "hvf", "pca", "nn_network", "umap"))
    expect_identical(ch$detached()$id, c("cluster", "markers"))
    expect_no_match(ch$code(), "findMarkers", fixed = TRUE)
    expect_error(ch$run("cluster"), "is detached")
    ch$set("cluster", resolution = 0.5)
    ch$set("umap", dimensions_to_use = "1:9")
    st <- ch$state()
    expect_identical(vapply(st$loose[[1L]]$steps, `[[`, "", "status"), c("detached", "detached"))
    # Off the end of the spine, detached steps' menus offer what it makes
    expect_true(any(vapply(st$loose[[1L]]$steps[[2L]]$params, function(p) identical(p$id, "cluster_column"), NA)))
    # A step out of a group into another; the spine's last step joins them
    ch$detach("umap", group = "g2")
    expect_error(ch$detach("pca", group = "g2"), "already")
    expect_identical(ch$detached()$group, c("group_1", "group_1", "g2"))
    expect_identical(ch$wires()$step, c("umap", "nn_network"))
    # Attached before the step at a position, in workflow order; the group goes
    # when it is empty
    ch$attach(c("markers", "cluster"), at = 6L)
    expect_identical(ch$steps()$id, c("filter", "process", "hvf", "pca", "nn_network", "cluster",
        "markers"))
    ch$attach("umap")
    expect_identical(ch$steps()$id[[8L]], "umap")
    expect_identical(nrow(ch$detached()), 0L)
    # Moved within the spine, as a group: the spine's order kept
    ch$attach(c("umap", "nn_network"), at = 1L)
    expect_identical(ch$steps()$id[1:3], c("nn_network", "umap", "filter"))
    ch$attach(c("nn_network", "umap"), at = 7L)
    expect_identical(ch$steps()$id, c("filter", "process", "hvf", "pca", "nn_network", "umap",
        "cluster", "markers"))
    expect_identical(ch$steps()$status[ch$steps()$id == "cluster"], "stale")

    # Copied: what the steps are now; pasted as a group, new ids, wires from the
    # nodes copied to their copies and from the others as they were
    ch$copy(c("umap", "nn_network"), nodes = "pcs")
    ch$set("umap", n_neighbors = 20)
    expect_identical(ch$paste(), "group_1")
    d <- ch$detached()
    expect_identical(d$id, c("nn_network_2", "umap_2"))
    expect_identical(ch$nodes()$name, c("pcs", "pcs_2"))
    w <- ch$wires()
    expect_identical(w$node[w$step %in% d$id], c("pcs_2", "pcs_2"))
    expect_identical(w$override[w$step == "umap_2"], TRUE)
    s2 <- Find(function(s) s$id == "umap_2", ch$state()$loose[[1L]]$steps)
    expect_false(identical(Find(function(p) p$id == "n_neighbors", s2$params)$value, 20L))
    ch$copy("umap")
    ch$paste("again")
    w <- ch$wires()
    expect_identical(w$node[w$step == "umap_3"], "pcs")
    ch$copy(nodes = "pcs")
    expect_null(ch$paste(rename = list(pcs = "pcs_copy")))
    expect_true("pcs_copy" %in% ch$nodes()$name)
    expect_error(ch$copy(), "nothing to copy")
    expect_error(ch$detach("nope"), "no step 'nope'")
    # Detached steps are removed like any other, with their wires
    ch$remove("umap_3")
    expect_false("umap_3" %in% c(ch$detached()$id, ch$wires()$step))
})

test_that("a value node is wired by dragging in the space, and overridden on the step", {
    skip_on_cran()
    fx <- lens_analysis_fixture()
    v <- suppressMessages(launch_lens(fx$g, feat_type = NULL, open = FALSE))
    lens_fresh_workflows(fx)
    on.exit(suppressMessages(v$close()), add = TRUE)
    br <- lens_browser(v$url, width = 1600, height = 900)
    on.exit(br$close(), add = TRUE)
    expect_true(pump_until(function() v$connected(), 30))
    ch <- v$workflow()
    expect_true(pump_until(function() ch$ready(), 60))
    ch$add("pca", params = list(feats_to_use = "all"))
    ch$add("umap")
    expect_true(browser_wait(br, "document.querySelectorAll('.wf-step').length === 2", 30))
    # "+ value" in the strip
    br$js("document.querySelector('[data-panel=analysis] .wf-addvar').click()")
    expect_true(pump_until(function() identical(ch$nodes()$name, "value_1"), 10))
    ch$rename_node("value_1", "pcs")

    br$js("document.querySelector('.drawer-head [data-wfmode=full]').click()")
    sp <- "[data-panel=workflow] .wf-space"
    expect_true(browser_wait(br, sprintf("!!document.querySelector('%s .wf-vnode[data-node=pcs] .wf-port-out')", sp), 30))
    # Open UMAP's settings so its ports show
    br$js(sprintf("document.querySelector('%s .wf-step[data-step=umap] .wf-hd').click()", sp))
    port <- sprintf("%s .wf-step[data-step=umap] .wf-port[data-param=dimensions_to_use]", sp)
    expect_true(browser_wait(br, sprintf("document.querySelector('%s')?.getClientRects().length > 0", port), 10))
    centre <- function(sel) unlist(br$js(sprintf("(() => { const r = document.querySelector('%s').getBoundingClientRect();
        return [r.x + r.width / 2, r.y + r.height / 2]; })()", sel)))
    input <- br$session$Input
    drag_to <- function(from, to) {
        input$dispatchMouseEvent(type = "mousePressed", x = from[[1]], y = from[[2]], button = "left", clickCount = 1)
        input$dispatchMouseEvent(type = "mouseMoved", x = (from[[1]] + to[[1]]) / 2, y = (from[[2]] + to[[2]]) / 2,
            button = "left", buttons = 1)
        input$dispatchMouseEvent(type = "mouseMoved", x = to[[1]], y = to[[2]], button = "left", buttons = 1)
        input$dispatchMouseEvent(type = "mouseReleased", x = to[[1]], y = to[[2]], button = "left", clickCount = 1)
    }
    drag_to(centre(sprintf("%s .wf-vnode[data-node=pcs] .wf-port-out", sp)), centre(port))
    expect_true(pump_until(function() identical(ch$wires()$step, "umap"), 10))
    expect_identical(ch$nodes()$type, "range")
    expect_true(browser_wait(br, sprintf("document.querySelectorAll('%s .wf-wires .wf-wire-used').length === 1", sp), 30))
    expect_true(browser_wait(br, sprintf("document.querySelector('%s .wf-vnode[data-node=pcs] .wf-vnode-value')?.value === '1:10'", sp), 30))

    # The node's value, typed in the node
    br$js(sprintf("(() => { const i = document.querySelector('%s .wf-vnode[data-node=pcs] .wf-vnode-value');
        i.value = '2:9'; i.dispatchEvent(new Event('change')); })()", sp))
    expect_true(pump_until(function() identical(ch$nodes()$value, "2:9"), 10))
    wv <- sprintf("%s .wf-step[data-step=umap] .wf-wireval", sp)
    expect_true(browser_wait(br, sprintf("document.querySelector('%s')?.textContent === 'pcs = 2:9'", wv), 30))

    # Overridden on the step: the wire stays, faded; "use" takes the node again
    br$js(sprintf("document.querySelector('%s .wf-step[data-step=umap] .wf-wirebtn').click()", sp))
    expect_true(pump_until(function() isTRUE(ch$wires()$override), 10))
    expect_true(browser_wait(br, sprintf("document.querySelectorAll('%s .wf-wires .wf-wire-over').length === 1", sp), 30))
    br$js(sprintf("document.querySelector('%s .wf-space-hide').click()", sp))
    expect_true(browser_wait(br, sprintf("getComputedStyle(document.querySelector('%s .wf-wire-over')).display === 'none'", sp)))
    br$js(sprintf("document.querySelector('%s .wf-step[data-step=umap] .wf-wirebtn').click()", sp))
    expect_true(pump_until(function() identical(ch$wires()$override, FALSE), 10))

    # The wire's end dragged off its port removes it
    expect_true(browser_wait(br, sprintf("document.querySelector('%s')?.classList.contains('wf-port-used')", port), 30))
    p <- centre(port)
    drag_to(p, c(p[[1]] + 300, p[[2]] + 200))
    expect_true(pump_until(function() nrow(ch$wires()) == 0L, 10))
    expect_length(br$errors(), 0L)
})

test_that("in the editor view nodes draw a step's results, and a gene row colours the cells by it", {
    skip_on_cran()
    skip_if_not(methods::existsMethod(GiottoClass::processData, c("ANY", "list")),
        "needs Giotto with processData(ANY, list)")
    fx <- lens_analysis_fixture()
    v <- suppressMessages(launch_lens(fx$g, feat_type = NULL, open = FALSE))
    lens_fresh_workflows(fx)
    on.exit(suppressMessages(v$close()), add = TRUE)
    br <- lens_browser(v$url, width = 1600, height = 900)
    on.exit(br$close(), add = TRUE)
    expect_true(pump_until(function() v$connected(), 30))
    ch <- v$workflow()
    expect_true(pump_until(function() ch$ready(), 60))
    for (k in c("process", "pca", "nn_network", "cluster", "markers")) ch$add(k)
    ch$add_operation("process", "normalize")
    ch$add_operation("process", "normalize", params = list(method = "log"))
    ch$set("pca", feats_to_use = "all", ncp = 10)
    suppressMessages(ch$run())
    expect_true(all(ch$steps()$status == "done"))
    mv <- ch$views()$id[ch$views()$step == "markers"]

    br$js("document.querySelector('.drawer-head [data-wfmode=full]').click()")
    sp <- "[data-panel=workflow] .wf-space"
    view <- sprintf("%s .wf-view[data-view=%s]", sp, mv)
    expect_true(browser_wait(br, sprintf("document.querySelectorAll('%s .wf-view').length === 2", sp), 30))
    expect_true(browser_wait(br, sprintf("document.querySelectorAll('%s .an-trow').length > 0", view), 30))
    # The steps' tables are in their views, wired from the steps' result ports
    expect_identical(br$js(sprintf("document.querySelectorAll('%s .wf-space-list .an-table').length", sp)), 0L)
    expect_true(browser_wait(br, sprintf("document.querySelectorAll('%s .wf-wires .wf-wire-view:not(.wf-wire-stale)').length === 2", sp), 30))

    # A gene row: the cells coloured by the gene as the step read it
    gene <- br$js(sprintf("(() => { const r = document.querySelector('%s .an-trow');
        const i = [...r.closest('table').querySelectorAll('th')].findIndex(h => h.textContent.startsWith('feat'));
        const g = r.children[i].textContent; r.click(); return g; })()", view))
    expect_true(browser_wait(br, "String(window.__giottolens.store.getState().colorBy).includes('workflow')", 30))
    key <- br$js("window.__giottolens.store.getState().colorBy")
    ref <- .parse_item_key(key, "test")
    expect_identical(c(ref$item, ref$name), c(gene, "normalized"))
    expect_true(browser_wait(br, sprintf("document.querySelector('%s .wf-view-note')?.textContent === 'cells coloured by %s'", view, gene), 30))

    centre <- function(sel) unlist(br$js(sprintf("(() => { const r = document.querySelector('%s').getBoundingClientRect();
        return [r.x + r.width / 2, r.y + r.height / 2]; })()", sel)))
    input <- br$session$Input
    click_at <- function(p) {
        input$dispatchMouseEvent(type = "mousePressed", x = p[[1]], y = p[[2]], button = "left", clickCount = 1)
        input$dispatchMouseEvent(type = "mouseReleased", x = p[[1]], y = p[[2]], button = "left", clickCount = 1)
    }
    drag_to <- function(from, to) {
        input$dispatchMouseEvent(type = "mousePressed", x = from[[1]], y = from[[2]], button = "left", clickCount = 1)
        input$dispatchMouseEvent(type = "mouseMoved", x = (from[[1]] + to[[1]]) / 2, y = (from[[2]] + to[[2]]) / 2,
            button = "left", buttons = 1)
        input$dispatchMouseEvent(type = "mouseMoved", x = to[[1]], y = to[[2]], button = "left", buttons = 1)
        input$dispatchMouseEvent(type = "mouseReleased", x = to[[1]], y = to[[2]], button = "left", clickCount = 1)
    }

    # The PCA's elbow in its preset: a bar per component
    pv <- ch$views()$id[ch$views()$step == "pca"]
    pview <- sprintf("%s .wf-view[data-view=%s]", sp, pv)
    expect_true(browser_wait(br, sprintf("document.querySelectorAll('%s .wf-chart svg .mark-rect path').length === 10", pview), 30))
    # Its menus open: a press on them is not taken as a move of the view
    expect_false(br$js(sprintf("(() => { const s = document.querySelector('%s .wf-view-kind');
        const e = new PointerEvent('pointerdown', { button: 0, bubbles: true, cancelable: true });
        s.dispatchEvent(e); return e.defaultPrevented; })()", pview)))
    # Its menus: a channel's column, the kind (the kinds its table fits)
    expect_identical(unlist(br$js(sprintf("[...document.querySelectorAll('%s .wf-view-kind option')].map(o => o.value)", pview))),
        c("table", "bar", "scatter"))
    br$js(sprintf("(() => { const s = document.querySelector('%s .wf-view-chans select[data-channel=y]');
        s.value = 'cumulative'; s.dispatchEvent(new Event('change')); })()", pview))
    expect_true(pump_until(function() identical(ch$views()$columns[ch$views()$id == pv], "x = PC, y = cumulative"), 10))
    br$js(sprintf("(() => { const s = document.querySelector('%s .wf-view-kind');
        s.value = 'table'; s.dispatchEvent(new Event('change')); })()", pview))
    expect_true(pump_until(function() identical(ch$views()$view[ch$views()$id == pv], "table"), 10))
    expect_true(browser_wait(br, sprintf("!!document.querySelector('%s .an-table') && !document.querySelector('%s .wf-chart')", pview, pview), 30))

    # The markers as bars of genes: a click on a bar colours the cells by its gene
    ch$set_view(mv, kind = "bar", columns = list(x = "feat", y = "score"))
    bar <- sprintf("%s .wf-chart svg .mark-rect path", view)
    expect_true(browser_wait(br, sprintf("document.querySelectorAll('%s').length > 0", bar), 30))
    # The gene of the bar clicked, from its label ("feat: gene06; score: ...")
    label <- br$js(sprintf("document.querySelector('%s').getAttribute('aria-label')", bar))
    bgene <- sub(";.*$", "", sub("^.*feat: ", "", label))
    expect_true(bgene %in% ch$result("markers")$markers$feat)
    click_at(centre(bar))
    expect_true(browser_wait(br, sprintf("document.querySelector('%s .wf-view-note')?.textContent === 'cells coloured by %s'", view, bgene), 30))
    expect_true(browser_wait(br, sprintf("decodeURIComponent(String(window.__giottolens.store.getState().colorBy)).endsWith('/%s')", bgene), 30))

    # A kind from the library's views dropped on a result's port: the ports it
    # fits lit while it is dragged; a heatmap does not fit the elbow
    lib_drop <- function(kind, step) br$js(sprintf("(() => {
        const dt = new DataTransfer();
        const src = document.querySelector('[data-panel=library] .wf-lib-item[data-view=%s]');
        src.dispatchEvent(new DragEvent('dragstart', { dataTransfer: dt, bubbles: true }));
        return new Promise(r => requestAnimationFrame(() => requestAnimationFrame(() => {
          const t = document.querySelector('%s .wf-step[data-step=%s] .wf-port-res');
          const b = t.getBoundingClientRect();
          const o = { dataTransfer: dt, bubbles: true, cancelable: true, clientX: b.x + 3, clientY: b.y + 3 };
          const ev = new DragEvent('dragover', o);
          t.dispatchEvent(ev);
          const lit = t.classList.contains('wf-port-ok');
          t.dispatchEvent(new DragEvent('drop', o));
          src.dispatchEvent(new DragEvent('dragend', { dataTransfer: dt, bubbles: true }));
          r(lit);
        })));
      })()", kind, sp, step))
    n0 <- nrow(ch$views())
    expect_true(lib_drop("scatter", "pca"))
    expect_true(pump_until(function() nrow(ch$views()) == n0 + 1L, 10))
    lv <- utils::tail(ch$views(), 1L)
    expect_identical(unlist(lv[c("step", "result", "view")], use.names = FALSE), c("pca", "elbow", "scatter"))
    expect_false(br$js(sprintf("!!document.querySelector('%s .wf-port-res.wf-port-ok, %s .wf-port-res.wf-port-no')", sp, sp)))
    ch$remove_view(lv$id)
    # One the result does not fit: not lit, and dropped, a view wired to nothing
    expect_false(lib_drop("heatmap", "pca"))
    expect_true(pump_until(function() nrow(ch$views()) == n0 + 1L, 10))
    uv <- utils::tail(ch$views(), 1L)
    expect_identical(unlist(uv[c("step", "view")], use.names = FALSE), c("", "heatmap"))
    uview <- sprintf("%s .wf-view[data-view=%s]", sp, uv$id)
    expect_true(browser_wait(br, sprintf("document.querySelector('%s .wf-view-note')?.textContent.startsWith('wired to nothing')", uview), 30))
    # Drawn as a bar, its port dragged near the PCA's result port: wired
    ch$set_view(uv$id, kind = "bar")
    expect_true(browser_wait(br, sprintf("document.querySelector('%s .wf-view-kind')?.value === 'bar'", uview), 30))
    # Its result ports hollow but for those wired
    expect_true(br$js(sprintf("document.querySelector('%s .wf-step[data-step=pca] .wf-port-res').classList.contains('wf-port-used')", sp)))
    expect_false(br$js(sprintf("document.querySelector('%s .wf-port-in').classList.contains('wf-port-used')", uview)))
    rp <- centre(sprintf("%s .wf-step[data-step=pca] .wf-port-res", sp))
    drag_to(centre(sprintf("%s .wf-port-in", uview)), c(rp[[1]] + 30, rp[[2]] + 20))
    expect_true(pump_until(function() identical(ch$views()$step[ch$views()$id == uv$id], "pca"), 10))
    expect_true(browser_wait(br, sprintf("document.querySelectorAll('%s .wf-chart svg .mark-rect path').length === 10", uview), 30))
    # Dragged off its port: unwired, kept
    ip <- centre(sprintf("%s .wf-port-in", uview))
    drag_to(ip, c(ip[[1]] - 150, ip[[2]] + 250))
    expect_true(pump_until(function() identical(ch$views()$step[ch$views()$id == uv$id], ""), 10))
    ch$remove_view(uv$id)

    # A result's port dragged onto the space: another view of it, where it fell
    port <- sprintf("%s .wf-step[data-step=markers] .wf-port-res[data-result=markers]", sp)
    p <- centre(port)
    space <- unlist(br$js(sprintf("(() => { const r = document.querySelector('%s').getBoundingClientRect();
        return [r.x, r.y, r.width, r.height]; })()", sp)))
    to <- c(p[[1]] - 250, space[[2]] + space[[4]] - 60)
    drag_to(p, to)
    expect_true(pump_until(function() nrow(ch$views()) == 3L, 10))
    nv <- setdiff(ch$views()$id, c(mv, ch$views()$id[ch$views()$step == "pca"]))
    nview <- sprintf("%s .wf-view[data-view=%s]", sp, nv)
    expect_true(browser_wait(br, sprintf("!!document.querySelector('%s')", nview), 30))
    at <- unlist(br$js(sprintf("(() => { const r = document.querySelector('%s').getBoundingClientRect(); return [r.x, r.y]; })()", nview)))
    expect_lt(abs(at[[1]] - to[[1]]), 40)
    # Moved far off, it is in view again after "fit", with the spine
    drag_to(centre(sprintf("%s .wf-view-name", nview)), c(space[[1]] + space[[3]] - 40, space[[2]] + space[[4]] - 20))
    expect_true(browser_wait(br, sprintf("document.querySelector('%s').getBoundingClientRect().right > document.querySelector('%s').getBoundingClientRect().right", nview, sp), 30))
    br$js(sprintf("document.querySelector('%s .wf-space-fit').click()", sp))
    expect_true(browser_wait(br, sprintf("(() => { const h = document.querySelector('%s').getBoundingClientRect();
        return [...document.querySelectorAll('%s .wf-view, %s .wf-spine-node')].every(e => { const r = e.getBoundingClientRect();
          return r.left >= h.left && r.right <= h.right && r.top >= h.top && r.bottom <= h.bottom; }); })()", sp, sp, sp), 30))
    # Removed by its button
    br$js(sprintf("document.querySelector('%s .wf-remove').click()", nview))
    expect_true(pump_until(function() nrow(ch$views()) == 2L, 10))
    expect_length(br$errors(), 0L)
})

test_that("the steps show as lines, or as glyphs in a narrow tray its edge is dragged to", {
    skip_on_cran()
    fx <- lens_analysis_fixture()
    v <- suppressMessages(launch_lens(fx$g, feat_type = NULL, open = FALSE))
    lens_fresh_workflows(fx)
    on.exit(suppressMessages(v$close()), add = TRUE)
    br <- lens_browser(v$url, width = 1600, height = 900)
    on.exit(br$close(), add = TRUE)
    expect_true(pump_until(function() v$connected(), 30))
    ch <- v$workflow()
    expect_true(pump_until(function() ch$ready(), 60))
    ch$add("pca", params = list(feats_to_use = "all"))
    ch$add("umap")
    ch$add_node("pcs", "2:9", "range")
    ch$connect("pcs", "umap", "dimensions_to_use")
    expect_true(browser_wait(br, "document.querySelectorAll('.wf-step').length === 2", 30))

    # A line per step; the value a step takes is a badge on its line
    br$js("document.querySelector('.wf-layouts [data-layout=compact]').click()")
    expect_true(browser_wait(br, "document.querySelectorAll('.wf-line').length === 2", 30))
    expect_identical(br$js("document.querySelector('.wf-line[data-step=umap] .wf-wire')?.textContent"), "pcs")
    expect_false(br$js("!!document.querySelector('.wf-line[data-step=umap] .an-step-body')"))

    # The tray's edge dragged past its narrowest: a glyph per step in a strip
    r <- br$js("(() => { const r = document.querySelector('#drawer .drawer-sash').getBoundingClientRect();
        return [r.x + r.width / 2, r.y + r.height / 2]; })()")
    input <- br$session$Input
    input$dispatchMouseEvent(type = "mousePressed", x = r[[1]], y = r[[2]], button = "left", clickCount = 1)
    input$dispatchMouseEvent(type = "mouseMoved", x = r[[1]] - 150, y = r[[2]], button = "left", buttons = 1)
    input$dispatchMouseEvent(type = "mouseMoved", x = r[[1]] - 300, y = r[[2]], button = "left", buttons = 1)
    input$dispatchMouseEvent(type = "mouseReleased", x = r[[1]] - 300, y = r[[2]], button = "left", clickCount = 1)
    expect_true(browser_wait(br, "document.querySelectorAll('.wf-glyph:not([data-step=inputs])').length === 2", 30))
    expect_identical(br$js("window.__giottolens.store.getState().workflowLayout"), "symbols")
    expect_identical(br$js("document.getElementById('drawer').getBoundingClientRect().width"), 48L)
    expect_null(br$js("window.__giottolens.store.getState().drawerWidth"))
    expect_identical(br$js("document.querySelectorAll('.wf-glyph[data-step=umap] .wf-wire-dot').length"), 1L)
    expect_match(br$js("document.querySelector('.wf-glyph[data-step=umap]').title"), "takes pcs = 2:9")

    # A glyph opens its step as a line, in the tray's own width again
    br$js("document.querySelector('.wf-glyph[data-step=umap]').click()")
    expect_true(browser_wait(br,
        "!!document.querySelector('.wf-line.wf-open[data-step=umap] .an-step-body') && !document.getElementById('drawer').classList.contains('narrow')", 30))
    expect_identical(br$js("document.getElementById('drawer').getBoundingClientRect().width"), 360L)
    # The modes, one set of buttons: the rail, then the tab in the layout it had
    br$js("document.querySelector('.drawer-head [data-wfmode=rail]').click()")
    expect_true(browser_wait(br, "window.__giottolens.store.getState().workflowLayout === 'symbols'", 30))
    expect_true(browser_wait(br, "document.querySelector('.wf-sym-tools [data-wfmode=rail]')?.classList.contains('active')", 30))
    br$js("document.querySelector('.wf-sym-tools [data-wfmode=tab]').click()")
    expect_true(browser_wait(br, "window.__giottolens.store.getState().workflowLayout === 'compact'", 30))
    expect_true(browser_wait(br, "document.querySelector('.drawer-head [data-wfmode=tab]')?.classList.contains('active')", 30))
    expect_length(br$errors(), 0L)
})

test_that("a step's note shows on its line and is edited in place, R's updates waiting meanwhile", {
    skip_on_cran()
    fx <- lens_analysis_fixture()
    v <- suppressMessages(launch_lens(fx$g, feat_type = NULL, open = FALSE))
    lens_fresh_workflows(fx)
    on.exit(suppressMessages(v$close()), add = TRUE)
    br <- lens_browser(v$url, width = 1600, height = 900)
    on.exit(br$close(), add = TRUE)
    expect_true(pump_until(function() v$connected(), 30))
    ch <- v$workflow()
    expect_true(pump_until(function() ch$ready(), 60))
    ch$add("pca", params = list(feats_to_use = "all"), note = "all features: a small panel")
    ch$add("umap")
    br$js("document.querySelector('.wf-layouts [data-layout=compact]').click()")
    expect_true(browser_wait(br, "document.querySelectorAll('.wf-line').length === 2", 30))
    expect_identical(br$js("document.querySelector('.wf-line[data-step=pca] .wf-note-line')?.textContent"),
        "all features: a small panel")
    expect_false(br$js("!!document.querySelector('.wf-line[data-step=umap] .wf-note')"))

    # Double-clicked, it is edited; R's changes wait until Enter takes it
    br$js("document.querySelector('.wf-line[data-step=pca] .wf-note').dispatchEvent(new MouseEvent('dblclick', { bubbles: true }))")
    expect_true(browser_wait(br, "!!document.querySelector('.wf-line[data-step=pca] .wf-note-edit')", 30))
    ch$set("umap", n_neighbors = 20)
    pump_for(0.5)
    expect_true(br$js("!!document.querySelector('.wf-line[data-step=pca] .wf-note-edit')"))
    br$js("(() => { const t = document.querySelector('.wf-note-edit'); t.value = 'all features: 40 genes';
        t.dispatchEvent(new KeyboardEvent('keydown', { key: 'Enter', bubbles: true })); })()")
    expect_true(pump_until(function() identical(ch$steps()$note[[1L]], "all features: 40 genes"), 30))
    expect_true(browser_wait(br,
        "document.querySelector('.wf-line[data-step=pca] .wf-note-line')?.textContent === 'all features: 40 genes'", 30))

    # A step with none: "add a note" in its open line; Escape drops what was typed
    br$js("document.querySelector('.wf-line[data-step=umap] .wf-line-hd').click()")
    expect_true(browser_wait(br, "!!document.querySelector('.wf-line[data-step=umap] .wf-note-add')", 30))
    br$js("document.querySelector('.wf-line[data-step=umap] .wf-note-add').click()")
    expect_true(browser_wait(br, "!!document.querySelector('.wf-line[data-step=umap] .wf-note-edit')", 30))
    br$js("(() => { const t = document.querySelector('.wf-note-edit'); t.value = 'dropped';
        t.dispatchEvent(new KeyboardEvent('keydown', { key: 'Escape', bubbles: true })); })()")
    expect_true(browser_wait(br, "!!document.querySelector('.wf-line[data-step=umap] .wf-note-add')", 30))
    expect_identical(ch$steps()$note[[2L]], "")
    expect_length(br$errors(), 0L)
})

test_that("a code step's code shows read only on the page, marked until it is accepted", {
    skip_on_cran()
    old <- options(GiottoLens.accepted_code = tempfile(fileext = ".json"))
    on.exit(options(old), add = TRUE)
    fx <- lens_analysis_fixture()
    v <- suppressMessages(launch_lens(fx$g, feat_type = NULL, open = FALSE))
    lens_fresh_workflows(fx)
    on.exit(suppressMessages(v$close()), add = TRUE)
    br <- lens_browser(v$url, width = 1600, height = 900)
    on.exit(br$close(), add = TRUE)
    expect_true(pump_until(function() v$connected(), 30))
    ch <- v$workflow()
    expect_true(pump_until(function() ch$ready(), 60))
    ch$add_code("# nothing yet\ng <- g", label = "Mine")
    br$js("document.querySelector('.wf-layouts [data-layout=compact]').click()")
    expect_true(browser_wait(br, "document.querySelectorAll('.wf-line').length === 1", 30))
    expect_identical(br$js("document.querySelector('.wf-line[data-step=code] .wf-line-label').textContent"), "Mine")
    expect_true(br$js("!!document.querySelector('.wf-line[data-step=code] .wf-kind[data-lucide=code], .wf-line[data-step=code] svg.lucide-code')"))
    br$js("document.querySelector('.wf-line[data-step=code] .wf-line-hd').click()")
    expect_true(browser_wait(br, "!!document.querySelector('.wf-line[data-step=code] .wf-code')", 30))
    expect_identical(br$js("document.querySelector('.wf-code').textContent"), "# nothing yet\ng <- g")
    expect_false(br$js("document.querySelector('.wf-code').classList.contains('wf-code-new')"))
    # Nothing on the page edits code
    expect_false(br$js("!!document.querySelector('.wf-line[data-step=code] textarea:not(.wf-note-edit), .wf-line[data-step=code] input')"))

    # The same code no longer accepted (another user's list): marked, and the step blocked
    options(GiottoLens.accepted_code = tempfile(fileext = ".json"))
    ch$note("code", "touch")
    expect_true(browser_wait(br, "document.querySelector('.wf-code')?.classList.contains('wf-code-new')", 30))
    expect_match(br$js("document.querySelector('.wf-line[data-step=code] .wf-sub')?.textContent ?? ''"),
        "not accepted yet")
    expect_length(br$errors(), 0L)
})

test_that("the workflow editor is a module: pans and zooms, the library in the tray, steps dropped beside the spine", {
    skip_on_cran()
    fx <- lens_analysis_fixture()
    v <- suppressMessages(launch_lens(fx$g, feat_type = NULL, open = FALSE))
    lens_fresh_workflows(fx)
    on.exit(suppressMessages(v$close()), add = TRUE)
    br <- lens_browser(v$url, width = 1600, height = 900)
    on.exit(br$close(), add = TRUE)
    expect_true(pump_until(function() v$connected(), 30))
    ch <- v$workflow()
    expect_true(pump_until(function() ch$ready(), 60))
    ch$add("pca", params = list(feats_to_use = "all"))
    ch$add("umap")
    expect_true(browser_wait(br, "document.querySelectorAll('.wf-step').length === 2", 30))

    # The workflow module: its view alone in the data area (a pane of its own,
    # no tab bar), the step library in the tray, a control per section; the
    # Analysis tray shows the glyphs
    sizes <- "JSON.stringify([...document.querySelectorAll('#dock .dv-groupview')].map(g => [Math.round(g.getBoundingClientRect().width), Math.round(g.getBoundingClientRect().height)]))"
    before <- br$js(sizes)
    br$js("document.querySelector('.drawer-head [data-wfmode=full]').click()")
    sp <- "[data-panel=workflow] .wf-space"
    expect_true(browser_wait(br, sprintf("document.querySelectorAll('%s .wf-step').length === 2", sp), 30))
    expect_true(browser_wait(br, "(() => { const g = document.querySelector('#dock .lens-module-view');
        return !!g && g.querySelectorAll('.dv-tab').length === 1 &&
          getComputedStyle(g.querySelector('.dv-tabs-and-actions-container')).display === 'none'; })()"))
    expect_identical(br$js("window.__giottolens.store.getState().module"), "workflow")
    # Entered from the Analysis tray: not in the modules menu, nor lighting its button
    expect_false(br$js("document.querySelector('[data-panel=tools] [data-act=modules]').classList.contains('active')"))
    expect_false(module_available(br, "workflow"))
    expect_true(browser_wait(br, "!!document.querySelector('[data-panel=library] .wf-lib-item[data-step=cluster]')"))
    # The templates in a control of their own, not in the library
    expect_true(browser_wait(br, "!!document.querySelector('[data-panel=templates] .wf-lib-item[data-template=preprocess]')"))
    expect_false(br$js("!!document.querySelector('[data-panel=library] .wf-lib-item[data-template]')"))
    expect_true(browser_wait(br, "document.getElementById('drawer').classList.contains('narrow')"))
    expect_identical(br$js("document.querySelectorAll('[data-panel=analysis] .wf-glyph[data-step]:not([data-step=inputs])').length"), 2L)
    expect_true("workflow" %in% v$panels()$id)
    # One page; the tray's rail lists its headers and scrolls to one, marking
    # the header at the top
    expect_false(br$js("getComputedStyle(document.querySelector('.tray-rail [data-tray=library]:not([data-anchor])')).display !== 'none'"))
    at <- function(sec) sprintf("(() => { const l = document.querySelector('[data-panel=library] .wf-libpage');
        const m = l.querySelector('.wf-lib-mark[data-sec=%s]'); return Math.abs(l.scrollTop - m.offsetTop) < 2; })()", sec)
    jump <- function(sec) br$js(sprintf("document.querySelector('.tray-rail [data-tray=library][data-anchor=%s]').click()", sec))
    jump("cluster")
    expect_true(browser_wait(br, at("cluster")))
    expect_true(browser_wait(br, "document.querySelector('.tray-rail [data-anchor=cluster]').classList.contains('active')"))
    # And back up, past headers stuck at the top
    jump("values")
    expect_true(browser_wait(br, at("values")))
    expect_true(browser_wait(br, "document.querySelector('.tray-rail [data-anchor=values]').classList.contains('active')"))

    # The wheel pans, with Ctrl it zooms; the camera is saved
    cam <- function() br$js("window.__giottolens.store.getState().workflowSpace")
    expect_true(browser_wait(br, "!!window.__giottolens.store.getState().workflowSpace", 10))
    y0 <- cam()$y
    wheel <- function(dy, ctrl = FALSE) br$js(sprintf("document.querySelector('%s').dispatchEvent(new WheelEvent('wheel',
        { deltaY: %d, ctrlKey: %s, clientX: 700, clientY: 400, bubbles: true, cancelable: true }))",
        sp, dy, tolower(ctrl)))
    wheel(100)
    expect_true(browser_wait(br, sprintf("window.__giottolens.store.getState().workflowSpace.y === %s", y0 - 100), 10))
    wheel(-50, ctrl = TRUE)
    expect_true(browser_wait(br, "window.__giottolens.store.getState().workflowSpace.k > 1.5", 10))
    br$js(sprintf("document.querySelector('%s .wf-space-fit').click()", sp))
    expect_true(browser_wait(br, "window.__giottolens.store.getState().workflowSpace.k <= 1", 10))

    # Dragged over the space: the nearest gap, near it only; a gap where the
    # step would lack something shows what, and takes it all the same
    over <- function(card, where) br$js(sprintf("(() => {
        const dt = new DataTransfer();
        const src = document.querySelector('[data-panel=library] .wf-lib-item[data-step=%s]');
        src.dispatchEvent(new DragEvent('dragstart', { dataTransfer: dt, bubbles: true }));
        return new Promise(r => requestAnimationFrame(() => requestAnimationFrame(() => {
          const gaps = document.querySelectorAll('%s .wf-gap');
          const g = gaps[gaps.length - 1].getBoundingClientRect();
          const at = %s;
          const t = document.elementFromPoint(at[0], at[1]);
          const ev = new DragEvent('dragover', { dataTransfer: dt, bubbles: true, cancelable: true,
            clientX: at[0], clientY: at[1] });
          t.dispatchEvent(ev);
          const res = { took: ev.defaultPrevented, needs: [...document.querySelectorAll('%s .wf-gap.wf-needs')].map(x => x.textContent) };
          if (res.took) t.dispatchEvent(new DragEvent('drop', { dataTransfer: dt, bubbles: true, cancelable: true,
            clientX: at[0], clientY: at[1] }));
          else src.dispatchEvent(new DragEvent('dragend', { dataTransfer: dt, bubbles: true }));
          r(res);
        })));
      })()", card, sp, where, sp))
    # Far from every gap and away from the spine: a detached group where it fell
    res <- over("hvf", "[g.right + 300, g.top + g.height / 2]")
    expect_true(res$took)
    expect_true(pump_until(function() identical(ch$detached()$step, "hvf"), 10))
    expect_identical(length(ch$steps()$id), 2L)
    expect_true(browser_wait(br, sprintf("!!document.querySelector('%s .wf-loose .wf-step[data-step=hvf]')", sp), 30))
    expect_true(browser_wait(br, "Object.keys(window.__giottolens.store.getState().workflowSpace.groups ?? {}).length === 1"))
    ch$remove("hvf")
    res <- over("cluster", "[g.left + g.width / 2, g.top + g.height / 2]")
    expect_true(res$took)
    expect_match(res$needs[[1L]], "after Nearest network", fixed = TRUE)
    expect_true(pump_until(function() identical(ch$steps()$id, c("pca", "umap", "cluster")), 10))
    res <- over("hvf", "[g.right + 30, g.top + g.height / 2]")
    expect_true(res$took)
    expect_true(pump_until(function() identical(ch$steps()$id, c("pca", "umap", "cluster", "hvf")), 10))
    expect_true(browser_wait(br, sprintf("document.querySelectorAll('%s .wf-step').length === 4 && !document.querySelector('%s .wf-loose')", sp, sp), 30))
    expect_true(browser_wait(br, sprintf("!!document.querySelector('%s .wf-inputs .wf-input-missing')", sp)))
    # A Value dropped on the space is a node where it fell
    br$js(sprintf("(() => {
        const dt = new DataTransfer();
        const src = document.querySelector('[data-panel=library] .wf-lib-item[data-node=value]');
        src.dispatchEvent(new DragEvent('dragstart', { dataTransfer: dt, bubbles: true }));
        return new Promise(r => requestAnimationFrame(() => requestAnimationFrame(() => {
          const host = document.querySelector('%s');
          const b = host.getBoundingClientRect();
          const at = { dataTransfer: dt, bubbles: true, cancelable: true, clientX: b.left + 200, clientY: b.top + 500 };
          host.dispatchEvent(new DragEvent('dragover', at));
          host.dispatchEvent(new DragEvent('drop', at));
          src.dispatchEvent(new DragEvent('dragend', { dataTransfer: dt, bubbles: true }));
          r(true);
        })));
      })()", sp))
    expect_true(pump_until(function() identical(ch$nodes()$name, "value_1"), 10))
    expect_true(browser_wait(br, sprintf("!!document.querySelector('%s .wf-vnode[data-node=value_1]')", sp), 30))
    expect_true(browser_wait(br, "!!window.__giottolens.store.getState().workflowSpace.nodes?.value_1"))

    # Left, the panes and the tray are as they were; entered again (from R
    # too), it opens where it was
    k <- cam()$k
    # Left by the tray's tab mode (the right rail's module button leaves it too)
    br$js("document.querySelector('.wf-sym-tools [data-wfmode=tab]').click()")
    expect_true(browser_wait(br, "!document.querySelector('[data-panel=workflow]') && !document.getElementById('drawer').classList.contains('narrow')"))
    expect_null(br$js("window.__giottolens.store.getState().module"))
    expect_false("workflow" %in% v$panels()$id)
    # The panes at the sizes they had, their tab bars back
    expect_true(browser_wait(br, sprintf("%s === %s", sizes, encodeString(before, quote = "'"))))
    expect_false(br$js("!!document.querySelector('#dock .lens-module-view')"))
    v$set_module("workflow")
    expect_true(browser_wait(br, sprintf("!!document.querySelector('%s .wf-step')", sp)))
    expect_identical(cam()$k, k)
    expect_length(br$errors(), 0L)
})


test_that("in the workflow editor steps are selected, detached together, attached, copied and pasted", {
    skip_on_cran()
    fx <- lens_analysis_fixture()
    v <- suppressMessages(launch_lens(fx$g, feat_type = NULL, open = FALSE))
    lens_fresh_workflows(fx)
    on.exit(suppressMessages(v$close()), add = TRUE)
    br <- lens_browser(v$url, width = 1600, height = 900)
    on.exit(br$close(), add = TRUE)
    expect_true(pump_until(function() v$connected(), 30))
    ch <- v$workflow()
    expect_true(pump_until(function() ch$ready(), 60))
    ch$add("pca", params = list(feats_to_use = "all"))
    ch$add("umap")
    ch$add("nn_network")
    v$set_module("workflow")
    sp <- "[data-panel=workflow] .wf-space"
    expect_true(browser_wait(br, sprintf("document.querySelectorAll('%s .wf-step').length === 3", sp), 30))
    click <- function(id, mod = "shiftKey") br$js(sprintf("document.querySelector('%s .wf-step[data-step=%s] .wf-hd .an-step-label')
        .dispatchEvent(new MouseEvent('click', { %s: true, bubbles: true, cancelable: true }))", sp, id, mod))
    # Copy, cut and paste as an IDE's viewer pane sends them: clipboard events
    clipboard <- function(type) br$js(sprintf("(() => {
        const host = document.querySelector('%s');
        const b = host.getBoundingClientRect();
        host.dispatchEvent(new PointerEvent('pointermove', { clientX: b.left + b.width - 300, clientY: b.top + 500, bubbles: true }));
        document.body.dispatchEvent(new ClipboardEvent('%s', { bubbles: true, cancelable: true }));
      })()", sp, type))
    selected <- function() br$js(sprintf("[...document.querySelectorAll('%s .wf-step.wf-selected')].map(e => e.dataset.step)", sp))
    key <- function(k, meta = FALSE) br$js(sprintf("(() => {
        const host = document.querySelector('%s');
        const b = host.getBoundingClientRect();
        host.dispatchEvent(new PointerEvent('pointermove', { clientX: b.left + b.width - 300, clientY: b.top + 500, bubbles: true }));
        document.body.dispatchEvent(new KeyboardEvent('keydown', { key: '%s', metaKey: %s, bubbles: true, cancelable: true }));
      })()", sp, k, tolower(meta)))
    # A step's header dragged to `where`: [x, y] from the gaps' or the space's box
    drag <- function(id, where) br$js(sprintf("(() => {
        const dt = new DataTransfer();
        const src = [...document.querySelectorAll('%s .wf-step[data-step=%s] .wf-hd')][0];
        src.dispatchEvent(new DragEvent('dragstart', { dataTransfer: dt, bubbles: true }));
        return new Promise(r => requestAnimationFrame(() => requestAnimationFrame(() => {
          const host = document.querySelector('%s').getBoundingClientRect();
          const gaps = document.querySelectorAll('%s .wf-space-list .wf-gap');
          const at = %s;
          const t = document.elementFromPoint(at[0], at[1]);
          const o = { dataTransfer: dt, bubbles: true, cancelable: true, clientX: at[0], clientY: at[1] };
          const ev = new DragEvent('dragover', o);
          t.dispatchEvent(ev);
          if (ev.defaultPrevented) t.dispatchEvent(new DragEvent('drop', o));
          src.dispatchEvent(new DragEvent('dragend', { dataTransfer: dt, bubbles: true }));
          r(ev.defaultPrevented);
        })));
      })()", sp, id, sp, sp, where))

    # A marquee over the steps selects those it touches: with the select tool,
    # or Shift with the pan tool
    box <- function(from, to, shift = FALSE) br$js(sprintf("(() => {
        const host = document.querySelector('%s');
        const r = id => document.querySelector('%s .wf-step[data-step=' + id + ']').getBoundingClientRect();
        const a = r('%s'), b = r('%s');
        const o = (x, y) => ({ clientX: x, clientY: y, button: 0, shiftKey: %s, bubbles: true, cancelable: true });
        host.dispatchEvent(new PointerEvent('pointerdown', o(a.left - 30, a.top + 4)));
        window.dispatchEvent(new PointerEvent('pointermove', o(a.left + 40, b.top + 4)));
        window.dispatchEvent(new PointerEvent('pointerup', o(a.left + 40, b.top + 4)));
      })()", sp, sp, from, to, tolower(shift)))
    box("umap", "nn_network", shift = TRUE)
    expect_identical(unlist(selected()), c("umap", "nn_network"))
    br$js(sprintf("document.querySelector('%s .wf-space-tool[data-tool=select]').click()", sp))
    expect_true(browser_wait(br, "window.__giottolens.store.getState().workflowSpace?.tool === 'select'"))
    box("pca", "umap")
    expect_identical(unlist(selected()), c("pca", "umap"))
    # The Inputs head stands for the spine; views are selected as nodes are
    br$js(sprintf("(() => {
        const host = document.querySelector('%s');
        const i = document.querySelector('%s .wf-spine-node .wf-inputs').getBoundingClientRect();
        const v = document.querySelector('%s .wf-view').getBoundingClientRect();
        const o = (x, y) => ({ clientX: x, clientY: y, button: 0, bubbles: true, cancelable: true });
        const end = o(v.left + 20, Math.max(v.top, i.bottom) + 10);
        host.dispatchEvent(new PointerEvent('pointerdown', o(i.left - 10, i.top - 10)));
        window.dispatchEvent(new PointerEvent('pointermove', end));
        window.dispatchEvent(new PointerEvent('pointerup', end));
      })()", sp, sp, sp))
    expect_true(br$js(sprintf("document.querySelector('%s .wf-spine-node').classList.contains('wf-selected')", sp)))
    expect_true(br$js(sprintf("document.querySelector('%s .wf-view').classList.contains('wf-selected')", sp)))
    box("pca", "umap")
    expect_identical(unlist(selected()), c("pca", "umap"))
    # Shift-click selects the run from the last one clicked, and does not open
    # the step; Cmd-click adds or takes out one
    click("umap", "metaKey")
    expect_identical(unlist(selected()), "pca")
    click("umap", "metaKey")
    click("nn_network")
    expect_identical(unlist(selected()), c("umap", "nn_network"))
    expect_true(br$js(sprintf("document.querySelector('%s .wf-step[data-step=umap]').classList.contains('an-collapsed')", sp)))
    # A selected step dragged away from the spine takes the others: one group
    expect_true(drag("umap", "[host.right - 300, host.top + 300]"))
    expect_true(pump_until(function() identical(ch$detached()$id, c("umap", "nn_network")), 10))
    expect_identical(ch$steps()$id, "pca")
    expect_true(browser_wait(br, sprintf("document.querySelectorAll('%s .wf-loose .wf-step.wf-selected').length === 2", sp), 30))

    # Copied and pasted at the pointer: a new group, which is the selection now
    expect_true(browser_wait(br, "document.querySelector('[data-panel=workflow] .wf-space-sel').textContent === '2 selected'"))
    clipboard("copy")
    wp <- get("private", ch$.__enclos_env__)
    expect_true(pump_until(function() length(wp$clip$steps) == 2L, 10))
    pump_until(function() FALSE, 0.5)
    clipboard("paste")
    expect_true(pump_until(function() identical(ch$detached()$id,
        c("umap", "nn_network", "umap_2", "nn_network_2")), 10))
    expect_true(browser_wait(br, sprintf("document.querySelectorAll('%s .wf-loose').length === 2", sp), 30))
    expect_true(browser_wait(br, sprintf("JSON.stringify([...document.querySelectorAll('%s .wf-step.wf-selected')].map(e => e.dataset.step)) === '[\"umap_2\",\"nn_network_2\"]'", sp)))
    # A step of a group dropped in a gap is attached there
    expect_true(drag("umap", "(() => { const g = gaps[1].getBoundingClientRect(); return [g.left + g.width / 2, g.top + g.height / 2]; })()"))
    expect_true(pump_until(function() identical(ch$steps()$id, c("pca", "umap")), 10))
    # Delete removes the selection
    key("Delete")
    expect_true(pump_until(function() identical(ch$detached()$id, "nn_network"), 10))
    expect_length(br$errors(), 0L)
})

# Saved selections for a workflow, as a workflow project gives them: `get()`
# the viewer's (cell IDs by name), taken when a step's parameter picks one
lens_selections <- function(get) {
    kept <- list()
    list(names = function() names(get()),
        freeze = function(name) {
            ids <- get()[[name]]
            key <- paste0("sel:", .strings_md5(c(name, ids)))
            kept[[key]] <<- list(name = name, n = length(ids), at = as.numeric(Sys.time()), ids = ids)
            key
        },
        frozen = function(key) if (!is.null(kept[[key]])) kept[[key]][c("name", "n", "at")],
        ids = function(key) kept[[key]]$ids)
}

test_that("steps read saved selections as the cells taken when picked: subset, compare", {
    fx <- lens_analysis_fixture()
    ids <- as.character(GiottoClass::spatIDs(fx$mem))
    sels <- list(left = ids[seq_len(length(ids) %/% 2)], right = ids[-seq_len(length(ids) %/% 2)])
    r <- lens_workflow_local(selections = lens_selections(function() sels))
    ch <- lens_workflow_preprocess(r$ch)
    # A selection is picked from the saved ones; none picked, the step waits
    id <- ch$add("markers", params = list(compare = "selections"))
    expect_match(ch$steps()$message[ch$steps()$id == id], "pick a saved selection")
    sp <- Filter(function(q) q$id == "a", ch$state()$steps[[length(ch$steps()$id)]]$params)[[1L]]
    expect_identical(vapply(sp$choices, `[[`, "", "value"), c("", "left", "right"))
    ch$set(id, a = "left", b = "right")
    # Picked, its cells are taken: the value is their key, the menu says so
    sp <- Filter(function(q) q$id == "a", ch$state()$steps[[length(ch$steps()$id)]]$params)[[1L]]
    expect_match(sp$value, "^sel:[0-9a-f]{32}$")
    expect_match(sp$choices[[2L]]$label, "^left: 300 cells, taken ")
    # The code shown names the cells taken; the code run gets them as a variable
    code <- gsub("\\s+", " ", ch$code())
    expect_match(code, "# sel_left: the 300 cells of saved selection 'left', taken", fixed = TRUE)
    expect_match(code, 'group_1 = "left", group_2 = "right"', fixed = TRUE)
    expect_false(grepl(".sel_", code, fixed = TRUE))
    expect_true(all(c("left", "right") %in% ch$inputs()$name[ch$inputs()$kind == "selection"]))
    suppressMessages(ch$run())
    expect_identical(ch$steps()$status[ch$steps()$id == id], "done")
    expect_match(ch$steps()$message[ch$steps()$id == id], "left vs right")
    # One against the rest
    ch$set(id, b = NULL)
    expect_match(gsub("\\s+", " ", ch$code()), 'group_2 = "rest"', fixed = TRUE)
    ch$set(id, compare = "each")
    expect_false("left" %in% ch$inputs()$name)
    ch$remove(id)
    # A subset to a selection drops the other cells for the steps below
    ch$add("subset", at = 1L, params = list(selection = "left"))
    expect_match(gsub("\\s+", " ", ch$code()), "cell_ids = intersect(sel_left,", fixed = TRUE)
    r$clear()
    suppressMessages(ch$run(through = "subset"))
    expect_match(ch$steps()$message[[1L]], sprintf("^%d of %d cells", length(ids) %/% 2, length(ids)))
    # The viewer's selection changing, or going, changes nothing taken
    k <- ch$keys()[["subset"]]
    sels$left <- ids[1:10]
    expect_identical(ch$keys()[["subset"]], k)
    expect_identical(ch$steps()$status[[1L]], "done")
    # Picked again, its cells are taken anew: the step and those below run again
    ch$set("subset", selection = "left")
    expect_false(identical(ch$keys()[["subset"]], k))
    sels$left <- NULL
    expect_identical(ch$steps()$status[[1L]], "stale")
    expect_error(ch$set("subset", selection = "left"), "no saved selection 'left'")
})

test_that("markers between two groups of a column, or one and the rest", {
    r <- lens_workflow_local()
    ch <- lens_workflow_preprocess(r$ch)
    id <- ch$add("markers", params = list(compare = "groups", cluster_column = "leiden_clus"))
    msg <- function() ch$steps()$message[ch$steps()$id == id]
    expect_match(msg(), "name the groups of group 1")
    ch$set(id, group_1 = "1")
    expect_match(gsub("\\s+", " ", ch$code()), 'group_2 = setdiff(unique(stats::na.omit(GiottoClass::pDataDT(g)[["leiden_clus"]])), "1")', fixed = TRUE)
    suppressMessages(ch$run())
    expect_identical(ch$steps()$status[ch$steps()$id == id], "done")
    expect_match(msg(), "1 vs rest")
    ch$set(id, group_2 = "1")
    expect_match(msg(), "in group 1 and group 2: 1")
})

test_that("steps declare their results: the columns playing roles and the view they are drawn in", {
    expect_error(.preset("pie", x = "a"), "no view 'pie'")
    expect_error(.preset("bar", x = "a"), "missing: y")
    expect_error(.preset("bar", x = "a", y = "b", colour = "c"), "takes x, y")
    r <- lens_workflow_local()
    ch <- lens_workflow_preprocess(r$ch)
    id <- ch$add("markers", params = list(compare = "groups", cluster_column = "leiden_clus",
        group_1 = "1"))
    o <- ch$outputs()
    expect_identical(o$view[o$step == "pca"], "bar")
    expect_identical(unlist(o[o$step == "markers", c("feat", "group", "view")]),
        c(feat = "feat", group = "group", view = "table"))
    # scran's fold change for a pair: a volcano
    expect_identical(o$view[o$step == id], "scatter")
    suppressMessages(ch$run())
    m <- ch$result(id)$markers
    expect_true(all(c("logFC", "neg_log10_FDR", "direction") %in% names(m)))
    expect_true(all(m$direction %in% c("higher in 1", "higher in rest", "not significant")))
    expect_equal(utils::tail(ch$result("pca")$elbow$cumulative, 1L), 1)
    st <- Filter(function(x) x$id == id, ch$state()$steps)[[1L]]
    expect_identical(st$outputs[[1L]]$view, "scatter")
    expect_identical(st$outputs[[1L]]$columns$y, "neg_log10_FDR")
    expect_identical(st$tables[[1L]]$roles$feat, list("feat"))
    # Gini gives no fold change: a table
    ch$set(id, method = "gini")
    expect_identical(ch$outputs()$view[ch$outputs()$step == id], "table")
})

test_that("view nodes draw a step's results; a gene of one is read as the step read it", {
    r <- lens_workflow_local()
    ch <- lens_workflow_preprocess(r$ch)
    # A step with results comes with a view of each: its preset's, else a table
    v <- ch$views()
    expect_identical(v$step, c("pca", "markers"))
    expect_identical(v$result, c("elbow", "markers"))
    expect_identical(v$view, c("bar", "table"))
    expect_identical(v$columns, c("x = PC, y = variance", ""))
    expect_error(ch$add_view("umap"), "gives no results")
    expect_error(ch$add_view("markers", "nope"), "no result 'nope'; results: markers")
    expect_error(ch$add_view("markers", view = "pie"), "no view 'pie'")
    expect_error(ch$add_view("markers", view = "bar", columns = list(colour = "group")),
        "a bar view has no colour")
    # Drawn as another kind its columns start again; columns set over those it has
    pv <- v$id[[1L]]
    ch$set_view(pv, columns = list(y = "cumulative"))
    expect_identical(ch$views()$columns[[1L]], "x = PC, y = cumulative")
    ch$set_view(pv, kind = "scatter")
    expect_identical(ch$views()[1L, c("view", "columns")],
        data.frame(view = "scatter", columns = ""))
    ch$set_view(pv, kind = "bar", columns = list(x = "PC", y = "variance"))
    ch$set_view(pv, columns = list(y = ""))
    expect_identical(ch$views()$columns[[1L]], "x = PC")
    expect_error(ch$set_view(pv, kind = "heatmap", columns = list(x = "PC")), "a heatmap view has no x")
    expect_error(ch$set_view("nope"), "no view 'nope'")
    expect_identical(ch$state()$views[[1L]]$columns, list(x = "PC"))
    expect_identical(ch$state()$views[[2L]]$columns, stats::setNames(list(), character()))
    # A view added: the result's preset unless a kind is given
    pb <- ch$add_view("pca")
    pt <- ch$add_view("pca", view = "table")
    expect_identical(ch$views()[ch$views()$id %in% c(pb, pt), c("view", "columns")],
        data.frame(view = c("bar", "table"), columns = c("x = PC, y = variance", "")),
        ignore_attr = TRUE)
    ch$remove_view(pb)
    ch$remove_view(pt)
    # A view wired to nothing yet: wired, it keeps its kind; unwired, it stays
    uv <- ch$add_view(view = "bar")
    row <- function() unlist(ch$views()[ch$views()$id == uv, c("step", "result", "view")], use.names = FALSE)
    expect_identical(row(), c("", "", "bar"))
    expect_null(Find(function(x) x$id == uv, ch$state()$views)$step)
    ch$connect_view(uv, "pca")
    expect_identical(row(), c("pca", "elbow", "bar"))
    expect_error(ch$connect_view(uv, "umap"), "gives no results")
    expect_error(ch$connect_view("nope", "pca"), "no view 'nope'")
    ch$copy("pca")
    ch$disconnect_view(uv)
    expect_identical(row(), c("", "", "bar"))
    ch$remove_view(uv)
    id <- ch$add_view("markers")
    expect_identical(nrow(ch$views()), 3L)
    ch$remove_view(id)
    expect_error(ch$remove_view(id), "no view")
    expect_identical(ch$state()$views[[2L]][c("step", "result", "view")],
        list(step = "markers", result = "markers", view = "table"))
    # Copied with their steps; gone with them
    ch$copy("markers")
    g <- ch$paste()
    pasted <- ch$detached()$id[ch$detached()$group == g]
    expect_identical(ch$views()$step[[3L]], pasted)
    ch$remove(pasted)
    expect_false(pasted %in% ch$views()$step)
    expect_identical(nrow(ch$add("hvf", views = FALSE) |> (\(x) ch$views())()), 2L)
    ch$remove("hvf")
    # The table's gene column is what a click colours by
    suppressMessages(ch$run())
    st <- Filter(function(x) x$id == "markers", ch$state()$steps)[[1L]]
    expect_identical(st$tables[[1L]]$feat, "feat")
    gene <- ch$result("markers")$markers$feat[[1L]]
    key <- ch$feature_item("markers", gene)
    ref <- .parse_item_key(key, "test")
    expect_identical(ref$name, "normalized")
    expect_match(ref$method, "^workflow:")
    job <- ch$item_job(key)
    vals <- r$priv$runner$call(job$fun, job$args)
    expect_identical(names(vals), c("cell_ID", "item"))
    expect_true(is.numeric(vals$item) && nrow(vals) > 0L)
    expect_null(ch$item_job("@nope"))
    expect_error(r$priv$runner$call(job$fun, utils::modifyList(job$args, list(feat = "nope"))),
        "'nope' is not a feature")
})

test_that("a report that does not give the tables its step declares is an error of the step", {
    undeclared <- .step("undeclared", "Undeclared", kind = "analyze", reads = function(p) list(),
        quote(n <- 1), report = function(g, vars, p, before) list(t = data.frame(a = 1)))
    short <- .step("short", "Short", kind = "analyze", reads = function(p) list(),
        quote(n <- 1), results = list(.result("t", feat = "gene")),
        report = function(g, vars, p, before) list(t = data.frame(a = 1)))
    missing <- .step("missing", "Missing", kind = "analyze", reads = function(p) list(),
        quote(n <- 1), results = list(.result("t")),
        report = function(g, vars, p, before) list())
    r <- lens_workflow_local(list(undeclared, short, missing))
    ch <- r$ch
    for (s in c("undeclared", "short", "missing")) ch$add(s)
    suppressMessages(ch$run())
    d <- ch$steps()
    expect_identical(d$status, rep("error", 3L))
    expect_match(d$message[[1L]], "reported table 't' it does not declare")
    expect_match(d$message[[2L]], "table 't' has no column 'gene'")
    expect_match(d$message[[3L]], "reported no table 't'")
    expect_null(ch$result("short"))
})

test_that("spatial genes by Moran's I, Geary's C or binSpect over a spatial network", {
    r <- lens_workflow_local()
    ch <- lens_workflow_preprocess(r$ch)
    ch$add("spatial_network")
    ch$add("spatial_genes")
    sg <- ch$state()$steps[[length(ch$steps()$id)]]
    menu <- Filter(function(q) q$id == "method", sg$params)[[1L]]
    expect_identical(vapply(menu$choices, `[[`, "", "value"), c("moran", "geary", "binspect"))
    expect_match(gsub("\\s+", " ", ch$code()),
        'g <- Giotto::spatialAutoCor(g, param = Giotto::spatAutoCorParam("moran"', fixed = TRUE)
    suppressMessages(ch$run())
    d <- ch$steps()
    expect_identical(d$status[d$id == "spatial_genes"], "done")
    expect_match(d$message[d$id == "spatial_genes"], "^\\d+ genes, \\d+ at adjusted p < 0.05 \\(moran\\)")
    tab <- ch$result("spatial_genes")$spatial_genes
    expect_identical(names(tab), c("feat", "z", "p_value", "padj"))
    ch$set("spatial_genes", method = "binspect", bin_method = "rank")
    expect_match(gsub("\\s+", " ", ch$code()), 'spatAutoCorParam("binspect", adjust_method = "fdr", bin_method = "rank"', fixed = TRUE)
    suppressMessages(ch$run())
    expect_identical(ch$steps()$status[ch$steps()$id == "spatial_genes"], "done")
    # Only the highly variable genes: it reads the hvf column
    ch$set("spatial_genes", feats = "hvf")
    expect_match(gsub("\\s+", " ", ch$code()), 'feats = GiottoClass::fDataDT(g)[hvf == "yes", feat_ID]', fixed = TRUE)
})

test_that("niches: neighborhood composition, then k-means niches over it", {
    r <- lens_workflow_local()
    ch <- lens_workflow_preprocess(r$ch)
    ch$add("spatial_network")
    ch$add("composition", params = list(groups = "leiden_clus"))
    ch$add("niches", params = list(k = 3, nstart = 5))
    code <- gsub("\\s+", " ", ch$code())
    expect_match(code, 'g <- GiottoClass::calculateLabelProportions(g, labels = "leiden_clus", group_method = "spatialnetwork", spatial_network_name = "kNN_network", name = "proportions", output = "gobject")', fixed = TRUE)
    expect_match(code, 'centers = 3L', fixed = TRUE)
    suppressMessages(ch$run())
    d <- ch$steps()
    expect_identical(d$status[d$id %in% c("composition", "niches")], c("done", "done"))
    expect_match(d$message[d$id == "niches"], "^3 niches: niche 1 \\d+")
    # The niche column is a cell group for the steps below, and the viewer's
    expect_true("niche" %in% ch$items()$name[ch$items()$kind == "cell_group"])
    expect_identical(sort(unique(as.character(ch$meta()$niche))), c("niche 1", "niche 2", "niche 3"))
})


test_that("co-expression modules of the spatial genes", {
    r <- lens_workflow_local()
    ch <- lens_workflow_preprocess(r$ch)
    ch$add("spatial_network")
    # Without spatial genes scored above it, the modules wait for them
    ch$add("coexpression", params = list(n_modules = 3, padj = 0.1))
    expect_match(ch$steps()$message[ch$steps()$id == "coexpression"],
        "needs feature metadata column 'binspect.padj' above it")
    ch$add("spatial_genes", at = which(ch$steps()$id == "coexpression"),
        params = list(method = "binspect"))
    expect_match(gsub("\\s+", " ", ch$code()),
        'feats = utils::head(GiottoClass::fDataDT(g)[order(binspect.padj, -binspect.z)][binspect.padj < 0.1, feat_ID], 80L)', fixed = TRUE)
    suppressMessages(ch$run())
    d <- ch$steps()
    expect_identical(d$status[d$id %in% c("spatial_genes", "coexpression")], rep("done", 2L))
    expect_match(d$message[d$id == "coexpression"], "^\\d+ genes in 3 modules")
    expect_true(all(paste0("spatial_module_", 1:3) %in% names(ch$meta())))
})

test_that("Spatial genes offers its methods on disk-backed expression", {
    skip_if_not_installed("Giotto")
    m <- .steplib_spatial_genes()$methods
    ok <- .cw_dispatch(.method_checks(m), "parquetExprStore", disk = TRUE)
    expect_identical(.methods_offered(m, ok), c("moran", "geary", "binspect"))
})

test_that("workflows continue from saves: a new save makes the ones following it stale and runs them; cycles are refused", {
    skip_on_cran()
    skip_if_not(methods::existsMethod(GiottoClass::processData, c("ANY", "list")),
        "needs Giotto with processData(ANY, list)")
    fx <- lens_analysis_fixture()
    td <- tempfile("lensproj_")
    on.exit(unlink(td, recursive = TRUE), add = TRUE)
    v <- suppressMessages(launch_lens(fx$mem, feat_type = NULL, open = FALSE, project = td))
    on.exit(suppressMessages(v$close(discard = TRUE)), add = TRUE)
    src <- GiottoDisk::gDirSource(td)
    ws <- v$workflows()
    shown <- ws$get()$input()$name
    a <- ws$active()
    wa <- ws$get(a)
    wa$add("filter")
    wa$set("filter", min_det_feats_per_cell = 10, feat_det_in_min_cells = 10)
    wa$add("process")
    wa$add_operation("process", "normalize")
    wa$add_operation("process", "normalize", params = list(method = "log"))
    # A Save step takes a name no snapshot has, from its workflow's label
    ws$rename(a, "Prep")
    wa$add("save")
    expect_identical(wa$save_names(), "prep")
    # A workflow continuing from a save not made yet waits for it
    b <- ws$add("Reduce", input = "prep")
    wb <- ws$get(b)
    wb$add("pca")
    wb$set("pca", feats_to_use = "all", ncp = 10)
    expect_match(wb$steps()$message, "its input 'prep' has no snapshot")
    # Running the first saves it, then runs the second over it
    suppressMessages(ws$run(a))
    info <- GiottoDisk::snapshotInfo(src)
    tag <- info$tag[info$name == "prep"]
    expect_length(tag, 1L)
    expect_true(info$keep[info$name == "prep"])
    expect_identical(info$parents[info$name == "prep"][[1L]], info$tag[info$name == shown])
    expect_identical(wa$result("save")$tag, tag)
    expect_identical(wb$input()$live, tag)
    expect_identical(wb$steps()$status, "done")
    expect_match(wb$code(), sprintf("# g: snapshot 'prep' of the project (%s)", tag), fixed = TRUE)
    # A change above the save: the save and the workflow after it are stale
    k <- wb$keys()
    wa$set("filter", min_det_feats_per_cell = 12)
    expect_identical(wa$steps()$status, rep("stale", 3L))
    expect_identical(wb$steps()$status, "done")
    # Run as jobs: the new save starts the workflow continuing from it
    ws$start(a)
    expect_true(pump_until(function() !ws$busy() && identical(wb$steps()$status, "done") &&
        !identical(wb$keys(), k), 60))
    tag2 <- GiottoDisk::snapshotInfo(src)$tag[GiottoDisk::snapshotInfo(src)$name == "prep"]
    expect_false(identical(tag2, tag))
    expect_identical(wb$input()$live, tag2)
    # Cycles through saves are refused; so is a save of the workflow's own input
    expect_error(wb$add("save", params = list(name = shown)), "its own output")
    expect_identical(wb$steps()$id, "pca")
    expect_error(wa$set("save", name = shown), "the snapshot its workflow continues from")
    wb$add("save", params = list(name = "reduced"))
    expect_error(ws$set_input(a, "reduced"), "its own output")
    expect_error(wb$set("save", name = "prep"), "the snapshot its workflow continues from")
    wc <- ws$get(ws$add("Other"))
    expect_error(wc$add("save", params = list(name = "prep")), "written by a Save step of Prep")
    expect_identical(wc$size(), 0L)
    ws$remove(ws$active())
    # Over a snapshot it did not write, a Save step waits unless it may replace any
    g0 <- suppressMessages(v$gobject())
    suppressMessages(GiottoDisk::snapshotSave(g0@source, g0, name = "elsewhere", verbose = FALSE))
    wb$set("save", name = "elsewhere")
    expect_match(wb$steps()$message[wb$steps()$id == "save"], "this step did not write")
    wb$set("save", replace = "any")
    suppressMessages(ws$run(b))
    expect_identical(wb$steps()$status, c("done", "done"))
    # Saved again from elsewhere: the step stays done and says so
    suppressMessages(GiottoDisk::snapshotSave(g0@source, g0, name = "elsewhere", overwrite = TRUE,
        verbose = FALSE))
    ws$refresh()
    expect_match(wb$steps()$message[wb$steps()$id == "save"], "saved again elsewhere")
})

test_that("only the owner changes a workflow project, from one session at a time; others read and copy it", {
    skip_on_cran()
    fx <- lens_analysis_fixture()
    td <- tempfile("lensproj_")
    on.exit(unlink(td, recursive = TRUE), add = TRUE)
    v <- suppressMessages(launch_lens(fx$mem, feat_type = NULL, open = FALSE, project = td))
    on.exit(suppressMessages(v$close(discard = TRUE)), add = TRUE)
    ws <- v$workflows()
    shown <- ws$get()$input()$name
    ws$get()$add("filter")
    expect_true(ws$write())
    id <- ws$info()$id
    # Another session of the same user opens it to read
    v2 <- suppressMessages(launch_lens(project = td, open = FALSE))
    on.exit(suppressMessages(v2$close(discard = TRUE)), add = TRUE, after = FALSE)
    suppressMessages(v2$checkout(shown))
    ws2 <- v2$workflows()
    expect_identical(ws2$info()$id, id)
    expect_match(ws2$readonly(), "open in another session")
    expect_error(ws2$get()$add("hvf"), "open in another session")
    expect_error(ws2$get()$run(), "open in another session")
    expect_identical(ws2$get()$steps()$id, "filter")
    expect_true(v2$workflow_projects()$live)
    # Closed there, it opens to change
    v$close()
    v2$workflows(open = id)
    expect_null(v2$workflows()$readonly())
    v2$workflow()$add("hvf")
    expect_true(v2$workflows()$write())
    v2$close()
    # Another's: read only, and the pane opens a new one of yours
    f <- file.path(.wp_root(td), id, "workflow.json")
    j <- jsonlite::fromJSON(f, simplifyVector = FALSE)
    j$owner <- "someone"
    .write_json_atomic(j, f)
    v3 <- suppressMessages(launch_lens(project = td, open = FALSE))
    on.exit(suppressMessages(v3$close(discard = TRUE)), add = TRUE, after = FALSE)
    suppressMessages(v3$checkout(shown))
    expect_false(identical(v3$workflows()$info()$id, id))
    expect_false(v3$workflow_projects()$mine[v3$workflow_projects()$id == id])
    ws3 <- v3$workflows(open = id)
    expect_match(ws3$readonly(), "someone's")
    expect_error(ws3$rename_project("x"), "someone's")
    # A copy is yours, with its workflows
    ws4 <- v3$workflows(copy = TRUE)
    expect_null(ws4$readonly())
    expect_false(identical(ws4$info()$id, id))
    expect_identical(ws4$get()$steps()$id, c("filter", "hvf"))
    expect_match(ws4$info()$label, "(copy)", fixed = TRUE)
    expect_true(dir.exists(file.path(.wp_root(td), ws4$info()$id)))
    expect_error(v3$delete_workflow_project(id), "someone's")
    v3$delete_workflow_project(ws4$info()$id)
    expect_false(ws4$info()$id %in% v3$workflow_projects()$id)
})

test_that("a workflow a Lens save holds moves into a workflow project when the save is opened", {
    skip_on_cran()
    fx <- lens_analysis_fixture()
    td <- tempfile("lensproj_")
    on.exit(unlink(td, recursive = TRUE), add = TRUE)
    v <- suppressMessages(launch_lens(fx$mem, feat_type = NULL, open = FALSE, project = td))
    on.exit(suppressMessages(v$close(discard = TRUE)), add = TRUE)
    tag <- suppressMessages(v$save("old"))
    # As a save made before workflow projects held it
    r <- lens_workflow_local()
    r$ch$add("filter")
    r$ch$set("filter", min_det_feats_per_cell = 10)
    f <- file.path(td, "lens", tag, "state.json")
    st <- jsonlite::fromJSON(f, simplifyVector = FALSE)
    st$workflow <- r$ch$snapshot()
    st$workflow$version <- 1L   # what saves held, before workflow projects
    st$workflow$input <- st$workflow$checkpoints <- NULL
    .write_json_atomic(st, f)
    v$close()
    v2 <- suppressMessages(launch_lens(project = td, open = FALSE))
    on.exit(suppressMessages(v2$close(discard = TRUE)), add = TRUE, after = FALSE)
    suppressMessages(v2$open_save("old"))
    wp <- v2$workflow_projects()
    expect_identical(wp$id, paste0("wp-from-", tag))
    ch <- v2$workflow()
    expect_identical(ch$steps()$id, "filter")
    expect_identical(ch$snapshot()$spine[[1L]]$values$min_det_feats_per_cell, "10")
    # Once: opening it again does not make another
    suppressMessages(v2$open_save("old", discard = TRUE))
    expect_identical(nrow(v2$workflow_projects()), 1L)
})

test_that("a step's note is kept with it, its code, copies and saves, never in its key", {
    r <- lens_workflow_local()
    ch <- r$ch
    ch$add("filter", note = "  QC as in the paper\r\n")
    ch$add("pca")
    expect_identical(ch$steps()$note, c("QC as in the paper", ""))
    key <- r$priv$plan()$pca$key
    ch$note("pca", "10 PCs: the elbow\nis at 8")
    expect_identical(r$priv$plan()$pca$key, key)
    expect_match(ch$code(), "\n#   10 PCs: the elbow\n#   is at 8\n", fixed = TRUE)
    expect_identical(ch$state()$steps[[2L]]$note, "10 PCs: the elbow\nis at 8")
    expect_true(is.numeric(ch$state()$steps[[2L]]$note_at))
    expect_error(ch$note("pca", strrep("x", 2001L)), "at most 2,000 characters")
    expect_error(ch$note("pca", c("a", "b")), "one string")
    expect_error(ch$note("nope", "x"), "no step 'nope'")
    expect_error(ch$add("umap", note = 1), "one string")
    # Copies keep it
    ch$copy("pca")
    grp <- ch$paste()
    copy <- Filter(function(i) identical(i$group, grp), r$priv$loose)[[1L]]
    expect_identical(copy$note, "10 PCs: the elbow\nis at 8")
    ch$note("filter", "")
    expect_identical(ch$steps()$note[[1L]], "")

    # Saved and read back
    ch$note("filter", "QC")
    snap <- jsonlite::fromJSON(.bundle_json(ch$snapshot()), simplifyVector = FALSE)
    expect_identical(snap$version, 2L)
    r2 <- lens_workflow_local()
    r2$ch$restore(snap, function(f) NULL)
    expect_identical(r2$ch$steps()$note, ch$steps()$note)
    expect_equal(r2$priv$spine$pca$note_at, r$priv$spine$pca$note_at)
    # A note that is not text is left out; one too long is cut
    bad <- snap
    bad$spine[[2L]]$note <- list(1, 2)
    bad$spine[[1L]]$note <- strrep("y", 3000L)
    r3 <- lens_workflow_local()
    expect_true("pca's note" %in% r3$ch$restore(bad, function(f) NULL))
    expect_identical(r3$ch$steps()$note, c(strrep("y", 2000L), ""))
    # Version 1 (no notes) still reads; a later version does not
    old <- snap
    old$version <- 1L
    for (i in seq_along(old$spine)) old$spine[[i]]$note <- old$spine[[i]]$note_at <- NULL
    r4 <- lens_workflow_local()
    expect_false("the workflow (saved by another version)" %in% r4$ch$restore(old, function(f) NULL))
    expect_identical(r4$ch$steps()$note, c("", ""))
    old$version <- 3L
    expect_identical(lens_workflow_local()$ch$restore(old, function(f) NULL),
        "the workflow (saved by another version)")
})

test_that("a code step runs code set from R, says what it changed and offers what it made below", {
    accepted <- tempfile(fileext = ".json")
    old <- options(GiottoLens.accepted_code = accepted)
    on.exit(options(old), add = TRUE)
    r <- lens_workflow_local()
    ch <- r$ch
    expect_false("code" %in% ch$library()$id)
    expect_error(ch$add("code"), "add code with add_code()")
    expect_error(ch$add_code("g <- f("), "does not parse")
    expect_error(ch$add_code("library(Giotto)"), "calls library\\(\\)")
    expect_error(ch$add_code("g", label = ""), "`label` must be one string")
    expect_error(ch$add_code("g", results = list(1)), "`results` must name")
    expect_error(ch$add_code("g", writes = list("x")), "list\\(kind, name\\)")
    ch$add("filter")
    code <- '
# every other cell
m <- GiottoClass::pDataDT(g)
g <- GiottoClass::addCellMetadata(g, new_metadata = data.frame(cell_ID = m$cell_ID,
    half = ifelse(seq_len(nrow(m)) %% 2L == 0L, "a", "b")),
    by_column = TRUE, column_cell_ID = "cell_ID")
counts <- as.data.frame(table(half = GiottoClass::pDataDT(g)$half))
'
    id <- ch$add_code(code, label = "Halves", results = list(counts = list(group = "half")),
        note = "a split to compare")
    expect_identical(id, "code")
    expect_true(file.exists(accepted))
    expect_error(ch$set(id, code = "g"), "has no parameter 'code'")
    expect_error(ch$set_code("filter", code = "g"), "not a code step")
    suppressMessages(ch$run())
    st <- ch$steps()
    expect_identical(st$label[st$id == id], "Halves")
    expect_identical(st$status[st$id == id], "done")
    expect_identical(st$message[st$id == id], "cell columns: half")
    expect_identical(as.character(ch$result(id)$counts$half), c("a", "b"))
    expect_identical(names(ch$result(id)$meta), c("cell_ID", "half"))
    it <- ch$items()
    expect_identical(it$by[it$kind == "cell_group" & it$name == "half"], id)
    # Exported as written, under its label and note
    expect_match(ch$code(), "# Halves\n#   a split to compare\n# every other cell\nm <- GiottoClass::pDataDT(g)",
        fixed = TRUE)
    # Comments and spacing do not change its key; code does
    key <- r$priv$plan()[[id]]$key
    ch$set_code(id, code = sub("# every other cell", "# alternate cells", code))
    expect_identical(r$priv$plan()[[id]]$key, key)
    ch$set_code(id, code = sub("2L == 0L", "2L == 1L", code))
    expect_false(identical(r$priv$plan()[[id]]$key, key))
    # Copies carry the code
    ch$copy(id)
    grp <- ch$paste()
    expect_identical(Filter(function(i) identical(i$group, grp), r$priv$loose)[[1L]]$code,
        r$priv$spine[[id]]$code)
})

test_that("code read back from a project runs only once accepted in R", {
    mine <- tempfile(fileext = ".json")
    old <- options(GiottoLens.accepted_code = mine)
    on.exit(options(old), add = TRUE)
    r <- lens_workflow_local()
    r$ch$add_code("g <- g", label = "Nothing")
    snap <- jsonlite::fromJSON(.bundle_json(r$ch$snapshot()), simplifyVector = FALSE)
    expect_identical(snap$spine[[1L]]$code, "g <- g")
    # My own code reads back with no question
    r2 <- lens_workflow_local()
    r2$ch$restore(snap, function(f) NULL)
    expect_identical(r2$ch$steps()$status, "stale")

    # Another user's (or edited) code waits; nothing in the project accepts it
    other <- snap
    other$spine[[1L]]$code <- "g <- g  ;  x <- 1"
    other$spine[[1L]]$accepted <- TRUE
    r3 <- lens_workflow_local()
    r3$ch$restore(other, function(f) NULL)
    st <- r3$ch$steps()
    expect_identical(st$status, "blocked")
    expect_match(st$message, 'not accepted yet: wf$accept("code")', fixed = TRUE)
    expect_false(r3$ch$state()$steps[[1L]]$accepted)
    expect_output(expect_identical(r3$ch$accept(), "code"), "# Nothing (code)\ng <- g  ;  x <- 1",
        fixed = TRUE)
    expect_identical(r3$ch$steps()$status, "stale")
    expect_true(.code_hash("g <- g  ;  x <- 1") %in% unlist(jsonlite::read_json(mine)))
    expect_error(r3$ch$accept("nope"), "no code step 'nope'")

    # Code that would not be taken from R is left out
    bad <- snap
    bad$spine[[1L]]$code <- "library(evil)"
    expect_true("code step code" %in% lens_workflow_local()$ch$restore(bad, function(f) NULL))
})
