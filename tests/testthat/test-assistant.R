# The assistant (R/assistant.R, adr/0051): its MCP endpoint, tools, the CLI's
# stream-json, and the conversation through viewer$chat() and the page

test_that("the MCP endpoint answers initialize, tools/list and tools/call, and refuses browsers", {
    tools <- .lens_assistant_tools()
    init <- mcp_body(.mcp_handle(mcp_req(list(jsonrpc = "2.0", id = 1, method = "initialize",
        params = list(protocolVersion = "2025-03-26"))), tools, NULL))
    expect_identical(init$result$protocolVersion, "2025-03-26")
    expect_identical(init$result$serverInfo$name, "giottolens")
    # An object, not an empty array
    expect_match(.mcp_handle(mcp_req(list(jsonrpc = "2.0", id = 1, method = "initialize")), tools, NULL)$body,
        '"capabilities":{"tools":{}}', fixed = TRUE)

    lst <- .mcp_handle(mcp_req(list(jsonrpc = "2.0", id = 2, method = "tools/list")), tools, NULL)
    names <- vapply(mcp_body(lst)$result$tools, `[[`, "", "name")
    expect_setequal(names, vapply(tools, `[[`, "", "name"))
    expect_match(lst$body, '"name":"list_columns","description":"[^"]+","inputSchema":\\{"type":"object","properties":\\{\\}\\}', perl = TRUE)
    sel <- Filter(function(t) t$name == "select_categories", mcp_body(lst)$result$tools)[[1L]]
    expect_identical(unlist(sel$inputSchema$required), c("column", "values"))

    # A notification has no answer; a browser (an Origin), a GET and bad JSON are refused
    expect_identical(.mcp_handle(mcp_req(list(jsonrpc = "2.0", method = "notifications/initialized")),
        tools, NULL)$status, 202L)
    expect_identical(.mcp_handle(mcp_req(list(jsonrpc = "2.0", id = 3, method = "tools/list"),
        origin = "http://localhost:1234"), tools, NULL)$status, 403L)
    expect_identical(.mcp_handle(mcp_req("", method = "GET"), tools, NULL)$status, 405L)
    expect_identical(.mcp_handle(mcp_req("{not json"), tools, NULL)$status, 400L)
    expect_identical(mcp_body(.mcp_handle(mcp_req(list(jsonrpc = "2.0", id = 4, method = "nope")),
        tools, NULL))$error$code, -32601L)

    # tools/call runs on a later turn and answers through a promise
    got <- NULL
    p <- .mcp_handle(mcp_req(list(jsonrpc = "2.0", id = 5, method = "tools/call",
        params = list(name = "x", arguments = list(a = 1)))), tools,
        function(name, args) list(text = paste(name, args$a), image = "AAAA"))
    expect_true(promises::is.promise(p))
    promises::then(p, function(r) got <<- r)
    expect_true(pump_until(function() !is.null(got), 5))
    res <- mcp_body(got)$result
    expect_identical(res$content[[1L]], list(type = "text", text = "x 1"))
    expect_identical(res$content[[2L]]$mimeType, "image/png")
    expect_false(res$isError)
})

test_that("a tool's warnings and messages go to Claude, an error is its result, the console hears nothing", {
    tools <- list(
        list(name = "noisy", run = function(v, a, h) {
            message("[LensViewer] pulled 2 column(s)")
            warning("[LensViewer$x] careful")
            list(text = "ok", code = "viewer$x()")
        }),
        list(name = "bad", run = function(v, a, h) stop("[LensViewer$y] no column 'z'", call. = FALSE)))
    expect_silent(r <- .lens_run_tool(tools, "noisy", list(), NULL, NULL))
    expect_identical(r$text, "ok\nNote: pulled 2 column(s)\nNote: careful")
    expect_identical(r$code, "viewer$x()")
    expect_false(r$error)
    r <- .lens_run_tool(tools, "bad", list(), NULL, NULL)
    expect_true(r$error)
    expect_identical(r$text, "no column 'z'")
    expect_true(.lens_run_tool(tools, "missing", list(), NULL, NULL)$error)
})

test_that("the CLI runs with the viewer's tools alone", {
    a <- .claude_args("/tmp/mcp.json", model = "opus")
    expect_identical(a[which(a == "--tools") + 1L], "")
    expect_identical(a[which(a == "--allowedTools") + 1L], "mcp__giottolens")
    expect_identical(a[which(a == "--setting-sources") + 1L], "")
    expect_true(all(c("--strict-mcp-config", "--restricted", "--no-session-persistence") %in% a))
    # --safe-mode would drop the --mcp-config server
    expect_false("--safe-mode" %in% a)
    expect_identical(a[which(a == "--model") + 1L], "opus")
    expect_false("--effort" %in% a)
})

