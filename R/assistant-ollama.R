# ── Ollama: a model on this computer (adr/0054) ─────────────────────────────
#
# Unlike the other providers there is no app to run and lock down: R asks the
# Ollama server itself (POST /api/chat), offers the viewer's tools with each
# request and runs the ones the model calls. The conversation is kept here and
# sent whole each time, as the server keeps none.
#
# Nothing leaves the computer, which is why there is no data notice, and what
# must stay true for that: the server's address is a loopback one
# (.ollama_url()), no proxy is used, and the models Ollama runs on its own
# servers ("cloud" models, which it lists beside the others) are not offered
# (.ollama_models()) and are refused when named (.ollama_model()).

# The server's address: option GiottoLens.ollama_url, on this computer only
.ollama_url <- function() {
    url <- sub("/+$", "", getOption("GiottoLens.ollama_url", "http://127.0.0.1:11434"))
    if (!grepl("^http://(127\\.0\\.0\\.1|localhost|\\[::1\\])(:[0-9]{1,5})?$", url))
        stop("option GiottoLens.ollama_url must be on this computer, as \"http://127.0.0.1:11434\"", call. = FALSE)
    url
}

.ollama_handle <- function(body = NULL, ...) {
    h <- curl::new_handle(noproxy = "*", followlocation = FALSE, ...)
    if (!is.null(body)) {
        curl::handle_setopt(h, postfields = as.character(jsonlite::toJSON(body, auto_unbox = TRUE,
            null = "null", digits = NA)))
        curl::handle_setheaders(h, "Content-Type" = "application/json")
    }
    h
}

# What the server answers to a short question, or NULL when it does not
.ollama_get <- function(path, body = NULL, secs = 3) {
    if (!requireNamespace("curl", quietly = TRUE)) return(NULL)
    tryCatch({
        r <- curl::curl_fetch_memory(paste0(.ollama_url(), path), .ollama_handle(body, timeout = secs))
        if (r$status_code == 200L) jsonlite::fromJSON(rawToChar(r$content), simplifyVector = FALSE)
    }, error = function(e) NULL)
}

# Reads JSON, one value a line, from bytes as they come: a line, or a
# character, may be cut anywhere. `fun(value)` for each; NULL ends the last line
.json_lines <- function(fun) {
    bytes <- raw()
    function(x) {
        bytes <<- c(bytes, x, if (is.null(x)) as.raw(10L))
        nl <- which(bytes == as.raw(10L))
        if (!length(nl)) return(invisible())
        whole <- rawToChar(bytes[seq_len(nl[length(nl)])])
        bytes <<- bytes[-seq_len(nl[length(nl)])]
        Encoding(whole) <- "UTF-8"
        for (l in strsplit(whole, "\n", fixed = TRUE)[[1L]]) {
            e <- tryCatch(jsonlite::fromJSON(l, simplifyVector = FALSE), error = function(e) NULL)
            if (is.list(e)) fun(e)
        }
        invisible()
    }
}

# A request whose answer comes in pieces, moved on every 50 ms on later()
# turns: `event(value)` for each piece, `tick()` after each turn, `end(err)`
# once, `err` NULL when it went well. Returns what gives it up: the server
# stops, and nothing more is told
.ollama_stream <- function(path, body, event, end, tick = function() NULL) {
    over <- FALSE
    # Loading a large model can take minutes, with nothing sent
    h <- .ollama_handle(body, connecttimeout = 5)
    pool <- curl::new_pool()
    hang_up <- function() try(curl::multi_cancel(h), silent = TRUE)
    finish <- function(err = NULL) {
        if (over) return(invisible())
        over <<- TRUE
        if (!is.null(err)) hang_up()
        end(err)
    }
    read <- .json_lines(function(e) {
        why <- e[["error"]]
        if (over) invisible()
        else if (!is.null(why)) finish(if (is.list(why)) why[["message"]] %||% "" else paste(why, collapse = " "))
        else event(e)
    })
    curl::curl_fetch_multi(paste0(.ollama_url(), path), handle = h, pool = pool,
        data = function(x, ...) read(x),
        done = function(r) {
            read(NULL)
            finish(if (r$status_code != 200L) paste("status", r$status_code))
        },
        fail = function(msg) finish(msg))
    go <- function() {
        if (over) return(invisible())
        # An error in what an answer set off ends it, not the polling
        tryCatch(curl::multi_run(timeout = 0, poll = FALSE, pool = pool), error = function(e) finish(conditionMessage(e)))
        tick()
        later::later(go, 0.05)
    }
    later::later(go)
    function() if (!over) {
        over <<- TRUE
        hang_up()
    }
}

