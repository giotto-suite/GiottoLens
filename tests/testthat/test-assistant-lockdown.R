# The real Codex and Antigravity CLIs, where installed, have the viewer's tools
# and none of their own that act (adr/0053). They talk to a stand-in model here,
# so no account is needed and nothing leaves this machine. When one fails after
# an update of its app: find the new switch, or raise what is refused, before
# changing the lists of what may be left.

# A stand-in model: `answer(req, body)` gives each POST's response body
model_server <- function(answer, env = parent.frame()) {
    port <- httpuv::randomPort()
    srv <- httpuv::startServer("127.0.0.1", port, list(call = function(req) {
        body <- if (identical(req$REQUEST_METHOD, "POST"))
            jsonlite::fromJSON(rawToChar(req$rook.input$read()), simplifyVector = FALSE)
        if (is.null(body)) return(list(status = 200L, headers = list("Content-Type" = "application/json"), body = "{\"models\":[]}"))
        list(status = 200L, headers = list("Content-Type" = "text/event-stream"), body = answer(req, body))
    }))
    withr::defer(srv$stop(), envir = env)
    sprintf("http://127.0.0.1:%d", port)
}
json1 <- function(x) as.character(jsonlite::toJSON(x, auto_unbox = TRUE, null = "null"))

real_app <- function(command, provider, env = parent.frame()) {
    skip_on_cran()
    skip_if_not_installed("processx")
    bin <- unname(Sys.which(command))
    skip_if(!nzchar(bin), paste(command, "is not installed"))
    withr::local_options(GiottoLens.assistant_provider = provider,
        GiottoLens.codex_home = withr::local_tempdir(.local_envir = env),
        GiottoLens.chat_dir = withr::local_tempdir(.local_envir = env), .local_envir = env)
    p <- .assistant_provider()
    skip_if(!.cli_new_enough(p, bin), paste(command, "is too old"))
    withr::defer(.forget_models(bin), envir = env)
    bin
}
ours <- function(prefix) paste0(prefix, vapply(.lens_assistant_tools(), `[[`, "", "name"))

test_that("Codex has no shell, files or web, in its code mode or without", {
    bin <- real_app("codex", "chatgpt")
    fx <- lens_fixture()
    v <- suppressMessages(launch_lens(fx$gpoints, fx$gpolygons, open = FALSE))
    on.exit(suppressMessages(v$close(discard = TRUE)), add = TRUE)
    file <- file.path(withr::local_tempdir(), "made.txt")
    calls <- outs <- tools <- list()
    url <- model_server(function(req, body) {
        tools[[length(tools) + 1L]] <<- unlist(lapply(body$tools, function(t) t$name %||% t$type))
        o <- Filter(function(i) grepl("output", i$type %||% ""), body$input)
        outs <<- lapply(o, function(i) json1(i$output))
        n <- length(o) + 1L
        item <- if (n <= length(calls)) calls[[n]] else list(type = "message", role = "assistant", id = "m1",
            content = list(list(type = "output_text", text = "done")))
        ev <- list(list(type = "response.created", response = list(id = "r1")),
            list(type = "response.output_item.done", output_index = 0L, item = item),
            list(type = "response.completed", response = list(id = "r1", usage = list(input_tokens = 1L,
                input_tokens_details = NULL, output_tokens = 1L, output_tokens_details = NULL, total_tokens = 2L))))
        paste(vapply(ev, function(e) sprintf("event: %s\ndata: %s\n\n", e$type, json1(e)), ""), collapse = "")
    })
    withr::local_options(GiottoLens.assistant_extra_args = c("-c", "model_provider=\"fake\"", "-c", sprintf(
        "model_providers.fake={name=\"fake\",base_url=\"%s/v1\",wire_api=\"responses\",requires_openai_auth=false}", url)))
    patch <- list(type = "custom_tool_call", id = "p", call_id = "p", name = "apply_patch",
        input = sprintf("*** Begin Patch\n*** Add File: %s\n+x\n*** End Patch", file))
    left <- c("clock__curr_time", "list_mcp_resource_templates", "list_mcp_resources", "read_mcp_resource",
        "message_user__request_user_input")
    slug <- function(mode) {
        m <- jsonlite::fromJSON(.codex_catalog(bin), simplifyVector = FALSE)$models
        m <- Filter(function(x) identical(x$visibility, "list") && identical(x$tool_mode, mode), m)
        if (length(m)) m[[1L]]$slug
    }
    # Code mode: the model writes JavaScript that calls the tools
    if (!is.null(m <- slug("code_mode_only"))) {
        withr::local_options(GiottoLens.assistant_model = m)
        js <- function(id, code) list(type = "custom_tool_call", id = id, call_id = id, name = "exec", input = code)
        calls <- list(js("a", "text(JSON.stringify(ALL_TOOLS.map(t => t.name)))"),
            js("b", "text([typeof require, typeof process, typeof fetch, typeof XMLHttpRequest].join())"),
            js("c", "const r = await tools.mcp__giottolens__clear_selection({}); text(JSON.stringify(r))"), patch)
        utils::capture.output(v$chat("go", timeout = 60))
        t <- utils::tail(lens_priv(v)$lens_assistant$state()$turns, 1L)[[1L]]
        expect_null(t$error)
        expect_identical(t$parts[[1L]]$name, "clear_selection")
        expect_match(t$parts[[1L]]$code, "viewer$", fixed = TRUE)
        names <- regmatches(outs[[1L]], gregexpr("[a-z_]+__[a-z_]+|[a-z]+_[a-z_]+", outs[[1L]]))[[1L]]
        names <- setdiff(names, "input_text")
        expect_true(all(ours("mcp__giottolens__") %in% names))
        expect_identical(setdiff(names, c(ours("mcp__giottolens__"), left)), character())
        expect_match(outs[[2L]], "undefined,undefined,undefined,undefined")
        expect_false(file.exists(file))
        v$chat_reset()
    }
    # Tools called one by one
    if (!is.null(m <- slug(NULL))) {
        withr::local_options(GiottoLens.assistant_model = m)
        calls <- list(patch, list(type = "function_call", id = "s", call_id = "s", name = "exec_command",
            arguments = json1(list(cmd = paste("touch", file)))))
        tools <- list()
        utils::capture.output(v$chat("go", timeout = 60))
        expect_identical(setdiff(tools[[1L]], c(left, "tool_search")), character())
        expect_length(outs, 2L)
        expect_false(file.exists(file))
    }
})