test_that("the CLI's stream-json becomes turns: streamed text, tool calls with their code and results", {
    sent <- list()
    host <- list(send = function(type, data) sent[[length(sent) + 1L]] <<- list(type = type, data = data))
    a <- LensAssistant$new(NULL, host)
    p <- get("private", a$.__enclos_env__)
    p$use_backend(.assistant_provider("claude"))
    p$turns <- list(list(role = "user", text = "go", from = "page"),
        list(role = "assistant", parts = list(), done = FALSE))
    p$working <- TRUE
    p$codes[[p$code_key("colour_by", list(column = "leiden"))]] <- 'viewer$color_by("leiden")'
    line <- function(x) p$backend$line(as.character(jsonlite::toJSON(x, auto_unbox = TRUE, null = "null")))
    line(list(type = "system", subtype = "init", model = "claude-opus-5-5"))
    line(list(type = "stream_event", event = list(type = "content_block_start", content_block = list(type = "text"))))
    line(list(type = "stream_event", event = list(type = "content_block_delta", delta = list(type = "text_delta", text = "Col"))))
    line(list(type = "stream_event", event = list(type = "content_block_delta", delta = list(type = "text_delta", text = "ouring."))))
    tool <- list(type = "assistant", message = list(content = list(list(type = "tool_use", id = "t1",
        name = "mcp__giottolens__colour_by", input = list(column = "leiden")))))
    line(tool)
    line(tool)   # the same call again is one part
    line(list(type = "user", message = list(content = list(list(type = "tool_result", tool_use_id = "t1",
        is_error = FALSE, content = list(list(type = "text", text = "Coloured by leiden.")))))))
    expect_true(a$busy())
    line(list(type = "result", subtype = "success", is_error = FALSE, total_cost_usd = 0.01, duration_ms = 900))
    expect_false(a$busy())

    t <- p$turns[[2L]]
    expect_true(t$done)
    expect_length(t$parts, 2L)
    expect_identical(t$parts[[1L]], list(type = "text", text = "Colouring."))
    expect_identical(t$parts[[2L]][c("name", "result", "error", "code")],
        list(name = "colour_by", result = "Coloured by leiden.", error = FALSE, code = 'viewer$color_by("leiden")'))
    expect_identical(p$model, "claude-opus-5-5")
    expect_identical(a$reply(), "Colouring.")
    h <- a$history()
    expect_identical(h$tools, c("", "colour_by"))
    expect_identical(h$code[2L], 'viewer$color_by("leiden")')
    expect_identical(t$error, "Claude ended without a reply.")
    # Garbage and other events are ignored
    expect_silent(p$backend$line("not json"))
    expect_silent(line(list(type = "rate_limit_event")))

    # An error result ends the turn with its message
    p$turns[[3L]] <- list(role = "user", text = "x")
    p$turns[[4L]] <- list(role = "assistant", parts = list(), done = FALSE)
    p$working <- TRUE
    line(list(type = "result", subtype = "error_during_execution", is_error = TRUE, result = "overloaded"))
    expect_identical(p$turns[[4L]]$error, "overloaded")
    expect_false(a$busy())
    # Without a text: the subtype, not a field partial-matched by `$`
    p$turns[[4L]] <- list(role = "assistant", parts = list(), done = FALSE)
    line(list(type = "result", subtype = "error_max_turns", is_error = TRUE, result_code = 2))
    expect_identical(p$turns[[4L]]$error, "Claude ended with error_max_turns")
    # A reply that came whole is shown; one that was streamed is not shown twice
    p$turns[[4L]] <- list(role = "assistant", parts = list(), done = FALSE)
    whole <- function(text) line(list(type = "assistant",
        message = list(content = list(list(type = "text", text = text)))))
    line(list(type = "stream_event", event = list(type = "content_block_start", content_block = list(type = "text"))))
    line(list(type = "stream_event", event = list(type = "content_block_delta", delta = list(type = "text_delta", text = "One."))))
    whole("One.")
    line(tool)
    whole("Two.")
    line(list(type = "result", subtype = "success", is_error = FALSE, result = "Two."))
    expect_identical(a$reply(), "One.\n\nTwo.")
    expect_null(p$turns[[4L]]$error)
    # A cancelled turn says so, whatever the CLI reports
    p$turns[[4L]] <- list(role = "assistant", parts = list(), done = FALSE)
    p$working <- TRUE
    p$cancelled <- TRUE
    line(list(type = "result", subtype = "success", is_error = FALSE))
    expect_identical(p$turns[[4L]]$error, "Stopped.")
    expect_false(p$cancelled)
})

