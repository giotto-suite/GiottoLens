# 0051. The assistant is headless Claude Code driving the R API through an MCP endpoint

- **Status:** Proposed
- **Date:** 2026-12-08, revised 2026-12-30
- **Supersedes:** —
- **Superseded by:** —

Extended by [0053](0053-assistant-providers-run-in-their-own-apps.md): ChatGPT and Gemini, through the same tools.

## Context

The goal is to let a user ask Claude, from inside the viewer, to change what it shows ("colour by
cluster, select the B cells and zoom to them") and to answer questions about the data. The
`LensViewer` methods are already the agent API (AGENTS.md "R API"). Agents outside the viewer
can already drive it: the Positron MCP server, or GiottoAgent's MCP server, run R code in the
session. What was missing is the other direction: a chat in the page that sends prompts to a
model and runs the tool loop.

Constraints at the time:

- **Who pays.** The machine the prototype was built on had no `ANTHROPIC_API_KEY` and no
  `ant` CLI, but had the Claude Code CLI signed in to a subscription. GiottoEvals
  (`giotto-suite/GiottoEvals`, `R/claude_code.R`) already drives `claude -p` as its
  subscription-billed solver.
- **No R SDK.** There is no official Claude SDK for R; the Messages API would be raw HTTP
  from R (httr2/nanonext), with the tool loop, streaming and refusal handling written here.
- **One persistent process works.** Measured 2026-12-08 (CLI 2.1.339): `claude -p
  --input-format stream-json --output-format stream-json --include-partial-messages` keeps
  the conversation across messages written to stdin, streams text deltas, and answers a
  short turn in ~0.7 s once started. A viewer request with five tool calls (list columns,
  column values, colour, select, zoom) took 6 s end to end, with the right count.
- **Lock-down flags.** `--safe-mode` drops servers given by `--mcp-config` (the CLI reported
  `mcp_servers: []`); `--restricted --setting-sources "" --strict-mcp-config --tools ""`
  keeps the given server and nothing else (`tools` listed exactly the 17 viewer tools).
- **Main-thread tools.** Tools need the viewer's private state and some ask the page and wait
  (`describe()`, `screenshot()` use `request()`, which pumps `later::run_now()`). A nested
  `run_now()` inside a `later` callback was checked to work.
- **GiottoAgent** is an MCP server for outside IDEs that runs code through
  `rstudioapi::sendToConsole()` on a giotto object in the global environment. Its
  knowledge base (`giotto_functions.duckdb`, TF-IDF lookup) is the part worth reusing, but
  its lookup functions are not exported and keep their state in `.GlobalEnv`.

## Decision

The viewer's assistant runs headless Claude Code (`claude -p`, the user's own sign-in), one
process per viewer for the conversation, started on first use, reading and writing
stream-json. Its tools are a fixed list of `LensViewer` calls (`.lens_assistant_tools()`)
served by the viewer's own httpuv server as an MCP endpoint (Streamable HTTP, JSON
responses) at `/lens/<token>/mcp/<secret>`, where `<secret>` is random per CLI start and held
only by the CLI's config file (mode 0600). The CLI gets no built-in tools, no other MCP
servers and none of the user's or a project's settings. Tool calls run on R's main thread on a
`later` turn, answered by a promise. R holds the conversation; the page's Assistant panel
(left tray) and `viewer$chat()` are two views of it. Each tool call records the R code it ran.

The assistant changes the data only through the viewer's workflow (adr/0021, adr/0050): tools
that read the step library, add, set, remove and run steps, and read their results. There is
one workflow, shared with the user, so what Claude ran is a chain of steps in the Workflow panel
that the user can inspect, edit and rerun. Results are viewer columns beside the object's own,
kept by saves; `viewer$workflow()$gobject()` gives the updated object. Guides
(`inst/assistant/skills/`, read by the `analysis_guide` tool) say which steps an analysis takes
and which parameters matter; they are read when needed rather than sent with every message. A
tool that starts steps answers with a promise, polled with `later`, and stops waiting when the
user stops the turn.

Nothing is sent to Claude until the user accepts a data notice: what they type and what the
tools return leave the machine for Anthropic. The Assistant panel opens its options (the
preferences' Assistant section) the first time it is shown before that, listing what is missing (processx, which it can install
as a job; the CLI and whether it is signed in), the model (Opus, Sonnet or Haiku, a
preference) and the notice; `lens_assistant_setup()` is the same in R. Acceptance is a
preference holding the notice's version, so a changed notice is asked again. The sign-in is
shown but does not block: the CLI cannot always tell (an API key, a cloud provider), and an
unsigned CLI's first answer is turned into what to do.

