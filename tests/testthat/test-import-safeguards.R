# What keeps a failed import from blocking the next: disk space checked
# first, a full disk said plainly (a new project removed: test-import-undo.R)

test_that("the free space of a folder's disk is read, also for a folder not made yet", {
    skip_on_os("windows")
    free <- .free_bytes(tempdir())
    expect_true(is.numeric(free) && !is.na(free) && free > 0)
    # (other processes write to it meanwhile)
    expect_equal(.free_bytes(file.path(tempdir(), "not", "made")), free, tolerance = 0.05)
})

test_that("an import is refused when its disk has too little space, with sizes", {
    d <- tempfile("ds")
    dir.create(d)
    writeBin(raw(4000), file.path(d, "a.bin"))
    expect_identical(.dir_bytes(d), 4000)
    local_mocked_bindings(.free_bytes = function(path) 5000)
    expect_error(.import_space_check(d, "/p/proj", "t"),
        "not enough disk space for .*needs about 6 KB and 5 KB is free where /p/proj is")
    local_mocked_bindings(.free_bytes = function(path) 7000)
    expect_silent(.import_space_check(d, "/p/proj", "t"))
    # where the space cannot be told, the import runs
    local_mocked_bindings(.free_bytes = function(path) NA_real_)
    expect_silent(.import_space_check(d, "/p/proj", "t"))
})

test_that("a full disk is said plainly; other errors are left as they are", {
    local_mocked_bindings(.free_bytes = function(path) 2 * 1024^3)
    m <- .disk_full_message("write failed: No space left on device", "/p/proj")
    expect_match(m, "^the disk is full \\(2.0 GB free where /p/proj is\\)")
    expect_match(m, "No space left on device$")
    expect_identical(.disk_full_message("unused argument", "/p"), "unused argument")
    expect_null(.disk_full_message(NULL, "/p"))
})