# The server's version, or NULL when none answers
.ollama_version <- function() {
    v <- .ollama_get("/api/version", secs = 1)$version
    if (is.character(v) && length(v) == 1L) v
}

# The models here that can call tools, newest first. `remote_host`: one that
# runs on Ollama's servers
.ollama_models <- function(...) {
    all <- .ollama_get("/api/tags")$models %||% list()
    here <- Filter(function(m) is.null(m[["remote_host"]]) && is.null(m[["remote_model"]]) &&
        !grepl("[:-]cloud$", m[["name"]] %||% ":cloud"), all)
    can <- function(m) {
        # An older server lists no capabilities; asked once for each model
        k <- paste0("ollama:", m[["digest"]] %||% m[["name"]])
        caps <- m[["capabilities"]] %||% .cli_cache[[k]]
        if (is.null(caps)) caps <- .cli_cache[[k]] <- .ollama_get("/api/show", list(model = m[["name"]]))$capabilities
        unlist(caps)
    }
    out <- lapply(here, function(m) {
        caps <- can(m)
        if ("tools" %in% caps) list(id = m[["name"]], label = m[["name"]],
            about = if (is.numeric(m[["size"]])) sprintf("%.1f GB", m[["size"]] / 1e9) else "",
            vision = "vision" %in% caps)
    })
    Filter(Negate(is.null), out)
}

# The model to use: the one chosen, else the first. One that is not here, or
# is not on this computer, is an error
.ollama_model <- function(name, models = .ollama_models()) {
    if (!length(models)) stop("Ollama has no model that can use tools", call. = FALSE)
    if (!nzchar(name)) return(models[[1L]])
    hit <- Filter(function(m) m$id %in% c(name, paste0(name, ":latest")), models)
    if (!length(hit)) stop("Ollama has no model '", name, "' that can use tools on this computer", call. = FALSE)
    hit[[1L]]
}

# How much of the conversation the model sees, in tokens. Ollama's own default
# is 4,096 on small computers, less than the viewer's tools take (4,500)
.ollama_context <- function() {
    n <- getOption("GiottoLens.ollama_context", 32768L)
    if (is.numeric(n) && length(n) == 1L && !is.na(n) && n >= 8192) as.integer(n) else 32768L
}

# Why it cannot answer here, or NULL when it can
.ollama_unavailable <- function(p) {
    tryCatch({
        .ollama_url()
        if (is.null(.ollama_version())) return(if (nzchar(.cli_bin(p)))
            "Ollama is not running; open the Ollama app, or run `ollama serve` in a terminal"
            else paste0("it needs Ollama (", p$url, "), running"))
        .ollama_model(.assistant_model(p))
        NULL
    }, error = function(e) conditionMessage(e))
}

# Its part of .assistant_setup_status()
.ollama_status <- function(p) {
    v <- tryCatch(.ollama_version(), error = function(e) NULL)
    models <- if (!is.null(v)) .ollama_models() else list()
    bin <- .cli_bin(p)
    list(new_enough = TRUE, running = !is.null(v), version = v,
        cli = if (!is.null(v)) .ollama_url() else if (nzchar(bin)) bin,
        signed_in = NA, auth_method = NA_character_, models = models, notice = list(),
        pull = .ollama_pulls$now,
        ready = is.null(.assistant_unavailable(p)))
}

