# 0038. A workflow's offers are kept until something changes; a step is not made twice up the stack

- **Status:** Proposed
- **Date:** 2026-12-09
- **Supersedes:** —
- **Superseded by:** —

## Context

With workflow tabs, each workflow can read other workflows' outputs. To plan workflow T,
`.LensWorkflowSet`'s `sources_for(T)` asks every other workflow for its `offers()`. Each of
those plans itself, which asks every workflow not yet being planned, and so on. Planning one of
n workflows therefore plans the others once for every order of them, which grows as (n−1)!.

Plans are made on every `steps()`, `state()`, `done()` and page update, and between steps.

Measured on a 209,467-cell Xenium object with 7 tabs (2026-12-09):

- one `steps()` call on a 2-step tab took 4.0 s and computed 10,766 key hashes;
- an assistant-run step that took 5.2 s in the jobs process kept the session busy for 117 s;
- a 1.1 s step took 654 s.

On the test fixture, `steps()` on each of 7 tabs took 70.6 s per pass (13,692 `offers()`
calls).

Making the memo exposed a second problem. Two workflows that both normalize each read the
other's newest `normalized` output. Running one as the other's source recurses: in the tabs
test, `run_source()` went about 1,150 levels deep. It finished only because it stayed within R's
stack.

## Decision

- **Offers kept.** The set keeps each workflow's offers by the workflows left out of them (those
  being planned), so the memo is exact for every nested plan.
  - The memo resets when the set's `epoch` moves. The epoch moves when any workflow reports a
    change (`changed()`), when the set notifies, and on `invalidate()`. The viewer calls
    `invalidate()` when saved selections change, because steps read selections by their rules.
  - It also resets when any workflow's `stamp()` changes. The stamp covers the keys of the
    workflow's results, errors, held objects and undeclared writes, which a synchronous `run()`
    changes before it reports anything.
  - The outermost plan checks the epoch and stamps; a plan changes nothing.
- **No step made twice up the stack.** `run_source()` keeps the (workflow, step) pairs it is
  running for other workflows. A pair already on that stack is not run again, so the step that
  needed it is left with its input not made, which it already reports.

## Consequences

- Measured on the test fixture (`steps()` on each tab):

  | | Before | After |
  |---|---|---|
  | 4 tabs | 0.45 s per pass, 60 `offers()` | 0.03 s |
  | 7 tabs, first pass after a change | 70.6 s, 13,692 `offers()` | 2.4 s, 441 `offers()` |
  | 7 tabs, until the next change | 78 s | 0.05 s, 0 `offers()` |

  A change still costs at most n·(2^(n−1)−1) plans: 441 for 7 tabs, 186 for 6.
- The memo is only as fresh as its inputs. Anything new a plan reads (outside the workflows'
  state and the saved selections) must move the epoch or be part of `stamp()`.
- A cycle between workflows' outputs now ends at once with "its input could not be made"
  instead of recursing. Which output a workflow reads (the newest of a name, across tabs) is
  unchanged.

## Alternatives considered

- **Keep offers only for the length of one outermost plan.** This is exact and needs no
  invalidation, but every call still pays the full 441 plans (2.4 s for 7 tabs).
- **Keep each workflow's offers regardless of which workflows are left out.** This is not
  exact: offers made while a third workflow was being planned lack the outputs that depend on
  it, which the outermost workflow may read.
- **Plan workflows in dependency order.** This would remove the search entirely. But which
  workflow a step reads from is decided during planning (the newest output of a name), so the
  order is not known beforehand.

## References

- `R/workflow-set.R` (`sources_for()`, `invalidate()`, `run_source()`, `changed()`, `notify()`),
  `R/workflow.R` (`stamp()`), `R/viewer.R` (`send_saved()`).
- Tests: `tests/testthat/test-workflow.R` ("a workflow's offers are kept until something
  changes, not made along every order of the tabs"; "workflows take other workflows' outputs as
  inputs, made there first").
