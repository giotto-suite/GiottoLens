# Recent projects and preferences go to files of the test run, not the user's data directory
options(GiottoLens.recent_projects = tempfile("recent_", fileext = ".json"),
    GiottoLens.preferences_file = file.path(tempdir(), "lens-test-preferences.json"))
