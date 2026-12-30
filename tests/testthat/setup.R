# Recent projects, preferences and chats go to files of the test run, not the user's data directory.
# The assistant's data notice counts as accepted (its own tests turn this off).
options(GiottoLens.recent_projects = tempfile("recent_", fileext = ".json"),
    GiottoLens.preferences_file = file.path(tempdir(), "lens-test-preferences.json"),
    GiottoLens.chat_dir = tempfile("chats_"),
    GiottoLens.assistant_accept = TRUE)
