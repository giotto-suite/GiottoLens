# The assistant with a model on this computer (R/assistant-ollama.R, adr/0054),
# through a stand-in for the Ollama server (helper-assistant.R)

test_that("a model of Ollama's answers, calls the viewer's tools, is stopped and goes on", {
    use_fake_ollama()
    # A proxy the computer uses is not given the conversation
    withr::local_envvar(http_proxy = "http://127.0.0.1:1", HTTP_PROXY = "http://127.0.0.1:1", no_proxy = "")
    fx <- lens_fixture()
    v <- suppressMessages(launch_lens(fx$gpoints, fx$gpolygons, open = FALSE))
    on.exit(suppressMessages(v$close(discard = TRUE)), add = TRUE)
    state <- function() lens_priv(v)$lens_assistant$state()
    ask <- function(text) { utils::capture.output(v$chat(text, timeout = 60)); a <- state(); a$turns[[length(a$turns)]] }
    said <- function(t) t$parts[[length(t$parts)]]$text

    # No notice to accept; the first model that can use tools
    t <- ask("h\u00e9llo")
    expect_identical(t$parts, list(list(type = "text", text = "you said: h\u00e9llo")))
    expect_true(t$done)
    expect_null(t$error)
    expect_identical(state()$model, "here:4b")
    # Its tools are not served to anyone
    expect_null(lens_priv(v)$routes$mcp)

    t <- ask("tool:clear_selection")
    expect_identical(vapply(t$parts, `[[`, "", "type"), c("tool", "text"))
    expect_false(t$parts[[1L]]$error)
    expect_match(t$parts[[1L]]$code, "viewer$", fixed = TRUE)
    expect_match(said(t), "tool clear_selection said: ")
    t <- ask('tool:colour_by {"column":"no_such"}')
    expect_true(t$parts[[1L]]$error)
    expect_match(said(t), "said: Error: ")
    t <- ask("tool:no_such_tool")
    expect_match(said(t), "No tool 'no_such_tool'")

    # The conversation is sent whole
    t <- ask("count")
    x <- jsonlite::fromJSON(said(t))
    expect_identical(x$roles[1:4], c("system", "user", "assistant", "user"))
    expect_identical(sum(x$roles == "tool"), 3L)
    expect_identical(x$ctx, 32768L)
    expect_identical(x$tools, length(.lens_assistant_tools()))
    expect_identical(ask("think")$parts, list(list(type = "text", text = "done thinking")))

    # What goes wrong is said, and the chat goes on
    expect_identical(ask("fail")$error, "Ollama: the model runner stopped")
    t <- ask("cut")
    expect_match(t$error, "cut short")
    t <- ask("midway")
    expect_identical(said(t), "half")
    expect_identical(t$error, "Ollama: out of memory")
    t <- ask("loop")
    expect_match(t$error, "Stopped after 40 rounds")
    expect_length(t$parts, 40L)

    v$chat("slow", wait = FALSE)
    a <- lens_priv(v)$lens_assistant
    pump_until(function() FALSE, 0.5)
    expect_true(a$busy())
    a$cancel()
    expect_false(a$busy())
    s <- state()
    expect_identical(s$turns[[length(s$turns)]]$error, "Stopped.")
    expect_identical(said(ask("more")), "you said: more")
    # Closed while it answers
    v$chat("slow", wait = FALSE)
    a$reset()
    expect_false(a$busy())
    expect_length(state()$turns, 0L)
})

test_that("a tool stopped while it waits leaves a conversation the model can go on with", {
    use_fake_ollama()
    got <- list()
    ended <- NULL
    b <- OllamaBackend$new(.assistant_provider("ollama"), list(model = function() "", tools = function() list(),
        call_tool = function(name, args) promises::promise(function(resolve, reject)
            later::later(function() resolve(list(text = "too late")), 1))),
        list(model = identity, text_start = function() NULL, text = function(d) got <<- c(got, d),
            tool_start = function(...) NULL, tool_end = function(id, text, error) got <<- c(got, text),
            done = function(error, ...) ended <<- list(error), died = stop, tick = function() NULL))
    b$send("tool:wait")
    pump_until(function() FALSE, 0.7)
    b$interrupt()
    expect_identical(ended, list(NULL))
    expect_identical(got, list("stopped"))
    # The late result is dropped
    pump_until(function() FALSE, 1)
    expect_length(got, 1L)
    ended <- NULL
    b$send("count")
    expect_true(pump_until(function() !is.null(ended), 10))
    expect_identical(jsonlite::fromJSON(got[[2L]])$roles, c("system", "user", "assistant", "tool", "user"))
    b$stop()
    expect_false(b$alive())
})

