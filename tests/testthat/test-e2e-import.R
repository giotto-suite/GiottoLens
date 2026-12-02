# Browser: a new project made from a dataset on the start page (adr/0036)

# Clicks the start page's button whose text starts with `text`, once it shows
start_btn <- function(text) paste0("(() => { const b = [...document.querySelectorAll('.start-btn')]",
    ".find(b => b.textContent.startsWith('", text, "')); b?.click(); return !!b; })()")
# Clicks a technology's button
tech_btn <- function(id) paste0("(() => { const b = document.querySelector(",
    "'.create-tech-btn[data-platform=", id, "]'); b?.click(); return !!b && !b.disabled; })()")
# Clicks the dataset folder's button
dataset_btn <- "(() => { const b = document.querySelector('.create-dir .imp-choose'); b?.click(); return !!b; })()"

test_that("the project dialog opens with no object; a new project: technology, dataset, name, folder, form", {
    skip_if_not_installed("Giotto")
    withr::local_options(GiottoLens.preferences_file = tempfile(fileext = ".json"),
        GiottoLens.recent_projects = tempfile(fileext = ".json"))
    d <- normalizePath(fake_xenium())
    base <- tempfile("base")
    dir.create(base)
    base <- normalizePath(base)
    lens_preferences(import_dir = base)
    pick <- d
    withr::local_options(GiottoLens.dialog = function(kind, caption, path) pick)
    v <- launch_lens(open = FALSE)
    on.exit(v$close(), add = TRUE)
    br <- lens_browser(v$url)
    on.exit(br$close(), add = TRUE)
    # No object: the dialog opens and stays open: no close button, a click
    # outside it and Escape leave it
    expect_true(browser_wait(br, "!!document.querySelector('.start-overlay .start-section[open]')"))
    expect_false(br$js("!!document.querySelector('.start-overlay .start-close')"))
    br$js("(() => { const o = document.querySelector('.start-overlay');
        o.dispatchEvent(new MouseEvent('mousedown', { bubbles: true }));
        window.dispatchEvent(new KeyboardEvent('keydown', { key: 'Escape' })); return true; })()")
    expect_true(br$js("!!document.querySelector('.start-overlay .start-section')"))
    # Create new project folds Open a project away
    expect_true(browser_wait(br, start_btn("Create new project")))
    expect_true(browser_wait(br, "document.querySelector('.start-section')?.open === false"))
    expect_equal(br$js("document.querySelectorAll('.create-tech-btn:not(:disabled)').length"), 7)
    # Only the technologies show until one is picked
    expect_true(br$js("document.querySelector('.create-rest').hidden"))
    # The technology and the dataset folder fill the name, the folder and the form
    expect_true(browser_wait(br, tech_btn("xenium")))
    expect_true(browser_wait(br, dataset_btn))
    expect_true(browser_wait(br, "document.querySelector('.create-name')?.value === 'run_1'"))
    expect_false(br$js("document.querySelector('.create-rest').hidden"))
    expect_true(browser_wait(br, paste0("[...document.querySelectorAll('.create-details .imp-chip')]",
        ".some(c => c.textContent === 'Run name run 1')")))
    expect_true(browser_wait(br, sprintf("document.querySelector('.create-folder')?.textContent === %s",
        jsonlite::toJSON(file.path(base, "run_1"), auto_unbox = TRUE))))
    expect_true(browser_wait(br, "document.querySelectorAll('.imp-form .imp-grid .imp-label').length > 10"))
    labels <- br$js("[...document.querySelectorAll('.imp-form .imp-label')].map(l => l.textContent)")
    expect_true(all(c("Transcripts", "Boundaries", "Images", "Feature types", "Run Preprocessing") %in%
        unlist(labels)))
    expect_true(browser_wait(br, "[...document.querySelectorAll('.imp-status.ok')].length >= 5"))
    expect_true(browser_wait(br, paste0("[...document.querySelectorAll('.imp-chip')]",
        ".some(c => c.textContent.includes('1,234'))")))
    expect_true(browser_wait(br, paste0("(() => { const b = document.querySelector('.imp-actions .primary');",
        " return b?.textContent === 'Create project' && b.disabled === false; })()")))

    # A name R does not take stops Create project
    br$js("(() => { const i = document.querySelector('.create-name'); i.value = 'a b';
        i.dispatchEvent(new Event('input')); return true; })()")
    expect_true(browser_wait(br, "document.querySelector('.imp-actions .primary')?.disabled === true"))
    br$js("(() => { const i = document.querySelector('.create-name'); i.value = 'colon_1';
        i.dispatchEvent(new Event('input')); return true; })()")
    expect_true(browser_wait(br, "document.querySelector('.imp-actions .primary')?.disabled === false"))
    expect_true(browser_wait(br, sprintf("document.querySelector('.create-folder')?.textContent === %s",
        jsonlite::toJSON(file.path(base, "colon_1"), auto_unbox = TRUE))))

    # An edit marks its field, and the R code passes it, into the new project
    br$js("(() => { const i = document.querySelector('.imp-num'); i.value = '30';
        i.dispatchEvent(new Event('input')); return true; })()")
    expect_true(browser_wait(br, paste0("[...document.querySelectorAll('.imp-label.edited')]",
        ".some(l => l.textContent === 'QV threshold')")))
    br$js("(() => { const d = document.querySelector('.imp-rcode'); d.open = true; return true; })()")
    expect_true(browser_wait(br, "document.querySelector('.imp-rcode .imp-code')?.textContent.includes('qv_threshold = 30')"))
    expect_true(browser_wait(br, sprintf("document.querySelector('.imp-rcode .imp-code')?.textContent.includes(%s)",
        jsonlite::toJSON(file.path(base, "colon_1"), auto_unbox = TRUE))))

    # Cancel opens Open a project again
    expect_true(browser_wait(br, "(() => { const b = document.querySelector('.start-create .start-link');
        b?.click(); return !!b; })()"))
    expect_true(browser_wait(br, "document.querySelector('.start-section')?.open === true"))
    expect_true(browser_wait(br, "!document.querySelector('.create-tech')"))
    expect_identical(br$errors(), character())
})

