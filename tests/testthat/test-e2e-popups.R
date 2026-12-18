# Popups and how they close, as a user meets them: in a real browser.

# A viewer on the fixture, connected, with helpers on the page
popup_viewer <- function(env = parent.frame()) {
    fx <- lens_fixture()
    v <- launch_lens(fx$gpoints, fx$gpolygons, open = FALSE)
    withr::defer(v$close(), envir = env)
    br <- lens_browser(v$url)
    withr::defer(br$close(), envir = env, priority = "first")
    expect_true(browser_wait(br, "!!document.querySelector('.tools-bar [data-act=info]')", 30))
    expect_true(pump_until(function() v$connected(), 30))
    br$js("window.__pp = {
      click(sel) { const e = document.querySelector(sel); if (!e) return false; e.click(); return true; },
      shown(sel) { return [...document.querySelectorAll(sel)].filter(e => { const r = e.getBoundingClientRect();
        return r.width && r.height && getComputedStyle(e).visibility !== 'hidden'; }).length; }
    }; true")
    list(v = v, br = br)
}

test_that("one popup beside the tools rail at a time: opening one closes the one there", {
    p <- popup_viewer(); br <- p$br
    POPS <- c(save = ".save-panel.visible", info = ".info-popover",
        jobs = ".jobs-popover:not(.info-popover)", modules = ".modules-menu")
    open_ <- function() vapply(POPS, function(s) br$js(sprintf("__pp.shown('%s')", s)) > 0, logical(1))
    lit <- function() unlist(br$js("[...document.querySelectorAll('.tools-bar .tool-btn.active')].map(b => b.dataset.act)"))
    click <- function(act) { br$js(sprintf("__pp.click('.tools-bar [data-act=%s]')", act)); pump_for(0.4) }

    click("save")
    expect_true(browser_wait(br, "__pp.shown('.save-panel.visible') > 0", 10))
    click("info")
    expect_true(browser_wait(br, "__pp.shown('.info-popover') > 0", 10))
    expect_identical(names(which(open_())), "info")
    expect_identical(lit(), "info")
    click("jobs")
    expect_identical(names(which(open_())), "jobs")
    expect_identical(lit(), "jobs")
    click("modules")
    expect_identical(names(which(open_())), "modules")
    click("save")
    expect_identical(names(which(open_())), "save")
    expect_identical(lit(), "save")
    # Its own button still closes it, and the next opens alone
    click("save")
    expect_false(any(open_()))
    expect_length(lit(), 0L)
    click("jobs"); click("jobs")
    expect_false(any(open_()))
    click("info")
    expect_identical(names(which(open_())), "info")
    expect_length(br$errors(), 0L)
})

