test_that("the spatial view's overview shows the data and the part in view, and moves the view", {
    local_pref_file()
    fx <- lens_fixture()
    v <- launch_lens(fx$gpoints, fx$gpolygons, open = FALSE)
    on.exit(v$close(), add = TRUE)
    br <- lens_browser(v$url)
    on.exit(br$close(), add = TRUE, after = FALSE)
    expect_true(pump_until(function() v$connected(), 30))
    ov <- "document.querySelector('.spatial-pane .overview')"
    box <- "document.querySelector('.spatial-pane .overview-box')"
    shown <- function(q) sprintf("!!%s && getComputedStyle(%s).display !== 'none'", q, q)
    expect_true(browser_wait(br, shown(ov), 30))
    # The cells are drawn into it: some pixel is not transparent
    expect_true(browser_wait(br, sprintf("(() => { const c = %s.querySelector('canvas');
        const d = c.getContext('2d').getImageData(0, 0, c.width, c.height).data;
        for (let i = 3; i < d.length; i += 4) if (d[i]) return true; return false; })()", ov), 30))
    # Fitted, the whole extent is in view
    expect_true(browser_wait(br, shown(box), 10))
    size <- function(q) unlist(br$js(sprintf("(() => { const r = %s.getBoundingClientRect();
        return [r.width, r.height]; })()", q)))
    expect_equal(size(box), size(ov), tolerance = 0.05)

    # Zoomed in from R, the box shrinks and sits where the view is
    ext <- br$js("JSON.stringify(window.__giottolens.state.manifest.extent)")
    ext <- jsonlite::fromJSON(ext)
    x0 <- ext$xmin + (ext$xmax - ext$xmin) * 0.25
    y0 <- ext$ymin + (ext$ymax - ext$ymin) * 0.75
    zoom <- br$js("window.__giottolens.spatial.viewState.zoom") + 3
    v$set_view(x = x0, y = y0, zoom = zoom)
    expect_true(browser_wait(br, sprintf("%s.getBoundingClientRect().width < %s.getBoundingClientRect().width / 4",
        box, ov), 10))
    centre <- function() unlist(br$js(sprintf("(() => { const o = %s.getBoundingClientRect(),
        b = %s.getBoundingClientRect();
        return [(b.left + b.width / 2 - o.left - 1) / o.width, (b.top + b.height / 2 - o.top - 1) / o.height]; })()",
        ov, box)))
    expect_equal(centre(), c(0.25, 0.25), tolerance = 0.05)

    # A click on its bottom right moves the camera there at the same zoom
    br$js(sprintf("(() => { const o = %s, r = o.getBoundingClientRect();
        const at = { bubbles: true, button: 0, pointerId: 1, clientX: r.left + 1 + r.width * 0.75,
          clientY: r.top + 1 + r.height * 0.75 };
        o.dispatchEvent(new PointerEvent('pointerdown', at));
        o.dispatchEvent(new PointerEvent('pointerup', at)); })()", ov))
    expect_true(browser_wait(br, sprintf("(() => { const t = window.__giottolens.spatial.viewState.target;
        return Math.abs(t[0] - %f) < %f && Math.abs(t[1] - %f) < %f; })()",
        ext$xmin + (ext$xmax - ext$xmin) * 0.75, (ext$xmax - ext$xmin) * 0.03,
        ext$ymin + (ext$ymax - ext$ymin) * 0.25, (ext$ymax - ext$ymin) * 0.03), 10))
    expect_equal(br$js("window.__giottolens.spatial.viewState.zoom"), zoom, tolerance = 1e-6)
    # The camera is saved with the config, as for any move
    expect_true(pump_until(function() {
        t <- unlist(v$state()$config$views$spatial$target)
        length(t) == 2L && abs(t[1] - (ext$xmin + (ext$xmax - ext$xmin) * 0.75)) < (ext$xmax - ext$xmin) * 0.03
    }, 10))

    # Preference overview "off" hides it
    lens_preferences(overview = "off")
    expect_true(browser_wait(br, sprintf("getComputedStyle(%s).display === 'none'", ov), 10))
    lens_preferences(overview = NULL)
    expect_true(browser_wait(br, shown(ov), 10))
    expect_length(br$errors(), 0L)
})
