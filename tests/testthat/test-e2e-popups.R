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
