# ── Who answers in the assistant: Claude, ChatGPT, Gemini (adr/0053) or Ollama ─
#
# Ollama runs a model on this computer (`local`) and is in R/assistant-ollama.R
# (adr/0054). Each other provider is reached through its company's own command-line app, signed
# in by the user: Claude Code, OpenAI's Codex CLI, Google's Antigravity CLI.
# GiottoLens never sees the sign-in. The apps are coding agents: each is started
# with everything of its own turned off (shell, files, web, the user's servers,
# rules and hooks), so the model has the viewer's tools and nothing else. How
# that is done was checked against the versions in `min_version`; an older app is
# refused, and an app that uses a tool of its own is stopped (`forbidden()`).
#
# .assistant_providers() describes them, and an AssistantBackend runs one: it
# starts the app, sends messages, and turns what the app prints into the events
# LensAssistant (R/assistant.R) keeps as turns.

.assistant_providers <- function() list(
    claude = list(id = "claude", label = "Claude", company = "Anthropic",
        cli = "Claude Code CLI", command = "claude", url = "https://claude.com/claude-code",
        min_version = NULL, option = "GiottoLens.claude_bin",
        account = "Claude account or API key",
        model_pref = "assistant_model", accepted_pref = "assistant_accepted", notice_version = 2L,
        # Signed in by the user, in a terminal
        sign_in = "claude auth login", signs_in = FALSE, update = "claude update",
        auth = .claude_auth, models = function(bin) .claude_models(), backend = function(...) ClaudeBackend$new(...)),
    chatgpt = list(id = "chatgpt", label = "ChatGPT", company = "OpenAI",
        cli = "Codex CLI", command = "codex", url = "https://developers.openai.com/codex/cli",
        min_version = "0.180.0", option = "GiottoLens.codex_bin",
        account = "ChatGPT account", sign_in_host = "auth.openai.com",
        model_pref = "assistant_model_chatgpt", accepted_pref = "assistant_accepted_chatgpt", notice_version = 1L,
        sign_in = "lens_assistant_setup(provider = \"chatgpt\", sign_in = TRUE)", signs_in = TRUE,
        update = "codex update",
        auth = .codex_auth, models = .codex_models, backend = function(...) CodexBackend$new(...)),
    gemini = list(id = "gemini", label = "Gemini", company = "Google",
        cli = "Antigravity CLI", command = "agy", url = "https://antigravity.google/product/antigravity-cli",
        min_version = "1.6.6", option = "GiottoLens.agy_bin",
        account = "Google account", sign_in_host = "accounts.google.com",
        model_pref = "assistant_model_gemini", accepted_pref = "assistant_accepted_gemini", notice_version = 1L,
        sign_in = "lens_assistant_setup(provider = \"gemini\", sign_in = TRUE)", signs_in = TRUE,
        update = "agy update",
        auth = .agy_auth, models = .agy_models, backend = function(...) AgyBackend$new(...)),
    # No account and no data notice: nothing leaves the computer
    ollama = list(id = "ollama", label = "Ollama", title = "Ollama (local)", company = "Ollama", local = TRUE,
        cli = "Ollama", command = "ollama", url = "https://ollama.com/download",
        min_version = NULL, option = "GiottoLens.ollama_url", model_pref = "assistant_model_ollama",
        sign_in = "", signs_in = FALSE,
        auth = function(bin) .unknown_auth(), models = .ollama_models, backend = function(...) OllamaBackend$new(...)))

# The R package a provider is reached with
.assistant_package <- function(p) if (isTRUE(p$local)) "curl" else "processx"
.has_package <- function(pkg) requireNamespace(pkg, quietly = TRUE)

# A provider by id, the one chosen when NULL: option
# GiottoLens.assistant_provider, else preference `assistant_provider`
.assistant_provider <- function(id = NULL) {
    all <- .assistant_providers()
    if (is.null(id)) {
        id <- getOption("GiottoLens.assistant_provider")
        if (!(is.character(id) && length(id) == 1L && id %in% names(all))) id <- .lens_pref("assistant_provider")
    }
    all[[id]]
}

# ── The apps ─────────────────────────────────────────────────────────────────

# Where the installers put a provider's app. An R started from the Dock or a
# desktop shortcut often has none of these on its PATH, so they are looked in
# too.
.cli_places <- function(p) {
    home <- path.expand("~")
    win <- .Platform$OS.type == "windows"
    exe <- if (win) paste0(p$command, ".exe") else p$command
    in_env <- function(var, ...) if (nzchar(Sys.getenv(var))) file.path(Sys.getenv(var), ...)
    c(file.path(home, ".local", "bin", exe),
        if (p$id == "claude") file.path(home, ".claude", "local", exe),
        if (p$id == "gemini") in_env("LOCALAPPDATA", "agy", "bin", exe),
        if (p$id == "ollama") c("/Applications/Ollama.app/Contents/Resources/ollama",
            in_env("LOCALAPPDATA", "Programs", "Ollama", exe)),
        file.path("/opt/homebrew/bin", exe), file.path("/usr/local/bin", exe),
        in_env("APPDATA", "npm", paste0(p$command, ".cmd")))
}

# A provider's app (its option, else on the PATH, else in a place its
# installers use), or "" when there is none
.cli_bin <- function(p = .assistant_provider(), places = .cli_places(p)) {
    # Ollama's option is its server's address, not its program
    bin <- if (isTRUE(p$local)) "" else getOption(p$option, "")
    if (nzchar(bin)) return(if (file.exists(bin)) bin else "")
    on_path <- unname(Sys.which(p$command))
    if (nzchar(on_path)) return(on_path)
    found <- Filter(file.exists, places)
    if (length(found)) found[[1L]] else ""
}

# A command's output lines, "" on failure; at most `secs` seconds. `any_status`
# keeps the output of a command that exits non-zero (`claude auth status`
# exits 1 when not signed in, with its JSON on stdout). `env`: named, set for
# the call (system2()'s `env` does nothing on Windows)
.cli_out <- function(bin, args, secs = 15, any_status = FALSE, env = NULL, stderr = FALSE) {
    if (length(env)) {
        old <- Sys.getenv(names(env), unset = NA, names = TRUE)
        do.call(Sys.setenv, as.list(env))
        on.exit({
            Sys.unsetenv(names(old)[is.na(old)])
            if (any(!is.na(old))) do.call(Sys.setenv, as.list(old[!is.na(old)]))
        })
    }
    out <- tryCatch(suppressWarnings(system2(bin, shQuote(args), stdout = TRUE, stderr = stderr,
        timeout = secs)), error = function(e) character())
    if (!any_status && !is.null(attr(out, "status")) && !identical(attr(out, "status"), 0L)) return("")
    paste(out, collapse = "\n")
}

# `<app> --version`, by path: kept for the session, since a call takes a
# moment and the page asks for the setup's state often
.cli_cache <- new.env(parent = emptyenv())
.cli_version <- function(bin) {
    if (!nzchar(bin)) return(NA_character_)
    key <- paste0("version:", bin)
    v <- .cli_cache[[key]]
    if (is.null(v)) {
        out <- .cli_out(bin, "--version", stderr = FALSE)
        m <- regmatches(out, regexpr("[0-9]+\\.[0-9]+\\.[0-9]+", out))
        v <- .cli_cache[[key]] <- if (length(m)) m else NA_character_
    }
    v
}

# Whether the app is one the lock-down was checked with, or later
.cli_new_enough <- function(p, bin) {
    if (is.null(p$min_version)) return(TRUE)
    v <- .cli_version(bin)
    !is.na(v) && package_version(v) >= p$min_version
}

.unknown_auth <- function() list(signed_in = NA, method = NA_character_, account = NULL)

# ── Setup: the models offered and the data notice ────────────────────────────

# Claude's models (the CLI's aliases: each the newest of its kind)
.claude_models <- function() list(
    list(id = "opus", label = "Opus", about = "most capable, slowest"),
    list(id = "sonnet", label = "Sonnet", about = "faster"),
    list(id = "haiku", label = "Haiku", about = "fastest, weaker at analyses"))