test_that("viewer$chat() runs the CLI, its tools reach the viewer through MCP, and the page is told", {
    bin <- fake_claude()
    fx <- lens_fixture()
    withr::local_options(GiottoLens.claude_bin = bin)
    v <- suppressMessages(launch_lens(fx$gpoints, fx$gpolygons, open = FALSE))
    on.exit(suppressMessages(v$close(discard = TRUE)), add = TRUE)
    suppressMessages(v$push_metadata(fx$meta))
    cl <- ws_client(ws_url(v))
    on.exit(try(cl$ws$close(), silent = TRUE), add = TRUE)
    expect_true(pump_until(function() length(ws_msgs(cl, "assistant_state")) > 0L, 10))
    # Before the first chat: available, nothing said
    st <- ws_msgs(cl, "assistant_state")[[1L]]$data
    expect_true(st$available)
    expect_length(st$turns, 0L)
    priv <- lens_priv(v)
    expect_null(priv$routes$mcp)

    out <- utils::capture.output(ans <- v$chat("hello", timeout = 60))
    expect_identical(ans, "you said: hello")
    expect_identical(out, "you said: hello")
    # The endpoint runs while the CLI does, under a secret of its own
    expect_false(is.null(priv$routes$mcp))
    expect_match(priv$routes$mcp$secret, "^[A-Za-z0-9]{24}$")
    expect_identical(http_get(paste0(sub("/$", "", v$url), "/mcp/wrong"))$status_code, 404L)

    # A tool call: through the endpoint, on the main thread, its R code kept
    utils::capture.output(ans <- v$chat('tool:column_values {"column": "leiden_clus"}', timeout = 60))
    expect_match(ans, "^tool said:")
    expect_match(ans, "50 50")
    h <- v$chat_history()
    expect_identical(h$role, c("user", "assistant", "user", "assistant"))
    expect_identical(h$tools[4L], "column_values")
    expect_identical(h$code[4L], 'table(viewer$columns("leiden_clus"))')
    # A tool's error goes back to Claude, not to the console
    expect_warning(utils::capture.output(ans <- v$chat('tool:column_values {"column": "nope"}', timeout = 60)), NA)
    expect_match(ans, "no metadata column 'nope'")
    # A numeric column per category, largest mean first
    utils::capture.output(ans <- v$chat('tool:summarise_by {"column": "score", "by": "leiden_clus"}', timeout = 60))
    expect_match(ans, "category cells")
    means <- tapply(fx$meta$score, fx$meta$leiden.clus, mean)
    expect_match(ans, sprintf("1 +%s +50 +%s", names(which.max(means)), signif(max(means), 3)))
    # A selection tool changes the selection, as viewer$select() would
    utils::capture.output(v$chat('tool:select_categories {"column": "leiden_clus", "values": ["b"]}', timeout = 60))
    expect_length(v$selection, 50L)
    expect_identical(priv$rule_set$r$kind, "categories")

    # The page saw the turns stream in
    last_turn <- function() {
        turns <- ws_msgs(cl, "assistant_turn")
        if (length(turns)) turns[[length(turns)]]$data
    }
    expect_true(pump_until(function() identical(last_turn()$index, 10L) && isFALSE(last_turn()$busy), 10))
    last <- last_turn()
    expect_identical(last$index, 10L)
    expect_false(last$busy)
    expect_identical(last$turn$parts[[1L]]$name, "select_categories")

    # Asked from the page: the same conversation; then a reset clears it
    ws_say(cl, "assistant_send", list(text = "from the page"))
    expect_true(pump_until(function() {
        t <- priv$lens_assistant$history()
        nrow(t) == 12L && t$text[12L] == "you said: from the page"
    }, 30))
    ws_say(cl, "assistant_reset", list())
    expect_true(pump_until(function() nrow(v$chat_history()) == 0L, 10))
    expect_null(priv$routes$mcp)
    utils::capture.output(ans <- v$chat("again", timeout = 60))
    expect_identical(ans, "you said: again")

    # close() stops the CLI and the endpoint
    backend <- get("private", priv$lens_assistant$.__enclos_env__)$backend
    expect_true(backend$alive())
    suppressMessages(v$close(discard = TRUE))
    expect_false(backend$alive())
})

test_that("without the CLI the assistant says why, to R and to the page", {
    withr::local_options(GiottoLens.claude_bin = file.path(tempdir(), "no-such-claude"))
    expect_match(.assistant_unavailable(), "Claude Code CLI")
    fx <- lens_fixture()
    v <- suppressMessages(launch_lens(fx$gpoints, fx$gpolygons, open = FALSE))
    on.exit(suppressMessages(v$close(discard = TRUE)), add = TRUE)
    expect_error(v$chat("hi"), "not available: it needs the Claude Code CLI")
    expect_identical(nrow(v$chat_history()), 0L)
    st <- lens_priv(v)$assistant_state()
    expect_false(st$available)
    expect_match(st$why, "Claude Code CLI")
})

test_that("an app is found on the PATH, else where its installers put it, else by the option", {
    home <- withr::local_tempdir()
    withr::local_envvar(HOME = home, PATH = "/nonexistent")
    withr::local_options(GiottoLens.claude_bin = NULL)
    exe <- if (.Platform$OS.type == "windows") "claude.exe" else "claude"
    local <- file.path(home, ".local", "bin", exe)
    # The native installer's place is looked in, though not on the PATH
    expect_true(local %in% .cli_places(.assistant_provider("claude")))
    # (Only the places under this test's HOME: this machine may have the others)
    places <- grep(home, .cli_places(.assistant_provider("claude")), fixed = TRUE, value = TRUE)
    expect_identical(.cli_bin(places = places), "")
    dir.create(dirname(local), recursive = TRUE)
    writeLines("", local)
    Sys.chmod(local, "0755")
    expect_identical(.cli_bin(places = places), local)
    # The option wins; a path that is not there is none
    withr::local_options(GiottoLens.claude_bin = file.path(home, "elsewhere"))
    expect_identical(.cli_bin(), "")
})

