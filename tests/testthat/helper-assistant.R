# A stand-in for the Claude Code CLI, for the assistant's tests (R/assistant.R):
# it reads stream-json from stdin and writes it to stdout as `claude -p` does,
# and calls the viewer's MCP endpoint from its --mcp-config file. A message
# "tool:<name> <json args>" makes it call that tool and answer with the tool's
# text; any other message is echoed back. Needs the curl and processx packages.
fake_claude <- local({
    bin <- NULL
    function() {
        testthat::skip_if_not_installed("processx")
        testthat::skip_if_not_installed("curl")
        if (!is.null(bin) && file.exists(bin)) return(bin)
        dir <- tempfile("fake_claude_")
        dir.create(dir)
        script <- file.path(dir, "fake.R")
        writeLines(c(
            sprintf('.libPaths(c(%s))', paste(encodeString(.libPaths(), quote = '"'), collapse = ", ")),
            'args <- commandArgs(TRUE)',
            # `claude --version` and `claude auth status` (the setup's checks);
            # FAKE_CLAUDE_SIGNED_IN=false says it is not signed in, exiting 1 as
            # the real one does
            'if (identical(args, "--version")) { cat("9.9.9 (Claude Code)\\n"); quit(save = "no") }',
            'if (identical(args, c("auth", "status"))) {',
            '    on <- !identical(Sys.getenv("FAKE_CLAUDE_SIGNED_IN"), "false")',
            '    cat(jsonlite::toJSON(list(loggedIn = on, authMethod = if (on) "claude.ai" else "none",',
            '        email = "someone@example.org"), auto_unbox = TRUE), "\\n")',
            '    quit(save = "no", status = if (on) 0L else 1L)',
            '}',
            'cfg <- jsonlite::read_json(args[which(args == "--mcp-config") + 1L])',
            'url <- cfg$mcpServers[[1L]]$url',
            'out <- function(x) { cat(jsonlite::toJSON(x, auto_unbox = TRUE, null = "null"), "\\n", sep = ""); flush(stdout()) }',
            'rpc <- function(method, params = list(), id = 1L) {',
            '    h <- curl::new_handle(postfields = as.character(jsonlite::toJSON(list(jsonrpc = "2.0",',
            '        id = id, method = method, params = params), auto_unbox = TRUE)))',
            '    curl::handle_setheaders(h, "Content-Type" = "application/json")',
            '    jsonlite::fromJSON(rawToChar(curl::curl_fetch_memory(url, h)$content), simplifyVector = FALSE)',
            '}',
            'invisible(rpc("initialize", list(protocolVersion = "2025-06-18")))',
            'con <- file("stdin", "r")',
            'n <- 0L',
            'while (length(line <- readLines(con, n = 1L)) > 0L) {',
            '    msg <- jsonlite::fromJSON(line, simplifyVector = FALSE)',
            '    if (!identical(msg$type, "user")) next',
            '    out(list(type = "system", subtype = "init", model = "fake-model"))',
            '    text <- msg$message$content',
            # What the real CLI answers when it is not signed in
            '    if (identical(text, "signed out")) {',
            '        out(list(type = "result", subtype = "success", is_error = TRUE,',
            '            result = "Not logged in \\u00b7 Please run /login", total_cost_usd = 0, duration_ms = 1))',
            '        next',
            '    }',
            '    reply <- paste("you said:", text)',
            '    if (startsWith(text, "tool:")) {',
            '        n <- n + 1L',
            '        m <- regmatches(text, regexec("^tool:(\\\\S+)\\\\s*(.*)$", text))[[1L]]',
            '        input <- if (nzchar(m[3L])) jsonlite::fromJSON(m[3L], simplifyVector = FALSE) else structure(list(), names = character())',
            '        id <- paste0("toolu_", n)',
            '        out(list(type = "assistant", message = list(role = "assistant", content = list(',
            '            list(type = "tool_use", id = id, name = paste0("mcp__giottolens__", m[2L]), input = input)))))',
            '        r <- rpc("tools/call", list(name = m[2L], arguments = input), id = n + 1L)$result',
            '        txt <- r$content[[1L]]$text',
            '        out(list(type = "user", message = list(role = "user", content = list(',
            '            list(type = "tool_result", tool_use_id = id, is_error = isTRUE(r$isError),',
            '                content = list(list(type = "text", text = txt)))))))',
            '        reply <- paste("tool said:", txt)',
            '    }',
            '    out(list(type = "stream_event", event = list(type = "content_block_start",',
            '        content_block = list(type = "text", text = ""))))',
            '    for (piece in c(substr(reply, 1L, 5L), substring(reply, 6L)))',
            '        out(list(type = "stream_event", event = list(type = "content_block_delta",',
            '            delta = list(type = "text_delta", text = piece))))',
            '    out(list(type = "result", subtype = "success", is_error = FALSE, result = reply,',
            '        total_cost_usd = 0, duration_ms = 1))',
            '}'), script)
        bin <<- file.path(dir, "claude")
        writeLines(c("#!/bin/sh", sprintf('exec "%s" --vanilla "%s" "$@"',
            file.path(R.home("bin"), "Rscript"), script)), bin)
        Sys.chmod(bin, "0755")
        bin
    }
})