# The model of provider `p`: option GiottoLens.assistant_model, else its
# preference. "" leaves the choice to the app
.assistant_model <- function(p = .assistant_provider()) {
    m <- getOption("GiottoLens.assistant_model")
    if (is.character(m) && length(m) == 1L && nzchar(m)) m else .lens_pref(p$model_pref)
}

# The data notice of provider `p`. Bump its `notice_version` when what is sent
# changes, so everyone is asked again.
.assistant_notice <- function(p = .assistant_provider()) c(
    paste0("The assistant sends your data to ", p$company, "."),
    paste0("What you type, and what the viewer's tools return to ", p$label, ", go to ", p$company, "'s ",
        "servers to be processed: column and gene names, categories and counts, summaries of ",
        "expression by group, results of workflow steps (such as cluster markers) and, when ",
        p$label, " asks for one, screenshots of the view. Your data does not stay on this machine while you use the assistant."),
    paste0("It runs under your own ", p$account, ", on that account's terms, which also say whether ",
        p$company, " may train its models on what is sent",
        ". Do not use ",
        "it with data you may not share outside your institution, such as data under a data use ",
        "agreement or protected health information, unless your account is approved for it."),
    "The rest of GiottoLens sends nothing anywhere: it runs on this machine.")

# Whether the notice of `p` was accepted: option GiottoLens.assistant_accept
# (for scripts and tests), else the version accepted, kept as a preference
.assistant_accepted <- function(p = .assistant_provider()) {
    if (isTRUE(p$local) || isTRUE(getOption("GiottoLens.assistant_accept"))) return(TRUE)
    .lens_pref(p$accepted_pref) >= p$notice_version
}

# Why the assistant cannot start here, or NULL when it can
.assistant_unavailable <- function(p = .assistant_provider()) {
    pkg <- .assistant_package(p)
    if (!.has_package(pkg)) return(paste("it needs the", pkg, "package"))
    if (isTRUE(p$local)) return(.ollama_unavailable(p))
    bin <- .cli_bin(p)
    if (!nzchar(bin))
        return(sprintf("it needs the %s (`%s`), signed in; or set options(%s =)", p$cli, p$command, p$option))
    if (!.cli_new_enough(p, bin))
        return(sprintf("it needs %s %s or later; this is %s", p$cli, p$min_version, .cli_version(bin)))
    if (!.assistant_accepted(p))
        return("its data notice has not been accepted; see lens_assistant_setup()")
    NULL
}

# What the setup has and lacks for provider `p`, for the page's options and
# lens_assistant_setup(). `auth = TRUE` asks the app whether it is signed in
# and which models it has (a second or so); otherwise `signed_in` is NA.
.assistant_setup_status <- function(auth = FALSE, p = .assistant_provider()) {
    pkg <- .assistant_package(p)
    who <- list(provider = p$id, provider_fixed = !is.null(getOption("GiottoLens.assistant_provider")),
        providers = unname(lapply(.assistant_providers(), function(x) list(id = x$id, label = x$title %||% x$label))),
        label = p$label, company = p$company, cli_name = p$cli, url = p$url, option = p$option,
        command = p$command, min_version = p$min_version, sign_in = p$sign_in, signs_in = p$signs_in,
        package = pkg, package_ok = .has_package(pkg), local = isTRUE(p$local),
        model = .assistant_model(p), model_fixed = !is.null(getOption("GiottoLens.assistant_model")),
        accepted = .assistant_accepted(p))
    if (who$local) return(c(who, .ollama_status(p)))
    bin <- .cli_bin(p)
    has <- nzchar(bin)
    # Asked for real: the app may have been updated since
    if (auth && has) .cli_cache[[paste0("version:", bin)]] <- NULL
    new <- has && .cli_new_enough(p, bin)
    a <- if (auth && new) p$auth(bin) else .unknown_auth()
    c(who, list(new_enough = new, running = TRUE,
        cli = if (has) bin else NULL,
        version = if (has) .cli_version(bin) else NULL,
        signed_in = a$signed_in, auth_method = a$method, account = if (isTRUE(a$signed_in)) a$account,
        models = if (auth && new) p$models(bin) else .models_known(p, bin),
        notice = .assistant_notice(p),
        ready = who$package_ok && new && who$accepted))
}

# The models last listed for `p`, without asking its app
.models_known <- function(p, bin) if (p$id == "claude") .claude_models() else .cli_cache[[paste0("models:", bin)]] %||% list()

# A turn's error as the user should read it: the apps' sign-in and too-old
# errors become what to do about them
.assistant_error_text <- function(msg, p = .assistant_provider()) {
    if (!is.character(msg) || !length(msg)) return(msg)
    m <- paste(msg, collapse = "\n")
    if (grepl(paste0("not (logged|signed) in|please run /login|invalid api key|authentication_error|",
        "authentication (required|failed)|oauth token (has )?expired|401 unauthorized|refresh token"),
        m, ignore.case = TRUE))
        return(if (p$id == "claude")
            paste("Claude Code is not signed in. Open a terminal, run `claude auth login`",
                "(or `claude` and sign in), then send your message again. With an API key, set it",
                "in R (`Sys.setenv(ANTHROPIC_API_KEY = \"...\")`, or in ~/.Renviron) and start a new chat.")
            else paste0(p$label, " is not signed in. Sign in from the assistant's options, or in R with `",
                p$sign_in, "`, then send your message again."))
    if (grepl("unknown option|unknown argument|error: option|unexpected argument|flags? provided but not defined",
        m, ignore.case = TRUE))
        return(paste0("This ", p$cli, " does not know an option GiottoLens uses. Run ",
            "`", p$update, "` in a terminal, then send your message again.\n(", m, ")"))
    m
}

