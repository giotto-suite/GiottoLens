# Browser: annotations selected from and edited in pan mode (zoom to one: test-e2e-input.R)

test_that("an annotation's select button selects the cells inside it", {
    fx <- lens_fixture()
    v  <- launch_lens(fx$gpoints, fx$gpolygons, open = FALSE)
    on.exit(v$close(), add = TRUE)
    br <- lens_browser(v$url, width = 900, height = 700)
    on.exit(br$close(), add = TRUE)
    expect_true(pump_until(function() v$connected()))
    expect_true(browser_wait(br, "!!document.querySelector('.r-status.connected')"))
    v$push_polygons(c("POLYGON((0 -100,22 -100,22 -78,0 -78,0 -100))",
        "POLYGON((80 -20,100 -20,100 0,80 0,80 -20))"))
    expect_true(pump_until(function() length(v$annotations) == 2L))
    expect_identical(names(v$annotations), c("annotation_1", "annotation_2"))

    tray_show(br, "annotations")
    expect_true(browser_wait(br, "document.querySelectorAll('.annot-row-sel').length === 2"))
    click <- function(i, shift = FALSE) br$js(sprintf(
        "document.querySelectorAll('.annot-row-sel')[%d].dispatchEvent(new MouseEvent('click', { bubbles: true, shiftKey: %s }))",
        i, if (shift) "true" else "false"))
    click(0)
    first <- c("cell_001", "cell_002", "cell_011", "cell_012")
    expect_true(pump_until(function() setequal(v$selection, first)))
    # Shift adds, as with the lasso
    click(1, shift = TRUE)
    expect_true(pump_until(function() setequal(v$selection, c(first, "cell_089", "cell_090", "cell_099", "cell_100"))))

    # Renamed by a double-click on the name in the list. Names are unique: a
    # taken or empty one is marked and changes nothing; a free one is the key
    rename <- function(to) br$js(sprintf("(() => {
        const t = document.querySelectorAll('.annot-row .annot-name-text')[1];
        t.dispatchEvent(new MouseEvent('dblclick', { bubbles: true }));
        const i = document.querySelector('.annot-row .name-edit');
        i.value = '%s'; i.dispatchEvent(new Event('input')); const bad = i.classList.contains('invalid');
        i.dispatchEvent(new KeyboardEvent('keydown', { key: 'Enter' }));
        return [bad, document.querySelectorAll('.annot-row .annot-name-text')[1].textContent]; })()", to))
    expect_identical(rename("annotation_1"), list(TRUE, "annotation_2"))
    expect_identical(rename(""), list(TRUE, "annotation_2"))
    expect_identical(rename("tumor"), list(FALSE, "tumor"))
    expect_true(pump_until(function() identical(names(v$annotations), c("annotation_1", "tumor"))))
    expect_no_browser_errors(br)
})