test_that("the setup's state: the CLI's version and sign-in, the model, the notice", {
    bin <- fake_claude()
    withr::local_options(GiottoLens.claude_bin = bin, GiottoLens.assistant_accept = NULL,
        GiottoLens.assistant_model = NULL)
    withr::defer(lens_preferences(reset = c("assistant_model", "assistant_accepted")))
    st <- .assistant_setup_status(auth = TRUE)
    expect_identical(st$package, "processx")
    expect_true(st$package_ok)
    expect_identical(st$cli, bin)
    expect_identical(st$version, "9.9.9")
    expect_true(st$signed_in)
    expect_identical(st$auth_method, "claude.ai")
    expect_identical(st$account, "someone@example.org")
    expect_null(.assistant_setup_status()$account)
    expect_identical(st$model, "opus")
    expect_setequal(vapply(st$models, `[[`, "", "id"), c("opus", "sonnet", "haiku"))
    expect_false(st$accepted)
    expect_false(st$ready)
    expect_match(st$notice[1L], "sends your data to Anthropic")
    # Without auth the CLI is not asked
    expect_true(is.na(.assistant_setup_status()$signed_in))
    withr::with_envvar(c(FAKE_CLAUDE_SIGNED_IN = "false"),
        expect_false(.claude_auth(bin)$signed_in))
    # Accepted and a model picked, as the dialog's Start does
    out <- utils::capture.output(r <- lens_assistant_setup(model = "sonnet", accept = TRUE))
    expect_true(r$ready)
    expect_identical(r$model, "sonnet")
    expect_identical(lens_preferences()$assistant_accepted, 2L)
    expect_false(any(grepl("sends your data", out)))
    # The option names the model over the preference
    withr::with_options(list(GiottoLens.assistant_model = "haiku"), {
        expect_identical(.assistant_model(), "haiku")
        expect_true(.assistant_setup_status()$model_fixed)
    })
    # Withdrawn: the notice is printed again
    out <- utils::capture.output(r <- lens_assistant_setup(accept = FALSE))
    expect_false(r$accepted)
    expect_true(any(grepl("sends your data to Anthropic", out)))
    expect_error(lens_assistant_setup(model = "gpt"), "must be one of")
    expect_error(lens_assistant_setup(accept = NA), "TRUE or FALSE")
})

test_that("the assistant does not start before its data notice is accepted, from R or the page", {
    bin <- fake_claude()
    withr::local_options(GiottoLens.claude_bin = bin, GiottoLens.assistant_accept = NULL,
        GiottoLens.chat_dir = withr::local_tempdir())
    withr::defer(lens_preferences(reset = c("assistant_model", "assistant_accepted")))
    fx <- lens_fixture()
    v <- suppressMessages(launch_lens(fx$gpoints, fx$gpolygons, open = FALSE))
    on.exit(suppressMessages(v$close(discard = TRUE)), add = TRUE)
    expect_error(v$chat("hi"), "data notice has not been accepted; see lens_assistant_setup")
    st <- lens_priv(v)$assistant_state()
    expect_false(st$available)
    expect_false(st$setup$ready)
    # The page's setup dialog: its state, then Start (assistant_configure)
    s <- lens_ask(v, op = "assistant_setup")$data
    expect_true(s$signed_in)
    expect_false(s$accepted)
    # processx is here, so the install button's ask answers at once
    expect_true(lens_ask(v, op = "assistant_install")$data$package_ok)
    s <- lens_ask(v, op = "assistant_configure", model = "haiku", accept = TRUE)$data
    expect_true(s$ready)
    expect_identical(s$model, "haiku")
    expect_error(lens_ask(v, op = "assistant_configure", model = "gpt"), "must be one of")
    # Now it runs, with the model picked
    utils::capture.output(v$chat("hello", timeout = 60))
    expect_identical(v$chat_history()$text[2L], "you said: hello")
    expect_match(paste(.claude_args("cfg.json", .assistant_model()), collapse = " "), "--model haiku")
    # Withdrawn under a chat: the next message is refused
    utils::capture.output(lens_assistant_setup(accept = FALSE))
    expect_error(v$chat("again"), "data notice")
    expect_false(lens_priv(v)$lens_assistant$state()$available)
})

test_that("a CLI that is not signed in, or too old, says what to do", {
    expect_match(.assistant_error_text("Not logged in \u00b7 Please run /login"),
        "not signed in. Open a terminal, run `claude auth login`")
    expect_match(.assistant_error_text("Invalid API key \u00b7 Fix external API key"), "ANTHROPIC_API_KEY")
    expect_match(.assistant_error_text("error: unknown option '--restricted'"), "claude update")
    expect_identical(.assistant_error_text("something else"), "something else")
    # Through the CLI: the turn's error is the plain one
    bin <- fake_claude()
    withr::local_options(GiottoLens.claude_bin = bin, GiottoLens.chat_dir = withr::local_tempdir())
    fx <- lens_fixture()
    v <- suppressMessages(launch_lens(fx$gpoints, fx$gpolygons, open = FALSE))
    on.exit(suppressMessages(v$close(discard = TRUE)), add = TRUE)
    utils::capture.output(v$chat("signed out", timeout = 60))
    turns <- lens_priv(v)$lens_assistant$state()$turns
    expect_match(turns[[length(turns)]]$error, "claude auth login")
})

