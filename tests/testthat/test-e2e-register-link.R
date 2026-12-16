test_that("register_image() links the panes, the pane follows a camera set from R, partner points hide", {
    fx <- lens_image_fixture()
    v  <- launch_lens(fx$g, open = FALSE, images = "stain", image_files = c(hne = fx$rgb_file))
    on.exit(v$close(discard = TRUE), add = TRUE)
    br <- lens_browser(v$url, width = 900, height = 700)
    on.exit(br$close(), add = TRUE)
    expect_true(browser_wait(br, "window.__giottolens?.state.images?.size === 2"))
    expect_true(pump_until(function() v$connected()))

    expect_error(v$register_image("hne", reference = "stain", link = NA), "TRUE, FALSE or NULL")
    expect_error(v$register_image("hne", reference = "stain", preview = "yes"), "TRUE, FALSE or NULL")

    kp <- data.frame(alignmentX = c(0, 600, 0, 300), alignmentY = c(0, 0, 600, 300))
    kp$fixedX <- 2 * kp$alignmentX
    kp$fixedY <- 2 * kp$alignmentY
    v$register_image("hne", reference = "stain", keypoints = kp, link = TRUE, preview = TRUE)
    reg_js <- "window.__giottolens.store.getState().registration"
    expect_true(br$js(paste0(reg_js, ".link")))
    expect_true(br$js(paste0(reg_js, ".preview")))
    expect_true(browser_wait(br, "window.__giottolens.spatial.regDeck?.getViewports()[0]?.width > 0"))

    # hne pixels are 1/6 data unit: the linked pane is zoomed log2(1/6) below the main view
    pane_zoom <- "window.__giottolens.spatial.regDeck.props.viewState.zoom"
    for (z in c(2, 3)) {
        v$set_view(x = 50, y = -50, zoom = z)
        expect_true(browser_wait(br, sprintf("Math.abs(%s - (%g)) < 1e-6", pane_zoom, z + log2(1 / 6))))
    }

    # NULL keeps the settings; FALSE turns them off
    v$register_image(keypoints = kp)
    expect_true(br$js(paste0(reg_js, ".link")))
    v$register_image(link = FALSE, preview = FALSE)
    expect_false(br$js(paste0(reg_js, ".link")))
    expect_false(br$js(paste0(reg_js, ".preview")))

    # Partner points: each pane draws the other's points and the joining lines
    # until partners = FALSE; then only its own
    layer_n <- function(deck, id) br$js(sprintf(
        "window.__giottolens.spatial.%s.props.layers.flat(Infinity).find(l => l?.id === '%s')?.props.data.length ?? -1", deck, id))
    expect_true(br$js(paste0(reg_js, ".partners")))
    expect_equal(layer_n("regDeck", "lm-moving-other"), 4L)
    expect_equal(layer_n("regDeck", "lm-moving-links"), 4L)
    v$register_image(partners = FALSE)
    expect_false(br$js(paste0(reg_js, ".partners")))
    tray_show(br, "register")
    expect_true(browser_wait(br, "document.querySelector('[data-panel=register] .reg-partners')?.checked === false"))
    for (d in c("regDeck", "deck")) {
        side <- if (d == "regDeck") "moving" else "fixed"
        expect_true(pump_until(function() layer_n(d, paste0("lm-", side, "-other")) == 0L))
        expect_equal(layer_n(d, paste0("lm-", side, "-links")), 0L)
        expect_equal(layer_n(d, paste0("lm-", side, "-points")), 4L)
    }

    # Landmark colours: cyan on the image, magenta on the reference, until the
    # preferences change them
    point_rgb <- function(deck, side) unlist(br$js(sprintf(paste0(
        "(() => { const l = window.__giottolens.spatial.%s.props.layers.flat(Infinity)",
        ".find(l => l?.id === 'lm-%s-points'); return l.props.getLineColor(l.props.data[0]).slice(0, 3); })()"),
        deck, side)))
    expect_equal(point_rgb("regDeck", "moving"), c(0x50, 0xdc, 0xff))
    expect_equal(point_rgb("deck", "fixed"), c(0xff, 0x50, 0xc8))
    lens_preferences(landmark_image_color = "#00ff00", landmark_reference_color = "#ffff00")
    on.exit(lens_preferences(reset = c("landmark_image_color", "landmark_reference_color")), add = TRUE)
    expect_true(pump_until(function() isTRUE(all.equal(point_rgb("regDeck", "moving"), c(0, 255, 0)))))
    expect_true(pump_until(function() isTRUE(all.equal(point_rgb("deck", "fixed"), c(255, 255, 0)))))
    expect_length(br$errors(), 0L)
})