# Stand-ins for the Codex CLI and the Antigravity CLI (R/assistant-providers.R),
# as fake_claude(): "tool:<name> <json args>" calls that tool, "own tool" uses
# one of the app's own, "slow" is an answer that waits to be stopped, "fail"
# ends in an error, anything else is echoed. Signed in once `login` ran, until
# `logout`: a file in CODEX_HOME, or beside the stand-in.
fake_app <- local({
    bins <- list()
    common <- c(
        'args <- commandArgs(TRUE)',
        'out <- function(x) { cat(jsonlite::toJSON(x, auto_unbox = TRUE, null = "null"), "\\n", sep = ""); flush(stdout()) }',
        'none <- structure(list(), names = character())',
        'rpc <- function(url, method, params = none) {',
        '    h <- curl::new_handle(postfields = as.character(jsonlite::toJSON(list(jsonrpc = "2.0",',
        '        id = 1L, method = method, params = params), auto_unbox = TRUE)))',
        '    curl::handle_setheaders(h, "Content-Type" = "application/json")',
        '    jsonlite::fromJSON(rawToChar(curl::curl_fetch_memory(url, h)$content), simplifyVector = FALSE)$result',
        '}',
        'tool_of <- function(text) {',
        '    m <- regmatches(text, regexec("^tool:(\\\\S+)\\\\s*(.*)$", text))[[1L]]',
        '    list(name = m[2L], args = if (nzchar(m[3L])) jsonlite::fromJSON(m[3L], simplifyVector = FALSE) else none)',
        '}')
    codex <- c(
        'mark <- file.path(Sys.getenv("CODEX_HOME"), "signed-in")',
        'if (identical(args, "--version")) { cat("codex-cli", Sys.getenv("FAKE_VERSION", "9.9.9"), "\\n"); quit(save = "no") }',
        'if (identical(args, c("login", "status"))) {',
        '    message(if (file.exists(mark)) "Logged in using ChatGPT" else "Not logged in"); quit(save = "no") }',
        'if (identical(args, "login")) { cat("https://auth.example.org/secret\\n"); file.create(mark); quit(save = "no") }',
        'if (identical(args, "logout")) { unlink(mark); quit(save = "no") }',
        'if (identical(args, c("debug", "models"))) {',
        '    m <- function(id, name, about, p, vis = "list") list(slug = id, display_name = name, description = about,',
        '        priority = p, visibility = vis, apply_patch_tool_type = "freeform", tags = list(), extra = none)',
        '    out(list(models = list(m("gpt-b", "GPT-B", "Fast.", 2), m("gpt-a", "GPT-A", "Most capable.", 1),',
        '        m("gpt-old", "GPT-Old", "Legacy model.", 3), m("gpt-x", "X", "Internal.", 0, "hide"))))',
        '    quit(save = "no") }',
        # The app-server
        'cfg <- sub("^model_catalog_json=", "", grep("^model_catalog_json=", args, value = TRUE))',
        'cat_ok <- length(cfg) && !grepl("freeform", paste(readLines(jsonlite::fromJSON(cfg)), collapse = ""))',
        'con <- file("stdin", "r"); url <- NULL; n <- 0L; waiting <- FALSE',
        'item <- function(when, it) out(list(method = paste0("item/", when), params = list(item = it)))',
        'over <- function(status, err = NULL) { waiting <<- FALSE; out(list(method = "turn/completed", params = list(',
        '    turn = list(id = paste0("turn", n), status = status, durationMs = 5, error = if (!is.null(err)) list(message = err))))) }',
        'while (length(line <- readLines(con, n = 1L)) > 0L) {',
        '    m <- jsonlite::fromJSON(line, simplifyVector = FALSE); p <- m$params',
        '    ok <- function(r) out(list(id = m$id, result = r))',
        '    switch(m$method %||% "answer",',
        '        "account/login/start" = {',
        '            if (nzchar(Sys.getenv("FAKE_LOGIN_ERROR"))) { out(list(id = m$id, error = list(message = "not allowed"))); next }',
        '            ok(list(type = p$type, loginId = "l", userCode = "ABCD-12345",',
        '                verificationUrl = Sys.getenv("FAKE_LOGIN_URL", "https://auth.openai.com/codex/device")))',
        '            Sys.sleep(1); file.create(mark)',
        '            out(list(method = "account/login/completed", params = list(loginId = "l", success = TRUE))) },',
        '        initialize = ok(list(userAgent = "fake")),',
        '        "account/read" = ok(list(account = if (file.exists(mark)) list(type = "chatgpt", email = "someone@example.org"),',
        '            requiresOpenaiAuth = TRUE)),',
        '        "thread/start" = {',
        '            url <- p$config$mcp_servers$giottolens$url',
        '            stopifnot(cat_ok, isTRUE(p$ephemeral), identical(p$sandbox, "read-only"), nzchar(p$baseInstructions))',
        '            invisible(rpc(url, "initialize", list(protocolVersion = "2025-06-18")))',
        '            ok(list(thread = list(id = "th1"), model = p$model %||% "gpt-a"))',
        '        },',
        '        "turn/interrupt" = { ok(none); if (waiting) over("interrupted") },',
        '        "turn/start" = {',
        '            n <- n + 1L; text <- p$input[[1L]]$text',
        '            ok(list(turn = list(id = paste0("turn", n))))',
        '            out(list(method = "turn/started", params = list(turn = list(id = paste0("turn", n)))))',
        '            if (identical(text, "slow")) { waiting <- TRUE; next }',
        '            if (identical(text, "fail")) { out(list(method = "error", params = list(willRetry = TRUE,',
        '                error = list(message = "again")))); over("failed", "usage limit reached"); next }',
        '            if (identical(text, "own tool")) { item("started", list(type = "commandExecution", id = "c", command = "ls")); Sys.sleep(5); next }',
        # Asks for something: the viewer must answer, with an error
        '            if (identical(text, "ask")) {',
        '                out(list(id = 77L, method = "item/tool/requestUserInput", params = none))',
        '                a <- jsonlite::fromJSON(readLines(con, n = 1L), simplifyVector = FALSE)',
        '                text <- paste("refused", a$id, !is.null(a$error)) }',
        '            reply <- paste("you said:", text)',
        '            if (startsWith(text, "tool:")) {',
        '                t <- tool_of(text); id <- paste0("call", n)',
        '                it <- list(type = "mcpToolCall", id = id, server = "giottolens", tool = t$name, arguments = t$args, status = "inProgress")',
        '                item("started", it)',
        '                r <- rpc(url, "tools/call", list(name = t$name, arguments = t$args))',
        '                it$status <- "completed"; it$result <- r',
        '                item("completed", it)',
        '                reply <- paste("tool said:", r$content[[1L]]$text)',
        '            }',
        '            id <- paste0("msg", n)',
        '            item("started", list(type = "agentMessage", id = id, text = ""))',
        '            for (piece in c(substr(reply, 1L, 5L), substring(reply, 6L)))',
        '                out(list(method = "item/agentMessage/delta", params = list(itemId = id, delta = piece)))',
        '            item("completed", list(type = "agentMessage", id = id, text = reply))',
        '            over("completed")',
        '        })',
        '}')
    agy <- c(
        'mark <- file.path(HERE, "agy-signed-in")',
        'if (identical(args, "--version")) { cat(Sys.getenv("FAKE_VERSION", "9.9.9"), "\\n"); quit(save = "no") }',
        'if (identical(args, c("login", "--status"))) { if (!file.exists(mark)) quit(save = "no", status = 1L)',
        '    cat("Signed in as someone@example.org (Google OAuth).\\n"); quit(save = "no") }',
        'if (identical(args, "login")) { file.create(mark); quit(save = "no") }',
        'if (identical(args, c("login", "--no-browser"))) {',
        '    cat("Open this URL:\\n\\n  https://accounts.google.com/o/x?state=1\\n\\nPaste the code:\\n"); flush(stdout())',
        '    if (identical(readLines(file("stdin", "r"), n = 1L), "good")) { file.create(mark); quit(save = "no") }',
        '    quit(save = "no", status = 1L) }',
        'if (identical(args, "logout")) { unlink(mark); quit(save = "no") }',
        'if (identical(args, "models")) { if (!file.exists(mark)) quit(save = "no", status = 1L)',
        '    message("Fetching available models..."); cat("gemini-4-neon-high\\tGemini 4 Neon (High)\\ngemini-4-flash\\tGemini 4 Flash\\nother-1\\tOther\\n"); quit(save = "no") }',
        'dir <- sub("^--gemini_dir=", "", grep("^--gemini_dir=", args, value = TRUE))',
        'url <- jsonlite::read_json(file.path(dir, "config", "mcp_config.json"))$mcpServers$giottolens$serverUrl',
        'conv <- if ("--conversation" %in% args) args[which(args == "--conversation") + 1L] else "conv1"',
        'resumed <- "--conversation" %in% args',
        'end <- function(status, err = "") out(list(event = "result", result = list(conversation_id = conv, status = status,',
        '    error = err, duration_seconds = 0.01)))',
        'if (!file.exists(mark)) { end("ERROR", "authentication failed or timed out"); quit(save = "no", status = 1L) }',
        'out(list(event = "init", conversation_id = conv, init = list(model = "Gemini 4 Neon")))',
        'invisible(rpc(url, "initialize", list(protocolVersion = "2025-06-18")))',
        'con <- file("stdin", "r"); k <- 0L',
        'step <- function(...) out(list(event = "step_update", step_update = list(step_index = k, ...)))',
        'while (length(line <- readLines(con, n = 1L)) > 0L) {',
        '    m <- jsonlite::fromJSON(line, simplifyVector = FALSE); stopifnot(identical(m$event, "user"))',
        '    text <- m$message$content; k <- k + 1L',
        '    if (identical(text, "slow")) { Sys.sleep(30); next }',
        '    if (identical(text, "fail")) { end("ERROR", "quota reached"); next }',
        '    if (identical(text, "own tool")) { step(step_type = "tool", state = "ACTIVE", tool_name = "run_command"); Sys.sleep(5); next }',
        '    if (identical(text, "resumed?")) text <- resumed',
        '    reply <- paste("you said:", text)',
        '    if (is.character(text) && startsWith(text, "tool:")) {',
        '        t <- tool_of(text); nm <- paste0("mcp_giottolens_", t$name)',
        '        step(step_type = "tool", state = "ACTIVE", tool_name = nm, tool_info = list(name = nm, parameters = t$args))',
        '        r <- rpc(url, "tools/call", list(name = t$name, arguments = t$args))',
        '        step(step_type = "tool", state = if (isTRUE(r$isError)) "ERROR" else "DONE", tool_name = nm, tool_info = c(list(name = nm, parameters = t$args),',
        '            if (isTRUE(r$isError)) list(error = list(message = r$content[[1L]]$text)) else list(output = r$content[[1L]]$text)))',
        '        k <- k + 1L; reply <- paste("tool said:", r$content[[1L]]$text)',
        '    }',
        '    step(step_type = "agent_response", state = "ACTIVE", text_delta = substr(reply, 1L, 5L))',
        '    step(step_type = "agent_response", state = "DONE", text_delta = substring(reply, 6L))',
        '    end("SUCCESS")',
        '}')
    function(which) {
        testthat::skip_if_not_installed("processx")
        testthat::skip_if_not_installed("curl")
        if (!is.null(bins[[which]]) && file.exists(bins[[which]])) return(bins[[which]])
        dir <- tempfile(paste0("fake_", which))
        dir.create(dir)
        script <- file.path(dir, "fake.R")
        writeLines(c(sprintf(".libPaths(c(%s))", paste(encodeString(.libPaths(), quote = '"'), collapse = ", ")),
            sprintf("HERE <- %s", encodeString(dir, quote = '"')), '`%||%` <- function(a, b) if (is.null(a)) b else a',
            common, switch(which, codex = codex, agy = agy)), script)
        bin <- file.path(dir, which)
        writeLines(c("#!/bin/sh", sprintf('exec "%s" --vanilla "%s" "$@"',
            file.path(R.home("bin"), "Rscript"), script)), bin)
        Sys.chmod(bin, "0755")
        bins[[which]] <<- bin
        bin
    }
})