test_that("the selected annotation's vertices are dragged, added and removed in pan mode", {
    fx <- lens_fixture()
    v  <- launch_lens(fx$gpoints, fx$gpolygons, open = FALSE)
    on.exit(v$close(), add = TRUE)
    br <- lens_browser(v$url, width = 900, height = 700)
    on.exit(br$close(), add = TRUE)
    expect_true(pump_until(function() v$connected()))
    expect_true(browser_wait(br, "!!document.querySelector('.r-status.connected')"))
    v$push_polygons("POLYGON((20 -80,80 -80,80 -20,20 -20,20 -80))")
    expect_true(pump_until(function() length(v$annotations) == 1L))
    br$js("(() => { const g = window.__giottolens; g.actions.selectAnnotation(g.store.getState().annotations[0].id); })()")
    expect_true(browser_wait(br, "window.__giottolens.spatial.deck.props.layers.some(l => l.id === 'annot-vertices')"))

    # The ring R holds, open; a world point's canvas pixel
    ring <- function() {
        xy <- jsonlite::fromJSON(v$annotations[[1]], simplifyVector = FALSE)$geometry$coordinates[[1]]
        m <- do.call(rbind, lapply(xy, unlist))
        m[-nrow(m), , drop = FALSE]
    }
    px <- function(x, y) unlist(br$js(sprintf(
        "window.__giottolens.spatial.deck.getViewports()[0].project([%f, %f])", x, y)))
    off <- unlist(canvas_rect(br))
    mouse <- function(type, p, count = 1L) br$session$Input$dispatchMouseEvent(type = type,
        x = off[[1]] + p[[1]], y = off[[2]] + p[[2]], button = if (type == "mouseMoved") "none" else "left",
        buttons = if (type == "mousePressed") 1L else 0L, clickCount = count)
    frame <- function() br$js("new Promise(r => requestAnimationFrame(() => requestAnimationFrame(r)))")
    target <- function() unlist(br$js("window.__giottolens.spatial.viewState.target"))
    # Hover first, as a pointer does: the view stops panning over a handle
    drag <- function(from, to, release = TRUE) {
        mouse("mouseMoved", from); frame()
        mouse("mousePressed", from)
        for (f in c(0.25, 0.5, 1)) br$session$Input$dispatchMouseEvent(type = "mouseMoved",
            x = off[[1]] + from[[1]] + (to[[1]] - from[[1]]) * f, y = off[[2]] + from[[2]] + (to[[2]] - from[[2]]) * f,
            button = "left", buttons = 1L)
        if (release) mouse("mouseReleased", to)
    }
    near <- function(m, x, y) any(abs(m[, 1] - x) < 1 & abs(m[, 2] - y) < 1)
    t0 <- target()

    # A vertex moves, and the view stays put
    drag(px(80, -20), px(90, -10))
    expect_true(pump_until(function() near(ring(), 90, -10)))
    expect_equal(nrow(ring()), 4L)
    expect_equal(target(), t0)

    # A midpoint dragged becomes a vertex
    drag(px(50, -80), px(50, -90))
    expect_true(pump_until(function() nrow(ring()) == 5L))
    expect_true(near(ring(), 50, -90))

    # Escape during a drag puts the vertex back
    drag(px(20, -20), px(10, -10), release = FALSE)
    br$session$Input$dispatchKeyEvent(type = "keyDown", key = "Escape", code = "Escape", windowsVirtualKeyCode = 27L)
    mouse("mouseReleased", px(10, -10))
    frame()
    expect_true(near(ring(), 20, -20))
    expect_false(near(ring(), 10, -10))

    # A double-click removes a vertex, down to a triangle
    dbl <- function(p) {
        mouse("mouseMoved", p); frame()
        for (n in 1:2) { mouse("mousePressed", p, n); mouse("mouseReleased", p, n) }
    }
    dbl(px(50, -90))
    expect_true(pump_until(function() nrow(ring()) == 4L))
    dbl(px(20, -80))
    expect_true(pump_until(function() nrow(ring()) == 3L))
    dbl(px(20, -20))
    frame()
    expect_equal(nrow(ring()), 3L)
    expect_no_browser_errors(br)
})

# ── GeoJSON imported as annotations (adr/0043) ──

# Fixture cells are at x = 5 ... 95, y = -95 ... -5 (step 10). "holed": 16
# cells less the 4 in its hole; "two": 4 cells in each of its parts.
annot_geojson <- function(names = c("holed", "two")) {
    sq <- function(x0, y0, x1, y1) list(c(x0, y0), c(x1, y0), c(x1, y1), c(x0, y1), c(x0, y0))
    f <- tempfile(fileext = ".geojson")
    writeLines(jsonlite::toJSON(list(type = "FeatureCollection", features = list(
        list(type = "Feature", properties = list(name = names[[1]]),
            geometry = list(type = "Polygon", coordinates = list(sq(0, -100, 40, -60), sq(10, -90, 30, -70)))),
        list(type = "Feature", properties = list(name = names[[2]]),
            geometry = list(type = "MultiPolygon", coordinates = list(list(sq(80, -20, 100, 0)),
                list(sq(0, -20, 20, 0))))))), auto_unbox = TRUE, digits = NA), f)
    f
}
holed_cells <- c("cell_001", "cell_002", "cell_003", "cell_004", "cell_011", "cell_014",
                 "cell_021", "cell_024", "cell_031", "cell_032", "cell_033", "cell_034")
