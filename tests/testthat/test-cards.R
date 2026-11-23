test_that("a card is an object card when its chunk assigns g", {
    obj <- .card("x", "X", quote(g <- f(g, a = .(a))), params = list(.text_param("a", "a")))
    res <- .card("y", "Y", quote(out <- f(g, a = .(a$name))),
        params = list(.item_param("a", "a", "pca")))
    expect_true(obj$object)
    expect_false(res$object)
    expect_error(.card("z", "Z", quote(g <- f(g, .(b))), params = list()), "uses b")
    expect_identical(.chunk_text(.fill_chunk(obj$chunk, list(a = "p c"))),
        "g <- f(g, a = \"p c\")")
})

test_that("items name what a card reads; an empty one takes a preferred or the last", {
    av <- list(.item("expression", "raw"), .item("expression", "normalized"),
        .item("expression", "scaled"), .item("pca", "pca"), .item("pca", "pca2"))
    par <- .item_param("v", "v", "expression", c("scaled", "normalized"))
    expect_identical(.pick_item(av, par, "")$name, "scaled")
    expect_identical(.pick_item(av, par, "raw")$name, "raw")
    expect_null(.pick_item(av, par, "nope"))
    expect_identical(.pick_item(av, .item_param("p", "p", "pca"), "")$name, "pca2")
    expect_null(.pick_item(av, .item_param("n", "n", "nn_network"), ""))
})

# A chain over the analysis fixture in this session, with cards `cards` besides
# the library's. `ran()` and `rebased()` list the cards the worker ran or put
# on a new object since `clear()`.
lens_chain_local <- function(cards = list()) {
    fx <- lens_analysis_fixture()
    run <- .local_runner(fx$mem)
    ch <- .LensChain$new(run, root = "snapshot:test", cards = cards)
    priv <- get("private", ch$.__enclos_env__)
    from <- 0L
    how <- function(h) {
        runs <- priv$runs[seq_along(priv$runs) > from]
        vapply(Filter(function(r) r$how == h, runs), `[[`, "", "id")
    }
    list(ch = ch, priv = priv, state = environment(run)$state,
        ran = function() how("ran"), rebased = function() how("rebased"),
        clear = function() from <<- length(priv$runs))
}

lens_chain_preprocess <- function(ch) {
    ch$add_preset("preprocess")
    ch$set("filter", min_det_feats_per_cell = 10, feat_det_in_min_cells = 10)
    ch$set("pca", feats_to_use = "all", ncp = 10)
    ch
}

test_that("a chain runs its cards in order and shows the code it ran", {
    r <- lens_chain_local()
    ch <- lens_chain_preprocess(r$ch)
    it <- ch$items()
    expect_true(all(c("normalized", "scaled", "pca", "umap", "sNN.pca", "leiden_clus") %in%
        it$name))
    expect_identical(it$by[it$name == "sNN.pca"], "nn_network")
    expect_true(all(ch$cards()$status == "stale"))
    suppressMessages(ch$run())
    d <- ch$cards()
    expect_identical(d$status, rep("done", 8L))
    expect_identical(d$object, c(rep(TRUE, 6L), FALSE, TRUE))
    expect_true(all(d$declared))
    expect_match(d$message[d$id == "leiden"], "3 clusters")
    expect_setequal(unique(ch$result("markers")$markers$cluster), c("1", "2", "3"))
    code <- ch$code()
    expect_match(code, "min_det_feats_per_cell = 10L", fixed = TRUE)
    expect_match(code, "runUMAP(g, dim_reduction_to_use = \"pca\", dim_reduction_name = \"pca\"",
        fixed = TRUE)
    expect_match(code, "markers <- Giotto::findMarkers_one_vs_all", fixed = TRUE)
    expect_match(code, "cluster_column = \"leiden_clus\"", fixed = TRUE)
})

test_that("a change reruns the cards that read what it changed", {
    r <- lens_chain_local()
    ch <- lens_chain_preprocess(r$ch)
    ch$move("umap", 5L)
    suppressMessages(ch$run())
    leiden <- ch$result("leiden")

    # Nothing below reads the UMAP: the network and clusters are put on the new object
    r$clear()
    ch$set("umap", min_dist = 0.2)
    expect_identical(ch$cards()$status, c(rep("done", 4L), "stale", rep("done", 3L)))
    suppressMessages(ch$run())
    expect_identical(r$ran(), "umap")
    expect_identical(r$rebased(), c("nn_network", "leiden"))
    expect_identical(ch$result("leiden"), leiden)
    g <- ch$gobject()
    u <- GiottoClass::getDimReduction(g, reduction_method = "umap", name = "umap",
        output = "matrix")
    expect_equal(unname(u[, 1L]), ch$result("umap")$meta$umap_1)
    expect_setequal(GiottoClass::list_nearest_networks(g)$name, c("sNN.pca", "kNN.pca"))
    cm <- GiottoClass::pDataDT(g)
    expect_identical(as.character(cm$leiden_clus), as.character(leiden$meta$leiden_clus))

    r$clear()
    ch$set("leiden", resolution = 0.5)
    suppressMessages(ch$run())
    expect_identical(r$ran(), c("leiden", "markers"))

    r$clear()
    ch$set("markers", top = 3)
    suppressMessages(ch$run())
    expect_identical(r$ran(), "markers")
    expect_length(r$rebased(), 0L)

    r$clear()
    ch$set("pca", ncp = 12)
    suppressMessages(ch$run())
    expect_identical(r$ran(), c("pca", "umap", "nn_network", "leiden", "markers"))

    # A filter changes the cells every card below works on
    r$clear()
    ch$set("filter", expression_threshold = 2)
    suppressMessages(ch$run())
    expect_identical(r$ran(), ch$cards()$id)
})