#' Set up the viewer's assistant
#'
#' Checks what the assistant (the Assistant panel and [LensViewer]
#' `$chat()`) needs and sets it up: who answers (Claude, ChatGPT,
#' Gemini or Ollama), the R package and app it needs, the sign-in, the
#' model, and your acceptance of the data notice. The Assistant section of
#' the viewer's preferences does the same. Called with no arguments, it prints what is set up
#' and what is missing, and the notice.
#'
#' Ollama runs a model on this computer (below). Each other provider is reached
#' through its company's app, with your own account:
#'
#' * `"claude"`: Claude Code (`claude`), signed in with `claude auth login`
#'   or an API key in `ANTHROPIC_API_KEY`.
#' * `"chatgpt"`: OpenAI's Codex CLI (`codex`), signed in here with
#'   `sign_in = TRUE`. GiottoLens keeps this sign-in apart from your own
#'   Codex, in `tools::R_user_dir("GiottoLens", "config")`.
#' * `"gemini"`: Google's Antigravity CLI (`agy`), signed in here with
#'   `sign_in = TRUE` or with `agy login`; it has one sign-in, shared with
#'   your own use of it.
#'
#' The app is found on the PATH or where its installers put it; otherwise set
#' option `GiottoLens.claude_bin`, `GiottoLens.codex_bin` or
#' `GiottoLens.agy_bin`. It gets the viewer's tools and no others.
#'
#' `"ollama"` uses a model you installed with [Ollama](https://ollama.com), on the
#' computer running R, with no account. Nothing is sent anywhere, so there is no
#' notice to accept. Ollama must be running and have a model that can use tools
#' (`pull` downloads one); models Ollama runs on its own servers are not
#' offered. Small models make more mistakes than the other providers' do: check
#' what one tells you. Option `GiottoLens.ollama_url` is the server's address, when not
#' `"http://127.0.0.1:11434"` (this computer only), and
#' `GiottoLens.ollama_context` how much of a chat the model sees, in tokens
#' (32768; more takes more memory).
#'
#' With the others, the assistant sends what you type, and what the viewer's tools return
#' (column and gene names, categories, counts, expression summaries,
#' screenshots), to the provider's company, under your own account. It does
#' not start until you accept this for that provider, here or in the preferences.
#' Option `GiottoLens.assistant_accept = TRUE` accepts it for a session, for
#' scripts.
#'
#' @param model The model, saved as a preference of the provider (see
#'   [lens_preferences()]): for Claude `"opus"`, `"sonnet"` or `"haiku"`; for
#'   ChatGPT and Gemini one its app lists, or `""` for the app's own choice; for
#'   Ollama one you installed, or `""` for the newest.
#'   Option `GiottoLens.assistant_model` takes precedence. A chat under way
#'   keeps its model; the next new chat takes this one.
#' @param accept `TRUE` to accept the provider's data notice, `FALSE` to
#'   withdraw it.
#' @param install `TRUE` to install the R package the provider needs (processx,
#'   or curl for Ollama) when it is missing, with
#'   [utils::install.packages()].
#' @param provider `"claude"`, `"chatgpt"`, `"gemini"` or `"ollama"`: saved as preference
#'   `assistant_provider`, and what the other arguments are about. Option
#'   `GiottoLens.assistant_provider` takes precedence. `NULL` keeps the one
#'   chosen. A chat with another provider ends (it stays saved): a
#'   conversation is never passed from one company to another.
#' @param sign_in `TRUE` to sign in to ChatGPT or Gemini: opens the company's
#'   sign-in page in the browser of the machine running R, and waits for it.
#'   `"link"`, for R reached over SSH: gives the page's link, to open on any
#'   computer, and a code (ChatGPT must have device code login turned on, in
#'   its security settings). `FALSE` signs out.
#' @param pull The name of a model for Ollama to download, as on
#'   [ollama.com](https://ollama.com/search?c=tools), e.g. `"qwen3.5:4b"` (3.3 GB): it is
#'   then the model chosen. A download stopped goes on where it was.
#' @return A list: `provider`, `package` (the R package it needs) and
#'   `package_ok`, `cli` (its app's path, or `NULL`; Ollama's address),
#'   `version`, `signed_in` (`NA` when the app cannot tell), `auth_method`,
#'   `account`,
#'   `model`, `accepted` and `ready`, invisibly (what it prints says the
#'   same).
#' @examples
#' \dontrun{
#' lens_assistant_setup()                  # what is set up, and the notice
#' lens_assistant_setup(install = TRUE)    # install processx
#' lens_assistant_setup(model = "sonnet", accept = TRUE)
#' lens_assistant_setup(provider = "chatgpt", sign_in = TRUE, accept = TRUE)
#' lens_assistant_setup(provider = "ollama", pull = "qwen3.5:4b")
#' }
#' @export
lens_assistant_setup <- function(model = NULL, accept = NULL, install = FALSE,
    provider = NULL, sign_in = NULL, pull = NULL) {
    site <- "[lens_assistant_setup]"
    changed <- FALSE
    pkg <- .assistant_package(.assistant_provider(if (.is_provider(provider)) provider))
    if (isTRUE(install) && !.has_package(pkg)) {
        utils::install.packages(pkg, lib = .install_lib(site), repos = .install_repos())
        if (!.has_package(pkg))
            stop(site, " ", pkg, " could not be installed; see the messages above", call. = FALSE)
        changed <- TRUE
    }
    if (!is.null(pull)) {
        if (!isTRUE(.assistant_provider(if (.is_provider(provider)) provider)$local))
            stop(site, " `pull` downloads a model for provider = \"ollama\"", call. = FALSE)
        .ollama_pull_wait(pull, site)
    }
    if (.assistant_configure(model, accept, site, provider)) changed <- TRUE
    if (!is.null(sign_in)) {
        link <- identical(sign_in, "link")
        if (!link && !(is.logical(sign_in) && length(sign_in) == 1L && !is.na(sign_in)))
            stop(site, " `sign_in` must be TRUE, FALSE or \"link\"", call. = FALSE)
        p <- .assistant_provider(provider)
        if (link || sign_in) {
            done <- NULL
            if (link) {
                on.exit(if (is.null(done)) .sign_in_cancel(p), add = TRUE)
                .assistant_sign_in_link(p, function(x) {
                    message("Open this page on any computer to sign in to ", p$label, ":\n", x$url,
                        if (!is.null(x$code)) paste0("\nand enter the code ", x$code))
                    if (x$paste) .sign_in_paste(p, readline("The code it gives you: "), site)
                }, function(err) done <<- list(err), site)
            } else {
                if (p$signs_in) message("Sign in to ", p$label, " in the browser window that opens.")
                .assistant_sign_in(p, function(err) done <<- list(err), site)
            }
            while (is.null(done)) later::run_now(0.1)
            if (!is.null(done[[1L]])) stop(site, " ", done[[1L]], call. = FALSE)
        } else .assistant_sign_out(p, site)
        changed <- TRUE
    }
    if (changed) .assistant_broadcast()
    st <- .assistant_setup_status(auth = TRUE, p = .assistant_provider(provider))
    .print_assistant_setup(st)
    invisible(st[c("provider", "package", "package_ok", "cli", "version", "signed_in", "auth_method", "account", "model",
        "accepted", "ready")])
}

.is_provider <- function(x) is.character(x) && length(x) == 1L && x %in% names(.assistant_providers())

# Saves the provider, and its model and notice's acceptance, as preferences
# and tells the open viewers; TRUE when something was given
.assistant_configure <- function(model = NULL, accept = NULL, site = "[lens_assistant_setup]", provider = NULL) {
    all <- names(.assistant_providers())
    if (!is.null(provider) && !.is_provider(provider))
        stop(site, " `provider` must be one of ", paste0("\"", all, "\"", collapse = ", "), call. = FALSE)
    p <- .assistant_provider(provider)
    if (!is.null(model)) {
        if (!(is.character(model) && length(model) == 1L && !is.na(model)))
            stop(site, " `model` must be one string", call. = FALSE)
        bin <- .cli_bin(p)
        ids <- vapply(if (isTRUE(p$local)) p$models() else if (length(k <- .models_known(p, bin))) k
            else if (nzchar(bin)) p$models(bin) else list(), `[[`, "", "id")
        # An app that lists no models (not signed in) is asked again when it runs
        if (length(ids) && !model %in% c(ids, if (p$id != "claude") ""))
            stop(site, " `model` must be one of ", paste0("\"", ids, "\"", collapse = ", "), call. = FALSE)
    }
    if (!is.null(accept) && !(is.logical(accept) && length(accept) == 1L && !is.na(accept)))
        stop(site, " `accept` must be TRUE or FALSE", call. = FALSE)
    prefs <- list()
    if (!is.null(provider)) prefs$assistant_provider <- provider
    if (!is.null(model)) prefs[[p$model_pref]] <- model
    # Ollama has no notice to accept
    if (!is.null(accept) && !isTRUE(p$local)) prefs[[p$accepted_pref]] <- if (accept) p$notice_version else 0L
    if (!length(prefs)) return(FALSE)
    do.call(lens_preferences, prefs)
    TRUE
}

.print_assistant_setup <- function(st) {
    mark <- function(ok) if (isTRUE(ok)) "[x]" else if (is.na(ok)) "[?]" else "[ ]"
    line <- function(ok, what, note = "") cat("  ", mark(ok), " ", what, note, "\n", sep = "")
    cat("GiottoLens assistant: ", st$label, if (st$provider_fixed) " (option GiottoLens.assistant_provider)", "\n", sep = "")
    line(st$package_ok, paste(st$package, "package"), if (!st$package_ok) "   -> lens_assistant_setup(install = TRUE)" else "")
    if (st$local) return(.print_ollama_setup(st, line))
    line(!is.null(st$cli) && st$new_enough, st$cli_name,
        if (is.null(st$cli)) paste0("   -> install it (", st$url, "), or options(", st$option, " =)")
        else paste0(": ", st$cli, if (!is.na(st$version %||% NA)) paste0(" (", st$version, ")") else "",
            if (!st$new_enough) paste0("   -> needs ", st$min_version, " or later")))
    if (!is.null(st$cli) && st$new_enough)
        line(st$signed_in, if (!is.null(st$account)) paste("signed in as", st$account) else "signed in",
            if (isTRUE(st$signed_in)) { if (!is.na(st$auth_method)) paste0(" (", st$auth_method, ")") else "" }
            else if (isFALSE(st$signed_in)) paste0("   -> ", if (st$signs_in) st$sign_in
                else paste0("run `", st$sign_in, "` in a terminal"))
            else if (st$provider == "claude") "   (the CLI could not say; an API key in ANTHROPIC_API_KEY also works)"
            else "   (the CLI could not say)")
    cat("      model: ", if (nzchar(st$model)) st$model else paste0("the ", st$cli_name, "'s choice"),
        if (isTRUE(st$model_fixed)) " (option GiottoLens.assistant_model)", "\n", sep = "")
    line(st$accepted, "data notice accepted", if (!st$accepted) paste0("   -> lens_assistant_setup(",
        if (st$provider != "claude") paste0("provider = \"", st$provider, "\", "), "accept = TRUE)") else "")
    if (!st$accepted)
        cat("\n", paste(vapply(st$notice, function(p) paste(strwrap(p, width = 78, prefix = "  "),
            collapse = "\n"), ""), collapse = "\n\n"), "\n", sep = "")
    invisible(st)
}

