test_that("the bottom bar shows the viewer's name at its left end", {
    v <- launch_lens(open = FALSE)
    on.exit(v$close(discard = TRUE), add = TRUE)
    br <- lens_browser(v$url, width = 900, height = 500)
    on.exit(br$close(), add = TRUE)
    expect_true(browser_wait(br, "!!document.querySelector('#selection-bar .selbar-brand')"))

    # "Giotto" bold, then "Lens" light
    expect_identical(br$js("document.querySelector('#selection-bar .selbar-brand').textContent"), "GiottoLens")
    weights <- unlist(br$js(paste0("['b', 'span'].map(t => getComputedStyle(",
        "document.querySelector('#selection-bar .selbar-brand > ' + t)).fontWeight)")))
    expect_identical(weights, c("700", "300"))

    # First in the bar, before R's connection, and not a control
    expect_true(br$js("document.getElementById('selection-bar').firstElementChild.classList.contains('selbar-brand')"))
    expect_identical(br$js("document.querySelector('#selection-bar .selbar-brand').nextElementSibling.id"), "r-status")
    expect_identical(br$js("document.querySelectorAll('#selection-bar .selbar-brand button, #selection-bar .selbar-brand a').length"), 0L)
    expect_length(br$errors(), 0L)
})