test_that("a new project reads a MERSCOPE region folder", {
    skip_if_not_installed("Giotto")
    withr::local_options(GiottoLens.preferences_file = tempfile(fileext = ".json"),
        GiottoLens.recent_projects = tempfile(fileext = ".json"))
    d <- normalizePath(fake_merscope())
    pick <- d
    withr::local_options(GiottoLens.dialog = function(kind, caption, path) pick)
    v <- launch_lens(open = FALSE)
    on.exit(v$close(), add = TRUE)
    br <- lens_browser(v$url)
    on.exit(br$close(), add = TRUE)
    expect_true(browser_wait(br, start_btn("Create new project")))
    expect_true(browser_wait(br, tech_btn("merscope")))
    expect_true(browser_wait(br, dataset_btn))
    expect_true(browser_wait(br, "document.querySelector('.create-name')?.value === 'colon_1_region_R1'"))
    expect_true(browser_wait(br, "document.querySelectorAll('.imp-form .imp-grid .imp-label').length > 8"))
    labels <- br$js("[...document.querySelectorAll('.imp-label')].map(l => l.textContent)")
    expect_true(all(c("Cell boundaries", "Cell by gene", "Score threshold",
        "Negative control keywords", "Images") %in% unlist(labels)))
    # No score threshold: the box is empty
    expect_identical(br$js("document.querySelector('.imp-num').value"), "")
    br$js("(() => { const d = document.querySelector('.imp-rcode'); d.open = true; return true; })()")
    expect_true(browser_wait(br,
        "document.querySelector('.imp-rcode .imp-code')?.textContent.includes('createGiottoMerscopeObject')"))
    expect_identical(br$errors(), character())
})

test_that("a new project imports a Xenium folder and opens it", {
    skip_if_not_installed("Giotto")
    dir <- Sys.getenv("GIOTTOLENS_XENIUM_DIR")
    skip_if(!nzchar(dir), "GIOTTOLENS_XENIUM_DIR not set")
    base <- tempfile("xen_base")
    dir.create(base)
    base <- normalizePath(base)
    on.exit(unlink(base, recursive = TRUE), add = TRUE)
    withr::local_options(GiottoLens.preferences_file = tempfile(fileext = ".json"),
        GiottoLens.recent_projects = tempfile(fileext = ".json"))
    lens_preferences(import_dir = base)
    pick <- normalizePath(dir)
    withr::local_options(GiottoLens.dialog = function(kind, caption, path) pick)
    v <- launch_lens(open = FALSE)
    on.exit(v$close(discard = TRUE), add = TRUE)
    br <- lens_browser(v$url)
    on.exit(br$close(), add = TRUE)
    expect_true(browser_wait(br, start_btn("Create new project")))
    expect_true(browser_wait(br, tech_btn("xenium")))
    expect_true(browser_wait(br, dataset_btn))
    expect_true(browser_wait(br, "document.querySelector('.imp-actions .primary')?.disabled === false"))
    br$js("document.querySelector('.imp-actions .primary').click()")
    # While it runs: only the import's steps, and the dialog stays open
    expect_true(browser_wait(br, "!!document.querySelector('.start.importing .imp-running')"))
    expect_false(br$js("!!document.querySelector('.create-tech, .start-section')"))
    expect_true(browser_wait(br, "!!document.querySelector('.imp-running .imp-step')", 120))
    expect_true(browser_wait(br, "window.__giottolens?.state?.cells?.n > 0", timeout = 1800))
    priv <- get("private", v$.__enclos_env__)
    expect_identical(priv$project@path, file.path(base, .import_sample("xenium", pick)$name))
    # "Run Preprocessing" is on by default: the Analysis panel opens and runs
    expect_true(browser_wait(br, "!!document.querySelector('[data-panel=analysis] .an-step')", 120))
    expect_true(pump_until(function() !is.null(priv$lens_analysis) &&
        get("private", priv$lens_analysis$.__enclos_env__)$started, 60))
    expect_identical(br$errors(), character())
})
