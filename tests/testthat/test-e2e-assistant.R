# Browser: the Assistant panel in the left tray (adr/0051), with a stand-in for
# the Claude Code CLI (helper-assistant.R)

test_that("the Assistant panel sends what is typed, shows the reply and its tool calls with their R code", {
    bin <- fake_claude()
    fx <- lens_fixture()
    # A chat folder of its own: the run's is shared by every test that chats
    withr::local_options(GiottoLens.claude_bin = bin, GiottoLens.chat_dir = withr::local_tempdir())
    v <- suppressMessages(launch_lens(fx$gpoints, fx$gpolygons, open = FALSE))
    on.exit(suppressMessages(v$close(discard = TRUE)), add = TRUE)
    suppressMessages(v$push_metadata(fx$meta))
    br <- lens_browser(v$url)
    on.exit(br$close(), add = TRUE)
    expect_true(pump_until(function() v$connected(), 30))
    expect_true(browser_wait(br, "window.__giottolens?.state.cells?.n === 100"))
    q <- function(sel) sprintf("document.querySelector('[data-panel=assistant] %s')", sel)

    # Opened from the tools rail into the left tray, with suggestions
    br$js("document.querySelector('[data-panel=tools] [data-act=assistant]').click()")
    expect_true(browser_wait(br, sprintf("!!%s", q(".as-suggest"))))
    p <- v$panels()
    expect_identical(p$group[p$id == "assistant"], "drawer")

    # Typed and sent with Enter: R runs it, the page shows the turn and its tool
    send <- function(text) br$js(sprintf("(() => { const i = %s; i.value = %s;
        i.dispatchEvent(new KeyboardEvent('keydown', { key: 'Enter', bubbles: true })); })()",
        q(".as-input"), encodeString(text, quote = "'")))
    send('tool:select_categories {"column": "leiden_clus", "values": ["a"]}')
    expect_true(browser_wait(br, sprintf("%s?.textContent.startsWith('tool said:')", q(".as-text"))))
    expect_true(browser_wait(br, sprintf("!%s", q(".as-typing"))))
    expect_length(v$selection, 50L)
    expect_identical(br$js(sprintf("%s.textContent", q(".as-tool-label"))),
        "select categories column=leiden_clus values=a")
    expect_identical(br$js(sprintf("%s.textContent", q(".as-tool .as-code"))),
        'viewer$select(lens_categories("leiden_clus", c("a")))')
    expect_identical(br$js(sprintf("%s.textContent", q(".as-user"))), v$chat_history()$text[1L])

    # Asked in R: the panel shows it too
    utils::capture.output(v$chat("from R", timeout = 60))
    expect_true(browser_wait(br, sprintf(
        "[...%s].map(e => e.textContent).join('|') === 'you said: from R'",
        sub("querySelector", "querySelectorAll", q(".as-reply:last-child .as-text")))))
    expect_identical(br$js(sprintf("[...%s].length", sub("querySelector", "querySelectorAll", q(".as-user")))), 2L)

    # New chat clears both sides
    br$js(sprintf("%s.click()", q(".as-reset")))
    expect_true(pump_until(function() nrow(v$chat_history()) == 0L, 10))
    expect_true(browser_wait(br, sprintf("!%s && !!%s", q(".as-user"), q(".as-suggest"))))

    # The chat ended is saved (adr/0052): listed, opened read-only, deleted
    utils::capture.output(v$chat("a second chat", timeout = 60))
    all <- function(sel) sub("querySelector", "querySelectorAll", q(sel))
    br$js(sprintf("%s.click()", q(".as-history")))
    expect_true(browser_wait(br, sprintf("[...%s].length === 2", all(".as-chat"))))
    expect_match(br$js(sprintf("%s.textContent", q(".as-chat:nth-child(2) .as-chat-sub"))), "2 messages")
    expect_match(br$js(sprintf("%s.textContent", q(".as-chat:nth-child(1) .as-chat-sub"))), "current")
    expect_identical(br$js(sprintf("getComputedStyle(%s).display", q(".as-form"))), "none")
    br$js(sprintf("%s.click()", q(".as-chat:nth-child(2) .as-chat-open")))
    expect_true(browser_wait(br, sprintf("[...%s].length === 2", all(".as-user"))))
    expect_identical(br$js(sprintf("%s.textContent", q(".as-tool .as-code"))),
        'viewer$select(lens_categories("leiden_clus", c("a")))')
    old <- v$chats()$id[2L]
    expect_identical(nrow(v$chat_history(old)), 4L)
    # Back to the list, and the old chat deleted there
    br$js(sprintf("%s.click()", q(".as-back")))
    expect_true(browser_wait(br, sprintf("[...%s].length === 2", all(".as-chat"))))
    br$js("window.confirm = () => true")
    br$js(sprintf("%s.click()", q(".as-chat:nth-child(2) .as-chat-del")))
    expect_true(browser_wait(br, sprintf("[...%s].length === 1", all(".as-chat"))))
    expect_identical(v$chats()$title, "a second chat")
    # The conversation under way, back where it was
    br$js(sprintf("%s.click()", q(".as-chat-open")))
    expect_true(browser_wait(br, sprintf("%s?.textContent === 'a second chat' && getComputedStyle(%s).display !== 'none'",
        q(".as-user"), q(".as-form"))))
    expect_no_browser_errors(br)
})

