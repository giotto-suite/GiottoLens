# The assistant with ChatGPT and Gemini (R/assistant-providers.R, adr/0053),
# through stand-ins for their apps (helper-assistant.R)

for (who in c("chatgpt", "gemini")) test_that(paste(who, "answers, calls the viewer's tools, is stopped and goes on"), {
    use_fake_app(who)
    fx <- lens_fixture()
    v <- suppressMessages(launch_lens(fx$gpoints, fx$gpolygons, open = FALSE))
    on.exit(suppressMessages(v$close(discard = TRUE)), add = TRUE)
    label <- .assistant_provider()$label
    ask <- function(text) { utils::capture.output(v$chat(text, timeout = 60)); a <- lens_priv(v)$lens_assistant$state()
        a$turns[[length(a$turns)]] }
    t <- ask("hello")
    expect_identical(t$parts, list(list(type = "text", text = "you said: hello")))
    expect_true(t$done)
    expect_null(t$error)
    expect_match(lens_priv(v)$lens_assistant$state()$model, if (who == "chatgpt") "gpt-a" else "Gemini 4 Neon")
    # A tool: it ran in the viewer, with its R code
    t <- ask('tool:clear_selection {}')
    expect_identical(vapply(t$parts, `[[`, "", "type"), c("tool", "text"))
    expect_identical(t$parts[[1L]]$name, "clear_selection")
    expect_false(t$parts[[1L]]$error)
    expect_match(t$parts[[1L]]$code, "viewer$", fixed = TRUE)
    t <- ask('tool:colour_by {"column":"no_such"}')
    expect_true(t$parts[[1L]]$error)
    expect_match(ask("fail")$error, if (who == "chatgpt") "usage limit reached" else "quota reached")
    if (who == "chatgpt") expect_identical(ask("ask")$parts[[1L]]$text, "you said: refused 77 TRUE")

    # Stopped, and the next message goes on with the same conversation
    v$chat("slow", wait = FALSE)
    a <- lens_priv(v)$lens_assistant
    pump_until(function() FALSE, 1)
    a$cancel()
    expect_true(pump_until(function() !a$busy(), 10))
    s <- a$state()
    expect_identical(s$turns[[length(s$turns)]]$error, "Stopped.")
    t <- ask(if (who == "gemini") "resumed?" else "more")
    expect_identical(t$parts[[1L]]$text, if (who == "gemini") "you said: TRUE" else "you said: more")
    # Stopped at once, before the app has begun
    v$chat("slow", wait = FALSE)
    a$cancel()
    expect_true(pump_until(function() !a$busy(), 10))

    # A tool of the app's own ends it
    t <- ask("own tool")
    expect_match(t$error, "used a tool of its own")
    expect_match(t$error, .assistant_provider()$cli, fixed = TRUE)
    expect_null(lens_priv(v)$routes$mcp)
    expect_identical(ask("back")$parts[[1L]]$text, "you said: back")
})

test_that("an app not signed in, or too old, says so; its setup signs in and out", {
    for (who in c("chatgpt", "gemini")) local({
        bin <- use_fake_app(who, signed_in = FALSE)
        p <- .assistant_provider()
        withr::defer(lens_preferences(reset = c("assistant_provider", p$model_pref, p$accepted_pref)))
        fx <- lens_fixture()
        v <- suppressMessages(launch_lens(fx$gpoints, fx$gpolygons, open = FALSE))
        on.exit(suppressMessages(v$close(discard = TRUE)), add = TRUE)
        utils::capture.output(v$chat("hello", timeout = 60))
        s <- lens_priv(v)$lens_assistant$state()
        expect_match(s$turns[[2L]]$error, paste(p$label, "is not signed in"))
        st <- .assistant_setup_status(auth = TRUE)
        expect_false(st$signed_in)
        expect_identical(st$provider, who)
        expect_true(st$signs_in)
        expect_match(st$notice[1L], paste("sends your data to", p$company))
        # Signed in, in the browser of R's computer
        out <- utils::capture.output(r <- suppressMessages(lens_assistant_setup(sign_in = TRUE)))
        expect_true(r$signed_in)
        expect_true(any(grepl("signed in as someone@example.org", out, fixed = TRUE)))
        # Nothing the sign-in printed
        expect_false(any(grepl("auth.example.org|secret", out)))
        utils::capture.output(v$chat("hello", timeout = 60))
        expect_identical(utils::tail(v$chat_history()$text, 1L), "you said: hello")
        # From R: out, then in
        out <- utils::capture.output(r <- lens_assistant_setup(sign_in = FALSE))
        expect_false(r$signed_in)
        expect_true(any(grepl("sign_in = TRUE", out, fixed = TRUE)))
        out <- utils::capture.output(r <- suppressMessages(lens_assistant_setup(sign_in = TRUE)))
        expect_true(r$signed_in)
        # Too old for the lock-down to have been checked
        withr::with_envvar(c(FAKE_VERSION = "0.1.0"), {
            st <- .assistant_setup_status(auth = TRUE)
            expect_false(st$new_enough)
            expect_false(st$ready)
            expect_match(.assistant_unavailable(), paste("needs", p$cli, p$min_version, "or later; this is 0.1.0"))
        })
    })
    expect_error(lens_assistant_setup(provider = "claude", sign_in = TRUE), "in a terminal: claude auth login")
    expect_error(lens_assistant_setup(provider = "other"), "`provider` must be one of")
})

