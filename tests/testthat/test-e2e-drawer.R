# Browser: the left tray (panels/drawer.ts) with the workflow panel in it

test_that("the workflow panel opens in the left tray, whose width drags and stays", {
    fx <- lens_analysis_fixture()
    v <- suppressMessages(launch_lens(fx$g, feat_type = NULL, open = FALSE))
    on.exit(suppressMessages(v$close()), add = TRUE)
    br <- lens_browser(v$url, width = 1600, height = 900)
    on.exit(br$close(), add = TRUE)
    expect_true(pump_until(function() v$connected(), 30))
    priv <- lens_priv(v)
    # Opened from the tools rail, not offered by the dock's "+"; opening it
    # makes the workflow, which runs nothing
    expect_true(browser_wait(br, "!!document.querySelector('.r-status.connected')"))
    br$js("[...document.querySelectorAll('.dock-add')].find(b => b.offsetParent).click()")
    expect_false(br$js("[...document.querySelectorAll('.dock-menu.open button')].some(b => /analysis|workflow/.test(b.textContent))"))
    br$js("document.body.click()")
    br$js("document.querySelector('[data-panel=tools] [data-act=analysis]').click()")
    expect_true(pump_until(function() !is.null(priv$lens_workflow), 30))
    expect_true(browser_wait(br, "!!document.querySelector('#drawer.open [data-panel=analysis] .wf-libbtn')", 60))
    expect_identical(br$js("document.querySelector('#drawer .tray-title').textContent"), "workflow")
    # The workflow is all it shows
    expect_false(br$js("!!document.querySelector('#drawer [data-mode], #drawer .an-tabs')"))
    p <- v$panels()
    expect_identical(p$group[p$id == "analysis"], "drawer")
    expect_identical(NROW(v$workflow(open = FALSE)$steps()), 0L)

    # Closed from R, the left tray goes; its width drags from its right edge
    # and stays after a reload, open again
    v$remove_panel("analysis")
    expect_true(browser_wait(br, "!document.querySelector('#drawer.open')"))
    expect_false("analysis" %in% v$panels()$id)
    # R opens it
    v$workflow()
    expect_true(browser_wait(br, "!!document.querySelector('#drawer.open')"))
    expect_equal(br$js("document.getElementById('drawer').getBoundingClientRect().width"), 360, tolerance = 2)
    e <- br$js("(() => { const r = document.querySelector('#drawer .drawer-sash').getBoundingClientRect(); return [r.left + r.width / 2, r.top + r.height / 2]; })()")
    send <- function(type, x) br$session$Input$dispatchMouseEvent(type = type, x = x, y = e[[2]], button = "left",
        buttons = if (type == "mouseReleased") 0L else 1L, clickCount = 1L)
    send("mousePressed", e[[1]]); send("mouseMoved", e[[1]] + 40); send("mouseMoved", e[[1]] + 100); send("mouseReleased", e[[1]] + 100)
    expect_true(pump_until(function() grepl('"drawerWidth":4', priv$config_json %||% "", fixed = TRUE), 10))
    br$js("location.reload()")
    Sys.sleep(0.3)
    expect_true(browser_wait(br, "!!document.querySelector('.r-status.connected') && !!document.querySelector('#drawer.open [data-panel=analysis]')", 30))
    expect_equal(br$js("document.getElementById('drawer').getBoundingClientRect().width"), 460, tolerance = 3)
    expect_length(br$errors(), 0L)
})
