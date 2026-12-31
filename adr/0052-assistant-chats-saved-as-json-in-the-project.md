# 0052. Assistant chats are saved as JSON in the project, shown read-only

- **Status:** Proposed
- **Date:** 2026-12-10
- **Supersedes:** —
- **Superseded by:** —

## Context

The assistant's conversation (adr/0051) lived only in `LensAssistant`'s memory. "New chat",
`chat_reset()`, closing the viewer or quitting R lost it, and the CLI kept no copy
(`--no-session-persistence`). Users asked to be able to go back to earlier chats: what was
asked, what Claude found, and the R code each step ran.

A chat holds summaries of the data: column names, categories, counts, marker genes. Where
it is kept decides who else can read it.

## Decision

`LensAssistant` saves each conversation as one JSON file, `<id>.json`, written whole after
each message and turn, before a reset and on close. The folder is `lens/chats/` in the
project of the object shown, beside the saves (adr/0026). For an object not in a project, it
is `chats/` in `tools::R_user_dir("GiottoLens", "data")` (option `GiottoLens.chat_dir`). The
folder is fixed when the chat starts, so a chat stays in one place if the viewer opens
another project.

GiottoLens keeps chats on this machine and sends them nowhere. Whether they go further is the
user's choice of where the project folder lives (synced, shared or not), as with saves.

A saved chat is shown, not continued. `viewer$chats()`, `chat_history(id)` and
`chat_delete(id)`, and the panel's "chats" list, read and delete them. Opening one shows it
read-only and leaves the conversation under way alone.

Chat files are read as the project's other files are (adr/0033): never through a link, the
id checked against its pattern, each field checked, and turns shown as text.

## Consequences

- A chat started in a project shows up wherever the project is opened, by anyone who can
  read the folder. SECURITY.md says so.
- Old chats cannot be continued with Claude's memory of them. Doing that needs the CLI's
  own transcript (dropping `--no-session-persistence`, keeping `session_id`, `--resume`),
  which writes another copy of the chat under `~/.claude/projects/`. Revisit if users want it.
- A failed write (a read-only project, a link) does not stop the chat: the page is told
  (`save_error`, "not saved" in the panel's footer) and R prints nothing.
- Listing reads every chat file whole. Fine for hundreds of chats; past that, keep an index.
- The files are JSON (no `saveRDS()`), like the rest of `lens/`, and the save listing skips
  `lens/chats/` because it holds no `bundle.json`.

## Alternatives considered

- **One folder per user for every chat.** Simpler, but a project's chats would not travel with
  it, and chats about different datasets would mix. Kept only for objects not in a project.
- **Inside each save's bundle.** A chat would then exist only once saved, and the working
  bundle is deleted by `close(discard = TRUE)`. A chat is not part of the view's state.
- **Continue old chats with `--resume`.** See Consequences: a second copy outside the
  project, and the conversation could drift from what the viewer now shows.

## References

- `R/assistant.R` (`.write_chat()`, `.read_chat()`, `.list_chats()`, `.delete_chat()`,
  `LensAssistant$save_chat()`), `R/viewer.R` (`chats()`, `chat_history(id)`,
  `chat_delete()`, private `chat_folder()`, the `chats`, `chat`, `chat_delete` asks),
  `inst/viewer-src/panels/assistant.ts`, `assistant-model.ts`.
- Tests: `tests/testthat/test-assistant.R` (saved chats), `test-e2e-assistant.R`,
  `inst/viewer-src/test/panels/assistant-model.test.ts`.