test_that("signing in by link gives the page and code to who asked alone, and takes a code back", {
    ask <- function(v, who, got) lens_priv(v)$ask(list(op = "assistant_sign_in", provider = who),
        function(x, type = "answer") got[[type]] <- x)
    fx <- lens_fixture()
    v <- suppressMessages(launch_lens(fx$gpoints, fx$gpolygons, open = FALSE))
    on.exit(suppressMessages(v$close(discard = TRUE)), add = TRUE)
    local({
        use_fake_app("chatgpt", signed_in = FALSE)
        p <- .assistant_provider()
        got <- new.env()
        ask(v, "chatgpt", got)
        expect_true(pump_until(function() !is.null(got$assistant_sign_in), 20))
        expect_null(got$answer)
        expect_identical(got$assistant_sign_in[c("provider", "url", "code", "paste")], list(provider = "chatgpt",
            url = "https://auth.openai.com/codex/device", code = "ABCD-12345", paste = FALSE))
        expect_true(pump_until(function() !is.null(got$answer), 20))
        expect_true(got$answer$data$signed_in)
        # The account, for who asked: not in what every page is sent
        expect_identical(got$answer$data$account, "someone@example.org")
        expect_null(lens_priv(v)$assistant_state()$setup$account)
        expect_null(.sign_ins[[p$id]])
        # From R
        said <- testthat::capture_messages(utils::capture.output(r <- lens_assistant_setup(sign_in = "link")))
        expect_match(paste(said, collapse = ""), "https://auth.openai.com/codex/device\nand enter the code ABCD-12345", fixed = TRUE)
        expect_true(r$signed_in)
        # Another site's page is not shown; a refusal says why
        for (e in list(c(FAKE_LOGIN_URL = "https://auth.openai.com.example.org/x"), c(FAKE_LOGIN_ERROR = "1"))) withr::with_envvar(e, {
            got <- new.env()
            ask(v, "chatgpt", got)
            expect_true(pump_until(function() !is.null(got$answer), 20))
            expect_null(got$assistant_sign_in)
            expect_match(got$answer$error, "gave no sign-in page of OpenAI|not allowed")
        })
    })
    local({
        use_fake_app("gemini", signed_in = FALSE)
        p <- .assistant_provider()
        expect_error(.sign_in_paste(p, "good", "[x]"), "no sign-in to Gemini is waiting")
        for (code in c("bad", "good")) {
            got <- new.env()
            ask(v, "gemini", got)
            expect_true(pump_until(function() !is.null(got$assistant_sign_in), 20))
            expect_identical(got$assistant_sign_in$url, "https://accounts.google.com/o/x?state=1")
            expect_true(got$assistant_sign_in$paste)
            expect_error(lens_ask(v, op = "assistant_sign_in_code", provider = "gemini", code = "a\nb"), "not a sign-in code")
            lens_ask(v, op = "assistant_sign_in_code", provider = "gemini", code = code)
            expect_true(pump_until(function() !is.null(got$answer), 20))
            if (code == "bad") expect_match(got$answer$error, "the code was not accepted")
            else {
                expect_true(got$answer$data$signed_in)
                expect_identical(lapply(got$answer$data$models, `[`, c("id", "label")), list(
                    list(id = "gemini-4-neon-high", label = "Gemini 4 Neon (High)"),
                    list(id = "gemini-4-flash", label = "Gemini 4 Flash")))
            }
        }
        # Given up
        got <- new.env()
        ask(v, "gemini", got)
        expect_true(pump_until(function() !is.null(got$assistant_sign_in), 20))
        lens_ask(v, op = "assistant_sign_in_cancel", provider = "gemini")
        expect_true(pump_until(function() !is.null(got$answer), 20))
        expect_match(got$answer$error, "stopped")
        expect_null(.sign_ins[[p$id]])
    })
})