test_that("only models that run on this computer are offered or used", {
    use_fake_ollama()
    ids <- function() vapply(.ollama_models(), `[[`, "", "id")
    # No embedding model, nor those that run on Ollama's servers; `big:35b` lists
    # no capabilities and is asked
    expect_identical(ids(), c("here:4b", "big:35b"))
    for (m in c("far:cloud", "far2", "embed:1b", "nope")) {
        expect_error(.ollama_model(m), "no model")
        withr::with_options(list(GiottoLens.assistant_model = m), {
            expect_match(.assistant_unavailable(), m, fixed = TRUE)
            expect_false(.assistant_setup_status()$ready)
        })
    }
    for (u in c("http://example.org:11434", "https://ollama.com", "http://127.0.0.1.example.org", "http://localhost@example.org",
        "http://127.0.0.1:11434/x")) withr::with_options(list(GiottoLens.ollama_url = u), {
        expect_error(.ollama_url(), "must be on this computer")
        expect_length(.ollama_models(), 0L)
        expect_match(.assistant_unavailable(), "must be on this computer")
        expect_false(.assistant_setup_status()$ready)
    })
    for (u in c("http://localhost:11434/", "http://[::1]:11434")) withr::with_options(list(GiottoLens.ollama_url = u),
        expect_no_error(.ollama_url()))
})

test_that("a reply cut anywhere, within a character too, is put together", {
    text <- character()
    read <- .json_lines(function(e) text <<- c(text, e$content))
    line <- function(s) charToRaw(enc2utf8(paste0("{\"content\":\"", s, "\"}\n")))
    bytes <- c(line("caf\u00e9 "), line("\u7d30\u80de"))
    for (x in bytes[-length(bytes)]) read(x)
    # The last line has no end of its own
    expect_identical(text, "caf\u00e9 ")
    read(NULL)
    expect_identical(paste(text, collapse = ""), "caf\u00e9 \u7d30\u80de")
})

test_that("Ollama downloads a model, which is then the one chosen", {
    use_fake_ollama(models = "embed:1b")
    withr::defer({ .ollama_pull_cancel(); lens_preferences(reset = "assistant_model_ollama") })
    utils::capture.output(st <- lens_assistant_setup(pull = "new:2b"))
    expect_true(st$ready)
    expect_identical(st$model, "new:2b")
    expect_null(.assistant_setup_status()$pull)
    # What goes wrong is said, and stays to be read
    expect_error(lens_assistant_setup(pull = "none:1b"), "file does not exist")
    expect_match(.assistant_setup_status()$pull$error, "file does not exist")
    expect_error(lens_assistant_setup(pull = "half:1b"), "cut short")
    expect_error(lens_assistant_setup(pull = "embed:1b"), "cannot use tools")
    expect_identical(lens_preferences()$assistant_model_ollama, "new:2b")
    # Refused before anything is asked
    expect_error(lens_assistant_setup(pull = "big:cloud"), "runs on Ollama's servers")
    for (bad in list("", "a b", "--x", NA, c("a", "b"))) expect_error(lens_assistant_setup(pull = bad), "named as on")
    expect_error(lens_assistant_setup(provider = "gemini", pull = "new:2b"), "`pull` downloads")
    # One at a time, and given up
    ended <- FALSE
    .ollama_pull("slow:1b", "[t]", function(err) ended <<- is.null(err))
    pump_until(function() FALSE, 0.3)
    expect_error(.ollama_pull("new:2b", "[t]"), "is being downloaded")
    expect_identical(.assistant_setup_status()$pull$model, "slow:1b")
    .ollama_pull_cancel()
    expect_true(ended)
    expect_null(.assistant_setup_status()$pull)
})

test_that("Ollama's setup says what is missing: the server, then a model", {
    p <- use_fake_ollama()
    withr::defer(lens_preferences(reset = "assistant_model_ollama"))
    out <- utils::capture.output(st <- lens_assistant_setup(model = "big:35b", accept = TRUE))
    expect_true(st$ready)
    expect_identical(st$model, "big:35b")
    expect_identical(st$package, "curl")
    expect_true(any(grepl("your data stays on this computer", out)))
    expect_false(any(grepl("notice", out)))
    expect_error(lens_assistant_setup(model = "far2"), "must be one of")
    expect_error(lens_assistant_setup(sign_in = TRUE), "needs no sign-in")
    expect_error(lens_assistant_setup(sign_in = FALSE), "needs no sign-in")
    expect_error(lens_assistant_setup(sign_in = "link"), "needs no sign-in")
    # The server stopped
    p$kill()
    st <- .assistant_setup_status()
    expect_false(st$running)
    expect_false(st$ready)
    expect_match(.assistant_unavailable(), "Ollama")
    use_fake_ollama(models = "embed:1b")
    lens_preferences(reset = "assistant_model_ollama")
    expect_match(.assistant_unavailable(), "no model that can use tools")
    expect_true(any(grepl("pull = ", utils::capture.output(lens_assistant_setup()))))
})
