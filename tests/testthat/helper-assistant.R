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

# A fake MCP request to .mcp_handle()
mcp_req <- function(body, method = "POST", origin = NULL) {
    raw <- if (is.character(body)) charToRaw(body)
        else charToRaw(as.character(jsonlite::toJSON(body, auto_unbox = TRUE, null = "null")))
    list(REQUEST_METHOD = method, HTTP_ORIGIN = origin, rook.input = list(read = function() raw))
}
mcp_body <- function(res) jsonlite::fromJSON(res$body, simplifyVector = FALSE)
