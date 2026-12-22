# Analysis runs: short workflows owned by the session (R/analyses.R)

test_that("an analysis run is a session's short workflow whose columns carry its name", {
    skip_on_cran()
    fx <- lens_analysis_fixture()
    td <- tempfile("lensproj_")
    on.exit(unlink(td, recursive = TRUE), add = TRUE)
    v <- suppressMessages(launch_lens(fx$mem, feat_type = NULL, open = FALSE, project = td))
    on.exit(suppressMessages(v$close(discard = TRUE)), add = TRUE)
    priv <- lens_priv(v)
    runs <- v$analyses()
    expect_identical(runs$catalog()$id, c("niches", "interactions", "spatial_genes", "coexpression"))
    expect_error(runs$add("nope"), "no analysis 'nope'")
    id <- runs$add("niches", params = list(composition = list(groups = "band"), niches = list(k = 3)))
    expect_identical(runs$list()$label, "Niches 1")
    expect_identical(runs$get(id)$steps()$id, c("spatial_network", "composition", "niches"))
    expect_error(runs$add("niches", label = "Niches 1"), "already named")
    suppressMessages(runs$run(id))
    expect_identical(runs$list()$status, "done")
    cols <- function() vapply(priv$cached_meta$columns, `[[`, "", "name")
    expect_identical(cols(), "niches_1_niche")
    expect_match(priv$lens_work(), "1 analysis run")

    # Another run reads the first's column, a session column the object lacks
    id2 <- runs$add("niches", label = "Niches of niches",
        params = list(composition = list(groups = "niches_1_niche"), niches = list(k = 2)))
    it <- runs$get(id2)$items()
    expect_true("niches_1_niche" %in% it$name[it$kind == "cell_group" & it$by == ""])
    suppressMessages(runs$run(id2))
    expect_match(runs$get(id2)$steps()$message[[2L]], "3 groups")
    expect_setequal(cols(), c("niches_1_niche", "niches_of_niches_niche"))
    # Its key follows the column's content: the first run changed, it is stale
    runs$get(id)$set("niches", k = 2)
    suppressMessages(runs$run(id))
    expect_identical(runs$list()$status[runs$list()$id == id2], "stale")

    # A stale run shows no columns; renamed, a run's columns follow; removed, they go
    expect_identical(cols(), "niches_1_niche")
    runs$rename(id, "First")
    expect_identical(cols(), "first_niche")
    runs$remove(id)
    expect_length(cols(), 0L)
})

test_that("analysis runs are kept with the session's work and come back with its snapshot", {
    skip_on_cran()
    fx <- lens_analysis_fixture()
    bx <- lens_bins_fixture()
    td <- tempfile("lensproj_")
    on.exit(unlink(td, recursive = TRUE), add = TRUE)
    v <- suppressMessages(launch_lens(fx$mem, feat_type = NULL, open = FALSE, project = td))
    on.exit(suppressMessages(v$close(discard = TRUE)), add = TRUE)
    priv <- lens_priv(v)
    runs <- v$analyses()
    id <- runs$add("niches", params = list(composition = list(groups = "band"), niches = list(k = 3)))
    suppressMessages(runs$run(id))
    home <- priv$snapshot
    name <- GiottoDisk::snapshotInfo(priv$project)$name[GiottoDisk::snapshotInfo(priv$project)$tag == home]
    # Away (another project's object), then back: the run, done, and its column
    left <- .lens_saves(bx$g@source, sessions = TRUE)
    unlink(left$dir[left$kind == "session"], recursive = TRUE)
    suppressMessages(v$set_object(bx$g, spat_unit = "bin", feat_type = NULL))
    expect_null(priv$lens_runs)
    suppressMessages(v$open_project(td, name))
    back <- v$analyses()
    expect_identical(back$list()$label, "Niches 1")
    expect_identical(back$list()$status, "done")
    expect_identical(vapply(priv$cached_meta$columns, `[[`, "", "name"), "niches_1_niche")
    expect_identical(as.vector(table(back$get(id)$result("niches")$meta$niche)), c(200L, 200L, 200L))
})

test_that("an analysis picked in its drawer shows the tissue and its results side by side", {
    skip_on_cran()
    fx <- lens_analysis_fixture()
    td <- tempfile("lensproj_")
    on.exit(unlink(td, recursive = TRUE), add = TRUE)
    v <- suppressMessages(launch_lens(fx$mem, feat_type = NULL, open = FALSE, project = td))
    on.exit(suppressMessages(v$close(discard = TRUE)), add = TRUE)
    br <- lens_browser(v$url, width = 1600, height = 900)
    on.exit(br$close(), add = TRUE)
    expect_true(pump_until(function() v$connected(), 30))
    # Groups dockview shows (a hidden one's view loses class `visible`)
    groups <- "Array.from(document.querySelectorAll('.dv-groupview')).filter(g => g.parentElement.classList.contains('visible')).length"
    shown <- br$js(groups)
    expect_gt(shown, 1L)

    # The drawer swaps with the workflow's; an analysis picked makes a run and
    # enters its module: the spatial view and the results, the rest hidden
    br$js("document.querySelector('.tool-btn[data-act=analyses]').click()")
    expect_true(browser_wait(br, "!!document.querySelector('.as-icon[data-analysis=niches]')", 30))
    br$js("document.querySelector('.as-icon[data-analysis=niches]').click()")
    runs <- v$analyses()
    expect_true(pump_until(function() nrow(runs$list()) == 1L, 30))
    expect_true(browser_wait(br, "window.__giottolens.store.getState().module === 'analyses'", 30))
    expect_true(browser_wait(br, "!!document.querySelector('.as-results')", 30))
    expect_identical(br$js(groups), 2L)
    expect_true(browser_wait(br, "!!document.querySelector('.as-step[data-step=composition]')", 30))

    # Run from R: its results drawn, the tissue coloured by its niches
    id <- runs$list()$id
    runs$get(id)$set("composition", groups = "band")
    runs$get(id)$set("niches", k = 3)
    suppressMessages(runs$run(id))
    expect_true(browser_wait(br, "!!document.querySelector('.as-result[data-result=composition] svg')", 60))
    expect_true(browser_wait(br, "window.__giottolens.store.getState().colorBy === 'niches_1_niche'", 30))
    expect_match(br$js("document.querySelector('.as-icon[data-analysis=niches] .as-count')?.textContent ?? ''"), "1")

    # Left: the panes it hid come back, its results go
    br$js("window.__giottolens.actions.setModule(null)")
    expect_true(browser_wait(br, paste(groups, "===", shown), 30))
    expect_false(br$js("!!document.querySelector('.as-results')"))
    expect_length(br$errors(), 0L)
})
