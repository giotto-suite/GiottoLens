# 0054. Local models through Ollama: R holds the conversation and runs the tools

- **Status:** Proposed
- **Date:** 2026-12-30
- **Supersedes:** — (extends [0053](0053-assistant-providers-run-in-their-own-apps.md))
- **Superseded by:** —

## Context

Some data may not leave the computer or the institution, which rules out Claude, ChatGPT and
Gemini. Ollama runs open models locally, with an HTTP API that supports tool calls. It is a server,
not an agent: it keeps no conversation and runs no tools.

Its list of models can also hold "cloud" models, which run on Ollama's servers.

Measured 2026-12-30 (Ollama 0.40.23, `qwen3.5:4b`, Apple M5 Pro, 64 GB), with the viewer's prompt
and its 30 tools:

| | |
|---|---|
| Prompt and tools | 4,464 tokens |
| First reply, model not loaded / loaded | 6.2 s / 1.4 s |
| Memory, 32,768-token context | 4.3 GB |

It called the right tools for "colour by cluster and select cluster b", described a screenshot, and
went on after being stopped. Ollama's default context is 4,096 tokens on computers with less than
24 GB of video memory: less than the prompt and tools.

## Decision

- `OllamaBackend` (`R/assistant-ollama.R`) is a backend like the others, without an app: it streams
  `POST /api/chat` with the curl package's asynchronous requests, on later() turns, and calls the
  tools in R. The tools' MCP endpoint is not opened.
- Nothing leaves the computer, so there is no account and no data notice. This holds because the
  address must be a loopback one, no proxy is used, redirects are not followed, and models with a
  `remote_host` (or named `cloud`) are neither offered nor accepted by name.
- The context is set on each request: 32,768 tokens, or option `GiottoLens.ollama_context`.
- A model can be downloaded from the options (`POST /api/pull`): the one step that uses the network,
  done by the Ollama server, and it sends the model's name only.
- An answer makes at most 40 requests, since a small model can call tools without end.

## Consequences

- Small models are less reliable than the companies'. The multi-step workflow analyses were not
  tried with one.
- A chat longer than the context loses its beginning: Ollama drops the oldest messages.
- Ollama on another computer of the same network is refused. An SSH tunnel makes it a loopback
  address, and then the data goes to that computer, by the user's own doing.
- An Ollama that passes requests on without saying so in its list cannot be detected.

## Alternatives considered

- **`codex --oss`**, which can use Ollama: needs the Codex CLI, and its lock-down, for nothing the
  server does not give.
- **`ellmer`.** One more dependency, and its own chat loop beside the one here. Still an option for
  API keys and gateways.
- **Allowing any address, with a notice naming it.** To be added if asked for.