test_that("pull_genes adds genes' expression as columns, the normalized values when there are", {
    testthat::skip_if_not_installed("Giotto")
    fx <- lens_analysis_fixture()
    v <- suppressMessages(launch_lens(fx$g, feat_type = NULL, open = FALSE))
    on.exit(suppressMessages(v$close(discard = TRUE)), add = TRUE)
    tools <- .lens_assistant_tools()
    genes <- utils::head(unique(v$catalog()$item[v$catalog()$slot == "expression"]), 2L)
    r <- .lens_run_tool(tools, "pull_genes", list(genes = as.list(genes)), v, NULL)
    expect_false(r$error)
    expect_true(all(genes %in% v$columns()$name))
    expect_match(r$text, paste0("Added: ", genes[1L]))
    expect_match(r$code, "^viewer\\$pull\\(subset\\(viewer\\$catalog\\(\\), slot == \"expression\"")
    # Its code does the same in R
    expect_no_error(suppressMessages(eval(parse(text = r$code), list(viewer = v))))
    r <- .lens_run_tool(tools, "pull_genes", list(genes = list("NOT_A_GENE")), v, NULL)
    expect_true(r$error)
    expect_match(r$text, "none of these is in the object's expression: NOT_A_GENE")
    # Some found: those are pulled, the rest named
    r <- .lens_run_tool(tools, "pull_genes", list(genes = list(genes[1L], "NOT_A_GENE")), v, NULL)
    expect_false(r$error)
    expect_match(r$text, paste0("Already columns: ", genes[1L]))
    expect_match(r$text, "Not in the object's expression: NOT_A_GENE")
})

test_that("marker_table profiles groups with many genes in one call; summarise_by names its column", {
    testthat::skip_if_not_installed("Giotto")
    fx <- lens_analysis_fixture()
    v <- suppressMessages(launch_lens(fx$g, feat_type = NULL, open = FALSE))
    on.exit(suppressMessages(v$close(discard = TRUE)), add = TRUE)
    suppressMessages(v$pull("band"))
    tools <- .lens_assistant_tools()
    r <- .lens_run_tool(tools, "marker_table",
        list(genes = list("gene01", "gene11", "gene21", "NOT_A_GENE"), by = "band"), v, NULL)
    expect_false(r$error)
    expect_match(r$text, "^Mean by band:")
    expect_match(r$text, "Percent of cells above 0 by band:")
    expect_match(r$text, "Not in the object's expression: NOT_A_GENE")
    # Each band's own marker is highest there (the fixture's three bands)
    m <- eval(parse(text = sub("^.*\n", "", r$code)), list(viewer = v))
    expect_identical(unname(rownames(m)[apply(m, 2L, which.max)]), c("A", "B", "C"))
    expect_identical(colnames(m), c("gene01", "gene11", "gene21"))
    r <- .lens_run_tool(tools, "summarise_by", list(column = "gene01", by = "band"), v, NULL)
    expect_match(r$text, "^gene01 by band:\n")
    r <- .lens_run_tool(tools, "marker_table", list(genes = list("band"), by = "band"), v, NULL)
    expect_true(r$error)
})

# A tool's result, waiting for one that answers with a promise
tool_value <- function(r, secs = 300) {
    if (!promises::is.promise(r)) return(r)
    out <- NULL
    promises::then(r, function(x) out <<- x)
    pump_until(function() !is.null(out), secs)
    out
}