.print_ollama_setup <- function(st, line) {
    line(st$running, "Ollama", if (st$running) paste0(": ", st$cli, " (", st$version, ")")
        else if (!is.null(st$cli)) "   -> not running: open the Ollama app, or run `ollama serve` in a terminal"
        else paste0("   -> install it (", st$url, ")"))
    ids <- vapply(st$models, `[[`, "", "id")
    if (st$running) line(length(ids) > 0L, "a model that can use tools", if (length(ids)) paste0(": ", paste(ids, collapse = ", "))
        else "   -> lens_assistant_setup(provider = \"ollama\", pull = \"qwen3.5:4b\"), or another from https://ollama.com/search?c=tools")
    if (length(ids)) cat("      model: ", if (nzchar(st$model)) st$model else ids[1L],
        if (isTRUE(st$model_fixed)) " (option GiottoLens.assistant_model)",
        if (nzchar(st$model) && !st$ready) "   -> not installed", "\n", sep = "")
    cat("      your data stays on this computer\n")
    invisible(st)
}

# Requests in one answer, at most: a small model can call tools without end
.ollama_rounds <- 40L

OllamaBackend <- R6::R6Class("OllamaBackend", inherit = AssistantBackend,
    public = list(
        alive = function() !is.null(private$model),
        start = function() {
            if (self$alive()) return(invisible(self))
            private$model <- .ollama_model(private$ctx$model())
            private$unanswered <- list()
            private$messages <- list(list(role = "system", content = .lens_assistant_prompt()))
            private$tools <- lapply(private$ctx$tools(), function(t) list(type = "function",
                `function` = list(name = t$name, description = t$description, parameters = t$schema)))
            private$on$model(private$model$id)
            invisible(self)
        },
        send = function(text) {
            self$start()
            private$say(list(role = "user", content = text))
            private$rounds <- 0L
            private$t0 <- Sys.time()
            private$ask()
        },
        interrupt = function() {
            if (is.null(private$turn)) return(invisible())
            private$hang_up()
            private$keep()
            private$over()
        },
        stop = function() {
            private$hang_up()
            private$turn <- private$model <- NULL
            private$messages <- list()
            invisible(self)
        }
    ),
    private = list(
        model = NULL, messages = list(), tools = NULL, rounds = 0L, t0 = NULL,
        # The answer under way: a mark of its own, so that a tool's result that
        # comes late for one that was stopped is dropped. NULL between answers
        turn = NULL,
        # What gives up the request under way, and what it gave so far
        request = NULL, text = "", thought = "", calls = list(), finished = FALSE,

        say = function(m) private$messages[[length(private$messages) + 1L]] <- m,

        ask = function() {
            if (is.null(private$turn)) private$turn <- new.env(parent = emptyenv())
            private$rounds <- private$rounds + 1L
            if (private$rounds > .ollama_rounds)
                return(private$over(paste("Stopped after", .ollama_rounds, "rounds of tool calls.")))
            private$text <- private$thought <- ""
            private$calls <- list()
            private$streamed <- private$finished <- FALSE
            private$request <- .ollama_stream("/api/chat", list(model = private$model$id, messages = private$messages,
                tools = private$tools, stream = TRUE, options = list(num_ctx = .ollama_context())),
                event = private$event, end = private$ended, tick = private$on$tick)
        },

        event = function(e) {
            m <- e[["message"]]
            private$thought <- paste0(private$thought, m[["thinking"]] %||% "")
            new <- m[["content"]] %||% ""
            if (nzchar(new)) {
                # Models put blank lines around their tool calls
                if (!private$streamed) new <- sub("^\\s+", "", new)
                if (nzchar(new)) {
                    if (!private$streamed) private$on$text_start()
                    private$streamed <- TRUE
                    private$on$text(new)
                    private$text <- paste0(private$text, new)
                }
            }
            private$calls <- c(private$calls, m[["tool_calls"]])
            if (isTRUE(e[["done"]])) {
                private$finished <- TRUE
                if (identical(e[["done_reason"]], "length") && !length(private$calls))
                    private$cut <- TRUE
            }
        },
        cut = FALSE,

        ended = function(err) {
            private$request <- NULL
            if (is.null(err) && !private$finished) err <- "the reply was cut short"
            if (!is.null(err)) return(private$failed(err))
            calls <- private$keep()
            if (length(calls)) return(private$run(calls))
            cut <- private$cut
            private$cut <- FALSE
            private$over(if (cut) paste0("The conversation is longer than the model can hold (",
                format(.ollama_context(), big.mark = ","), " tokens). Start a new chat, or set options(GiottoLens.ollama_context =)."))
        },

        # What the request gave, into the conversation; its tool calls, each
        # with an id of its own
        keep = function() {
            calls <- lapply(seq_along(private$calls), function(i) {
                f <- private$calls[[i]][["function"]]
                args <- f[["arguments"]]
                if (is.character(args)) args <- tryCatch(jsonlite::fromJSON(args, simplifyVector = FALSE), error = function(e) NULL)
                list(id = paste0("ollama-", .rand_id(8L)), name = f[["name"]] %||% "",
                    args = if (length(args)) args else structure(list(), names = character()))
            })
            if (nzchar(private$text) || length(calls)) private$say(c(
                list(role = "assistant", content = private$text),
                if (nzchar(private$thought)) list(thinking = private$thought),
                if (length(calls)) list(tool_calls = lapply(calls, function(x) list(type = "function",
                    `function` = list(name = x$name, arguments = x$args))))))
            private$text <- private$thought <- ""
            private$calls <- list()
            # Those of an earlier request stay: stopped while its tools ran
            private$unanswered <- c(private$unanswered, calls)
            calls
        },
        # Calls in the conversation without a result yet
        unanswered = list(),

        # The calls one after another, each on a later() turn, as from the
        # tools' endpoint; then the model is asked again
        run = function(calls) {
            turn <- private$turn
            here <- function() identical(private$turn, turn)
            for (x in calls) private$on$tool_start(x$id, x$name, x$args)
            private$on$tick()
            step <- function() {
                if (!here()) return(invisible())
                if (!length(private$unanswered)) return(private$ask())
                x <- private$unanswered[[1L]]
                answer <- function(r) {
                    if (!here()) return(invisible())
                    private$answer(x, r$text %||% "", isTRUE(r$error), r$image)
                    private$on$tick()
                    later::later(step)
                }
                failed <- function(e) answer(list(text = conditionMessage(e), error = TRUE))
                r <- tryCatch(private$ctx$call_tool(x$name, x$args), error = function(e) list(text = conditionMessage(e), error = TRUE))
                if (promises::is.promise(r)) promises::then(r, answer, failed) else answer(r)
            }
            later::later(step)
        },
        answer = function(x, text, error, image = NULL) {
            private$unanswered <- private$unanswered[-1L]
            seen <- !is.null(image) && isTRUE(private$model$vision)
            if (!is.null(image) && !seen) text <- paste0(text, "\nNote: this model cannot see images; use describe.")
            private$say(c(list(role = "tool", tool_name = x$name, content = if (error) paste("Error:", text) else text),
                if (seen) list(images = list(image))))
            private$on$tool_end(x$id, text, error)
        },

        # The answer is over. A call left without a result gets one, as the
        # model expects it
        over = function(error = NULL) {
            for (x in private$unanswered) private$answer(x, "stopped", TRUE)
            ms <- as.numeric(Sys.time() - private$t0, units = "secs") * 1000
            private$turn <- NULL
            private$cut <- FALSE
            private$on$done(error, ms = ms)
            private$on$tick()
        },
        failed = function(msg) {
            private$keep()
            private$over(if (is.null(.ollama_version()))
                "Ollama stopped answering. Start it (open the Ollama app, or run `ollama serve`), then send your message again."
                else paste0("Ollama: ", msg))
        },
        # Dropping the connection makes the server stop the model
        hang_up = function() {
            if (!is.null(private$request)) private$request()
            private$request <- NULL
        }
    )
)

