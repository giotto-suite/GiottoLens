# The workflow and the viewer: its panel opens from R, a template starts when
# an imported snapshot is shown (R/viewer.R)

# Whether tab `cl` was told to open the workflow panel
wf_opened <- function(cl) any(vapply(cl$state$msgs, function(m)
    identical(m$type, "workflow_state") && isTRUE(m$data$open), NA))

test_that("a template says what it does, reads and makes", {
    for (t in .step_templates()) {
        a <- .about_template(t)
        expect_true(nzchar(a$description), info = t$id)
        expect_true(length(a$inputs) > 0L && length(a$outputs) > 0L, info = t$id)
    }
})

test_that("a workflow asked for with no page connected opens on the next one", {
    skip_on_cran()
    skip_if_not_installed("websocket")
    fx <- lens_analysis_fixture()
    v <- suppressMessages(launch_lens(fx$g, feat_type = NULL, open = FALSE))
    on.exit(suppressMessages(v$close()), add = TRUE)
    priv <- lens_priv(v)
    expect_false(v$connected())
    suppressMessages(v$workflow())
    cl <- ws_client(ws_url(v), load = priv$load_seq)
    on.exit(try(cl$ws$close(), silent = TRUE), add = TRUE)
    expect_true(pump_until(function() wf_opened(cl), 10))
    # Once only
    cl2 <- ws_client(ws_url(v), load = priv$load_seq)
    on.exit(try(cl2$ws$close(), silent = TRUE), add = TRUE)
    expect_true(pump_until(function() any(vapply(cl2$state$msgs, function(m)
        identical(m$type, "workflow_state"), NA)), 10))
    expect_false(wf_opened(cl2))
})

test_that("a workflow asked for while the page reloads onto a new load opens after the reload", {
    skip_on_cran()
    skip_if_not_installed("websocket")
    fx <- lens_analysis_fixture()
    v <- suppressMessages(launch_lens(fx$g, feat_type = NULL, open = FALSE))
    on.exit(suppressMessages(v$close()), add = TRUE)
    priv <- lens_priv(v)
    old <- ws_client(ws_url(v), load = priv$load_seq)
    on.exit(try(old$ws$close(), silent = TRUE), add = TRUE)
    expect_true(pump_until(function() v$connected(), 10))
    later::run_now(0.5)
    # The page is told to reload, and is still connected when the workflow opens
    priv$reload_tabs()
    suppressMessages(v$workflow())
    later::run_now(0.5)
    expect_false(wf_opened(old))
    new <- ws_client(ws_url(v), load = priv$load_seq)
    on.exit(try(new$ws$close(), silent = TRUE), add = TRUE)
    expect_true(pump_until(function() wf_opened(new), 10))
})

test_that("an imported snapshot's Preprocessing starts when it is shown, and is cancelled", {
    skip_on_cran()
    fx <- lens_analysis_fixture()
    v <- suppressMessages(launch_lens(fx$g, feat_type = NULL, open = FALSE))
    on.exit(suppressMessages(v$close(discard = TRUE)), add = TRUE)
    priv <- lens_priv(v)
    path <- priv$project@path
    name <- GiottoDisk::snapshotInfo(priv$project)$name[[1L]]
    # As an import run with `analyze` leaves it
    priv$analyze_next <- list(path = path, name = name)
    suppressMessages(v$checkout(name))
    expect_null(priv$analyze_next)
    steps <- function() if (!is.null(priv$lens_workflow)) priv$lens_workflow$steps()
    expect_true(pump_until(function() "filter" %in% steps()$id, 60))
    ch <- priv$lens_workflow
    expect_identical(steps()$id, vapply(.step_templates()$preprocess$steps, `[[`, "", "step"))
    expect_true(pump_until(function() any(steps()$status %in% c("running", "done", "error")), 60))
    ch$cancel()
    expect_true(pump_until(function() !ch$busy(), 60))
    expect_false(all(steps()$status == "done"))
    # Shown again without an import, it starts none
    suppressMessages(v$checkout(name, discard = TRUE))
    pump_for(0.5)
    expect_null(priv$lens_workflow)
})