test_that("the workflow tools add, set, run, read and remove steps, with the panel left shut", {
    testthat::skip_on_cran()
    testthat::skip_if_not_installed("websocket")
    fx <- lens_analysis_fixture()
    v <- suppressMessages(launch_lens(fx$g, feat_type = NULL, open = FALSE))
    priv <- lens_priv(v)
    cl <- ws_client(ws_url(v), load = priv$load_seq)
    on.exit({
        try(cl$ws$close(), silent = TRUE)
        suppressMessages(v$close(discard = TRUE))
    }, add = TRUE)
    pump_until(function() v$connected())
    tools <- .lens_assistant_tools()
    stop_now <- FALSE
    h <- c(priv$assistant_host(), list(cancelled = function() stop_now))
    run <- function(name, ...) tool_value(suppressMessages(.lens_run_tool(tools, name, list(...), v, h)))
    st <- function(step) {
        s <- v$workflow(open = FALSE)$steps()
        s$status[match(step, s$id)]
    }

    # The first call waits for the workflow's worker without blocking R
    r <- .lens_run_tool(tools, "workflow_steps", list(), v, h)
    expect_true(promises::is.promise(r))
    expect_identical(tool_value(r)$text, "The workflow has no steps.")
    expect_true(run("workflow_run")$error)
    lib <- run("workflow_library")$text
    expect_match(lib, "- cluster \\(")
    expect_match(lib, "Templates:\n- .*preprocess \\(Preprocessing\\): filter, process")

    r <- run("workflow_add", template = "preprocess")
    expect_match(r$text, "^Added: filter, process.*\n1\\. filter \\(")
    expect_identical(r$code, "viewer$workflow()$add_template(\"preprocess\")")
    r <- run("workflow_set", step = "filter",
        values = list(min_det_feats_per_cell = 10, feat_det_in_min_cells = 10))
    expect_false(r$error)
    expect_identical(r$code, paste0("viewer$workflow()$set(\"filter\", ",
        "min_det_feats_per_cell = 10, feat_det_in_min_cells = 10)"))
    run("workflow_set", step = "pca", values = list(feats_to_use = "all", ncp = 10))
    run("workflow_set", step = "cluster", values = list(name = "leiden_new"))
    r <- run("workflow_parameters", step = "cluster")
    expect_match(r$text, "- resolution \\(number\\) = 1 \\[default 1; min")
    expect_match(r$text, "- name \\(text\\) = leiden_new")
    expect_match(run("workflow_parameters", step = "nope")$text, "no step 'nope'.*filter, process")

    # A value refused: those before it are set and said, those after are not
    r <- run("workflow_set", step = "cluster", values = list(n_iterations = 15, resolution = "x", beta = 0.02))
    expect_true(r$error)
    expect_match(r$text, "resolution: needs a number\nSet: n_iterations\\.")
    expect_identical(r$code, "viewer$workflow()$set(\"cluster\", n_iterations = 15)")
    # A step refused leaves nothing behind
    n <- nrow(v$workflow(open = FALSE)$steps())
    expect_true(run("workflow_add", step = "cluster", params = list(resolution = "x"))$error)
    expect_true(run("workflow_add", step = "nope")$error)
    expect_true(run("workflow_add")$error)
    expect_identical(nrow(v$workflow(open = FALSE)$steps()), n)

    r <- run("workflow_run")
    expect_match(r$text, "^Ended after")
    expect_identical(r$code, "viewer$workflow()$run()")
    expect_true(all(v$workflow(open = FALSE)$steps()$status == "done"))
    expect_true("leiden_new" %in% v$columns()$name)
    # Its rows cover every cluster, not the first one's alone
    r <- run("workflow_result", step = "markers", rows = 6)
    expect_match(r$text, "Table markers \\(6 of ")
    clus <- levels(v$columns("leiden_new"))
    expect_length(clus, 3L)
    r2 <- run("workflow_result", step = "markers", groups = list(clus[2L]))
    expect_false(r2$error)
    expect_lt(nchar(r2$text), nchar(run("workflow_result", step = "markers", rows = 200)$text))
    expect_match(run("workflow_result", step = "cluster")$text, "Cell columns: leiden_new")

    # Labels: a lookup, then a grouping; what is not a cluster is pointed out
    r <- run("workflow_set", step = "cell_types", values = list(name = "type_new",
        labels = stats::setNames(list("first", "rest", "rest"), clus)))
    expect_false(r$error)
    expect_no_match(r$text, "Note:")
    r <- run("workflow_run", through = "cell_types")
    expect_identical(r$code, "viewer$workflow()$run(through = \"cell_types\")")
    expect_setequal(as.character(unique(v$columns("type_new"))), c("first", "rest"))
    expect_match(run("workflow_parameters", step = "cell_types")$text,
        "\"name\":\"first\",\"members\":\\[\"1\"\\].*\"unassigned\":\"keep\"\\}; groups: 1, 2, 3")
    r <- run("workflow_set", step = "cell_types", values = list(labels = list(
        outputs = list(list(name = "T", members = list("1", "9"))))))
    expect_match(r$text, "Note: labels names 9, not in cluster_column's groups: 1, 2, 3\\.")
    expect_true(run("workflow_set", step = "cell_types",
        values = list(labels = list(outputs = list(), mapping = list(`1` = "T"))))$error)

    expect_match(run("workflow_code")$text, "clusterData")
    r <- run("workflow_remove", steps = list("umap"))
    expect_identical(r$code, "viewer$workflow()$remove(\"umap\")")
    expect_true(is.na(st("umap")))
    expect_true(run("workflow_remove", steps = list("markers", "nope"))$error)
    expect_false(is.na(st("markers")))

    # A process step of its own gets the template's operations, which can be set
    r <- run("workflow_add", step = "process", params = list(name = "norm2"))
    expect_match(r$code, "\\$add\\(\"process\", params = list\\(name = \"norm2\"\\)\\)\n.*\\$add_operation\\(")
    id <- sub("^Added: ([^.]+)\\..*", "\\1", r$text)
    p <- run("workflow_parameters", step = id)$text
    expect_match(p, "operation normalize \\(")
    r <- run("workflow_set", step = id, operation = "normalize", values = list(scalefactor = 5000))
    expect_false(r$error)
    expect_match(r$code, "\\$set_operation\\(\"process[_0-9]*\", \"normalize\", scalefactor = 5000\\)")
    run("workflow_remove", steps = list(id))

    # Stopping the turn stops the wait, not the steps
    run("workflow_set", step = "cluster", values = list(resolution = 0.5))
    stop_now <- TRUE
    r <- run("workflow_run")
    expect_match(r$text, "^Stopped waiting")
    pump_until(function() !v$workflow(open = FALSE)$busy(), 300)
    expect_identical(st("cluster"), "done")

    # The Workflow panel was never opened over the Assistant's
    pump_for(0.3)
    wf <- Filter(function(m) identical(m$type, "workflow_state"), cl$state$msgs)
    expect_true(length(wf) > 0L)
    expect_false(any(vapply(wf, function(m) isTRUE(m$data$open), NA)))
})