# ── Downloading a model ─────────────────────────────────────────────────────

# The download under way, one at a time: `now` list(model, completed, total),
# in bytes, or the last one's list(model, error); `stop()` gives it up
.ollama_pulls <- new.env(parent = emptyenv())

# Has the server download `name` (`POST /api/pull`, from ollama.com). The viewers are
# told as it goes; it is then the model chosen. `on_end(err)`: NULL when well
.ollama_pull <- function(name, site, on_end = function(err) NULL) {
    if (!(is.character(name) && length(name) == 1L && grepl("^[A-Za-z0-9][A-Za-z0-9._/-]*(:[A-Za-z0-9._-]+)?$", name)))
        stop(site, " a model is named as on ollama.com, e.g. \"qwen3.5:4b\"", call. = FALSE)
    if (grepl("[:-]cloud$", name))
        stop(site, " '", name, "' runs on Ollama's servers, not on this computer", call. = FALSE)
    if (!is.null(.ollama_pulls$stop))
        stop(site, " '", .ollama_pulls$now$model, "' is being downloaded; wait, or cancel it", call. = FALSE)
    if (is.null(.ollama_version())) stop(site, " Ollama is not running", call. = FALSE)
    parts <- list()
    good <- FALSE
    told <- 0
    tell <- function(...) {
        for (v in as.list(.lens_registry)) try({
            if (v$connected()) v$.__enclos_env__$private$broadcast(.encode_ws_message("assistant_pull", list(...)))
        }, silent = TRUE)
        told <<- as.numeric(Sys.time())
    }
    over <- function(err) {
        .ollama_pulls$stop <- NULL
        .ollama_pulls$now <- if (!is.null(err)) list(model = name, error = err)
        tell(model = name, over = TRUE)
        .assistant_broadcast()
        on_end(err)
    }
    .ollama_pulls$now <- list(model = name, completed = 0, total = 0)
    hang_up <- .ollama_stream("/api/pull", list(model = name, stream = TRUE),
        event = function(e) {
            # A model is several files, each with its own size
            if (is.numeric(e[["total"]]) && is.character(e[["digest"]]))
                parts[[e[["digest"]]]] <<- c(e[["completed"]] %||% 0, e[["total"]])
            if (identical(e[["status"]], "success")) good <<- TRUE
            .ollama_pulls$now <- list(model = name, completed = sum(vapply(parts, `[`, 0, 1L)),
                total = sum(vapply(parts, `[`, 0, 2L)))
        },
        end = function(err) {
            if (is.null(err) && !good) err <- "the download was cut short; start it again to go on from there"
            if (is.null(err)) {
                m <- tryCatch(.ollama_model(name), error = function(e) NULL)
                if (is.null(m)) err <- paste0("'", name, "' was downloaded, but it cannot use tools, so it cannot be the assistant")
                else lens_preferences(assistant_model_ollama = m$id)
            }
            over(err)
        },
        tick = function() if (!is.null(.ollama_pulls$stop) && as.numeric(Sys.time()) - told > 0.5)
            do.call(tell, .ollama_pulls$now))
    # Ollama keeps what it has, and goes on from there next time
    .ollama_pulls$stop <- function() {
        hang_up()
        over(NULL)
    }
    invisible()
}
.ollama_pull_cancel <- function() {
    if (is.function(.ollama_pulls$stop)) .ollama_pulls$stop()
    .ollama_pulls$now <- NULL
}

# lens_assistant_setup(pull =): waits, with the progress in the console
.ollama_pull_wait <- function(name, site) {
    done <- NULL
    .ollama_pull(name, site, function(err) done <<- list(err))
    on.exit(if (is.null(done)) .ollama_pull_cancel())
    while (is.null(done)) {
        later::run_now(0.25)
        x <- .ollama_pulls$now
        if (interactive() && isTRUE(x$total > 0))
            cat(sprintf("\r%s: %.1f of %.1f GB ", name, x$completed / 1e9, x$total / 1e9))
    }
    if (interactive()) cat("\n")
    if (!is.null(done[[1L]])) stop(site, " ", done[[1L]], call. = FALSE)
}
