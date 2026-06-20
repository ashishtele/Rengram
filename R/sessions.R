# ── Sessions ──────────────────────────────────────────────────────────────────

#' Start a new session
#'
#' Creates a session record in the store. Sessions group observations made
#' during a logical work period (e.g. one R script run, one analysis).
#'
#' @param project Project name. Defaults to the current working directory basename.
#' @param directory Working directory. Defaults to `getwd()`.
#' @param id Session ID. Auto-generated (UUID-style) if omitted.
#'
#' @return A character string — the session ID.
#' @export
#' @examples
#' \dontrun{
#' engram_connect(":memory:")
#' sid <- session_start("my-analysis")
#' mem_save("Found outlier in data", "Row 42 has age = 999", session_id = sid)
#' session_end(sid, summary = "Cleaned data, removed row 42")
#' }
session_start <- function(project = NULL, directory = NULL, id = NULL) {
  if (is.null(project))   project   <- basename(getwd())
  if (is.null(directory)) directory <- getwd()
  if (is.null(id))        id        <- .new_id()

  DBI::dbExecute(.con(),
    "INSERT INTO sessions (id, project, directory) VALUES (?, ?, ?)",
    list(id, .norm_project(project), directory)
  )
  invisible(id)
}

#' End (close) a session
#'
#' Marks the session as completed and optionally attaches a summary.
#'
#' @param session_id The session ID returned by [session_start()].
#' @param summary Optional text summary (Goal / Discoveries / Accomplished / Files).
#'
#' @return Invisibly returns `TRUE`.
#' @export
session_end <- function(session_id, summary = NULL) {
  DBI::dbExecute(.con(),
    "UPDATE sessions
       SET ended_at = strftime('%Y-%m-%dT%H:%M:%SZ', 'now'),
           status   = 'completed',
           summary  = ?
     WHERE id = ?",
    list(summary, session_id)
  )
  invisible(TRUE)
}

#' List recent sessions
#'
#' @param project Filter by project name. `NULL` returns all projects.
#' @param limit Maximum number of sessions to return (default 10).
#'
#' @return A data frame with columns: `id`, `project`, `directory`,
#'   `started_at`, `ended_at`, `status`, `summary`.
#' @export
session_list <- function(project = NULL, limit = 10L) {
  if (!is.null(project)) {
    DBI::dbGetQuery(.con(),
      "SELECT id, project, directory, started_at, ended_at, status, summary
         FROM sessions
        WHERE LOWER(project) = LOWER(?)
        ORDER BY started_at DESC
        LIMIT ?",
      list(project, as.integer(limit))
    )
  } else {
    DBI::dbGetQuery(.con(),
      "SELECT id, project, directory, started_at, ended_at, status, summary
         FROM sessions
        ORDER BY started_at DESC
        LIMIT ?",
      list(as.integer(limit))
    )
  }
}

#' Get a single session by ID
#'
#' @param session_id The session ID.
#' @return A one-row data frame, or `NULL` if not found.
#' @export
session_get <- function(session_id) {
  res <- DBI::dbGetQuery(.con(),
    "SELECT * FROM sessions WHERE id = ?",
    list(session_id)
  )
  if (nrow(res) == 0L) NULL else res
}
