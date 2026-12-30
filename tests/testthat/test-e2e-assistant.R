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

test_that("the Assistant panel's setup dialog opens before the first chat, and Start needs the notice accepted", {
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
    d <- function(sel) sprintf("document.querySelector('[data-panel=assistant-setup] %s')", sel)
    all <- function(sel) sprintf("[...document.querySelectorAll('[data-panel=assistant-setup] %s')]", sel)

    # The panel opens the dialog by itself; the panel asks for setup, not suggestions
    br$js("document.querySelector('[data-panel=tools] [data-act=assistant]').click()")
    expect_true(browser_wait(br, "!!document.querySelector('[data-panel=assistant-setup]')"))
    expect_true(browser_wait(br, "!!document.querySelector('[data-panel=assistant] .as-setup-go')"))
    expect_false(br$js("!!document.querySelector('[data-panel=assistant] .as-suggest')"))
    # R's answer: processx, the CLI with its version, signed in; three models
    expect_true(browser_wait(br, sprintf("%s.length === 3 && %s.every(e => e.classList.contains('ok'))",
        all(".asu-req"), all(".asu-req"))))
    expect_match(br$js(sprintf("%s.map(e => e.textContent).join('|')", all(".asu-req"))), "9.9.9")
    expect_identical(br$js(sprintf("%s.map(e => e.value)", all(".asu-model input"))),
        list("opus", "sonnet", "haiku"))
    expect_match(br$js(sprintf("%s.textContent", d(".asu-notice-head"))), "sends your data to Anthropic")
    # Start waits for the notice
    expect_true(br$js(sprintf("%s.disabled", d(".asu-start"))))
    br$js(sprintf("%s.click()", d(".asu-model input[value=sonnet]")))
    br$js(sprintf("%s.click()", d(".asu-accept input")))
    expect_true(browser_wait(br, sprintf("!%s.disabled", d(".asu-start"))))
    expect_match(br$js(sprintf("%s.textContent", d(".asu-r"))),
        'lens_assistant_setup(provider = "claude", model = "sonnet", accept = TRUE)', fixed = TRUE)
    br$js(sprintf("%s.click()", d(".asu-start")))
    # Saved in R, and the panel is ready
    expect_true(browser_wait(br, "!document.querySelector('[data-panel=assistant-setup]')"))
    expect_true(pump_until(function() .assistant_accepted(), 10))
    expect_identical(lens_preferences()$assistant_model, "sonnet")
    expect_true(browser_wait(br, "!!document.querySelector('[data-panel=assistant] .as-suggest')"))
    # The footer's setup button opens it again, with what was saved
    br$js("document.querySelector('[data-panel=assistant] .as-setup').click()")
    expect_true(browser_wait(br, sprintf("!!%s && %s.checked && %s.textContent === 'save'",
        d(".asu-model input[value=sonnet]:checked"), d(".asu-accept input"), d(".asu-start"))))
    br$js("document.dispatchEvent(new KeyboardEvent('keydown', { key: 'Escape' }))")
    expect_true(browser_wait(br, "!document.querySelector('[data-panel=assistant-setup]')"))
    expect_no_browser_errors(br)
})