# ── Signing in to ChatGPT and Gemini ─────────────────────────────────────────

# The app's own sign-in, which opens the company's page in this machine's
# browser and ends when the user is done there. `on_end(err)`: NULL when signed
# in, else why not. One at a time for each provider: a second ends the first.
.sign_ins <- new.env(parent = emptyenv())
.assistant_sign_in <- function(p, on_end, site, secs = 300) {
    if (isTRUE(p$local)) stop(site, " ", p$label, " needs no sign-in", call. = FALSE)
    if (!p$signs_in)
        stop(site, " sign in to ", p$label, " in a terminal: ", p$sign_in, call. = FALSE)
    if (!requireNamespace("processx", quietly = TRUE))
        stop(site, " signing in needs the processx package", call. = FALSE)
    bin <- .cli_bin(p)
    if (!nzchar(bin)) stop(site, " the ", p$cli, " was not found; see ", p$url, call. = FALSE)
    .sign_in_cancel(p)
    proc <- processx::process$new(bin, "login", stdin = NULL, stdout = "|", stderr = "2>&1",
        env = c("current", if (p$id == "chatgpt") .codex_env()), cleanup = TRUE, cleanup_tree = TRUE)
    .sign_ins[[p$id]] <- proc
    until <- Sys.time() + secs
    out <- ""
    finish <- function(err) {
        if (identical(.sign_ins[[p$id]], proc)) .sign_ins[[p$id]] <- NULL
        .forget_models(bin)
        on_end(err)
    }
    tick <- function() {
        # Read, so the app never waits on a full pipe. The text can hold the
        # sign-in's address: it is shown to nobody
        out <<- paste0(out, tryCatch(proc$read_output(), error = function(e) ""))
        if (proc$is_alive()) {
            if (Sys.time() < until) return(later::later(tick, 0.25))
            try(proc$kill_tree(), silent = TRUE)
            return(finish(paste0("the sign-in to ", p$label, " was not finished within ", round(secs / 60), " minutes")))
        }
        if (isTRUE(p$auth(bin)$signed_in)) finish(NULL)
        else finish(paste0("not signed in to ", p$label,
            if (!identical(proc$get_exit_status(), 0L)) paste0(": `", p$command, " login` ended with status ",
                proc$get_exit_status())))
    }
    later::later(tick, 0.25)
    invisible()
}

# The same from another computer's browser (R reached over SSH): the app gives a
# link, and a code to type there (ChatGPT) or takes the code the page ends with
# (Gemini, .sign_in_paste()). `on_prompt(list(url, code, paste))` gets them,
# for the user alone: they are sent to the window that asked, or printed for the
# call that asked, and kept nowhere. `on_end(err)` as above.
.assistant_sign_in_link <- function(p, on_prompt, on_end, site, secs = 900) {
    if (isTRUE(p$local)) stop(site, " ", p$label, " needs no sign-in", call. = FALSE)
    if (!p$signs_in)
        stop(site, " sign in to ", p$label, " in a terminal: ", p$sign_in, call. = FALSE)
    if (!requireNamespace("processx", quietly = TRUE))
        stop(site, " signing in needs the processx package", call. = FALSE)
    bin <- .cli_bin(p)
    if (!nzchar(bin)) stop(site, " the ", p$cli, " was not found; see ", p$url, call. = FALSE)
    .sign_in_cancel(p)
    codex <- p$id == "chatgpt"
    proc <- processx::process$new(bin, if (codex) "app-server" else c("login", "--no-browser"),
        stdin = "|", stdout = "|", stderr = if (codex) NULL else "2>&1",
        env = c("current", if (codex) .codex_env()), cleanup = TRUE, cleanup_tree = TRUE)
    .sign_ins[[p$id]] <- proc
    say <- function(x) proc$write_input(paste0(jsonlite::toJSON(x, auto_unbox = TRUE), "\n"))
    if (codex) {
        say(list(id = 1L, method = "initialize", params = list(clientInfo = list(name = "giottolens",
            title = "GiottoLens", version = as.character(utils::packageVersion("GiottoLens"))))))
        say(list(method = "initialized"))
        say(list(id = 2L, method = "account/login/start", params = list(type = "chatgptDeviceCode")))
    }
    until <- Sys.time() + secs
    buf <- ""
    prompted <- over <- FALSE
    finish <- function(err) {
        if (over) return(invisible())
        over <<- TRUE
        buf <<- ""
        if (identical(.sign_ins[[p$id]], proc)) .sign_ins[[p$id]] <- NULL
        try(proc$kill_tree(), silent = TRUE)
        .forget_models(bin)
        on_end(err)
    }
    prompt <- function(url, code = NULL) {
        # Only the company's own page becomes a link
        if (!is.character(url) || !startsWith(url, paste0("https://", p$sign_in_host, "/")))
            return(finish(paste0("the ", p$cli, " gave no sign-in page of ", p$company)))
        prompted <<- TRUE
        on_prompt(list(url = url, code = code, paste = !codex))
    }
    line <- function(l) {
        e <- tryCatch(jsonlite::fromJSON(l, simplifyVector = FALSE), error = function(e) NULL)
        if (identical(e$id, 2L)) {
            if (!is.null(e$error)) finish(paste0("ChatGPT refused a sign-in with a code: ", e$error$message))
            else prompt(e$result$verificationUrl, e$result$userCode)
        } else if (identical(e$method, "account/login/completed")) {
            finish(if (!isTRUE(e$params$success)) paste0("not signed in to ChatGPT",
                if (is.character(e$params$error)) paste0(": ", e$params$error)))
        }
    }
    tick <- function() {
        if (over) return(invisible())
        running <- proc$is_alive()
        buf <<- paste0(buf, tryCatch(proc$read_output(), error = function(e) ""))
        if (codex) {
            while (!over && grepl("\n", buf, fixed = TRUE)) {
                l <- sub("\n.*$", "", buf)
                buf <<- substring(buf, nchar(l) + 2L)
                line(l)
            }
        } else if (!prompted) {
            m <- regmatches(buf, regexpr("https://\\S+(?=\\s)", buf, perl = TRUE))
            if (length(m)) prompt(m)
        }
        if (over) return(invisible())
        if (running && Sys.time() >= until)
            return(finish(paste0("the sign-in to ", p$label, " was not finished within ", round(secs / 60), " minutes")))
        if (!running) {
            if (!identical(.sign_ins[[p$id]], proc)) return(finish("the sign-in was stopped"))
            return(finish(if (!isTRUE(p$auth(bin)$signed_in)) paste0("not signed in to ", p$label,
                if (!codex && prompted) ": the code was not accepted")))
        }
        later::later(tick, 0.1)
    }
    later::later(tick, 0.1)
    invisible()
}

