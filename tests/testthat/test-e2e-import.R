# Browser: a new project made from one dataset or several on the start page (adr/0036)

# Clicks the start page's button whose text starts with `text`, once it shows
start_btn <- function(text) paste0("(() => { const b = [...document.querySelectorAll('.start-btn')]",
    ".find(b => b.textContent.startsWith('", text, "')); b?.click(); return !!b; })()")
# The first dataset bar, opened (its whole import form) when shut
open_bar <- "(() => { const c = document.querySelector('.ib-card'); if (!c) return false;
    if (!c.classList.contains('open')) c.querySelector('.ib-head').click(); return true; })()"
# The new project form's Create button
create_btn <- "document.querySelector('.start-create .ib-actions .primary')"

test_that("the project dialog opens with no object; a new project from one dataset: its bar, a name given, folder", {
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
    # Create new project folds Open a project away; R tells the technology,
    # so the form asks for none
    expect_true(browser_wait(br, start_btn("Create new project")))
    expect_true(browser_wait(br, "document.querySelector('.start-section')?.open === false"))
    expect_false(br$js("!!document.querySelector('.create-tech')"))
    expect_true(browser_wait(br, "!!document.querySelector('.start-create .ib-add')"))
    # One dataset: its bar, its technology told, its snapshot named from it;
    # the project's name is left to the user, the default folder shown
    expect_true(browser_wait(br, start_btn("Import dataset")))
    expect_true(browser_wait(br, "!!document.querySelector('.ib-card.state-ready')"))
    expect_true(browser_wait(br, "document.querySelector('.ib-card .ib-plat')?.textContent === 'Xenium'"))
    expect_true(browser_wait(br, "document.querySelector('.ib-card .ib-contents')?.textContent.includes('1,234 cells')"))
    expect_true(browser_wait(br, "document.querySelector('.ib-card .ib-name')?.textContent === 'run_1'"))
    expect_true(browser_wait(br, sprintf("document.querySelector('.create-folder')?.textContent === %s",
        jsonlite::toJSON(base, auto_unbox = TRUE))))
    expect_identical(br$js("document.querySelector('.create-name').value"), "")
    expect_true(browser_wait(br, paste0(create_btn, "?.title === 'give the project a name'")))
    br$js("(() => { const i = document.querySelector('.create-name'); i.value = 'run_1';
        i.dispatchEvent(new Event('input')); return true; })()")
    expect_true(browser_wait(br, sprintf("document.querySelector('.create-folder')?.textContent === %s",
        jsonlite::toJSON(file.path(base, "run_1"), auto_unbox = TRUE))))
    # Details: the whole form, as for one dataset
    expect_true(browser_wait(br, open_bar))
    expect_true(browser_wait(br, "document.querySelectorAll('.ib-card .imp-form .imp-grid .imp-label').length > 10"))
    labels <- br$js("[...document.querySelectorAll('.ib-card .imp-form .imp-label')].map(l => l.textContent)")
    expect_true(all(c("Transcripts", "Boundaries", "Images", "Feature types") %in% unlist(labels)))
    expect_false("Run Preprocessing" %in% unlist(labels))
    expect_true(browser_wait(br, "[...document.querySelectorAll('.imp-status.ok')].length >= 5"))
    expect_true(browser_wait(br, paste0("(() => { const b = ", create_btn,
        "; return b?.textContent === 'Create project' && b.disabled === false; })()")))

    # A name R does not take stops Create project
    br$js("(() => { const i = document.querySelector('.create-name'); i.value = 'a b';
        i.dispatchEvent(new Event('input')); return true; })()")
    expect_true(browser_wait(br, paste0(create_btn, "?.disabled === true")))
    br$js("(() => { const i = document.querySelector('.create-name'); i.value = 'colon_1';
        i.dispatchEvent(new Event('input')); return true; })()")
    expect_true(browser_wait(br, paste0(create_btn, "?.disabled === false")))
    expect_true(browser_wait(br, sprintf("document.querySelector('.create-folder')?.textContent === %s",
        jsonlite::toJSON(file.path(base, "colon_1"), auto_unbox = TRUE))))

    # An edit marks its field, and the R code passes it, into the new project
    br$js("(() => { const i = document.querySelector('.ib-card .imp-num'); i.value = '30';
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
    expect_true(browser_wait(br, "!document.querySelector('.start-create .ib-host')"))
    expect_identical(br$errors(), character())
})

