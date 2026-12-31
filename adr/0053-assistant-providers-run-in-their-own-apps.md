# 0053. ChatGPT and Gemini join Claude, each in its company's own app, locked to the viewer's tools

- **Status:** Proposed
- **Date:** 2026-12-30
- **Supersedes:** — (extends [0051](0051-assistant-is-headless-claude-code-driving-the-r-api.md))
- **Superseded by:** —

## Context

The assistant ran only Claude. Users with a ChatGPT or Google account asked to use it, signing in
as they do for Claude rather than with an API key.

A subscription sign-in works only in the company's own software. OpenAI documents
`codex app-server` for use inside other programs. Google does not allow its Antigravity sign-in
to be used by other software, but does allow running its unmodified CLI without its own
interface. Both CLIs are coding agents, with a shell, file editing and web access.

Measured 2026-12-30, codex-cli 0.180.0 and agy 1.6.6, against a stand-in model that tried to use
the apps' own tools:

| | by default | as started here |
|---|---|---|
| Codex | shell, patches, web, images, sub-agents, plugins | the viewer's tools, a clock, a question to the user (declined), MCP resource readers |
| Antigravity | 18 tools of its own | the viewer's tools, MCP resource readers, the list of its own tasks |

- Codex's `apply_patch` is not a feature that can be turned off. It comes from the model list, so
  the app is given a copy of its own list without it. The read-only sandbox refuses it as well.
- Antigravity reports a tool it does not have as begun, then refused about 1 ms later.
- No file was made or read by any attempt, and the user's own servers and rules were not loaded.

## Decision

- `.assistant_providers()` describes each provider; an `AssistantBackend` runs its app and turns
  its output into one set of events. The tools, their endpoint, the turns, the saved chats and
  the panel are the same for all.
- Codex runs as `codex app-server` (JSON-RPC over stdio) with its own `CODEX_HOME`. Antigravity
  runs with stream-json both ways and a settings folder made for the viewer.
- The lock-down is a condition: an app older than the version checked is refused, a chat does not
  start when Codex's model list cannot be changed, and an app that uses a tool of its own is
  stopped. `test-assistant-lockdown.R` repeats the check with the real apps where installed.
- The options are one section of the preferences, with the provider in a list, so that more can
  be added; what a provider needs is shown only when missing.
- Each company has its own data notice. A conversation is never passed to another provider.
- GiottoLens runs the app's own login. For R on another computer it passes on the link and code
  the app gives, to the window or call that asked only: Codex's `chatgptDeviceCode` login
  (app-server), and `agy login --no-browser`, which takes the code back on its standard input.
  Which computer the user sits at cannot be told from R (a tunnel looks local), so the page
  always uses these, which work from any. ChatGPT needs device code login turned on in the
  account; `lens_assistant_setup(sign_in = TRUE)`, at R's computer, does not.

## Consequences

- Two more apps whose output can change with an update. The stand-ins in `helper-assistant.R`
  test this side only; the lock-down test and a real chat test the apps.
- A later version may add a tool this does not turn off. Stopping the app can come after the tool
  ran. A maximum version was not set: the apps update themselves, and it would break the
  assistant with each update.
- Antigravity has no message to stop an answer: the app is ended, and the next message goes on
  with the same conversation.
- Gemini's sign-in is shared with the user's own `agy`.

## Alternatives considered

- **API keys through `ellmer`.** Works for these and for university gateways and local models, but
  not with a subscription. To be added as further backends.
- **The Gemini CLI.** Now kept for organizations with Gemini Code Assist, and for API keys.
- **Reusing the CLIs' sign-in from R.** Against Google's terms.