# The code the sign-in page ended with, for the sign-in under way
.sign_in_paste <- function(p, code, site) {
    proc <- .sign_ins[[p$id]]
    if (is.null(proc) || !proc$is_alive()) stop(site, " no sign-in to ", p$label, " is waiting for a code", call. = FALSE)
    if (!(is.character(code) && length(code) == 1L && !is.na(code) && nchar(code) <= 4096L &&
        grepl("^\\S+$", trimws(code))))
        stop(site, " that is not a sign-in code", call. = FALSE)
    proc$write_input(paste0(trimws(code), "\n"))
    invisible()
}

# Ends the sign-in to `p` under way, if there is one
.sign_in_cancel <- function(p) {
    old <- .sign_ins[[p$id]]
    .sign_ins[[p$id]] <- NULL
    if (!is.null(old)) try(old$kill_tree(), silent = TRUE)
    invisible()
}

.assistant_sign_out <- function(p, site) {
    if (isTRUE(p$local)) stop(site, " ", p$label, " needs no sign-in", call. = FALSE)
    if (!p$signs_in) stop(site, " sign out of ", p$label, " in a terminal: claude auth logout", call. = FALSE)
    bin <- .cli_bin(p)
    if (!nzchar(bin)) stop(site, " the ", p$cli, " was not found; see ", p$url, call. = FALSE)
    .cli_out(bin, "logout", env = if (p$id == "chatgpt") .codex_env())
    .forget_models(bin)
    if (isTRUE(p$auth(bin)$signed_in)) stop(site, " could not sign out of ", p$label, call. = FALSE)
    invisible()
}

.forget_models <- function(bin) for (k in paste0(c("models:", "catalog:"), bin)) .cli_cache[[k]] <- NULL

# Where an install goes: the first library R can write to
.install_lib <- function(site) {
    ok <- .libPaths()[file.access(.libPaths(), 2L) == 0L]
    if (!length(ok)) stop(site, " no library R can write to; install processx yourself", call. = FALSE)
    ok[[1L]]
}
.install_repos <- function() {
    r <- getOption("repos")
    if (!length(r)) r <- c(CRAN = "@CRAN@")
    r[r == "@CRAN@"] <- "https://cloud.r-project.org"
    r
}

# Install packages in a job's worker (the page's install button)
.jw_install <- function(pkgs, lib, repos) {
    utils::install.packages(pkgs, lib = lib, repos = repos, quiet = TRUE)
    have <- pkgs %in% rownames(utils::installed.packages(lib.loc = lib))
    if (!all(have)) stop("could not install ", paste(pkgs[!have], collapse = ", "),
        " into ", lib, call. = FALSE)
    list(installed = pkgs, lib = lib)
}

# Tells every open viewer the assistant's setup changed
.assistant_broadcast <- function() {
    for (v in as.list(.lens_registry))
        try(v$.__enclos_env__$private$push_assistant_state(), silent = TRUE)
    invisible()
}

# ── Backends ─────────────────────────────────────────────────────────────────

# One provider's app, running for one conversation. `ctx`: `dir()` (a folder of
# its own), `open_mcp()` (serves the viewer's tools, gives their address),
# `close_mcp()` and `model()`; for a backend that runs the tools itself, `tools()`
# (.lens_assistant_tools()) and `call_tool(name, args)` (what .lens_run_tool() gives). `on`: what it tells, a list of functions:
#   model(name)                      the model answering
#   text_start(), text(delta)        a new block of the reply, and its text
#   tool_start(id, name, input)      a call of one of the viewer's tools
#   tool_end(id, text, error)        its result
#   done(error, cost, ms)            the answer is over; `error` NULL when well
#   died(msg)                        the app ended in the middle of an answer
#   tick()                           after each batch of output
AssistantBackend <- R6::R6Class("AssistantBackend",
    public = list(
        initialize = function(provider, ctx, on) {
            private$provider <- provider
            private$ctx <- ctx
            private$on <- on
        },
        id = function() private$provider$id,
        alive = function() !is.null(private$proc) && private$proc$is_alive(),
        start = function() {
            if (self$alive()) return(invisible(self))
            private$dir <- private$ctx$dir()
            dir.create(private$dir, showWarnings = FALSE, recursive = TRUE)
            private$buf <- ""
            private$errbuf <- character()
            private$streamed <- FALSE
            cmd <- tryCatch(private$command(private$ctx$open_mcp()),
                error = function(e) { private$ctx$close_mcp(); stop(e) })
            private$proc <- processx::process$new(.cli_bin(private$provider),
                c(cmd$args, getOption("GiottoLens.assistant_extra_args")),
                stdin = "|", stdout = "|", stderr = "|", wd = cmd$wd %||% private$dir,
                env = c("current", cmd$env), cleanup = TRUE, cleanup_tree = TRUE)
            private$started()
            private$poll()
            invisible(self)
        },
        # Send the user's message; it is started if it is not running
        send = function(text) stop("not implemented"),
        # Stop the answer under way, keeping the conversation
        interrupt = function() stop("not implemented"),
        stop = function() {
            if (!is.null(private$proc)) {
                try(private$proc$kill_tree(), silent = TRUE)
                try(private$proc$wait(2000), silent = TRUE)
                private$proc <- NULL
                private$ctx$close_mcp()
            }
            invisible(self)
        },
        # One line of the app's output (JSON)
        line = function(line) {
            e <- tryCatch(jsonlite::fromJSON(line, simplifyVector = FALSE), error = function(e) NULL)
            if (is.list(e)) private$event(e)
            invisible()
        }
    ),
    private = list(
        provider = NULL, ctx = NULL, on = NULL, proc = NULL, dir = NULL,
        buf = "", errbuf = character(), polling = FALSE, streamed = FALSE,

        # list(args, env, wd) of the app, with the tools at `url`
        command = function(url) stop("not implemented"),
        started = function() invisible(),
        event = function(e) stop("not implemented"),

        write = function(x) private$proc$write_input(paste0(
            jsonlite::toJSON(x, auto_unbox = TRUE, null = "null"), "\n")),
        # The app used something other than the viewer's tools: what
        # `min_version` was checked against no longer holds. It is stopped at once
        forbidden = function(what) {
            self$stop()
            private$on$died(paste0("Stopped: the ", private$provider$cli, " used a tool of its own (", what,
                "), which GiottoLens turns off. Please report this, with its version."))
        },

        # Read the app's output every 50 ms while it runs
        poll = function() {
            if (private$polling) return(invisible())
            private$polling <- TRUE
            tick <- function() {
                p <- private$proc
                if (is.null(p)) { private$polling <- FALSE; return(invisible()) }
                out <- tryCatch(p$read_output(), error = function(e) "")
                err <- tryCatch(p$read_error(), error = function(e) "")
                if (nzchar(err)) private$errbuf <- utils::tail(c(private$errbuf,
                    strsplit(err, "\n", fixed = TRUE)[[1L]]), 20L)
                if (nzchar(out)) {
                    lines <- strsplit(paste0(private$buf, out), "\n", fixed = TRUE)[[1L]]
                    private$buf <- if (endsWith(out, "\n")) "" else lines[length(lines)]
                    if (!endsWith(out, "\n")) lines <- lines[-length(lines)]
                    for (l in lines[nzchar(lines)]) {
                        # Stopped by the line before
                        if (!identical(private$proc, p)) break
                        self$line(l)
                    }
                }
                if (identical(private$proc, p) && !p$is_alive() && !nzchar(out)) {
                    private$proc <- NULL
                    private$ctx$close_mcp()
                    why <- paste(utils::tail(private$errbuf, 5L), collapse = "\n")
                    told <- .assistant_error_text(why, private$provider)
                    private$on$died(if (identical(told, why))
                        paste(c(paste(private$provider$label, "stopped."), why), collapse = "\n") else told)
                }
                private$on$tick()
                later::later(tick, 0.05)
            }
            later::later(tick, 0.05)
        }
    )
)

# ── Claude: headless Claude Code (`claude -p`, adr/0051) ─────────────────────