test_that("a new project takes every dataset in a folder, a bar each", {
    skip_if_not_installed("Giotto")
    withr::local_options(GiottoLens.preferences_file = tempfile(fileext = ".json"),
        GiottoLens.recent_projects = tempfile(fileext = ".json"))
    root <- tempfile("runs")
    fake_xenium(file.path(root, "a_xenium"))
    fake_merscope(file.path(root, "b_merscope"))
    root <- normalizePath(root)
    withr::local_options(GiottoLens.dialog = function(kind, caption, path) root)
    v <- launch_lens(open = FALSE)
    on.exit(v$close(), add = TRUE)
    br <- lens_browser(v$url)
    on.exit(br$close(), add = TRUE)
    expect_true(browser_wait(br, start_btn("Create new project")))
    expect_true(browser_wait(br, start_btn("Import multiple datasets")))
    expect_true(browser_wait(br, "document.querySelectorAll('.ib-card.state-ready').length === 2", 60))
    expect_identical(unlist(br$js("[...document.querySelectorAll('.ib-card .ib-plat')].map(p => p.textContent)")),
        c("Xenium", "MERSCOPE"))
    # Shut, with what each holds; snapshots named from their datasets, the
    # project's name left to the user
    expect_false(br$js("[...document.querySelectorAll('.ib-card')].some(c => c.classList.contains('open'))"))
    expect_true(browser_wait(br, "document.querySelector('.ib-ov-text')?.textContent === '2 datasets · 2 ready'"))
    expect_identical(unlist(br$js("[...document.querySelectorAll('.ib-card .ib-name')].map(n => n.textContent)")),
        c("run_1", "colon_1_region_R1"))
    expect_identical(br$js("document.querySelector('.create-name').value"), "")
    expect_true(browser_wait(br, paste0("(() => { const b = ", create_btn,
        "; return b?.textContent === 'Create project with 2 datasets'; })()")))
    # The MERSCOPE bar's Details: its own whole form
    br$js("document.querySelectorAll('.ib-card')[1].querySelector('.ib-head').click()")
    labels <- br$js("[...document.querySelectorAll('.ib-card')[1].querySelectorAll('.imp-label')].map(l => l.textContent)")
    expect_true(all(c("Cell boundaries", "Cell by gene", "Score threshold", "Images") %in% unlist(labels)))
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
    expect_true(browser_wait(br, start_btn("Import dataset")))
    br$js("(() => { const i = document.querySelector('.create-name'); i.value = 'xenium_1';
        i.dispatchEvent(new Event('input')); return true; })()")
    expect_true(browser_wait(br, paste0(create_btn, "?.disabled === false"), 120))
    br$js(paste0(create_btn, ".click()"))
    # While it runs: its bar's steps, and the dialog stays open
    expect_true(browser_wait(br, "!!document.querySelector('.start.importing .ib-card.state-importing')"))
    expect_true(browser_wait(br, "!!document.querySelector('.ib-card .imp-step')", 120))
    # One dataset imported alone opens
    expect_true(browser_wait(br, "window.__giottolens?.state?.cells?.n > 0", timeout = 1800))
    priv <- get("private", v$.__enclos_env__)
    expect_identical(priv$project@path, file.path(base, "xenium_1"))
    expect_identical(br$errors(), character())
})