test_that("a card that does not declare its reads reruns on any change above", {
    tag <- .card("tag", "Tag", quote(g <- GiottoClass::addCellMetadata(g,
        new_metadata = data.frame(cell_ID = GiottoClass::spatIDs(g), tag = "x"),
        by_column = TRUE, column_cell_ID = "cell_ID")))
    r <- lens_chain_local(list(tag))
    ch <- lens_chain_preprocess(r$ch)
    ch$move("umap", 5L)
    ch$add("tag", at = 8L)
    expect_false(ch$cards()$declared[ch$cards()$id == "tag"])
    suppressMessages(ch$run())
    r$clear()
    ch$set("umap", min_dist = 0.2)
    suppressMessages(ch$run())
    # The markers below it read the cells it might have changed
    expect_identical(r$ran(), c("umap", "tag", "markers"))
    expect_identical(r$rebased(), c("nn_network", "leiden"))
})

test_that("a card that writes what it does not list is treated as undeclared", {
    extra <- .card("extra", "Extra PCA", reads = function(p) list(),
        quote(g <- Giotto::runPCA(g, expression_values = "normalized", feats_to_use = NULL,
            ncp = 5, name = "extra")))
    r <- lens_chain_local(list(extra))
    ch <- lens_chain_preprocess(r$ch)
    ch$move("umap", 5L)
    ch$add("extra", at = 6L)
    expect_true(ch$cards()$declared[ch$cards()$id == "extra"])
    suppressMessages(ch$run())
    d <- ch$cards()
    expect_false(d$declared[d$id == "extra"])
    expect_true(all(d$status == "done"))
    expect_identical(sum(r$ran() == "extra"), 1L)
    r$clear()
    ch$set("umap", min_dist = 0.2)
    suppressMessages(ch$run())
    expect_identical(r$ran(), c("umap", "extra"))
    expect_identical(r$rebased(), c("nn_network", "leiden"))
})

test_that("a card reading what nothing above makes is blocked until moved", {
    r <- lens_chain_local()
    ch <- r$ch
    ch$add("leiden")
    ch$add("pca")
    ch$add("nn_network")
    d <- ch$cards()
    expect_identical(d$status, rep("blocked", 3L))
    expect_match(d$message[[1L]], "needs a nearest network above it")
    # An object card that cannot run blocks the cards below
    expect_match(d$message[[2L]], "'leiden' above cannot run")
    expect_match(d$message[[3L]], "'leiden' above cannot run")
    expect_true(is.na(ch$keys()[["leiden"]]))
    ch$move("leiden", 3L)
    expect_identical(ch$cards()$id, c("pca", "nn_network", "leiden"))
    # PCA of the highly variable features needs them marked above it
    expect_match(ch$cards()$message[[1L]], "needs feature metadata column 'hvf' above it")
    ch$add("normalize", at = 1L)
    ch$add("hvf", at = 2L)
    expect_identical(ch$cards()$status, rep("stale", 5L))

    ch$set("leiden", network = "nope")
    expect_match(ch$cards()$message[[5L]], "no nearest network 'nope' above it")
    ch$set("leiden", network = NULL)
    expect_identical(ch$cards()$status[[5L]], "stale")
    expect_error(ch$set("leiden", resolution = -1), "leiden\\$resolution")
    expect_error(ch$add("nope"), "no card 'nope'")
})

test_that("the chain puts back what the worker no longer holds", {
    r <- lens_chain_local()
    ch <- lens_chain_preprocess(r$ch)
    suppressMessages(ch$run("pca"))
    r$state$cache[[r$priv$plan()$pca$okey]] <- NULL
    r$clear()
    suppressMessages(ch$run("nn_network"))
    expect_identical(r$rebased(), "pca")
    expect_identical(r$ran(), "nn_network")
    expect_identical(ch$cards()$status[ch$cards()$id == "nn_network"], "done")
})

test_that("cards run as jobs in the viewer's daemon", {
    skip_on_cran()
    fx <- lens_analysis_fixture()
    v <- suppressMessages(launch_lens(fx$g, feat_type = NULL, open = FALSE))
    on.exit(suppressMessages(v$close()), add = TRUE)
    priv <- get("private", v$.__enclos_env__)
    ch <- .LensChain$new(.job_runner(priv$analysis_host()),
        root = paste0("snapshot:", priv$snapshot))
    for (k in c("normalize", "pca", "umap", "nn_network", "leiden")) ch$add(k)
    ch$set("pca", feats_to_use = "all", ncp = 10)
    ch$add_preset("interactions")
    ch$set("proximity", number_of_simulations = 50, cell_types = "leiden_clus")
    ch$run()
    d <- ch$cards()
    expect_identical(d$status, rep("done", 7L))
    expect_match(d$message[d$id == "spatial_network"], "kNN_network")
    expect_setequal(unique(c(ch$result("proximity")$enrichment$type_a,
        ch$result("proximity")$enrichment$type_b)), c("1", "2", "3"))
    cch <- get("private", ch$.__enclos_env__)
    n <- length(cch$runs)
    ch$set("umap", min_dist = 0.2)
    ch$run()
    how <- vapply(cch$runs[-seq_len(n)], function(x) paste0(x$id, ":", x$how), "")
    expect_identical(how, c("umap:ran", "nn_network:rebased", "leiden:rebased",
        "spatial_network:rebased"))
})