# Whether Claude Code is signed in, from `claude auth status` (JSON):
# list(signed_in = TRUE, FALSE or NA when it cannot tell, method, account).
# `account` is the account's address, for the options alone (see
# .assistant_setup_status()): no other field is read.
.claude_auth <- function(bin) {
    if (!nzchar(bin)) return(.unknown_auth())
    x <- tryCatch(jsonlite::fromJSON(.cli_out(bin, c("auth", "status"), any_status = TRUE)), error = function(e) NULL)
    if (!is.list(x) || !is.logical(x$loggedIn)) return(.unknown_auth())
    one <- function(v) if (is.character(v) && length(v) == 1L && !is.na(v) && nzchar(v)) v
    list(signed_in = isTRUE(x$loggedIn), method = one(x$authMethod) %||% NA_character_, account = one(x[["email"]]))
}

# Its arguments: stream-json both ways, partial messages for streaming text,
# the viewer's tools alone
.claude_args <- function(mcp_config, model = NULL, effort = NULL) {
    c("-p", "--input-format", "stream-json", "--output-format", "stream-json",
        "--verbose", "--include-partial-messages",
        # Not --safe-mode, which drops --mcp-config's servers too
        "--restricted", "--setting-sources", "", "--strict-mcp-config", "--mcp-config", mcp_config,
        "--tools", "", "--allowedTools", paste0("mcp__", .lens_mcp_name),
        "--system-prompt", .lens_assistant_prompt(),
        "--no-session-persistence",
        if (!is.null(model)) c("--model", model),
        if (!is.null(effort)) c("--effort", effort))
}

ClaudeBackend <- R6::R6Class("ClaudeBackend", inherit = AssistantBackend,
    public = list(
        send = function(text) {
            self$start()
            private$write(list(type = "user", message = list(role = "user", content = text)))
        },
        interrupt = function() {
            if (!self$alive()) return(invisible())
            private$seq <- private$seq + 1L
            private$write(list(type = "control_request", request_id = paste0("int-", private$seq),
                request = list(subtype = "interrupt")))
        }
    ),
    private = list(
        seq = 0L,
        command = function(url) {
            cfg <- file.path(private$dir, "mcp.json")
            .write_private(jsonlite::toJSON(list(mcpServers = stats::setNames(list(list(type = "http",
                url = url, timeout = .lens_tool_timeout_ms)), .lens_mcp_name)), auto_unbox = TRUE), cfg)
            list(args = .claude_args(cfg, private$ctx$model(), getOption("GiottoLens.assistant_effort")),
                env = c(MCP_TOOL_TIMEOUT = as.character(.lens_tool_timeout_ms),
                    CLAUDE_CODE_MCP_TOOL_IDLE_TIMEOUT = as.character(.lens_tool_timeout_ms)))
        },
        event = function(e) switch(e$type %||% "",
            system = if (identical(e$subtype, "init")) private$on$model(e$model),
            stream_event = {
                ev <- e$event
                if (identical(ev$type, "content_block_start") && identical(ev$content_block$type, "text"))
                    private$on$text_start()
                else if (identical(ev$type, "content_block_delta") && identical(ev$delta$type, "text_delta")) {
                    private$on$text(ev$delta$text)
                    private$streamed <- TRUE
                }
            },
            # A whole message: its tool calls, and its text unless that came
            # as deltas (the CLI may fall back to a reply that is not streamed)
            assistant = for (b in e$message$content %||% list()) {
                if (identical(b$type, "text")) {
                    if (!private$streamed && nzchar(b$text %||% "")) {
                        private$on$text_start()
                        private$on$text(b$text)
                    }
                    private$streamed <- FALSE
                } else if (identical(b$type, "tool_use"))
                    private$on$tool_start(b$id, sub(paste0("^mcp__", .lens_mcp_name, "__"), "", b$name %||% ""), b$input)
            },
            user = for (b in e$message$content %||% list()) {
                if (identical(b$type, "tool_result"))
                    private$on$tool_end(b$tool_use_id, .content_text(b$content), isTRUE(b$is_error))
            },
            # Fields read with [[: `$` would partial-match a missing one
            result = {
                private$streamed <- FALSE
                why <- e[["result"]]
                private$on$done(if (isTRUE(e[["is_error"]])) {
                    if (is.character(why) && nzchar(why[1L])) .assistant_error_text(why[1L], private$provider)
                    else paste("Claude ended with", e[["subtype"]] %||% "an error")
                }, cost = e[["total_cost_usd"]], ms = e[["duration_ms"]])
            })
    )
)

# The text of a tool result: a string, or a list of content blocks
.content_text <- function(x) {
    if (is.list(x)) x <- unlist(lapply(x, function(b) if (identical(b$type, "text")) b$text))
    paste(as.character(x %||% ""), collapse = "\n")
}

# A file only this user can read, from its first byte (it holds the address of
# the viewer's tools)
.write_private <- function(text, file) {
    old <- Sys.umask("0077")
    on.exit(Sys.umask(old))
    unlink(file)
    writeLines(as.character(text), file, useBytes = TRUE)
    invisible(file)
}

# ── ChatGPT: OpenAI's Codex CLI (`codex app-server`) ─────────────────────────

# Codex's own folder for GiottoLens: its sign-in to ChatGPT, apart from the
# user's ~/.codex, whose servers, rules and hooks must not reach the chat
.codex_home <- function() getOption("GiottoLens.codex_home",
    file.path(tools::R_user_dir("GiottoLens", "config"), "codex"))

# Its environment
.codex_env <- function() {
    home <- .codex_home()
    if (!dir.exists(home)) {
        dir.create(home, showWarnings = FALSE, recursive = TRUE)
        Sys.chmod(home, "0700", use_umask = FALSE)
    }
    c(CODEX_HOME = home)
}

# `codex login status`: "Logged in using ChatGPT", or "Not logged in"
.codex_auth <- function(bin) {
    if (!nzchar(bin)) return(.unknown_auth())
    out <- .cli_out(bin, c("login", "status"), any_status = TRUE, env = .codex_env(), stderr = TRUE)
    if (grepl("not logged in", out, ignore.case = TRUE)) return(list(signed_in = FALSE, method = NA_character_))
    m <- regmatches(out, regexec("[Ll]ogged in using (an )?([A-Za-z ]+)", out))[[1L]]
    if (!length(m)) return(.unknown_auth())
    list(signed_in = TRUE, method = trimws(m[3L]), account = .codex_account(bin))
}

# The address of the ChatGPT account signed in, which only the app-server says
.codex_account <- function(bin, secs = 5) {
    if (!requireNamespace("processx", quietly = TRUE)) return(NULL)
    p <- tryCatch(processx::process$new(bin, "app-server", stdin = "|", stdout = "|", stderr = NULL,
        env = c("current", .codex_env()), cleanup = TRUE, cleanup_tree = TRUE), error = function(e) NULL)
    if (is.null(p)) return(NULL)
    on.exit(try(p$kill_tree(), silent = TRUE))
    try(p$write_input(paste0(c(jsonlite::toJSON(list(id = 1L, method = "initialize", params = list(clientInfo =
        list(name = "giottolens", title = "GiottoLens", version = as.character(utils::packageVersion("GiottoLens"))))),
        auto_unbox = TRUE), '{"method":"initialized"}', '{"id":2,"method":"account/read","params":{"refreshToken":false}}', ""),
        collapse = "\n")), silent = TRUE)
    until <- Sys.time() + secs
    while (Sys.time() < until && p$is_alive()) {
        p$poll_io(200L)
        for (l in p$read_output_lines()) {
            e <- tryCatch(jsonlite::fromJSON(l, simplifyVector = FALSE), error = function(e) NULL)
            if (identical(e$id, 2L)) {
                a <- e$result$account$email
                return(if (is.character(a) && nzchar(a)) a)
            }
        }
    }
    NULL
}