two_cells   <- c("cell_081", "cell_082", "cell_091", "cell_092", "cell_089", "cell_090",
                 "cell_099", "cell_100")

test_that("a GeoJSON file's polygons are imported as annotations, holes and parts kept", {
    fx <- lens_fixture()
    v  <- launch_lens(fx$gpoints, fx$gpolygons, open = FALSE)
    on.exit(v$close(), add = TRUE)
    br <- lens_browser(v$url, width = 900, height = 700)
    on.exit(br$close(), add = TRUE)
    expect_true(pump_until(function() v$connected()))
    expect_true(browser_wait(br, "!!document.querySelector('.r-status.connected')"))
    f <- annot_geojson()

    expect_identical(v$import_annotations(f), c("holed", "two"))
    expect_identical(names(v$annotations), c("holed", "two"))
    expect_identical(jsonlite::fromJSON(v$annotations[["two"]])$geometry$type, "MultiPolygon")
    expect_true(browser_wait(br,
        "window.__giottolens.store.getState().annotations.map(a => a.polys.length).join() === '1,2'"))

    # Selected from R and from the row's button: the same cells, the hole left out
    v$select_annotation("holed")
    expect_true(setequal(v$selection, holed_cells))
    v$select_annotation("two", op = "add")
    expect_true(setequal(v$selection, c(holed_cells, two_cells)))
    v$select(NULL)
    tray_show(br, "annotations")
    expect_true(browser_wait(br, "document.querySelectorAll('.annot-row-sel').length === 2"))
    br$js("document.querySelectorAll('.annot-row-sel')[0].dispatchEvent(new MouseEvent('click', { bubbles: true }))")
    expect_true(pump_until(function() setequal(v$selection, holed_cells)))

    # Names taken: refused, then replaced
    expect_error(v$import_annotations(f), "annotation names taken: holed, two; overwrite = TRUE")
    v$import_annotations(f, overwrite = TRUE)
    expect_true(pump_until(function() identical(names(v$annotations), c("holed", "two"))))
    expect_identical(br$js("window.__giottolens.store.getState().annotations.length"), 2L)

    # Shapes over no cells: imported, with a warning
    far <- tempfile(fileext = ".geojson")
    writeLines(paste0('{"type":"FeatureCollection","features":[{"type":"Feature",',
        '"properties":{"name":"far"},"geometry":{"type":"Polygon","coordinates":',
        '[[[5000,5000],[5010,5000],[5010,5010],[5000,5010],[5000,5000]]]}}]}'), far)
    expect_warning(v$import_annotations(far), "do not overlap any cells; check the coordinate space")
    expect_true(pump_until(function() "far" %in% names(v$annotations)))
    expect_no_browser_errors(br)
})

