# Browser: objects of a project ticked on its page and combined (adr/0047)

test_that("the project page combines the objects ticked, and opens the result", {
    skip_no_giotto()
    d <- datasets_dir("atera_mini_tiny")
    withr::local_options(GiottoLens.preferences_file = tempfile(fileext = ".json"),
        GiottoLens.recent_projects = tempfile(fileext = ".json"))
    path <- tempfile("combine_e2e")
    suppressMessages(GiottoDisk::sourceCreate(path))
    on.exit(unlink(path, recursive = TRUE), add = TRUE)
    spec <- .import_spec("atera", "t")
    for (s in c("one", "two", "three"))
        suppressWarnings(suppressMessages(.jw_import(spec$fun, list(atera_dir = d), path, s,
            NULL, 1L, "RDS", platform = "atera")))
    # A later version of one
    g <- suppressMessages(GiottoClass::loadGiotto(path, name = "one"))
    suppressMessages(GiottoDisk::snapshotSave(GiottoDisk::gDirSource(path), g,
        name = "one_filtered", verbose = FALSE))

    v <- launch_lens(project = path, open = FALSE)
    on.exit(v$close(discard = TRUE), add = TRUE)
    br <- lens_browser(v$url)
    on.exit(br$close(), add = TRUE)
    go <- "document.querySelector('.start-combine .primary')"
    tick <- function(label) sprintf(paste0("(() => { const t = document.querySelector(",
        "'.start-check[aria-label=\"select %s\"]'); t?.click(); return !!t; })()"), label)
    rows <- function() unlist(br$js("[...document.querySelectorAll('.start-row')].map(r => r.dataset.name)"))

    object <- function(name) sprintf(".start-obj[data-name=%s]", name)
    objects <- function() unlist(br$js("[...document.querySelectorAll('.start-obj')].map(r => r.dataset.name)"))

    # Three datasets, a row each; the versions of one in its overview
    expect_true(browser_wait(br, "!!document.querySelector('.start-tab[data-tab=datasets]')"))
    br$js("document.querySelector('.start-tab[data-tab=datasets]').click()")
    expect_true(browser_wait(br, paste0("!!", go)))
    expect_identical(br$js("document.querySelector('.start-tab.active .start-tab-n').textContent"), "3")
    expect_identical(objects(), c("one", "two", "three"))
    expect_length(rows(), 0L)
    br$js(sprintf("document.querySelector('%s .start-expand').click()", object("one")))
    expect_setequal(rows(), c("one", "one_filtered"))
    expect_true(br$js(paste0(go, ".disabled")))

    # A row ticks its object's newest version; ticking another replaces it,
    # and the row says which
    expect_true(browser_wait(br, tick("one")))
    ticked <- "[...document.querySelectorAll('.start-row .start-check:checked')].map(t => t.closest('.start-row').dataset.name).join()"
    expect_true(browser_wait(br, paste0(ticked, " === 'one_filtered'")))
    expect_true(br$js(paste0(go, ".disabled")))
    badge <- sprintf("document.querySelector('%s .start-obj-row .start-badge')?.textContent", object("one"))
    expect_true(browser_wait(br, tick("version one")))
    expect_true(browser_wait(br, paste0(ticked, " === 'one' && ", badge, " === 'one'")))
    expect_true(browser_wait(br, tick("version one_filtered")))
    expect_true(browser_wait(br, paste0(ticked, " === 'one_filtered' && !", badge)))
    expect_true(browser_wait(br, tick("two")))
    expect_true(browser_wait(br, paste0(go, ".textContent === 'Combine 2 objects' && !", go, ".disabled")))
    expect_identical(br$js("document.querySelector('.start-combine-name').value"), "combined")
    br$js(paste0(go, ".click()"))
    expect_true(browser_wait(br, "!!document.querySelector('.start.combining .imp-step')", 60))
    expect_true(browser_wait(br, "window.__giottolens?.state?.cells?.n > 0", 300))
    priv <- lens_priv(v)
    expect_match(priv$snapshot, "^combined\\.")
    expect_setequal(unique(sub("::.*", "", priv$cell_ids)), c("one", "two"))

    # Back on the page, on the objects: it is first and open, with nothing to
    # tick, made from the two; the dataset with two versions is a bar
    expect_true(pump_until(function() v$connected()))
    br$js("document.querySelector('[data-panel=tools] [data-act=project]').click()")
    expect_true(browser_wait(br, sprintf("!!document.querySelector('%s')", object("combined"))))
    expect_identical(br$js("document.querySelector('.start-tab.active').dataset.tab"), "objects")
    expect_identical(objects(), c("combined", "one"))
    expect_setequal(rows(), "combined")
    expect_false(br$js("!!document.querySelector('.start-pane .start-check, .start-combine')"))
    from <- unlist(br$js("[...document.querySelectorAll('.start-samples button')].map(b => b.textContent.split(' ')[0])"))
    expect_setequal(from, c("one", "two"))
    expect_false(br$js("!!document.querySelector('.start-from')"))
    # A sample's link goes to the version it was made from, on the datasets' tab
    br$js("[...document.querySelectorAll('.start-samples button')].find(b => b.textContent.startsWith('one')).click()")
    expect_true(browser_wait(br, "!!document.querySelector('.start-row[data-name=one_filtered].flash')"))
    expect_identical(objects(), c("one", "two", "three"))
    expect_true(browser_wait(br, "document.querySelector('.start-combine-name').value === 'combined_2'"))
    expect_identical(br$errors(), character())
})
