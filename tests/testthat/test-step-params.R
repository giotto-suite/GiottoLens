# The parameters of the workflow's steps (R/analysis-steps.R): their values as
# keys, their defaults and their help

# Parameter `id` of `step` (anything with `params`)
.par <- function(step, id) Find(function(q) identical(q$id, id), step$params)

test_that("the library's parameters have defaults they take, sliders with a range and help", {
    skip_if_not_installed("Giotto")
    ctrls <- function(st, par) for (ctrl in names(par$show_if))
        expect_false(is.null(.par(st, ctrl)), info = paste(st$id, par$id, "show_if", ctrl))
    for (st in .step_library()) {
        for (p in st$params) {
            info <- paste(st$id, p$id)
            ctrls(st, p)
            if (identical(p$type, "choice")) {
                keys <- vapply(p$choices, `[[`, "", "value")
                expect_false(anyDuplicated(keys) > 0, info = info)
                expect_true(p$default %in% keys, info = info)
            } else if (p$type %in% c("number", "range")) {
                expect_identical(.param_key(p, p$default), p$default, info = info)
                expect_lt(p$slider$min, p$slider$max)
            } else if (identical(p$type, "text")) {
                expect_identical(.param_key(p, p$default), p$default, info = info)
            }
        }
    }
})

test_that("a parameter applies only with the option it is for", {
    k <- .num("k", "k", 20, c(2, 50))
    k$show_if <- list(method = "kNN")
    expect_true(.param_shown(k, list(method = "kNN")))
    expect_false(.param_shown(k, list(method = "Delaunay")))
    expect_true(.param_shown(.num("n", "n", 1, c(0, 2)), list()))
})

test_that("choices disk expression does not have are left out, and a default among them moves", {
    p <- .param("scale", "scale", list(.ch(TRUE, "yes", disk = FALSE), .ch(FALSE, "no")), "TRUE")
    steps <- list(s = list(params = list(p)))
    expect_identical(.default_values(steps, disk = FALSE)$s$scale, "TRUE")
    expect_identical(.default_values(steps, disk = TRUE)$s$scale, "FALSE")
    expect_length(.offered(p$choices, FALSE), 2L)
    expect_identical(.param_key(p, FALSE, disk = TRUE), "FALSE")
    expect_error(.param_key(p, TRUE, disk = TRUE), "must be one of")
})

test_that("R values map to menu keys", {
    expect_identical(.value_key(1:10), "1:10")
    expect_identical(.value_key(0.5), "0.5")
    expect_identical(.value_key(100), "100")
    expect_identical(.value_key(TRUE), "TRUE")
    expect_identical(.value_key(NULL), "auto")
    expect_identical(.value_key("sNN"), "sNN")
})

test_that("number parameters take any value in range", {
    res <- .num("resolution", "resolution", 1, c(0.01, 5), min = 0.001, log = TRUE)
    expect_identical(.param_key(res, 0.37), "0.37")
    expect_identical(.param_key(res, "0.37"), "0.37")
    expect_error(.param_key(res, 0), "at least")
    expect_error(.param_key(res, "abc"), "needs a number")
    pars <- .preprocess_params()
    pcs <- .par(list(params = pars$umap), "dimensions_to_use")
    expect_identical(.param_key(pcs, 1:17), "1:17")
    expect_identical(.param_key(pcs, 17), "1:17")
    expect_identical(.param_key(pcs, "2:15"), "2:15")
    expect_identical(.param_key(pcs, 2:15), "2:15")
    expect_identical(.param_r(pcs, "2:15"), 2:15)
    expect_error(.param_key(pcs, 12.5), "whole numbers")
    expect_error(.param_key(pcs, "5:3"), "at least 2 PCs")
    expect_error(.param_key(pcs, "0:3"), "PC 1 or later")
    expect_error(.param_key(pcs, "2:40", max_pcs = 38), "last PC")
    expect_error(.param_key(pcs, c(1, 3, 4)), "consecutive")
    nn <- .par(list(params = pars$umap), "n_neighbors")
    expect_identical(.param_key(nn, NULL), "auto")
    expect_identical(.param_key(nn, ""), "auto")
    expect_null(.param_r(nn, "auto"))
    expect_identical(.param_r(.par(list(params = pars$network), "k"), "12"), 12L)
    expect_error(.param_key(.par(list(params = pars$hvf), "method"), "nope"), "must be one of")
})

test_that("values parameters take names", {
    v <- .values_param(c("scaled", "normalized"))
    expect_identical(v$type, "values")
    expect_identical(.param_key(v, NULL), "")
    expect_identical(.param_key(v, " custom "), "custom")
    expect_error(.param_key(v, c("a", "b")), "one expression name")
    expect_identical(.param_r(v, "raw"), "raw")
})

test_that("help comes from the Giotto help files where a parameter passes an argument", {
    skip_if_not_installed("GiottoClass")
    st <- list(params = list(.num("k", "k", 20, c(2, 50), min = 1, integer = TRUE)),
        run = function(g, p) GiottoClass::createSpatialNetwork(g, k = p$k))
    k <- .par(.with_rd_help(st), "k")
    expect_identical(k$help_src, "createSpatialNetwork(k)")
    expect_true(nzchar(k$help))
    st$params[[1L]]$own_help <- TRUE
    expect_null(.par(.with_rd_help(st), "k")$help_src)
})