test_that("the analysis guides name steps, templates, parameters and tools there are", {
    sk <- .lens_skills()
    expect_setequal(names(sk), c("preprocess-and-cluster", "cell-type-annotation", "markers-and-de",
        "spatial-genes", "spatial-coexpression", "spatial-interactions", "niches"))
    tools <- .lens_assistant_tools()
    guide <- Filter(function(t) t$name == "analysis_guide", tools)[[1L]]
    lib <- .step_library()
    known <- c(names(lib), names(.step_templates()), vapply(tools, `[[`, "", "name"),
        unlist(lapply(lib, function(s) lapply(s$params, function(p) c(p$id,
            vapply(p$choices %||% list(), function(c) as.character(c$value), ""))))),
        unlist(lapply(tools, function(t) names(t$schema$properties))),
        # Names of columns and values, not of the workflow
        "normalized", "cell_type", "niche", "cell_type_new", "leiden_new", "qc_nr_feats",
        "nr_feats", "total_expr")
    for (s in sk) {
        expect_true(nzchar(s$description) && nzchar(s$body))
        expect_match(guide$description, s$name, fixed = TRUE)
        ticks <- regmatches(s$body, gregexpr("`[a-z][a-z_0-9]*`", s$body))[[1L]]
        expect_identical(setdiff(gsub("`", "", ticks), known), character(), info = s$name)
    }
    expect_match(.lens_run_tool(tools, "analysis_guide", list(name = "niches"), NULL, NULL)$text, "k-means")
    expect_true(.lens_run_tool(tools, "analysis_guide", list(name = "nope"), NULL, NULL)$error)
})

test_that("a tool that waits: its promise is a result, with its warnings, and answers the CLI's call", {
    wait_tool <- function(tick) list(list(name = "slow", run = function(v, a, h) {
        warning("before")
        promises::promise(function(resolve, reject) later::later(function() resolve("done"), 0.1))
    }))
    r <- .lens_run_tool(wait_tool(), "slow", list(), NULL, NULL)
    expect_true(promises::is.promise(r))
    expect_identical(tool_value(r), list(text = "done\nNote: before", error = FALSE))
})

# ── Saved chats (adr/0052) ───────────────────────────────────────────────────

test_that("a chat file is written whole, read back checked, listed and deleted; links and bad ids are refused", {
    dir <- withr::local_tempdir()
    turns <- list(list(role = "user", text = "colour by cluster\nplease", from = "page"),
        list(role = "assistant", done = TRUE, cost = NULL, parts = list(
            list(type = "text", text = "Done."),
            list(type = "tool", id = "t1", name = "colour_by", input = structure(list(), names = character()),
                code = 'viewer$color_by("leiden")', result = "ok", error = FALSE))))
    id1 <- .new_chat_id()
    expect_match(id1, .chat_id_re)
    .write_chat(dir, list(format = .chat_format, id = id1, title = .chat_title(turns), created = 100,
        updated = 200, model = "claude-opus-5-5", turns = turns))
    expect_identical(list.files(dir), paste0(id1, ".json"))   # no temp file left
    x <- .read_chat(dir, id1)
    expect_identical(x$title, "colour by cluster")
    expect_identical(x$turns[[2L]]$parts[[2L]]$code, 'viewer$color_by("leiden")')
    h <- .chat_history_df(x$turns)
    expect_identical(h$role, c("user", "assistant"))
    expect_identical(h$tools[2L], "colour_by")

    # Not chats: a file under another name, garbage, another format, an id not its own
    writeLines("{", file.path(dir, "20260101-000000-aaaaaa.json"))
    writeLines('{"format": 99, "id": "20260101-000000-bbbbbb", "turns": []}', file.path(dir, "20260101-000000-bbbbbb.json"))
    writeLines('{"format": 1, "id": "20260101-000000-zzzzzz", "turns": []}', file.path(dir, "20260101-000000-cccccc.json"))
    writeLines("{}", file.path(dir, "notes.json"))
    id2 <- "20260102-000000-dddddd"
    .write_chat(dir, list(format = 1L, id = id2, title = "older", created = 50, updated = 300, turns = list(
        list(role = "user", text = "hi"), list(role = "system", text = "dropped"), "dropped"))) 
    ch <- .list_chats(dir)
    expect_identical(ch$id, c(id2, id1))   # the latest written first
    expect_identical(ch$messages, c(1L, 1L))
    expect_s3_class(ch$updated, "POSIXct")
    expect_length(.read_chat(dir, id2)$turns, 1L)
    expect_identical(nrow(.list_chats(file.path(dir, "none"))), 0L)

    expect_error(.delete_chat(dir, "../x", "s"), "must be one chat id")
    expect_error(.delete_chat(dir, "20260101-000000-aaaaaa", "s"), "no saved chat")
    .delete_chat(dir, id2, "s")
    expect_identical(.list_chats(dir)$id, id1)

    skip_on_os("windows")
    other <- withr::local_tempdir()
    link <- file.path(withr::local_tempdir(), "chats")
    file.symlink(other, link)
    expect_error(.write_chat(link, list(id = id1)), "is a link")
    expect_identical(nrow(.list_chats(link)), 0L)
    file.symlink(file.path(dir, paste0(id1, ".json")), file.path(other, "20260103-000000-eeeeee.json"))
    expect_null(.read_chat(other, "20260103-000000-eeeeee"))
})

