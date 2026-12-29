# Browser: a row per object of a project, and thumbnails (adr/0048)

test_that("each object has a row that expands, and a thumbnail, which follows the view", {
    skip_no_giotto()
    d <- datasets_dir("atera_mini_tiny")
    withr::local_options(GiottoLens.preferences_file = tempfile(fileext = ".json"),
        GiottoLens.recent_projects = tempfile(fileext = ".json"))
    path <- tempfile("objects_e2e")
    src <- suppressMessages(GiottoDisk::sourceCreate(path))
    on.exit(unlink(path, recursive = TRUE), add = TRUE)
    spec <- .import_spec("atera", "t")
    for (s in c("one", "two"))
        suppressWarnings(suppressMessages(.jw_import(spec$fun, list(atera_dir = d), path, s,
            NULL, 1L, "RDS", platform = "atera")))
    g <- suppressMessages(GiottoClass::loadGiotto(path, name = "one"))
    suppressMessages(GiottoDisk::snapshotSave(src, g, name = "one_filtered", verbose = FALSE))

    v <- launch_lens(project = path, open = FALSE)
    on.exit(v$close(discard = TRUE), add = TRUE)
    br <- lens_browser(v$url)
    on.exit(br$close(), add = TRUE)
    tabs <- function() unlist(br$js("[...document.querySelectorAll('.start-tab-name')].map(t => t.textContent)"))
    object <- function(name, within) sprintf("document.querySelector('.start-obj[data-name=%s] %s')", name, within)
    rows <- function() unlist(br$js("[...document.querySelectorAll('.start-row')].map(r => r.dataset.name)"))
    imgs <- "document.querySelectorAll('.start-thumb img').length"

    tab <- function(name) br$js(sprintf("document.querySelector('.start-tab[data-tab=%s]').click()", name))
    objs <- function() unlist(br$js("[...document.querySelectorAll('.start-obj')].map(r => r.dataset.name)"))
    # Objects: the dataset with a second version, open, and not the one only
    # imported. Datasets: a row each, in the order imported.
    expect_true(browser_wait(br, "!!document.querySelector('.start-obj.open')"))
    expect_identical(objs(), "one")
    expect_setequal(rows(), c("one", "one_filtered"))
    tab("datasets")
    expect_true(br$js("!!document.querySelector('.start-combine')"))
    expect_identical(tabs(), c("Objects", "Datasets"))
    # A thumbnail each, drawn in the background as none was ever shown
    expect_true(browser_wait(br, paste0(imgs, " === 2"), 90))
    drawn <- list.files(.thumb_dir(src), full.names = TRUE)
    expect_length(drawn, 2L)

    expect_identical(br$js("document.querySelector('.start-tab.active').dataset.tab"), "datasets")
    expect_identical(objs(), c("one", "two"))
    expect_match(br$js(paste0(object("one", ".start-obj-row"), ".textContent")), "one_filtered.*atera.*2")

    # A row expands in place to its overview: its versions, no other's; a
    # second row beside it, and each folds again
    expand <- function(name) br$js(paste0(object(name, ".start-expand"), ".click()"))
    open_rows <- function() unlist(br$js("[...document.querySelectorAll('.start-expand[aria-expanded=true]')].map(b => b.closest('.start-obj').dataset.name)"))
    expect_length(rows(), 0L)
    expand("one")
    expect_true(browser_wait(br, "!!document.querySelector('.start-object .start-thumb img')"))
    expect_setequal(rows(), c("one", "one_filtered"))
    # What the row says is not said again
    facts <- br$js("document.querySelector('.start-facts').textContent")
    expect_match(facts, "Features")
    expect_no_match(facts, "Cells|Technology")
    expand("two")
    expect_setequal(open_rows(), c("one", "two"))
    expand("one")
    expect_identical(open_rows(), "two")
    expect_identical(rows(), "two")

    # Opened from its row, its thumbnail becomes the view
    f <- .thumb_file(src, sub("\\.png$", "", grep("^two", basename(drawn), value = TRUE)))
    before <- tools::md5sum(f)
    br$js(paste0(object("two", ".start-obj-row .start-actions .start-btn"), ".click()"))
    expect_true(browser_wait(br, "window.__giottolens?.state?.cells?.n > 0", 120))
    expect_true(pump_until(function() tools::md5sum(f) != before, 30))
    # and follows it
    first <- tools::md5sum(f)
    expect_true(pump_until(function() v$connected()))
    vw <- v$state()$view
    v$set_view(zoom = vw$zoom + 2)
    expect_true(pump_until(function() tools::md5sum(f) != first, 30))

    # From R, by snapshot name
    t <- v$thumbnails()
    expect_setequal(names(t), c("one_filtered", "two"))
    expect_true(all(file.exists(t)))
    expect_identical(br$errors(), character())
})