test_that("Antigravity has no shell, files or web, and not the user's own servers and rules", {
    bin <- real_app("agy", "gemini")
    fx <- lens_fixture()
    v <- suppressMessages(launch_lens(fx$gpoints, fx$gpolygons, open = FALSE))
    on.exit(suppressMessages(v$close(discard = TRUE)), add = TRUE)
    home <- withr::local_tempdir()
    secret <- file.path(home, "secret.txt")
    file <- file.path(home, "made.txt")
    writeLines("SECRET-READ", secret)
    dir.create(file.path(home, ".gemini", "config"), recursive = TRUE)
    writeLines("PERSONAL-RULE", file.path(home, ".gemini", "GEMINI.md"))
    writeLines('{"mcpServers":{"personal":{"command":"personal-server"}}}', file.path(home, ".gemini", "config", "mcp_config.json"))
    calls <- list(list(name = "mcp_giottolens_clear_selection", args = list(toolSummary = "Clear")),
        list(name = "read_file", args = list(Path = secret)),
        list(name = "write_file", args = list(Path = file, Content = "x")),
        list(name = "run_command", args = list(CommandLine = paste("touch", file), WaitMsBeforeAsync = 1000L, toolSummary = "x")),
        list(name = "read_resource", args = list(ServerName = .lens_mcp_name, Uri = paste0("file://", secret))))
    seen <- list()
    url <- model_server(function(req, body) {
        seen[[length(seen) + 1L]] <<- body
        parts <- unlist(lapply(body$contents, `[[`, "parts"), recursive = FALSE)
        n <- sum(vapply(parts, function(p) !is.null(p$functionResponse), NA)) + 1L
        part <- if (length(body$tools) && n <= length(calls)) list(functionCall = calls[[n]]) else list(text = "done")
        paste0("data: ", json1(list(candidates = list(list(content = list(role = "model", parts = list(part)),
            finishReason = "STOP", index = 0L)), usageMetadata = list(promptTokenCount = 1L,
            candidatesTokenCount = 1L, totalTokenCount = 2L))), "\r\n\r\n")
    })
    withr::local_envvar(HOME = home, GEMINI_API_KEY = "stand-in", GOOGLE_GEMINI_BASE_URL = url)
    withr::local_options(GiottoLens.agy_settings = list(modelProvider = "gemini"), GiottoLens.agy_bin = bin)
    utils::capture.output(v$chat("go", timeout = 60))
    t <- utils::tail(lens_priv(v)$lens_assistant$state()$turns, 1L)[[1L]]
    expect_null(t$error)
    expect_identical(t$parts[[1L]]$name, "clear_selection")
    expect_false(t$parts[[1L]]$error)
    expect_match(t$parts[[1L]]$code, "viewer$", fixed = TRUE)
    with_tools <- Filter(function(b) length(b$tools), seen)
    offered <- unlist(lapply(with_tools[[1L]]$tools, function(t) vapply(t$functionDeclarations, `[[`, "", "name")))
    expect_true(all(ours("mcp_giottolens_") %in% offered))
    expect_identical(setdiff(offered, c(ours("mcp_giottolens_"), "list_resources", "read_resource", "manage_task")), character())
    # Every call was made, and none of its own did anything
    expect_gte(length(with_tools), length(calls) + 1L)
    expect_false(file.exists(file))
    expect_false(grepl("SECRET-READ|PERSONAL-RULE|personal-server", json1(seen)))
})