# Codex's list of models (JSON text), with its file-editing tool taken out of
# every one: the one tool of its own that no setting turns off. An error when
# that cannot be done, so a chat never starts with it
.codex_catalog <- function(bin) {
    key <- paste0("catalog:", bin)
    if (is.null(.cli_cache[[key]])) {
        out <- .cli_out(bin, c("debug", "models"), env = .codex_env())
        x <- tryCatch(jsonlite::fromJSON(out, simplifyVector = FALSE), error = function(e) NULL)
        if (!is.list(x) || !length(x$models))
            stop("[LensViewer$chat] could not read the Codex CLI's list of models", call. = FALSE)
        field <- "\"apply_patch_tool_type\"\\s*:\\s*"
        out <- gsub(paste0("(", field, ")\"[^\"]*\""), "\\1null", out)
        if (grepl(paste0(field, "[^n[:space:]]"), out))
            stop("[LensViewer$chat] could not turn off the Codex CLI's file editing", call. = FALSE)
        .cli_cache[[key]] <- out
    }
    .cli_cache[[key]]
}

# The models it offers, its first choice first; the ones it calls previous or
# legacy are left out
.codex_models <- function(bin) {
    key <- paste0("models:", bin)
    if (is.null(.cli_cache[[key]])) {
        x <- tryCatch(jsonlite::fromJSON(.codex_catalog(bin), simplifyVector = FALSE)$models, error = function(e) list())
        x <- Filter(function(m) identical(m$visibility, "list"), x)
        x <- x[order(vapply(x, function(m) as.numeric(m$priority %||% 1e6), 0))]
        about <- vapply(x, function(m) m$description %||% "", "")
        new <- x[!grepl("^(previous|legacy)", about, ignore.case = TRUE)]
        .cli_cache[[key]] <- lapply(utils::head(if (length(new)) new else x, 6L), function(m) list(id = m$slug,
            label = m$display_name %||% m$slug, about = sub("\\.$", "", m$description %||% "")))
    }
    .cli_cache[[key]]
}

# What of Codex is turned off. Checked with codex-cli 0.180.0 against a
# stand-in model (tests/testthat/test-assistant-lockdown.R): what is left
# beside the viewer's tools is a clock, a question to the user (declined) and
# reading resources of the viewer's own server, which has none.
.codex_off <- c("shell_tool", "view_image", "apps", "multi_agent", "plugins", "remote_plugin", "hooks",
    "image_generation", "browser_use", "browser_use_external", "computer_use", "in_app_browser",
    "tool_suggest", "goals", "sleep_tool", "skill_mcp_dependency_install", "shell_snapshot")

.codex_args <- function(catalog) {
    conf <- c(sprintf("features.%s=false", .codex_off),
        "web_search=\"disabled\"", "sandbox_mode=\"read-only\"", "approval_policy=\"never\"",
        "project_doc_max_bytes=0", "history.persistence=\"none\"",
        paste0("model_catalog_json=", encodeString(catalog, quote = "\"")))
    c("app-server", as.vector(rbind("-c", conf)))
}

# Speaks the app-server's JSON-RPC, one message a line
CodexBackend <- R6::R6Class("CodexBackend", inherit = AssistantBackend,
    public = list(
        send = function(text) {
            self$start()
            private$asked <- c(private$asked, text)
            private$flush()
        },
        interrupt = function() {
            if (!self$alive()) return(invisible())
            # A message not sent yet is not sent
            if (length(private$asked)) {
                private$asked <- character()
                private$on$done(NULL)
            } else if (!is.null(private$turn))
                private$rpc("turn/interrupt", list(threadId = private$thread, turnId = private$turn))
            # Else the turn has no id yet: stopped as soon as it has
            else private$stop_next <- TRUE
        }
    ),
    private = list(
        seq = 0L, waiting = list(), thread = NULL, turn = NULL, asked = character(),
        failed = NULL, texts = list(), stop_next = FALSE,

        command = function(url) {
            private$waiting <- list()
            private$thread <- private$turn <- private$failed <- NULL
            private$asked <- character()
            private$texts <- list()
            private$stop_next <- FALSE
            private$url <- url
            cat <- .write_private(.codex_catalog(.cli_bin(private$provider)), file.path(private$dir, "models.json"))
            work <- file.path(private$dir, "work")
            dir.create(work, showWarnings = FALSE)
            list(args = .codex_args(cat), env = .codex_env(), wd = work)
        },
        url = NULL,
        rpc = function(method, params, then = NULL) {
            private$seq <- private$seq + 1L
            if (!is.null(then)) private$waiting[[as.character(private$seq)]] <- then
            private$write(list(id = private$seq, method = method, params = params))
        },
        # Hello, whether it is signed in, then the conversation: kept in memory
        # only (`ephemeral`), with the viewer's tools. Their address goes in
        # here, not on the command line, which others on the machine can list
        started = function() {
            private$rpc("initialize", list(clientInfo = list(name = "giottolens", title = "GiottoLens",
                version = as.character(utils::packageVersion("GiottoLens")))))
            private$write(list(method = "initialized"))
            private$rpc("account/read", list(refreshToken = FALSE), function(r) {
                if (is.null(r$account) && isTRUE(r$requiresOpenaiAuth))
                    return(private$give_up("not signed in"))
                model <- private$ctx$model()
                private$rpc("thread/start", c(if (nzchar(model)) list(model = model), list(
                    cwd = file.path(private$dir, "work"), sandbox = "read-only", approvalPolicy = "never",
                    baseInstructions = .lens_assistant_prompt(), ephemeral = TRUE,
                    config = list(mcp_servers = stats::setNames(list(list(url = private$url,
                        default_tools_approval_mode = "approve",
                        tool_timeout_sec = .lens_tool_timeout_ms / 1000)), .lens_mcp_name)))),
                    function(r) {
                        private$thread <- r$thread$id
                        private$on$model(r$model)
                        private$flush()
                    })
            })
        },
        # Send what the user asked, once there is a conversation to send it to
        flush = function() {
            if (is.null(private$thread) || !length(private$asked)) return(invisible())
            text <- private$asked[[1L]]
            private$asked <- private$asked[-1L]
            effort <- getOption("GiottoLens.assistant_effort")
            private$rpc("turn/start", c(list(threadId = private$thread,
                input = list(list(type = "text", text = text))), if (!is.null(effort)) list(effort = effort)),
                function(r) private$turn_is(r$turn$id))
        },
        turn_is = function(id) {
            private$turn <- id
            if (private$stop_next && !is.null(id)) {
                private$stop_next <- FALSE
                self$interrupt()
            }
        },
        # Codex cannot go on: the answer ends with why, and it starts afresh
        # with the next message
        give_up = function(msg) {
            self$stop()
            private$on$done(.assistant_error_text(msg, private$provider))
        },

        event = function(e) {
            if (is.null(e$method)) {
                then <- private$waiting[[as.character(e$id %||% "")]]
                private$waiting[[as.character(e$id %||% "")]] <- NULL
                if (!is.null(e$error)) {
                    if (!is.null(then)) private$give_up(e$error$message %||% "Codex refused a request")
                } else if (!is.null(then)) then(e$result)
                return(invisible())
            }
            # A question to the user, or leave to do something: no
            if (!is.null(e$id))
                return(private$write(list(id = e$id, error = list(code = -32601L, message = "not available in GiottoLens"))))
            p <- e$params
            switch(e$method,
                "turn/started" = private$turn_is(p$turn$id),
                "item/agentMessage/delta" = {
                    if (is.null(private$texts[[p$itemId]])) private$on$text_start()
                    private$texts[[p$itemId]] <- TRUE
                    private$on$text(p$delta %||% "")
                },
                "item/started" = private$item(p$item, FALSE),
                "item/completed" = private$item(p$item, TRUE),
                error = if (!isTRUE(p$willRetry)) private$failed <- p$error$message,
                "turn/completed" = {
                    private$turn <- NULL
                    private$texts <- list()
                    why <- p$turn$error$message %||% private$failed
                    private$failed <- NULL
                    private$on$done(if (identical(p$turn$status, "failed"))
                        .assistant_error_text(why %||% "ChatGPT ended with an error", private$provider),
                        ms = p$turn$durationMs)
                })
            invisible()
        },
        item = function(it, over) switch(it$type %||% "",
            # Its text, unless that came as deltas
            agentMessage = if (over && is.null(private$texts[[it$id]]) && nzchar(it$text %||% "")) {
                private$on$text_start()
                private$on$text(it$text)
            },
            mcpToolCall = {
                if (!identical(it$server, .lens_mcp_name))
                    return(private$forbidden(paste0(it$server, "/", it$tool)))
                if (!over) return(private$on$tool_start(it$id, it$tool, it$arguments))
                bad <- !is.null(it$error) || isTRUE(it$result$isError) || identical(it$status, "failed")
                private$on$tool_end(it$id, it$error$message %||% .content_text(it$result$content), bad)
            },
            commandExecution = , fileChange = , tool_call = , dynamicToolCall = , collabAgentToolCall = ,
            subAgentActivity = , webSearch = , imageView = , imageGeneration =
                private$forbidden(it$tool %||% it$type))
    )
)