test_that("chats are saved as they go, kept by a new chat, listed, read and deleted from R and the page", {
    bin <- fake_claude()
    td <- tempfile("lensproj_")
    bx <- lens_bins_fixture()
    withr::local_options(GiottoLens.claude_bin = bin)
    v <- suppressMessages(launch_lens(bx$mem, spat_unit = "bin", feat_type = NULL, open = FALSE, project = td))
    on.exit({ suppressMessages(v$close(discard = TRUE)); unlink(td, recursive = TRUE) }, add = TRUE)
    priv <- lens_priv(v)
    dir <- file.path(.lens_dir(priv$project), "chats")
    expect_identical(nrow(v$chats()), 0L)

    utils::capture.output(v$chat("first question", timeout = 60))
    utils::capture.output(v$chat("second question", timeout = 60))
    # In the project's lens/chats/, as the conversation goes
    ch <- v$chats()
    expect_identical(nrow(ch), 1L)
    expect_identical(ch$title, "first question")
    expect_identical(ch$messages, 2L)
    expect_identical(ch$model, "fake-model")
    expect_true(file.exists(file.path(dir, paste0(ch$id, ".json"))))
    first <- ch$id
    expect_identical(priv$lens_assistant$current_chat(), first)
    # A saved project lists no chat folder as a save
    expect_false("chats" %in% v$saves(sessions = TRUE)$name)

    # A new chat keeps the old one
    v$chat_reset()
    expect_identical(nrow(v$chat_history()), 0L)
    utils::capture.output(v$chat("another topic", timeout = 60))
    ch <- v$chats()
    expect_identical(nrow(ch), 2L)
    expect_setequal(ch$title, c("first question", "another topic"))
    old <- v$chat_history(first)
    expect_identical(old$text, c("first question", "you said: first question",
        "second question", "you said: second question"))
    expect_error(v$chat_history("20260101-000000-aaaaaa"), "no saved chat")
    expect_error(v$chat_history("nope"), "must be one chat id")

    # The page: the list, one chat, a delete
    l <- lens_ask(v, op = "chats")$data
    expect_identical(l$current, priv$lens_assistant$current_chat())
    expect_length(l$chats, 2L)
    expect_true(is.numeric(l$chats[[1L]]$updated) && l$chats[[1L]]$updated > 1e12)   # ms
    one <- lens_ask(v, op = "chat", id = first)$data
    expect_identical(one$title, "first question")
    expect_length(one$turns, 4L)
    l <- lens_ask(v, op = "chat_delete", id = first)$data
    expect_length(l$chats, 1L)
    expect_false(file.exists(file.path(dir, paste0(first, ".json"))))

    # Deleting the chat under way starts a new one, and it is not written back
    cur <- priv$lens_assistant$current_chat()
    v$chat_delete(cur)
    expect_null(priv$lens_assistant$current_chat())
    expect_identical(nrow(v$chat_history()), 0L)
    expect_identical(nrow(v$chats()), 0L)
    expect_error(v$chat_delete(cur), "no saved chat")
})

test_that("a chat that cannot be saved goes on, and the page is told why", {
    bin <- fake_claude()
    fx <- lens_fixture()
    blocker <- tempfile("blocker_")
    writeLines("a file, not a folder", blocker)
    withr::local_options(GiottoLens.claude_bin = bin, GiottoLens.chat_dir = file.path(blocker, "chats"))
    v <- suppressMessages(launch_lens(fx$gpoints, fx$gpolygons, open = FALSE))
    on.exit(suppressMessages(v$close(discard = TRUE)), add = TRUE)
    expect_warning(utils::capture.output(ans <- v$chat("hello", timeout = 60)), NA)
    expect_identical(ans, "you said: hello")
    st <- lens_priv(v)$assistant_state()
    expect_true(is.character(st$save_error) && nzchar(st$save_error))
    expect_identical(nrow(v$chats()), 0L)
})