# The Assistant section of the Preferences dialog, by element
asu <- function(sel = "") sprintf("document.querySelector('.pref-dialog details[data-section=Assistant] %s')", sel)
asu_is <- function(br, sel) browser_wait(br, sprintf("!!%s", asu(sel)))
asu_no <- function(br, sel) br$js(sprintf("%s === null", asu(sel)))
asu_pick <- function(br, pref, value) br$js(sprintf(
    "(() => { const e = %s; e.value = '%s'; e.dispatchEvent(new Event('change')); })()",
    asu(sprintf("[data-pref=%s] select", pref)), value))

test_that("the Assistant panel opens its options in the preferences, which show the account, model and notice", {
    bin <- fake_claude()
    fx <- lens_fixture()
    withr::local_options(GiottoLens.claude_bin = bin, GiottoLens.assistant_accept = NULL,
        GiottoLens.chat_dir = withr::local_tempdir())
    withr::defer(lens_preferences(reset = c("assistant_model", "assistant_accepted")))
    v <- suppressMessages(launch_lens(fx$gpoints, fx$gpolygons, open = FALSE))
    on.exit(suppressMessages(v$close(discard = TRUE)), add = TRUE)
    br <- lens_browser(v$url)
    on.exit(br$close(), add = TRUE)
    expect_true(pump_until(function() v$connected(), 30))
    expect_true(browser_wait(br, "window.__giottolens?.state.cells?.n === 100"))

    # Opened by the panel itself, at the section; the panel asks for setup, not suggestions
    br$js("document.querySelector('[data-panel=tools] [data-act=assistant]').click()")
    expect_true(asu_is(br, ""))
    expect_true(br$js(sprintf("%s.open", asu())))
    expect_true(browser_wait(br, "!!document.querySelector('[data-panel=assistant] .as-setup-go')"))
    expect_false(br$js("!!document.querySelector('[data-panel=assistant] .as-suggest')"))
    # What is there already is not listed; the account and models are
    expect_true(asu_is(br, "[data-pref=assistant_model] select"))
    expect_true(asu_no(br, "[data-pref=package]"))
    expect_true(asu_no(br, "[data-pref=cli]"))
    expect_identical(br$js(sprintf("%s.innerText", asu("[data-pref=account] .pref-ctl"))), "Signed in as someone@example.org")
    expect_identical(br$js(sprintf("[...%s.options].map(o => o.value)", asu("[data-pref=assistant_provider] select"))),
        list("claude", "chatgpt", "gemini", "ollama"))
    expect_identical(br$js(sprintf("[...%s.options].map(o => o.value)", asu("[data-pref=assistant_model] select"))),
        list("opus", "sonnet", "haiku"))
    # The notice, in full until accepted; each choice saved at once
    expect_match(br$js(sprintf("%s.textContent", asu(".asu-notice summary"))), "sends your data to Anthropic")
    expect_true(br$js(sprintf("%s.open", asu(".asu-notice"))))
    asu_pick(br, "assistant_model", "sonnet")
    expect_true(pump_until(function() identical(lens_preferences()$assistant_model, "sonnet"), 10))
    br$js(sprintf("%s.click()", asu(".asu-accept input")))
    expect_true(pump_until(function() .assistant_accepted(), 10))
    expect_false(br$js(sprintf("%s.open", asu(".asu-notice"))))
    expect_true(browser_wait(br, "!!document.querySelector('[data-panel=assistant] .as-suggest')"))
    # Changed from R while open
    lens_preferences(assistant_model = "haiku")
    expect_true(browser_wait(br, sprintf("%s?.value === 'haiku'", asu("[data-pref=assistant_model] select"))))
    br$js("document.dispatchEvent(new KeyboardEvent('keydown', { key: 'Escape', bubbles: true }))")
    expect_true(browser_wait(br, "!document.querySelector('.pref-dialog')"))
    # The panel's options button opens it again
    expect_identical(br$js("document.querySelector('[data-panel=assistant] .as-setup').textContent"), "options")
    br$js("document.querySelector('[data-panel=assistant] .as-setup').click()")
    expect_true(browser_wait(br, sprintf("%s?.value === 'haiku' && %s.checked",
        asu("[data-pref=assistant_model] select"), asu(".asu-accept input"))))
    expect_no_browser_errors(br)
})