# Options for a test that talks to a stand-in: `provider` chosen, with its app
# and sign-in in folders of the test
use_fake_app <- function(provider, env = parent.frame(), signed_in = TRUE) {
    bin <- fake_app(if (provider == "chatgpt") "codex" else "agy")
    home <- withr::local_tempdir(.local_envir = env)
    withr::local_options(c(list(GiottoLens.assistant_provider = provider,
        GiottoLens.chat_dir = withr::local_tempdir(.local_envir = env)),
        if (provider == "chatgpt") list(GiottoLens.codex_bin = bin, GiottoLens.codex_home = home)
        else list(GiottoLens.agy_bin = bin)), .local_envir = env)
    mark <- if (provider == "chatgpt") file.path(home, "signed-in") else file.path(dirname(bin), "agy-signed-in")
    unlink(mark)
    if (signed_in) file.create(mark)
    withr::defer({ unlink(mark); .cli_cache[[paste0("version:", bin)]] <- NULL; .forget_models(bin) }, envir = env)
    .forget_models(bin)
    bin
}

# A fake MCP request to .mcp_handle()
mcp_req <- function(body, method = "POST", origin = NULL) {
    raw <- if (is.character(body)) charToRaw(body)
        else charToRaw(as.character(jsonlite::toJSON(body, auto_unbox = TRUE, null = "null")))
    list(REQUEST_METHOD = method, HTTP_ORIGIN = origin, rook.input = list(read = function() raw))
}
mcp_body <- function(res) jsonlite::fromJSON(res$body, simplifyVector = FALSE)