test_that("each provider has its own models and notice, and a chat is never passed to another", {
    use_fake_app("chatgpt")
    use_fake_app("gemini")
    claude <- fake_claude()
    withr::local_options(GiottoLens.claude_bin = claude, GiottoLens.assistant_provider = NULL,
        GiottoLens.assistant_accept = NULL, GiottoLens.assistant_model = NULL)
    withr::defer(lens_preferences(reset = grep("^assistant_", names(.lens_pref_spec()), value = TRUE)))
    expect_identical(.assistant_provider()$id, "claude")
    fx <- lens_fixture()
    v <- suppressMessages(launch_lens(fx$gpoints, fx$gpolygons, open = FALSE))
    on.exit(suppressMessages(v$close(discard = TRUE)), add = TRUE)
    utils::capture.output({
        lens_assistant_setup(accept = TRUE)
        v$chat("for Claude", timeout = 60)
    })
    first <- lens_priv(v)$lens_assistant$current_chat()
    # Looking at another provider in the dialog changes nothing
    s <- lens_ask(v, op = "assistant_setup", provider = "chatgpt")$data
    expect_identical(s$provider, "chatgpt")
    # The newest models, its first choice first, none hidden or legacy
    expect_identical(vapply(s$models, `[[`, "", "id"), c("gpt-a", "gpt-b"))
    expect_identical(s$models[[1L]]$about, "Most capable")
    expect_false(s$accepted)
    expect_identical(.assistant_provider()$id, "claude")
    expect_length(v$chat_history()$text, 2L)
    # Chosen, without its own notice accepted: Claude's does not count
    s <- lens_ask(v, op = "assistant_configure", provider = "chatgpt", model = "gpt-b", accept = FALSE)$data
    expect_identical(lens_preferences()$assistant_provider, "chatgpt")
    expect_identical(lens_preferences()$assistant_accepted, 2L)
    expect_error(v$chat("hi"), "data notice")
    # The chat with Claude ended, saved
    expect_length(v$chat_history()$text, 0L)
    expect_true(first %in% v$chats()$id)
    utils::capture.output({
        lens_assistant_setup(accept = TRUE)
        v$chat("for ChatGPT", timeout = 60)
    })
    a <- lens_priv(v)$lens_assistant
    expect_identical(a$state()$model, "gpt-b")
    expect_length(a$state()$turns, 2L)
    expect_false(identical(a$current_chat(), first))
    expect_error(lens_assistant_setup(model = "opus"), "must be one of")
    # Changed during an answer: that answer ends first
    v$chat("slow", wait = FALSE)
    pump_until(function() FALSE, 0.5)
    lens_preferences(assistant_provider = "gemini", assistant_accepted_gemini = 1L)
    .assistant_broadcast()
    expect_true(a$busy())
    expect_identical(a$provider()$id, "chatgpt")
    a$cancel()
    expect_true(pump_until(function() !a$busy(), 10))
    utils::capture.output(v$chat("for Gemini", timeout = 60))
    expect_identical(a$provider()$id, "gemini")
    expect_length(a$state()$turns, 2L)
    expect_identical(nrow(v$chats()), 3L)
})

test_that("what the apps are started with holds no secret and turns their own tools off", {
    bin <- use_fake_app("chatgpt")
    a <- .codex_args("/tmp/a \"b\"/models.json")
    expect_identical(a[1L], "app-server")
    expect_true(all(c("features.shell_tool=false", "sandbox_mode=\"read-only\"", "approval_policy=\"never\"",
        "web_search=\"disabled\"", "features.hooks=false", "features.plugins=false") %in% a))
    x <- jsonlite::fromJSON(.codex_catalog(bin), simplifyVector = FALSE)$models
    expect_length(x, 4L)
    expect_true(all(vapply(x, function(m) is.null(m$apply_patch_tool_type), NA)))
    # A list it cannot read, or a tool it cannot take out: no chat
    .forget_models(bin)
    testthat::local_mocked_bindings(.cli_out = function(...) "")
    expect_error(.codex_catalog(bin), "could not read")
    testthat::local_mocked_bindings(.cli_out = function(...) '{"models":[{"apply_patch_tool_type":{"kind":"x"}}]}')
    expect_error(.codex_catalog(bin), "could not turn off")

    dir <- withr::local_tempdir()
    .agy_folder(dir, "http://127.0.0.1:1/lens/t/mcp/SECRET")
    expect_false(any(grepl("SECRET", .agy_args(dir, "m", conversation = "c"))))
    s <- jsonlite::read_json(file.path(dir, "antigravity-cli", "settings.json"))
    expect_setequal(unlist(s$permissions$deny), .agy_off)
    expect_identical(unlist(s$permissions$allow), "mcp(giottolens/*)")
    agent <- readLines(file.path(dir, "config", "agents", "giottolens.md"))
    expect_true(all(c("tools: []", "excludeDefaultComponents: true") %in% agent))
    cfg <- file.path(dir, "config", "mcp_config.json")
    expect_identical(names(jsonlite::read_json(cfg)$mcpServers), "giottolens")
    skip_on_os("windows")
    expect_identical(format(file.mode(cfg)), "600")
})