test_that("only what is missing is asked for, and signing in opens a tab, with the link and code below, then the models", {
    use_fake_app("chatgpt", signed_in = FALSE)
    use_fake_app("gemini", signed_in = FALSE)
    withr::local_options(GiottoLens.assistant_provider = NULL, GiottoLens.claude_bin = "/no/such/claude",
        GiottoLens.assistant_accept = NULL)
    withr::defer(lens_preferences(reset = grep("^assistant_", names(.lens_pref_spec()), value = TRUE)))
    fx <- lens_fixture()
    v <- suppressMessages(launch_lens(fx$gpoints, fx$gpolygons, open = FALSE))
    on.exit(suppressMessages(v$close(discard = TRUE)), add = TRUE)
    br <- lens_browser(v$url)
    on.exit(br$close(), add = TRUE, after = FALSE)
    expect_true(pump_until(function() v$connected(), 30))
    text <- function(s) br$js(sprintf("%s.innerText", asu(s)))
    # The tab, seen from here: `blocked` as a browser that opens none
    br$js("window.__tab = null; window.__blocked = false; window.open = () => window.__blocked ? null : (window.__tab = { location: {}, close() { this.closed = true; } }); true")
    browser_wait(br, "!!document.querySelector('[data-panel=tools] [data-act=assistant]')")
    br$js("document.querySelector('[data-panel=tools] [data-act=assistant]').click()")
    # Claude's app is not there: how to get it, and nothing further
    expect_true(asu_is(br, "[data-pref=cli]"))
    expect_match(text("[data-pref=cli]"), "Not installed. Install it from claude.com/claude-code", fixed = TRUE)
    for (gone in c("account", "assistant_model", "assistant_accepted")) expect_true(asu_no(br, sprintf("[data-pref=%s]", gone)))
    asu_pick(br, "assistant_provider", "chatgpt")
    expect_true(asu_is(br, ".asu-sign-in"))
    expect_identical(lens_preferences()$assistant_provider, "chatgpt")
    expect_true(asu_no(br, "[data-pref=cli]"))
    expect_true(asu_no(br, "[data-pref=assistant_model]"))
    br$js(sprintf("%s.click()", asu(".asu-sign-in")))
    expect_true(asu_is(br, ".asu-sign-in-code"))
    expect_identical(br$js("window.__tab.location.href"), "https://auth.openai.com/codex/device")
    expect_match(text("[data-pref=account]"), "A tab was opened in your browser to sign in to ChatGPT.", fixed = TRUE)
    expect_identical(text(".asu-sign-in-page"), "Alternatively, use this link")
    expect_identical(text(".asu-sign-in-code code"), "ABCD-12345")
    # The notice may be accepted meanwhile: the sign-in goes on
    br$js(sprintf("%s.click()", asu(".asu-accept input")))
    # Done there: the account and the models, by themselves
    expect_true(browser_wait(br, sprintf("[...(%s?.options ?? [])].some(o => o.value === 'gpt-a')",
        asu("[data-pref=assistant_model] select"))))
    expect_identical(text("[data-pref=account] .pref-ctl"), "Signed in as someone@example.org")
    expect_true(pump_until(function() .assistant_accepted(), 10))
    expect_true(br$js(sprintf("%s.checked", asu(".asu-accept input"))))
    # Gemini, its tab blocked: the link alone, and its code pasted here
    br$js("window.__blocked = true")
    asu_pick(br, "assistant_provider", "gemini")
    expect_true(browser_wait(br, sprintf("!!%s && %s.value === 'gemini'", asu(".asu-sign-in"),
        asu("[data-pref=assistant_provider] select"))))
    expect_true(asu_no(br, "[data-pref=assistant_model]"))
    br$js(sprintf("%s.click()", asu(".asu-sign-in")))
    expect_true(asu_is(br, ".asu-sign-in-paste input"))
    expect_match(text("[data-pref=account]"), "Your browser blocked the sign-in tab.", fixed = TRUE)
    br$js(sprintf("(() => { const i = %s; i.value = 'good'; i.dispatchEvent(new Event('input')); %s.click(); })()",
        asu(".asu-sign-in-paste input"), asu(".asu-sign-in-paste button")))
    expect_true(asu_is(br, "[data-pref=assistant_model]"))
    # Closing the dialog ends a sign-in under way
    .assistant_sign_out(.assistant_provider("gemini"), "[test]")
    br$js("document.dispatchEvent(new KeyboardEvent('keydown', { key: 'Escape', bubbles: true }))")
    br$js("document.querySelector('[data-panel=assistant] .as-setup').click()")
    expect_true(asu_is(br, ".asu-sign-in"))
    br$js(sprintf("%s.click()", asu(".asu-sign-in")))
    expect_true(asu_is(br, ".asu-sign-in-paste input"))
    br$js("document.dispatchEvent(new KeyboardEvent('keydown', { key: 'Escape', bubbles: true }))")
    expect_true(pump_until(function() is.null(.sign_ins$gemini), 10))
    expect_no_browser_errors(br)
})