# ── Gemini: Google's Antigravity CLI (`agy`) ─────────────────────────────────

# `agy login --status`: exit 0 and "Signed in as <account> (<method>)." when
# signed in, 1 when not
.agy_auth <- function(bin) {
    if (!nzchar(bin)) return(.unknown_auth())
    out <- tryCatch(suppressWarnings(system2(bin, c("login", "--status"), stdout = TRUE, stderr = TRUE,
        timeout = 15)), error = function(e) structure(character(), status = NA_integer_))
    st <- as.integer(attr(out, "status") %||% 0L)
    m <- regmatches(paste(out, collapse = " "), regexec("Signed in as (\\S+@\\S+)( \\(([^)]*)\\))?", paste(out, collapse = " ")))[[1L]]
    list(signed_in = if (identical(st, 0L)) TRUE else if (identical(st, 1L)) FALSE else NA,
        method = if (length(m) && nzchar(m[4L])) m[4L] else NA_character_, account = if (length(m)) m[2L])
}

# The models it offers, from `agy models`: one a line, its id, a tab and its
# name. Its list is asked over the network, and only when signed in
.agy_models <- function(bin) {
    key <- paste0("models:", bin)
    if (is.null(.cli_cache[[key]])) {
        out <- strsplit(.cli_out(bin, "models", secs = 10), "\n", fixed = TRUE)[[1L]]
        out <- strsplit(out[grepl("^gemini[^[:space:]]*\t", out)], "\t", fixed = TRUE)
        if (!length(out)) return(list())
        .cli_cache[[key]] <- lapply(out, function(m) list(id = m[1L], label = trimws(m[2L]), about = ""))
    }
    .cli_cache[[key]]
}

# Its settings folder for one conversation, in place of ~/.gemini: an agent
# with no tools of its own, leave for the viewer's tools and none for anything
# else. Checked with agy 1.6.6 against a stand-in model
# (tests/testthat/test-assistant-lockdown.R): what is left beside the viewer's
# tools is the list of its own tasks and reading resources of the viewer's own
# server, which has none.
.agy_off <- c("command(*)", "read_file(*)", "write_file(*)", "read_url(*)", "execute_url(*)", "download_url(*)")
.agy_folder <- function(dir, url, settings = list()) {
    for (d in c("antigravity-cli", "config/agents")) dir.create(file.path(dir, d), showWarnings = FALSE, recursive = TRUE)
    json <- function(x, ...) .write_private(jsonlite::toJSON(x, auto_unbox = TRUE), file.path(dir, ...))
    json(c(list(permissions = list(allow = list(sprintf("mcp(%s/*)", .lens_mcp_name)), deny = as.list(.agy_off)),
        historySize = 0L), settings), "antigravity-cli", "settings.json")
    names <- vapply(.lens_assistant_tools(), `[[`, "", "name")
    # `eager`: each tool with its arguments, not a file to read them from
    json(list(mcpServers = stats::setNames(list(list(serverUrl = url, timeoutSeconds = .lens_tool_timeout_ms / 1000,
        tools = stats::setNames(rep(list(list(eager = TRUE)), length(names)), names))), .lens_mcp_name)),
        "config", "mcp_config.json")
    .write_private(paste(c("---", paste0("name: ", .lens_mcp_name), "description: The assistant of the GiottoLens viewer",
        "tools: []", "excludeDefaultComponents: true", "mainAgent: true", "subagent: false",
        "commandExecutionPolicy: \"off\"", "---", .lens_assistant_prompt()), collapse = "\n"),
        file.path(dir, "config", "agents", paste0(.lens_mcp_name, ".md")))
    invisible(dir)
}

.agy_args <- function(folder, model = "", effort = NULL, conversation = NULL) {
    c("--input-format", "stream-json", "--output-format", "stream-json", "--no-server",
        "--disable-slash-commands", paste0("--gemini_dir=", folder), "--agent", .lens_mcp_name,
        if (nzchar(model)) c("--model", model),
        if (!is.null(effort)) c("--effort", effort),
        if (!is.null(conversation)) c("--conversation", conversation))
}

AgyBackend <- R6::R6Class("AgyBackend", inherit = AssistantBackend,
    public = list(
        send = function(text) {
            self$start()
            private$write(list(event = "user", message = list(content = text)))
        },
        # It has no message for this: it is ended, and goes on with the same
        # conversation (kept in its folder) at the next message
        interrupt = function() {
            if (!self$alive()) return(invisible())
            self$stop()
            private$on$done(NULL)
        }
    ),
    private = list(
        conversation = NULL, step = NULL, odd = character(),
        # A tool that is not the viewer's. One it does not have is told as
        # begun too, then refused (ERROR) within milliseconds: it is stopped
        # when the tool ran, or is still running half a second later
        foreign = function(id, name, state) {
            if (identical(state, "DONE")) return(private$forbidden(name))
            if (!identical(state, "ACTIVE")) {
                private$odd <- setdiff(private$odd, id)
                return(invisible())
            }
            private$odd <- c(private$odd, id)
            p <- private$proc
            later::later(function() if (id %in% private$odd && identical(private$proc, p)) private$forbidden(name), 0.5)
        },
        command = function(url) {
            folder <- .agy_folder(file.path(private$dir, "gemini"), url, getOption("GiottoLens.agy_settings", list()))
            work <- file.path(private$dir, "work")
            dir.create(work, showWarnings = FALSE)
            private$step <- NULL
            private$odd <- character()
            list(args = .agy_args(folder, private$ctx$model(), getOption("GiottoLens.assistant_effort"),
                private$conversation), wd = work)
        },
        event = function(e) switch(e$event %||% "",
            init = {
                if (nzchar(e$conversation_id %||% "")) private$conversation <- e$conversation_id
                private$on$model(e$init$model %||% "gemini")
            },
            step_update = {
                s <- e$step_update
                if (identical(s$step_type, "agent_response") && nzchar(s$text_delta %||% "")) {
                    if (!identical(private$step, s$step_index)) private$on$text_start()
                    private$step <- s$step_index
                    private$on$text(s$text_delta)
                } else if (identical(s$step_type, "tool")) {
                    name <- s$tool_name %||% s$tool_info$name %||% ""
                    ours <- paste0("^mcp_", .lens_mcp_name, "_")
                    id <- paste0(private$conversation, "-", s$step_index)
                    if (!grepl(ours, name)) {
                        if (!name %in% c("list_resources", "read_resource", "manage_task"))
                            private$foreign(id, name, s$state)
                        return(invisible())
                    }
                    private$on$tool_start(id, sub(ours, "", name), s$tool_info$parameters)
                    if (!identical(s$state, "ACTIVE"))
                        private$on$tool_end(id, s$tool_info$error$message %||% s$tool_info$output %||% "",
                            !is.null(s$tool_info$error))
                }
            },
            result = {
                r <- e$result
                if (nzchar(r$conversation_id %||% "")) private$conversation <- r$conversation_id
                private$on$done(if (!identical(r$status, "SUCCESS"))
                    .assistant_error_text(if (nzchar(r$error %||% "")) r$error
                        else paste("Gemini ended with", tolower(r$status %||% "an error")), private$provider),
                    ms = if (is.numeric(r$duration_seconds)) r$duration_seconds * 1000)
            })
    )
)
