# 0049. A new project is removed unless its import finishes, and only if nothing else is in it

- **Status:** Proposed
- **Date:** 2026-12-28
- **Supersedes:** —
- **Superseded by:** —

## Context

An import into a new folder makes the project first. One that did not finish left the folder,
and the next try was refused: a new project's folder must be empty. The import's own process
removed it after an error, but Stop and a crash end that process before it can. That removal
also deleted whatever the folder held by then, so a snapshot another R session had saved in it
meanwhile would have gone too.

## Decision

**The viewer removes it, not the import's process**, after any end but "done": an error, Stop,
a crash, or the viewer closed. It waits for the process to exit first
(`.job_when_exited()`), so nothing is written after, and only then answers the page. A
combine's parts (adr/0047) are removed the same way.

**Only what the import can be shown to have made is removed.** `.jw_import()` marks the project
with a file holding the import's token, and deletes the mark once its snapshot is saved.
`.import_undo_refused()` keeps the project whole when

- it holds any snapshot, the import's own included,
- it holds anything an import does not write (`.import_entries`), or
- the mark is missing or another import's.

Entries are deleted by name, and the folder only if the import made it and it is empty by then.
A project kept is reported with the reason. A leftover folder is the worst case, not lost work.

**A project being made takes no other import:** the mark holds the process ID, and
`.import_project_check()` refuses while that process runs.

**Stop ends a process that does not answer it.** R takes an interrupt only between calls that
allow one; a job in a worker of its own that is still running 3 s after is killed.

## Consequences

- A project that was there is never removed. What a stopped import wrote in it stays, for
  `sourcePrune()`.
- Stopping a 3.3 GB Xenium import after 25 s removed 481 MB in 0.3 s; its processes had exited
  and nothing was written after.
- If R itself is killed during an import, the folder stays, marked.
- Files another R session writes into a project being made are kept only once they are a
  snapshot, or stand outside the folders an import writes.
- A folder GiottoDisk adds to its projects must be added to `.import_entries`; until then
  projects are kept rather than removed, and `test-import-undo.R` fails.

## Alternatives considered

- **Handling the interrupt in the import's process:** does nothing for a crash or a kill.
- **Allowing an import into a folder an earlier one left:** the project page would list a
  project with nothing in it, and the disk space would not come back.

## References

adr/0025, adr/0035, adr/0038, adr/0047; `.import_undo_project()` in `R/import.R`,
`.job_when_exited()` in `R/jobs.R`, `end_import()` in `R/viewer.R`.