# A stand-in for the Ollama server, in a process of its own, for the test:
# GiottoLens.ollama_url is set to it. `models`: which it has. What it answers
# goes by the last message: `tool:<name> {args}` calls a tool, "fail", "cut",
# "midway", "slow", "loop", "think", "count"; anything else is echoed
use_fake_ollama <- function(models = c("here:4b", "big:35b", "embed:1b", "far:cloud", "far2"), env = parent.frame()) {
    testthat::skip_if_not_installed("processx")
    testthat::skip_if_not_installed("curl")
    script <- withr::local_tempfile(fileext = ".R", .local_envir = env)
    writeLines(c(sprintf(".libPaths(c(%s))", paste(encodeString(.libPaths(), quote = '"'), collapse = ", ")),
        '`%||%` <- function(a, b) if (is.null(a)) b else a',
        'args <- commandArgs(TRUE); has <- strsplit(args[1L], ",")[[1L]]',
        'none <- structure(list(), names = character())',
        'js <- function(x) as.character(jsonlite::toJSON(x, auto_unbox = TRUE, null = "null"))',
        'send <- function(x, status = 200L) list(status = status, headers = list("Content-Type" = "application/json"), body = js(x))',
        'lines <- function(...) list(status = 200L, headers = list("Content-Type" = "application/x-ndjson"),',
        '    body = paste0(vapply(list(...), js, ""), "\\n", collapse = ""))',
        'say <- function(text, ...) list(message = list(role = "assistant", content = text, ...), done = FALSE)',
        'end <- list(message = list(role = "assistant", content = ""), done = TRUE, done_reason = "stop")',
        'call <- function(name, args) say("", tool_calls = list(list(`function` = list(name = name, arguments = args))))',
        'model <- function(n) c(list(name = n, digest = n, size = 4e9),',
        '    if (n != "big:35b") list(capabilities = if (n == "embed:1b") list("embedding") else list("completion", "tools")),',
        '    if (n == "far2") list(remote_host = "https://ollama.com", remote_model = "far"))',
        'chat <- function(b) {',
        '    m <- b$messages; last <- m[[length(m)]]; text <- last$content',
        '    asked <- Filter(function(x) x$role == "user", m); asked <- asked[[length(asked)]]$content',
        '    if (asked == "loop") return(lines(call("clear_selection", none), end))',
        '    if (last$role == "tool") return(lines(say(paste0("tool ", last$tool_name, " said: ", text)), end))',
        '    if (startsWith(text, "tool:")) {',
        '        t <- regmatches(text, regexec("^tool:(\\\\S+)\\\\s*(.*)$", text))[[1L]]',
        '        return(lines(call(t[2L], if (nzchar(t[3L])) jsonlite::fromJSON(t[3L], simplifyVector = FALSE) else none), end)) }',
        '    if (text == "fail") return(send(list(error = "the model runner stopped"), 500L))',
        '    if (text == "cut") return(lines(say("half")))',
        '    if (text == "midway") return(lines(say("half"), list(error = "out of memory")))',
        '    if (text == "think") return(lines(say("", thinking = "hm"), say("\\n\\n"), say("done thinking"), end))',
        '    if (text == "slow") return(promises::promise(function(resolve, reject) later::later(function() resolve(lines(say("late"), end)), 20)))',
        '    if (text == "count") return(lines(say(js(list(roles = vapply(m, `[[`, "", "role"), ctx = b$options$num_ctx,',
        '        tools = length(b$tools), model = b$model))), end))',
        '    lines(say("you "), say(paste("said:", text)), end)',
        '}',
        # Names say how a download goes; a model downloaded is then listed
        'pull <- function(b) {',
        '    if (b$model == "slow:1b") return(promises::promise(function(resolve, reject) NULL))',
        '    if (b$model == "none:1b") return(lines(list(status = "pulling manifest"), list(error = "pull model manifest: file does not exist")))',
        '    if (b$model == "half:1b") return(lines(list(status = "pulling a", digest = "a", total = 2e9, completed = 1e9)))',
        '    has <<- c(b$model, has)',
        '    lines(list(status = "pulling manifest"), list(status = "pulling a", digest = "a", total = 2e9),',
        '        list(status = "pulling a", digest = "a", total = 2e9, completed = 2e9), list(status = "success"))',
        '}',
        'app <- list(call = function(req) switch(req$PATH_INFO,',
        '    "/api/version" = send(list(version = "9.9.9")),',
        '    "/api/tags" = send(list(models = lapply(has[nzchar(has)], model))),',
        '    "/api/show" = send(list(capabilities = list("completion", "tools", "vision"))),',
        '    "/api/chat" = chat(jsonlite::fromJSON(rawToChar(req$rook.input$read()), simplifyVector = FALSE)),',
        '    "/api/pull" = pull(jsonlite::fromJSON(rawToChar(req$rook.input$read()), simplifyVector = FALSE)),',
        '    send(list(error = "not found"), 404L)))',
        'port <- httpuv::randomPort(); s <- httpuv::startServer("127.0.0.1", port, app); cat(port, "\\n")',
        'repeat httpuv::service(100)'), script)
    p <- processx::process$new(file.path(R.home("bin"), "Rscript"), c("--vanilla", script, paste(models, collapse = ",")),
        stdout = "|", cleanup = TRUE)
    withr::defer(p$kill(), envir = env)
    p$poll_io(20000)
    port <- as.integer(trimws(p$read_output_lines(n = 1L)))
    withr::local_options(GiottoLens.assistant_provider = "ollama", GiottoLens.ollama_url = paste0("http://127.0.0.1:", port),
        GiottoLens.assistant_accept = NULL, GiottoLens.chat_dir = withr::local_tempdir(.local_envir = env), .local_envir = env)
    p
}