# .jw_import() running `expr` once the project is made or opened
import_running <- function(expr) {
    f <- .jw_import
    b <- body(f)
    k <- which(vapply(as.list(b), function(x) is.call(x) && identical(x[[1L]], quote(withCallingHandlers)), NA))
    inner <- as.list(b[[k]][[2L]])
    at <- which(vapply(inner, function(x) grepl("setArtifactDumpDir", paste(deparse(x), collapse = "")), NA))
    b[[k]][[2L]] <- as.call(append(inner, expr, after = at))
    body(f) <- b
    f
}
# Copies of atera_mini_tiny in folders `names`, found by "Import multiple
# datasets" of a new project named `project`; the page is left ready to import.
# Returns the viewer, the browser, the project's path and click(label).
several <- function(names, project, env = parent.frame()) {
    d <- datasets_dir("atera_mini_tiny")
    base <- withr::local_tempdir("several_base", .local_envir = env)
    runs <- normalizePath(withr::local_tempdir("several_runs", .local_envir = env))
    for (n in names) {
        dir.create(file.path(runs, n))
        file.copy(list.files(d, full.names = TRUE), file.path(runs, n), recursive = TRUE)
    }
    withr::local_options(GiottoLens.preferences_file = tempfile(fileext = ".json"),
        GiottoLens.recent_projects = tempfile(fileext = ".json"),
        GiottoLens.dialog = function(kind, caption, path) runs, .local_envir = env)
    # one thread: starting four workers takes far longer than these imports
    lens_preferences(import_dir = normalizePath(base), threads = 1)
    v <- launch_lens(open = FALSE)
    withr::defer(v$close(discard = TRUE), envir = env)
    br <- lens_browser(v$url)
    withr::defer(br$close(), envir = env)
    expect_true(browser_wait(br, start_btn("Create new project")))
    expect_true(browser_wait(br, start_btn("Import multiple datasets")))
    expect_true(browser_wait(br, sprintf("document.querySelectorAll('.ib-card.state-ready').length === %d",
        length(names)), 60))
    br$js(sprintf("(() => { const i = document.querySelector('.create-name'); i.value = '%s';
        i.dispatchEvent(new Event('input')); return true; })()", project))
    list(v = v, br = br, path = file.path(normalizePath(base), project),
        click = function(label) sprintf(paste0("(() => { const b = [...document.querySelectorAll('button')]",
            ".find(b => b.offsetParent && b.textContent === '%s' && !b.disabled); b?.click(); return !!b; })()"),
            label))
}

test_that("stopping a new project's first import removes it, and both datasets then import into the same folder", {
    skip_no_giotto()
    s <- several(c("left", "right"), "both")
    local({
        local_mocked_bindings(.jw_import = import_running(quote(Sys.sleep(60))))
        expect_true(browser_wait(s$br, s$click("Create project with 2 datasets")))
        expect_true(pump_until(function() file.exists(file.path(s$path, "giottodir.json")), 60))
        expect_true(browser_wait(s$br, s$click("Stop")))
        expect_true(browser_wait(s$br, "/stopped/.test(document.querySelector('.start')?.textContent)", 30))
    })
    expect_false(dir.exists(s$path))

    expect_true(browser_wait(s$br, s$click("Create project with 2 datasets"), 20))
    expect_true(browser_wait(s$br, "document.querySelectorAll('.ib-card.state-done').length === 2", 120))
    expect_setequal(GiottoDisk::snapshotInfo(s$path)$name, c("region_01", "region_01_2"))
    expect_false(file.exists(file.path(s$path, .import_mark)))
    expect_identical(s$br$errors(), character())
})

test_that("datasets that fail do not stop the rest, and Retry imports each into the project the rest made", {
    skip_no_giotto()
    s <- several(c("a", "b", "c"), "partly")
    # named from the run, which these copies share
    objects <- c("region_01", "region_01_2", "region_01_3")
    cards <- "[...document.querySelectorAll('.ib-card')].map(c => c.className.match(/state-(\\w+)/)[1]).join()"
    local({
        # the first, which was to make the project, and the last
        local_mocked_bindings(.jw_import = import_running(
            quote(if (basename(args$atera_dir) != "b") stop("broken file"))))
        expect_true(browser_wait(s$br, s$click("Create project with 3 datasets")))
        expect_true(browser_wait(s$br, paste0(cards, " === 'failed,done,failed'"), 120))
    })
    expect_match(s$br$js("document.querySelector('.ib-card.state-failed').textContent"), "broken file")
    expect_identical(GiottoDisk::snapshotInfo(s$path)$name, "region_01_2")

    expect_true(browser_wait(s$br, s$click("Retry")))
    expect_true(browser_wait(s$br, paste0(cards, " === 'done,done,failed'"), 60))
    expect_true(browser_wait(s$br, s$click("Retry")))
    expect_true(browser_wait(s$br, paste0(cards, " === 'done,done,done'"), 60))
    expect_setequal(GiottoDisk::snapshotInfo(s$path)$name, objects)
    for (n in objects)
        expect_s4_class(suppressMessages(GiottoDisk::snapshotLoad(s$path, name = n)), "giotto")
    expect_identical(s$br$errors(), character())
})
