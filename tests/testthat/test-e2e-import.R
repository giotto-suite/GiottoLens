# Browser: a new project from the start page, and a dataset imported into it

test_that("a new project from the start page takes a dataset: the form fills from the reader, edits, and shows the R code", {
    skip_if_not_installed("Giotto")
    withr::local_options(GiottoLens.preferences_file = tempfile(fileext = ".json"),
        GiottoLens.recent_projects = tempfile(fileext = ".json"))
    d <- normalizePath(fake_xenium())
    proj <- tempfile("proj")
    dir.create(proj)
    proj <- normalizePath(proj)
    pick <- proj
    withr::local_options(GiottoLens.dialog = function(kind, caption, path) pick)
    # Clicks the start page's button whose text starts with `text`, once it shows
    start_btn <- function(text) paste0("(() => { const b = [...document.querySelectorAll('.start-btn')]",
        ".find(b => b.textContent.startsWith('", text, "')); b?.click(); return !!b; })()")
    v <- launch_lens(open = FALSE)
    on.exit(v$close(), add = TRUE)
    br <- lens_browser(v$url)
    on.exit(br$close(), add = TRUE)
    # The folder picked becomes the project; its page offers to add a dataset
    expect_true(browser_wait(br, start_btn("Start a new project")))
    expect_true(browser_wait(br, start_btn("Add dataset")))
    expect_true(file.exists(file.path(proj, "giottodir.json")))
    expect_true(browser_wait(br, "!!document.querySelector('.imp-form')"))
    # The dataset folder comes from the dialog; the page has no path box
    expect_equal(br$js("document.querySelectorAll('.start-open input').length"), 0)
    pick <- d
    expect_true(browser_wait(br, start_btn("Choose dataset folder")))
    expect_true(browser_wait(br, "document.querySelectorAll('.imp-grid .imp-label').length > 10"))
    labels <- br$js("[...document.querySelectorAll('.imp-label')].map(l => l.textContent)")
    expect_true(all(c("Transcripts", "Boundaries", "Images", "Feature types", "Name") %in% unlist(labels)))
    expect_true(browser_wait(br, "[...document.querySelectorAll('.imp-status.ok')].length >= 5"))
    expect_true(browser_wait(br, paste0("[...document.querySelectorAll('.imp-chip')]",
        ".some(c => c.textContent.includes('1,234'))")))
    expect_true(browser_wait(br, "document.querySelector('.imp-actions .primary')?.disabled === false"))

    # An edit marks its field, and the R code passes it, into the project
    br$js("(() => { const i = document.querySelector('.imp-num'); i.value = '30';
        i.dispatchEvent(new Event('input')); return true; })()")
    expect_true(browser_wait(br, paste0("[...document.querySelectorAll('.imp-label.edited')]",
        ".some(l => l.textContent === 'QV threshold')")))
    br$js("(() => { const d = document.querySelector('.imp-rcode'); d.open = true; return true; })()")
    expect_true(browser_wait(br, "document.querySelector('.imp-rcode .imp-code')?.textContent.includes('qv_threshold = 30')"))
    expect_true(browser_wait(br, sprintf("document.querySelector('.imp-rcode .imp-code')?.textContent.includes(%s)",
        jsonlite::toJSON(proj, auto_unbox = TRUE))))

    # A path cleared shows none; a file from the dialog shows its status
    br$js("document.querySelector('.imp-cell .imp-clear').click()")
    expect_true(browser_wait(br, "document.querySelector('.imp-cell .imp-path')?.classList.contains('empty')"))
    pick <- file.path(d, "transcripts.parquet")
    br$js("document.querySelector('.imp-cell .imp-choose').click()")
    expect_true(browser_wait(br, "document.querySelector('.imp-cell .imp-status')?.classList.contains('ok')"))
    expect_identical(br$errors(), character())
})

test_that("the import form reads a MERSCOPE region folder", {
    skip_if_not_installed("Giotto")
    withr::local_options(GiottoLens.preferences_file = tempfile(fileext = ".json"),
        GiottoLens.recent_projects = tempfile(fileext = ".json"))
    d <- normalizePath(fake_merscope())
    proj <- tempfile("proj")
    dir.create(proj)
    pick <- normalizePath(proj)
    withr::local_options(GiottoLens.dialog = function(kind, caption, path) pick)
    # Clicks the start page's button whose text starts with `text`, once it shows
    start_btn <- function(text) paste0("(() => { const b = [...document.querySelectorAll('.start-btn')]",
        ".find(b => b.textContent.startsWith('", text, "')); b?.click(); return !!b; })()")
    v <- launch_lens(open = FALSE)
    on.exit(v$close(), add = TRUE)
    br <- lens_browser(v$url)
    on.exit(br$close(), add = TRUE)
    expect_true(browser_wait(br, start_btn("Start a new project")))
    expect_true(browser_wait(br, start_btn("Add dataset")))
    expect_true(browser_wait(br, "!!document.querySelector('.imp-form')"))
    br$js("(() => { const s = document.querySelector('.start-open .start-select'); s.value = 'merscope';
        s.dispatchEvent(new Event('change')); return true; })()")
    pick <- d
    expect_true(browser_wait(br, start_btn("Choose dataset folder")))
    expect_true(browser_wait(br, "document.querySelectorAll('.imp-grid .imp-label').length > 8"))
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
    proj <- tempfile("xen_proj")
    dir.create(proj)
    proj <- normalizePath(proj)
    on.exit(unlink(proj, recursive = TRUE), add = TRUE)
    withr::local_options(GiottoLens.preferences_file = tempfile(fileext = ".json"),
        GiottoLens.recent_projects = tempfile(fileext = ".json"))
    pick <- proj
    withr::local_options(GiottoLens.dialog = function(kind, caption, path) pick)
    start_btn <- function(text) paste0("(() => { const b = [...document.querySelectorAll('.start-btn')]",
        ".find(b => b.textContent.startsWith('", text, "')); b?.click(); return !!b; })()")
    v <- launch_lens(open = FALSE)
    on.exit(v$close(discard = TRUE), add = TRUE)
    br <- lens_browser(v$url)
    on.exit(br$close(), add = TRUE)
    expect_true(browser_wait(br, start_btn("Start a new project")))
    expect_true(browser_wait(br, start_btn("Add dataset")))
    pick <- normalizePath(dir)
    expect_true(browser_wait(br, start_btn("Choose dataset folder")))
    expect_true(browser_wait(br, "!!document.querySelector('.imp-actions .primary')"))
    br$js("document.querySelector('.imp-actions .primary').click()")
    expect_true(browser_wait(br, "window.__giottolens?.state?.cells?.n > 0", timeout = 1800))
    priv <- get("private", v$.__enclos_env__)
    expect_identical(priv$project@path, proj)
    # "Run Preprocessing" is on by default: the Analysis panel opens and runs
    expect_true(browser_wait(br, "!!document.querySelector('[data-panel=analysis] .an-step')", 120))
    expect_true(pump_until(function() !is.null(priv$lens_analysis) &&
        get("private", priv$lens_analysis$.__enclos_env__)$started, 60))
    expect_identical(br$errors(), character())
})