test_that("a dialog closes the rail's popup and sits above every popup and flyout", {
    p <- popup_viewer(); br <- p$br
    for (dlg in c("preferences", "project")) {
        br$js("__pp.click('.tools-bar [data-act=info]')")
        expect_true(browser_wait(br, "__pp.shown('.info-popover') > 0", 10))
        br$js(sprintf("__pp.click('.tools-bar [data-act=%s]')", dlg))
        expect_true(browser_wait(br, "!!document.querySelector('.start-overlay .start')", 10))
        # The popover went with it
        expect_true(browser_wait(br, "__pp.shown('.info-popover') === 0", 10))
        expect_false(isTRUE(br$js("document.querySelector('.tools-bar [data-act=info]').classList.contains('active')")))
        # Above the highest popup layer, below the window gate
        z <- as.numeric(br$js("getComputedStyle(document.querySelector('.start-overlay')).zIndex"))
        # The popups' layers, from a probe of each class, and the log drawer's own
        tops <- as.numeric(unlist(br$js("[...['jobs-popover', 'flyout', 'picker', 'lens-modal', 'an-help', 'dock-menu']
            .map(c => { const e = document.createElement('div'); e.className = c; document.body.append(e);
              const z = +getComputedStyle(e).zIndex; e.remove(); return z; }),
            +getComputedStyle(document.querySelector('#log-drawer')).zIndex]")))
        expect_false(anyNA(tops))
        expect_true(all(z > tops))
        expect_lt(z, as.numeric(br$js("(() => { const e = document.createElement('div'); e.className = 'claim-bar'; document.body.append(e);
            const z = +getComputedStyle(e).zIndex; e.remove(); return z; })()")))
        # Its centre is the dialog's, not something over it
        expect_true(br$js("(() => { const d = document.querySelector('.start-overlay .start'), r = d.getBoundingClientRect();
            return d.contains(document.elementFromPoint(r.left + r.width / 2, r.top + 40)); })()"))
        # Its rail button is lit while it is up
        expect_true(br$js(sprintf("document.querySelector('.tools-bar [data-act=%s]').classList.contains('active')", dlg)))
        # The keyboard stays in it: Tab never reaches the page behind, which is inert
        for (i in 1:60) {
            br$session$Input$dispatchKeyEvent(type = "keyDown", key = "Tab", code = "Tab", windowsVirtualKeyCode = 9)
            br$session$Input$dispatchKeyEvent(type = "keyUp", key = "Tab", code = "Tab", windowsVirtualKeyCode = 9)
        }
        expect_true(br$js("(() => { const a = document.activeElement;
            return a === document.body || document.querySelector('.start-overlay').contains(a); })()"))
        expect_true(br$js("document.querySelector('.tools-bar').closest('[inert]') !== null"))
        br$js("document.querySelector('.start-overlay .start-close').click()")
        expect_true(browser_wait(br, "!document.querySelector('.start-overlay')", 10))
        expect_true(browser_wait(br, sprintf("!document.querySelector('.tools-bar [data-act=%s]').classList.contains('active')", dlg), 10))
        expect_true(browser_wait(br, "!document.querySelector('[inert]')", 10))
    }
    expect_length(br$errors(), 0L)
})

test_that("Escape closes the top popup only, and the tool stays until nothing is open", {
    p <- popup_viewer(); br <- p$br
    esc <- function() {
        br$session$Input$dispatchKeyEvent(type = "keyDown", key = "Escape", code = "Escape", windowsVirtualKeyCode = 27)
        br$session$Input$dispatchKeyEvent(type = "keyUp", key = "Escape", code = "Escape", windowsVirtualKeyCode = 27)
        pump_for(0.3)
    }
    mode <- function() br$js("window.__giottolens.store.getState().mode")
    shown <- function(sel) br$js(sprintf("__pp.shown('%s')", sel)) > 0

    # Lassoing, the picker open: Escape closes the picker and the lasso stays
    br$js("window.__giottolens.actions.setMode('lasso')")
    expect_true(browser_wait(br, "window.__giottolens.store.getState().mode === 'lasso'", 10))
    expect_true(br$js("__pp.click('[data-panel=layers] .color-by-browse')"))
    expect_true(browser_wait(br, "!!document.querySelector('.picker')", 10))
    esc()
    expect_false(shown(".picker"))
    expect_identical(mode(), "lasso")
    # Escape in a colour input is its picker's: the input lets go, the lasso stays
    expect_true(br$js("(() => { const c = document.querySelector('[data-panel=layers] input[type=color]');
        c.focus(); return document.activeElement === c; })()"))
    esc()
    expect_identical(mode(), "lasso")
    expect_false(br$js("document.activeElement?.matches('input[type=color]') ?? false"))
    # Nothing open: Escape is the tool's again
    esc()
    expect_identical(mode(), "pan")

    # The transcript lasso's results: Escape closes them first, the tool stays
    br$js("window.__giottolens.actions.setMode('txlasso')")
    r <- jsonlite::fromJSON(br$js("JSON.stringify(document.querySelector('.spatial-pane canvas').getBoundingClientRect())"))
    cx <- r$left + r$width / 2; cy <- r$top + r$height / 2
    ring <- lapply(seq(0, 2 * pi, length.out = 12), function(a) c(cx + 80 * cos(a), cy + 80 * sin(a)))
    br$session$Input$dispatchMouseEvent(type = "mousePressed", x = ring[[1]][1], y = ring[[1]][2], button = "left", clickCount = 1)
    for (p_ in ring[-1]) br$session$Input$dispatchMouseEvent(type = "mouseMoved", x = p_[1], y = p_[2], button = "left", buttons = 1)
    br$session$Input$dispatchMouseEvent(type = "mouseReleased", x = ring[[12]][1], y = ring[[12]][2], button = "left", clickCount = 1)
    expect_true(browser_wait(br, "__pp.shown('.spatial-pane .tx-lasso-panel.visible') > 0", 10))
    esc()
    expect_false(shown(".spatial-pane .tx-lasso-panel.visible"))
    expect_identical(mode(), "txlasso")
    esc()
    expect_identical(mode(), "pan")

    # Two open: the log, then info over it. One press each, newest first
    br$js("__pp.click('#btn-log')")
    expect_true(browser_wait(br, "!!document.querySelector('#log-drawer.open')", 10))
    br$js("__pp.click('.tools-bar [data-act=info]')")
    expect_true(browser_wait(br, "__pp.shown('.info-popover') > 0", 10))
    esc()
    expect_false(shown(".info-popover"))
    expect_true(br$js("!!document.querySelector('#log-drawer.open')"))
    esc()
    expect_false(br$js("!!document.querySelector('#log-drawer.open')"))

    # The save form and the modules menu close on it too
    for (act in c("save", "modules")) {
        sel <- if (act == "save") ".save-panel.visible" else ".modules-menu"
        br$js(sprintf("__pp.click('.tools-bar [data-act=%s]')", act))
        expect_true(browser_wait(br, sprintf("__pp.shown('%s') > 0", sel), 10))
        esc()
        expect_false(shown(sel))
        expect_false(br$js(sprintf("document.querySelector('.tools-bar [data-act=%s]').classList.contains('active')", act)))
    }

    # Preferences, over a popup it closed: Escape closes the dialog
    br$js("__pp.click('.tools-bar [data-act=preferences]')")
    expect_true(browser_wait(br, "!!document.querySelector('.pref-dialog')", 10))
    esc()
    expect_false(br$js("!!document.querySelector('.start-overlay')"))
    expect_length(br$errors(), 0L)
})

test_that("the panels toggle hides the Analysis drawer with its button's light and its library", {
    skip_on_cran()
    fx <- lens_analysis_fixture()
    v <- suppressMessages(launch_lens(fx$g, feat_type = NULL, open = FALSE))
    on.exit(suppressMessages(v$close()), add = TRUE)
    br <- lens_browser(v$url, width = 1600, height = 900)
    on.exit(br$close(), add = TRUE, after = FALSE)
    expect_true(pump_until(function() v$connected(), 30))
    an <- "document.querySelector('.tools-bar [data-act=analysis]')"
    lit <- function() isTRUE(br$js(sprintf("%s.classList.contains('active')", an)))
    lib_shown <- function() isTRUE(br$js("(() => { const l = document.querySelector('.wf-lib');
        return !!l && getComputedStyle(l).display !== 'none' && l.getBoundingClientRect().width > 0; })()"))
    br$js(sprintf("%s.click()", an))
    expect_true(browser_wait(br, "!!document.querySelector('#drawer.open [data-panel=analysis] [data-mode=workflow]')", 30))
    br$js("document.querySelector('[data-panel=analysis] [data-mode=workflow]').click()")
    expect_true(browser_wait(br, "!!document.querySelector('[data-panel=analysis] .wf-libbtn')", 60))
    br$js("document.querySelector('[data-panel=analysis] .wf-libbtn').click()")
    expect_true(browser_wait(br, "!!document.querySelector('.wf-lib')", 10))
    expect_true(lit())
    expect_true(lib_shown())

    # Panels hidden: the button goes dark and the library hides with the drawer
    br$js("document.getElementById('btn-panels').click()")
    expect_true(browser_wait(br, sprintf("!%s.classList.contains('active')", an), 10))
    expect_false(lib_shown())
    expect_identical(br$js("window.__giottolens.store.getState().drawer"), "analysis")

    # Panels back: both come back as they were
    br$js("document.getElementById('btn-panels').click()")
    expect_true(browser_wait(br, sprintf("%s.classList.contains('active')", an), 10))
    expect_true(lib_shown())

    # Hidden again, the dark button brings the drawer back, lit
    br$js("document.getElementById('btn-panels').click()")
    expect_true(browser_wait(br, sprintf("!%s.classList.contains('active')", an), 10))
    br$js(sprintf("%s.click()", an))
    expect_true(browser_wait(br, sprintf("%s.classList.contains('active')", an), 10))
    expect_true(browser_wait(br, "!!document.querySelector('#drawer.open')", 10))
    expect_true(lib_shown())
    expect_length(br$errors(), 0L)
})

test_that("the transcript lasso's panel sits above the overview map, not on it", {
    p <- popup_viewer(); br <- p$br
    expect_true(browser_wait(br, "(() => { const o = document.querySelector('.spatial-pane .overview');
        return !!o && getComputedStyle(o).display !== 'none' && o.getBoundingClientRect().height > 0; })()", 30))
    # Shown as a lasso shows it: its place is the CSS's alone
    br$js("document.querySelector('.spatial-pane .tx-lasso-panel').classList.add('visible')")
    r <- br$js("(() => { const box = s => { const r = document.querySelector(s).getBoundingClientRect();
        return { top: r.top, bottom: r.bottom, left: r.left, right: r.right }; };
        return JSON.stringify({ panel: box('.spatial-pane .tx-lasso-panel'), map: box('.spatial-pane .overview'),
          pane: box('.spatial-pane') }); })()")
    r <- jsonlite::fromJSON(r)
    expect_lte(r$panel$bottom, r$map$top)               # above the map
    expect_gte(r$panel$top, r$pane$top)                 # inside the pane
    expect_equal(r$panel$right, r$map$right, tolerance = 2)   # in the same column

    # A real lasso: its line ends at the panel's corner, and follows it when the map goes
    br$js("document.querySelector('.spatial-pane .tx-lasso-panel').classList.remove('visible');
        window.__giottolens.actions.setMode('txlasso')")
    c <- jsonlite::fromJSON(br$js("JSON.stringify(document.querySelector('.spatial-pane canvas').getBoundingClientRect())"))
    cx <- c$left + c$width / 3; cy <- c$top + c$height / 3
    ring <- lapply(seq(0, 2 * pi, length.out = 12), function(a) c(cx + 60 * cos(a), cy + 60 * sin(a)))
    br$session$Input$dispatchMouseEvent(type = "mousePressed", x = ring[[1]][1], y = ring[[1]][2], button = "left", clickCount = 1)
    for (p_ in ring[-1]) br$session$Input$dispatchMouseEvent(type = "mouseMoved", x = p_[1], y = p_[2], button = "left", buttons = 1)
    br$session$Input$dispatchMouseEvent(type = "mouseReleased", x = ring[[12]][1], y = ring[[12]][2], button = "left", clickCount = 1)
    expect_true(browser_wait(br, "!!document.querySelector('.spatial-pane .tx-lasso-panel.visible')", 10))
    pump_for(0.5)
    # How far the line's end is from the panel's top left corner, in px
    gap <- function() as.numeric(br$js("(() => { const l = document.querySelector('.spatial-pane .tx-connector line');
        const pane = document.querySelector('.spatial-pane').getBoundingClientRect(),
          p = document.querySelector('.spatial-pane .tx-lasso-panel').getBoundingClientRect();
        if (!l || l.getAttribute('display') === 'none') return -1;
        return Math.hypot(+l.getAttribute('x2') - (p.left - pane.left), +l.getAttribute('y2') - (p.top - pane.top)); })()"))
    expect_lt(gap(), 2)
    top0 <- br$js("document.querySelector('.spatial-pane .tx-lasso-panel').getBoundingClientRect().top")
    lens_preferences(overview = "off")
    on.exit(lens_preferences(overview = NULL), add = TRUE)
    expect_true(browser_wait(br, "getComputedStyle(document.querySelector('.spatial-pane .overview')).display === 'none'", 10))
    pump_for(0.5)
    expect_gt(br$js("document.querySelector('.spatial-pane .tx-lasso-panel').getBoundingClientRect().top"), top0)
    expect_gte(gap(), 0)
    expect_lt(gap(), 2)
    # The window resized: the view and the panel with it, and the line still at its corner
    top1 <- br$js("document.querySelector('.spatial-pane .tx-lasso-panel').getBoundingClientRect().top")
    br$session$Emulation$setDeviceMetricsOverride(width = 1000, height = 640, deviceScaleFactor = 1, mobile = FALSE)
    on.exit(try(br$session$Emulation$clearDeviceMetricsOverride(), silent = TRUE), add = TRUE)
    pump_for(0.8)
    expect_false(isTRUE(all.equal(br$js("document.querySelector('.spatial-pane .tx-lasso-panel').getBoundingClientRect().top"), top1)))
    expect_gte(gap(), 0)
    expect_lt(gap(), 2)
    expect_length(br$errors(), 0L)
})

test_that("a tool picked from a spatial toolbar submenu closes the submenu", {
    p <- popup_viewer(); br <- p$br
    # A real press at an element's centre, or at the right of the view
    press_at <- function(x, y) {
        for (t in c("mousePressed", "mouseReleased"))
            br$session$Input$dispatchMouseEvent(type = t, x = x, y = y, button = "left", clickCount = 1)
        pump_for(0.3)
    }
    press <- function(sel) {
        r <- jsonlite::fromJSON(br$js(sprintf("(() => { const r = document.querySelector('%s').getBoundingClientRect();
            return JSON.stringify({ x: r.left + r.width / 2, y: r.top + r.height / 2 }); })()", sel)))
        press_at(r$x, r$y)
    }
    esc <- function() {
        br$session$Input$dispatchKeyEvent(type = "keyDown", key = "Escape", code = "Escape", windowsVirtualKeyCode = 27)
        br$session$Input$dispatchKeyEvent(type = "keyUp", key = "Escape", code = "Escape", windowsVirtualKeyCode = 27)
        pump_for(0.3)
    }
    open_groups <- function() unlist(br$js("[...document.querySelectorAll('.spatial-pane .tool-group.open')].map(g => g.dataset.group)"))
    grp_btn <- function(g) sprintf(".spatial-pane .tool-group[data-group=%s] .tool-group-btn", g)
    # Closed without a pick: by a press on the view, by Escape (the tool stays),
    # by another group's button and by a rail button
    press(grp_btn("draw"))
    expect_identical(open_groups(), "draw")
    r <- jsonlite::fromJSON(br$js("JSON.stringify(document.querySelector('.spatial-pane').getBoundingClientRect())"))
    press_at(r$right - 60, r$top + r$height / 2)
    expect_length(open_groups(), 0L)
    press(grp_btn("draw"))
    mode0 <- br$js("window.__giottolens.store.getState().mode")
    esc()
    expect_length(open_groups(), 0L)
    expect_identical(br$js("window.__giottolens.store.getState().mode"), mode0)
    press(grp_btn("draw"))
    press(grp_btn("select"))
    expect_identical(open_groups(), "select")
    press(grp_btn("select"))
    expect_length(open_groups(), 0L)
    press(grp_btn("select"))
    press(".tools-bar [data-act=info]")
    expect_length(open_groups(), 0L)
    expect_true(browser_wait(br, "__pp.shown('.info-popover') > 0", 10))
    esc()
    for (g in c("draw", "measure", "select")) {
        grp <- sprintf(".spatial-pane .tool-group[data-group=%s]", g)
        br$js(sprintf("__pp.click('%s .tool-group-btn')", grp))
        expect_true(browser_wait(br, sprintf("__pp.shown('%s .tool-submenu') > 0", grp), 10))
        mode <- br$js(sprintf("document.querySelector('%s .tool-submenu [data-mode]').dataset.mode", grp))
        br$js(sprintf("__pp.click('%s .tool-submenu [data-mode]')", grp))
        expect_identical(br$js("window.__giottolens.store.getState().mode"), mode)
        expect_true(browser_wait(br, sprintf("__pp.shown('%s .tool-submenu') === 0", grp), 10))
        # Its group button is lit for the tool picked
        expect_true(br$js(sprintf("document.querySelector('%s .tool-group-btn').classList.contains('active')", grp)))
    }
    expect_length(br$errors(), 0L)
})

test_that("the Data panel closes on a press outside it, and not on one inside", {
    # An object with a catalog, so the rail has its Data button
    fx <- lens_bins_fixture()
    v <- launch_lens(fx$g, spat_unit = "bin", feat_type = NULL, open = FALSE)
    on.exit(v$close(), add = TRUE)
    br <- lens_browser(v$url)
    on.exit(br$close(), add = TRUE, after = FALSE)
    expect_true(browser_wait(br, "window.__giottolens?.state.cells?.n === 900", 30))
    expect_true(pump_until(function() v$connected(), 30))
    # A real press and release at an element's centre, or near its right edge
    press <- function(sel, right = FALSE) {
        r <- jsonlite::fromJSON(br$js(sprintf("(() => { const r = document.querySelector('%s').getBoundingClientRect();
            return JSON.stringify({ x: r.left + r.width / 2, y: r.top + r.height / 2, right: r.right }); })()", sel)))
        x <- if (right) r$right - 40 else r$x
        for (t in c("mousePressed", "mouseReleased"))
            br$session$Input$dispatchMouseEvent(type = t, x = x, y = r$y, button = "left", clickCount = 1)
        pump_for(0.4)
    }
    data_open <- function() isTRUE(br$js("!!document.querySelector('.flyout-body[data-panel=data]')?.isConnected"))
    lit <- function(act) isTRUE(br$js(sprintf("document.querySelector('.tools-bar [data-act=%s]').classList.contains('active')", act)))

    press(".tools-bar [data-act=data]")
    expect_true(browser_wait(br, "!!document.querySelector('.flyout-body[data-panel=data]')?.offsetParent", 10))
    # Inside: its header stays
    press(".flyout .flyout-title")
    expect_true(data_open())
    # The view, clear of the panel: closes it
    press(".spatial-pane canvas", right = TRUE)
    expect_false(data_open())
    expect_false(lit("data"))

    # Analysis with Data open: Data goes, the drawer opens
    press(".tools-bar [data-act=data]")
    expect_true(browser_wait(br, "!!document.querySelector('.flyout-body[data-panel=data]')?.offsetParent", 10))
    press(".tools-bar [data-act=analysis]")
    expect_false(data_open())
    expect_true(browser_wait(br, "!!document.querySelector('#drawer.open')", 10))
    expect_true(lit("analysis"))
    # Data over the drawer shown: Analysis uncovers it, and only a second click closes it
    press(".tools-bar [data-act=data]")
    expect_true(browser_wait(br, "!!document.querySelector('.flyout-body[data-panel=data]')?.offsetParent", 10))
    press(".tools-bar [data-act=analysis]")
    expect_false(data_open())
    expect_true(br$js("!!document.querySelector('#drawer.open')"))
    expect_true(lit("analysis"))
    press(".tools-bar [data-act=analysis]")
    expect_true(browser_wait(br, "!document.querySelector('#drawer.open')", 10))
    # Its own button still toggles it, and opening again finds it as it was
    press(".tools-bar [data-act=data]")
    expect_true(browser_wait(br, "!!document.querySelector('.flyout-body[data-panel=data]')?.offsetParent", 10))
    press(".tools-bar [data-act=data]")
    expect_false(data_open())
    expect_length(br$errors(), 0L)
})

test_that("the workflow library closes on a press outside it, and not on one inside", {
    skip_on_cran()
    fx <- lens_analysis_fixture()
    v <- suppressMessages(launch_lens(fx$g, feat_type = NULL, open = FALSE))
    on.exit(suppressMessages(v$close()), add = TRUE)
    br <- lens_browser(v$url, width = 1600, height = 900)
    on.exit(br$close(), add = TRUE, after = FALSE)
    expect_true(pump_until(function() v$connected(), 30))
    press <- function(sel) {
        r <- jsonlite::fromJSON(br$js(sprintf("(() => { const r = document.querySelector('%s').getBoundingClientRect();
            return JSON.stringify({ x: r.left + r.width / 2, y: r.top + r.height / 2 }); })()", sel)))
        for (t in c("mousePressed", "mouseReleased"))
            br$session$Input$dispatchMouseEvent(type = t, x = r$x, y = r$y, button = "left", clickCount = 1)
        pump_for(0.4)
    }
    lib_open <- function() isTRUE(br$js("!!document.querySelector('.wf-lib')"))
    br$js("document.querySelector('.tools-bar [data-act=analysis]').click()")
    expect_true(browser_wait(br, "!!document.querySelector('#drawer.open [data-panel=analysis] [data-mode=workflow]')", 30))
    br$js("document.querySelector('[data-panel=analysis] [data-mode=workflow]').click()")
    expect_true(browser_wait(br, "!!document.querySelector('[data-panel=analysis] .wf-libbtn')", 60))

    press("[data-panel=analysis] .wf-libbtn")
    expect_true(browser_wait(br, "!!document.querySelector('.wf-lib')", 10))
    # Inside: its search box keeps it
    press(".wf-lib .wf-lib-search")
    expect_true(lib_open())
    # The Analysis drawer, whose workflow it feeds, keeps it too
    press("#drawer [data-panel=analysis] [data-mode=workflow]")
    expect_true(lib_open())
    # The panels hidden and shown: it hides and comes back with the drawer
    press("#btn-panels")
    expect_true(lib_open())
    press("#btn-panels")
    expect_true(browser_wait(br, "(() => { const l = document.querySelector('.wf-lib');
        return !!l && getComputedStyle(l).display !== 'none'; })()", 10))
    # Hidden again, the rail's Analysis button brings it back open with the drawer
    press("#btn-panels")
    press(".tools-bar [data-act=analysis]")
    expect_true(browser_wait(br, "(() => { const l = document.querySelector('.wf-lib');
        return !!l && getComputedStyle(l).display !== 'none'; })()", 10))
    # Escape closes it, and its button shows it closed
    br$session$Input$dispatchKeyEvent(type = "keyDown", key = "Escape", code = "Escape", windowsVirtualKeyCode = 27)
    br$session$Input$dispatchKeyEvent(type = "keyUp", key = "Escape", code = "Escape", windowsVirtualKeyCode = 27)
    pump_for(0.3)
    expect_false(lib_open())
    expect_true(browser_wait(br, "!document.querySelector('[data-panel=analysis] .wf-libbtn').classList.contains('active')", 10))
    press("[data-panel=analysis] .wf-libbtn")
    expect_true(browser_wait(br, "!!document.querySelector('.wf-lib')", 10))
    # The view, at a point the library does not cover: closes it, and its button shows it closed
    pt <- jsonlite::fromJSON(br$js("(() => { const p = document.querySelector('.spatial-pane').getBoundingClientRect(),
        l = document.querySelector('.wf-lib');
        for (let x = p.left + 20; x < p.right; x += 20) { const y = p.top + p.height / 2, e = document.elementFromPoint(x, y);
          if (e && !l.contains(e) && document.querySelector('.spatial-pane').contains(e)) return JSON.stringify({ x, y }); }
        return 'null'; })()"))
    expect_false(is.null(pt))
    for (t in c("mousePressed", "mouseReleased"))
        br$session$Input$dispatchMouseEvent(type = t, x = pt$x, y = pt$y, button = "left", clickCount = 1)
    pump_for(0.4)
    expect_false(lib_open())
    expect_true(browser_wait(br, "!document.querySelector('[data-panel=analysis] .wf-libbtn').classList.contains('active')", 10))
    # Its button still toggles it
    press("[data-panel=analysis] .wf-libbtn")
    expect_true(browser_wait(br, "!!document.querySelector('.wf-lib')", 10))
    press("[data-panel=analysis] .wf-libbtn")
    expect_false(lib_open())
    expect_length(br$errors(), 0L)
})
