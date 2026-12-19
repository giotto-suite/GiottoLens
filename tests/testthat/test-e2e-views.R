# Browser: several spatial views (adr/0046), each with its own camera and
# rule source; R names them with `view =`

test_that("R opens a second spatial view with its own camera, and closing it leaves the first", {
    fx <- lens_fixture()
    v  <- launch_lens(fx$gpoints, fx$gpolygons, open = FALSE)
    on.exit(v$close(), add = TRUE)
    br <- lens_browser(v$url, width = 1400, height = 800)
    on.exit(br$close(), add = TRUE)
    expect_true(browser_wait(br, tiles_loaded))
    expect_true(pump_until(function() v$connected()))

    id <- v$add_view()
    expect_identical(id, "spatial-2")
    expect_true(browser_wait(br, "window.__giottolens.views.length === 2 && window.__giottolens.views.every(w => w.viewState)"))
    views <- v$state()$views
    expect_identical(vapply(views, `[[`, "", "id"), c("spatial", "spatial-2"))
    expect_identical(vapply(views, `[[`, "", "source"), c("spatial", "spatial:spatial-2"))

    # A camera given to one view moves that view only
    z1 <- views[[1L]]$zoom
    v$set_view(zoom = z1 + 2, view = id)
    views <- v$state()$views
    expect_equal(views[[2L]]$zoom, z1 + 2, tolerance = 1e-6)
    expect_equal(views[[1L]]$zoom, z1, tolerance = 1e-6)
    b <- v$view_bounds(view = id)
    expect_lt(b[["xmax"]] - b[["xmin"]], diff(unlist(views[[1L]]$bounds)[1:2]))
    expect_true(file.exists(v$screenshot(view = id)))
    expect_error(v$set_view(zoom = 1, view = "nope"), "no spatial view 'nope'")
    # Each view's camera is saved by its id
    expect_true(pump_until(function() !is.null(v$state()$config$views[["spatial-2"]])))

    # Closed, the second view forgets its camera; the first is still shown
    v$remove_panel(id)
    expect_true(browser_wait(br, "window.__giottolens.views.length === 1"))
    expect_identical(vapply(v$state()$views, `[[`, "", "id"), "spatial")
    expect_true(pump_until(function() is.null(v$state()$config$views[["spatial-2"]])))
    expect_no_browser_errors(br)
})
