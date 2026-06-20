# ── Import / Export ───────────────────────────────────────────────────────────

#' Export all memories to a JSON file
#'
#' Exports all non-deleted observations (and their sessions) to a portable
#' JSON file. Compatible with the Engram JSON export format for interop with
#' the Go binary.
#'
#' @param path Output file path. Defaults to `./engram-export.json`.
#' @param project Filter by project, or `NULL` for all.
#'
#' @return Invisibly returns the path written.
#' @export
engram_export <- function(path = "engram-export.json", project = NULL) {
  obs_params <- list()
  proj_filter <- ""
  if (!is.null(project)) {
    proj_filter <- "AND LOWER(project) = LOWER(?)"
    obs_params  <- list(project)
  }

  observations <- DBI::dbGetQuery(.con(),
    paste("SELECT * FROM observations WHERE deleted_at IS NULL", proj_filter),
    obs_params
  )
  sessions <- DBI::dbGetQuery(.con(), "SELECT * FROM sessions")

  out <- list(
    version      = "engram-r-0.1.0",
    exported_at  = format(Sys.time(), "%Y-%m-%dT%H:%M:%SZ", tz = "UTC"),
    sessions     = sessions,
    observations = observations
  )

  writeLines(
    jsonlite_toJSON(out, auto_unbox = TRUE, pretty = TRUE, null = "null"),
    path,
    useBytes = TRUE
  )
  invisible(path)
}

#' Import memories from a JSON file
#'
#' Reads an exported JSON file and inserts sessions and observations that do
#' not already exist (keyed on `sessions.id` and `observations.id`).
#' Existing rows are skipped (no overwrite).
#'
#' @param path Path to the JSON file produced by [engram_export()] or the
#'   Engram Go binary's `engram export` command.
#'
#' @return Invisibly returns a named list with `sessions_imported` and
#'   `observations_imported` counts.
#' @export
engram_import <- function(path) {
  raw  <- paste(readLines(path, warn = FALSE), collapse = "\n")
  data <- jsonlite_fromJSON(raw, simplifyDataFrame = TRUE)

  sessions_n <- 0L
  if (!is.null(data$sessions) && nrow(data$sessions) > 0L) {
    for (i in seq_len(nrow(data$sessions))) {
      s <- data$sessions[i, ]
      existing <- DBI::dbGetQuery(.con(),
        "SELECT id FROM sessions WHERE id = ?", list(s$id))
      if (nrow(existing) == 0L) {
        DBI::dbExecute(.con(),
          "INSERT OR IGNORE INTO sessions
             (id, project, directory, started_at, ended_at, summary, status)
           VALUES (?, ?, ?, ?, ?, ?, ?)",
          list(s$id,
               .null_na(s$project),    .null_na(s$directory),
               .null_na(s$started_at), .null_na(s$ended_at),
               .null_na(s$summary),    .null_na(s$status) %||% "completed")
        )
        sessions_n <- sessions_n + 1L
      }
    }
  }

  obs_n <- 0L
  if (!is.null(data$observations) && nrow(data$observations) > 0L) {
    for (i in seq_len(nrow(data$observations))) {
      o <- data$observations[i, ]
      existing <- DBI::dbGetQuery(.con(),
        "SELECT id FROM observations WHERE id = ?", list(o$id))
      if (nrow(existing) == 0L) {
        DBI::dbExecute(.con(),
          "INSERT OR IGNORE INTO observations
             (id, session_id, type, title, content, tool_name, project,
              scope, topic_key, normalized_hash, revision_count,
              duplicate_count, created_at, updated_at)
           VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)",
          list(
            .int_or_null(o$id),
            .null_na(o$session_id),
            .null_na(o$type)       %||% "note",
            .null_na(o$title)      %||% "(imported)",
            .null_na(o$content)    %||% "",
            .null_na(o$tool_name)  %||% "",
            .null_na(o$project)    %||% "",
            .null_na(o$scope)      %||% "project",
            .null_na(o$topic_key)  %||% "",
            .null_na(o$normalized_hash) %||% "",
            .int_or_null(o$revision_count)  %||% 0L,
            .int_or_null(o$duplicate_count) %||% 0L,
            .null_na(o$created_at),
            .null_na(o$updated_at)
          )
        )
        obs_n <- obs_n + 1L
      }
    }
  }

  invisible(list(sessions_imported = sessions_n, observations_imported = obs_n))
}

# ── Thin wrappers around jsonlite (optional dep, graceful fallback) ─────────

jsonlite_toJSON <- function(...) {
  if (requireNamespace("jsonlite", quietly = TRUE)) {
    jsonlite::toJSON(...)
  } else {
    stop(
      "Package 'jsonlite' is required for export/import. ",
      "Install with: install.packages('jsonlite')",
      call. = FALSE
    )
  }
}

jsonlite_fromJSON <- function(...) {
  if (requireNamespace("jsonlite", quietly = TRUE)) {
    jsonlite::fromJSON(...)
  } else {
    stop(
      "Package 'jsonlite' is required for export/import. ",
      "Install with: install.packages('jsonlite')",
      call. = FALSE
    )
  }
}