test_that("Ollama asks for no account or notice, and offers the models on this computer", {
    p <- use_fake_ollama()
    withr::local_options(GiottoLens.assistant_provider = NULL, GiottoLens.claude_bin = "/no/such/claude")
    withr::defer(lens_preferences(reset = grep("^assistant_", names(.lens_pref_spec()), value = TRUE)))
    fx <- lens_fixture()
    v <- suppressMessages(launch_lens(fx$gpoints, fx$gpolygons, open = FALSE))
    on.exit(suppressMessages(v$close(discard = TRUE)), add = TRUE)
    br <- lens_browser(v$url)
    on.exit(br$close(), add = TRUE, after = FALSE)
    expect_true(pump_until(function() v$connected(), 30))
    browser_wait(br, "!!document.querySelector('[data-panel=tools] [data-act=assistant]')")
    br$js("document.querySelector('[data-panel=tools] [data-act=assistant]').click()")
    expect_true(asu_is(br, "[data-pref=cli]"))
    asu_pick(br, "assistant_provider", "ollama")
    expect_true(asu_is(br, "[data-pref=assistant_model] select"))
    expect_identical(br$js(sprintf("[...%s.options].map(o => o.value)", asu("[data-pref=assistant_model] select"))),
        list("here:4b", "big:35b"))
    expect_identical(br$js(sprintf("%s.innerText", asu("[data-pref=data] .pref-ctl"))), "Stays on the computer running R")
    for (gone in c("account", "assistant_accepted", "cli", "package")) expect_true(asu_no(br, sprintf("[data-pref=%s]", gone)))
    expect_identical(br$js(sprintf("[...%s.options].find(o => o.value === 'ollama').text",
        asu("[data-pref=assistant_provider] select"))), "Ollama (local)")
    # A model downloaded from here: how far it is, given up, one that is not
    # there, and one that is, then chosen
    get <- function(m) br$js(sprintf("(() => { const i = %s; i.value = '%s'; i.dispatchEvent(new Event('input')); %s.click(); })()",
        asu("[data-pref=pull] input"), m, asu(".asu-pull")))
    get("slow:1b")
    expect_true(asu_is(br, ".asu-progress"))
    expect_match(br$js(sprintf("%s.innerText", asu("[data-pref=pull]"))), "slow:1b: starting")
    br$js(sprintf("%s.click()", asu(".asu-pull-cancel")))
    expect_true(asu_is(br, ".asu-pull"))
    get("none:1b")
    expect_true(browser_wait(br, sprintf("/file does not exist/.test(%s?.innerText ?? '')", asu("[data-pref=pull]"))))
    expect_true(browser_wait(br, sprintf("%s?.disabled === false", asu(".asu-pull"))))
    get("new:2b")
    expect_true(browser_wait(br, sprintf("%s?.value === 'new:2b'", asu("[data-pref=assistant_model] select"))))
    expect_true(asu_no(br, ".asu-problem"))
    asu_pick(br, "assistant_model", "big:35b")
    expect_true(pump_until(function() identical(lens_preferences()$assistant_model_ollama, "big:35b"), 10))
    # The panel can be used at once
    expect_true(browser_wait(br, "!!document.querySelector('[data-panel=assistant] .as-suggest')"))
    utils::capture.output(v$chat("hello", timeout = 30))
    expect_true(browser_wait(br, "document.querySelector('[data-panel=assistant]').innerText.includes('you said: hello')"))
    expect_true(browser_wait(br, "document.querySelector('[data-panel=assistant]').innerText.includes('big:35b')"))
    # Opened again with the server stopped
    p$kill()
    br$js("document.dispatchEvent(new KeyboardEvent('keydown', { key: 'Escape', bubbles: true }))")
    br$js("document.querySelector('[data-panel=assistant] .as-setup').click()")
    expect_true(browser_wait(br, sprintf("/Not running|Not installed/.test(%s?.innerText ?? '')", asu("[data-pref=cli]"))))
    expect_no_browser_errors(br)
})