test_that("the import and export windows read and write files, asking before replacing", {
    fx <- lens_fixture()
    v  <- launch_lens(fx$gpoints, fx$gpolygons, open = FALSE)
    on.exit(v$close(), add = TRUE)
    br <- lens_browser(v$url, width = 1000, height = 800)
    on.exit(br$close(), add = TRUE)
    expect_true(pump_until(function() v$connected()))
    expect_true(browser_wait(br, "!!document.querySelector('.r-status.connected')"))
    f <- annot_geojson()
    picked <- NULL
    withr::local_options(GiottoLens.dialog = function(kind, caption, path) picked)

    tray_show(br, "annotations")
    shown <- "getComputedStyle(document.querySelector('.annot-import-details')).display !== 'none'"
    # The window opens with no file; the file is chosen from it
    open_window <- function() {
        br$js("document.querySelector('.annot-import').click()")
        expect_true(browser_wait(br, "!!document.querySelector('.annot-import-dialog')"))
        expect_false(br$js(shown))
        expect_true(br$js("document.querySelector('.annot-import-dialog .start-btn.primary').disabled"))
    }
    choose <- function(path) {
        picked <<- path
        br$js("document.querySelector('.annot-file .start-btn').click()")
    }
    button <- function() br$js("document.querySelector('.annot-import-dialog .start-btn.primary').textContent")
    open_window()
    # A cancelled dialog leaves it empty
    choose(NULL)
    expect_true(browser_wait(br, "!document.querySelector('.annot-file .start-btn').disabled"))
    expect_false(br$js(shown))
    choose(f)
    expect_true(browser_wait(br, shown))
    # Coordinates as in the data, as suggested; names from `name`
    expect_identical(br$js("document.querySelector('.annot-import-dialog select').value"), "data")
    expect_identical(button(), "Import 2")
    # Laid out, not covered: the preview does not sit over the controls
    expect_true(br$js("(() => { const b = document.querySelector('.annot-import-dialog .start-btn.primary');
        const r = b.getBoundingClientRect();
        return document.elementFromPoint(r.x + r.width / 2, r.y + r.height / 2) === b &&
          getComputedStyle(document.querySelector('.annot-preview')).position === 'static'; })()"))
    br$js("document.querySelector('.annot-import-dialog .start-btn.primary').click()")
    expect_true(pump_until(function() identical(names(v$annotations), c("holed", "two"))))
    expect_true(browser_wait(br, "!document.querySelector('.annot-import-dialog')"))

    # Again, from a GeoPackage of the same shapes: both names taken, the
    # button waits for the tick
    gpkg <- withr::local_tempfile(fileext = ".gpkg")
    terra::writeVector(terra::vect(f), gpkg)
    open_window()
    choose(gpkg)
    expect_true(browser_wait(br, shown))
    expect_identical(button(), "Overwrite 2")
    expect_true(br$js("document.querySelector('.annot-import-dialog .start-btn.primary').disabled"))
    br$js("(() => { const c = document.querySelector('.annot-taken input'); c.checked = true;
        c.dispatchEvent(new Event('change')); })()")
    expect_false(br$js("document.querySelector('.annot-import-dialog .start-btn.primary').disabled"))
    br$js("document.querySelector('.annot-import-dialog .start-btn.primary').click()")
    expect_true(browser_wait(br, "!document.querySelector('.annot-import-dialog')"))
    expect_identical(br$js("window.__giottolens.store.getState().annotations.length"), 2L)
    expect_identical(br$js("document.querySelector('.annot-count').textContent"), "2 annotations")

    # Export from the footer: R's save dialog (stubbed; it does not ask about
    # a file there), the extension added, the file written
    out <- file.path(withr::local_tempdir(), "out")
    picked <- out
    save <- "document.querySelector('.annot-export-dialog .start-btn.primary')"
    status <- "document.querySelector('.annot-export-dialog .start-status').textContent"
    br$js("document.querySelector('.annot-export').click()")
    expect_true(browser_wait(br, "!!document.querySelector('.annot-export-dialog')"))
    expect_identical(br$js(paste0(save, ".textContent")), "Save 2…")
    br$js(paste0(save, ".click()"))
    expect_true(browser_wait(br, paste0(status, ".startsWith('Saved 2')")))
    gj <- paste0(out, ".geojson")
    expect_identical(vapply(jsonlite::read_json(gj)$features, function(f) f$properties$name, ""),
        c("holed", "two"))
    # Again: the file is there; it is replaced only after the tick
    br$js(paste0(save, ".click()"))
    expect_true(browser_wait(br, paste0(save, ".textContent === 'Replace'")))
    expect_true(br$js(paste0(save, ".disabled")))
    br$js("(() => { const c = document.querySelector('.annot-export-dialog .annot-taken input');
        c.checked = true; c.dispatchEvent(new Event('change')); })()")
    br$js(paste0(save, ".click()"))
    expect_true(browser_wait(br, paste0(status, ".startsWith('Saved 2')")))
    br$js("document.querySelector('.annot-export-dialog .start-close').click()")

    # The same from R, as a GeoPackage, read back with holes and parts
    gp <- file.path(dirname(out), "out.gpkg")
    v$export_annotations(gp, names = "holed")
    expect_error(v$export_annotations(gp), "exists")
    i <- v$inspect_annotations(gp, coords = "data")
    expect_identical(i$features[[1]]$name, "holed")
    expect_identical(lengths(i$features[[1]]$polys), 2L)
    expect_error(v$export_annotations(gp, names = "nope", overwrite = TRUE), "no annotation 'nope'")
    expect_no_browser_errors(br)
})