## Consequences

- It needs the Claude Code CLI on the machine running R, signed in, and the processx package.
  Without them the panel says why and `chat()` errors; nothing else changes.
- Nothing here uses `rstudioapi`: it works the same from Positron, RStudio or a terminal.
- The tools are curated, not free-form R: Claude can only do what a tool exposes, and every
  call maps to a public method, so what it did can be redone from R (`chat_history()$code`).
  A new user-facing capability that Claude should use needs a tool entry as well as a method.
- The endpoint is a second way in besides the WebSocket and does not go through the
  one-window rule (adr/0028); its secret, never sent to a page, is what guards it, and it
  exists only while the CLI runs. Requests carrying an `Origin` header (browsers) are refused.
- Data leaves the machine: tool results (column names, categories, counts, summaries,
  screenshots) go to Anthropic under the user's Claude account. SECURITY.md says so.
- Cost and limits are the user's subscription's. `total_cost_usd` is shown per turn but is
  notional under a subscription.
- The CLI brings its own agent loop; GiottoLens does not control retries, context or the model
  beyond `--model` / `--effort` (options `GiottoLens.assistant_model`, `..._effort`).
- The first real use (2026-12-09, a 209,467-cell breast cancer Xenium object) asked to
  re-cluster and label cell types; without analysis tools Claude profiled 24 clusters with
  about 30 tool calls and could only hand back R code. That led to tools driving the Analysis
  panel, and to `marker_table`, `pull_genes` pulling the genes it finds, and a header on
  `summarise_by`. When the panel was removed (adr/0050) those tools were replaced by the
  workflow's, before either was released.
- Claude can only use library steps. What has none (scoring a gene list, interaction-changed
  genes, ligand-receptor tests) it must decline; steps of Giotto code are a later decision.
- Steps on a large object take minutes, during which a tool call is open. R and the page stay
  responsive, but a stop stops only the waiting.
- Revisit when GiottoLens should work for users without Claude Code: add a Messages API backend
  behind the same tool list and MCP-free tool calls; or when GiottoAgent exports a knowledge
  base lookup that does not use `.GlobalEnv`, to add Giotto function lookup tools.

## Alternatives considered

- **Messages API from R (httr2 or nanonext)** — no key on the target machine, and the tool
  loop, streaming, refusals and caching would be written in R with no SDK. The natural second
  backend, behind the same tools.
- **The loop in the browser (TypeScript SDK)** — puts an API key in the page and moves tool
  dispatch away from R, against "the R API is the agent API".
- **Free-form R evaluation as the one tool** (as GiottoAgent and the Positron MCP do) —
  flexible, but nothing maps to a method, a regex block list is not a safeguard, and in
  GiottoLens it would act on a different copy of the object than the viewer shows (the object
  lives in the jobs daemon, adr/0025).
- **A `run_r` tool approved block by block in the panel** (for the data-changing requests) —
  covers what no tool does, but the code runs on the session's copy of the object, not the
  daemon's (adr/0025), so the viewer must reload it; and approval of each block shifts
  safety onto the user. The workflow's steps cover the common analyses; the choice was the
  user's (2026-12-09).
- **A new `claude -p` per message with `--resume`** — a few seconds of start-up per message;
  the persistent stream-json process avoids it.
- **GiottoAgent as the server** — it targets outside IDEs through `rstudioapi`, and runs code
  on a global-environment object; its knowledge base is the reusable part (see Context).

## References

- `R/assistant.R` (tools, MCP endpoint, `LensAssistant`), `R/server.R` (route),
  `R/workflow.R` (`.LensWorkflow`), `inst/assistant/skills/` (guides),
  `R/viewer.R` (`chat()`, `chat_history()`, `chat_reset()`, `columns()`, `assistant_*`),
  `inst/viewer-src/panels/assistant.ts`, `assistant-model.ts`.
- Tests: `tests/testthat/test-assistant.R`, `test-e2e-assistant.R` (a stand-in CLI,
  `helper-assistant.R`), `inst/viewer-src/test/panels/assistant-model.test.ts`.
- GiottoEvals `R/claude_code.R` (headless solver); GiottoAgent `R/addin.R` (knowledge base).
