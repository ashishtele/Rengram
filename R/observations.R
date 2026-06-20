# ── Observations (memories) ───────────────────────────────────────────────────

#' Save a memory (observation)
#'
#' Persists a structured observation to the store. Supports three behaviours:
#' * **topic_key upsert** — if `topic_key` is supplied and a matching observation
#'   already exists (same project + scope + topic_key), that row is updated in
#'   place and `revision_count` is incremented.
#' * **dedup** — if an identical observation exists (same hash, project, scope,
#'   type, title within a rolling window), `duplicate_count` is bumped and no
#'   new row is inserted.
#' * **insert** — otherwise a new row is created and indexed by FTS5.
#'
#' @param title Short, descriptive title (max ~120 chars recommended).
#' @param content Full content. Use the What/Why/Where/Learned format for
#'   rich context that will survive future searches.
#' @param type Memory type. Common values: `"decision"`, `"bugfix"`,
#'   `"architecture"`, `"pattern"`, `"learning"`, `"note"`.
#' @param project Project name. Defaults to the current directory basename.
#' @param scope `"project"` (default) or `"personal"`.
#' @param topic_key Optional stable key for upsert semantics (e.g.
#'   `"architecture/auth-model"`). Use the same key across sessions to keep
#'   an evolving decision in one place.
#' @param session_id Optional session ID to attach this observation to.
#' @param tool_name Optional tool or source name (free text).
#'
#' @return A named list with:
#'   * `id` — observation ID (integer)
#'   * `action` — `"inserted"`, `"upserted"`, or `"deduped"`
#'   * `revision_count` — current revision count (upsert only)
#'   * `duplicate_count` — current duplicate count (dedup only)
#'
#' @export
#' @examples
#' \dontrun{
#' engram_connect(":memory:")
#' mem_save(
#'   title   = "Use data.table for large joins",
#'   content = "What: switched user_events join to data.table.
#'     Why: 10x faster than dplyr on 50M rows.
#'     Where: analysis/etl.R line 88.
#'     Learned: set keys before join.",
#'   type    = "decision",
#'   project = "churn-model"
#' )
#' }
mem_save <- function(title,
                     content    = "",
                     type       = "note",
                     project    = NULL,
                     scope      = "project",
                     topic_key  = "",
                     session_id = NULL,
                     tool_name  = "") {
  if (is.null(project)) project <- basename(getwd())
  project <- .norm_project(project)

  # ── topic_key upsert ──
  if (nzchar(topic_key)) {
    existing <- DBI::dbGetQuery(.con(),
      "SELECT id, revision_count FROM observations
        WHERE topic_key = ?
          AND LOWER(project) = LOWER(?)
          AND scope = ?
          AND deleted_at IS NULL
        LIMIT 1",
      list(topic_key, project, scope)
    )
    if (nrow(existing) > 0L) {
      new_rev <- existing$revision_count[1L] + 1L
      DBI::dbExecute(.con(),
        "UPDATE observations
            SET title          = ?,
                content        = ?,
                type           = ?,
                tool_name      = ?,
                revision_count = ?,
                updated_at     = strftime('%Y-%m-%dT%H:%M:%SZ', 'now'),
                last_seen_at   = strftime('%Y-%m-%dT%H:%M:%SZ', 'now')
          WHERE id = ?",
        list(title, content, type, tool_name, new_rev, existing$id[1L])
      )
      return(invisible(list(
        id             = existing$id[1L],
        action         = "upserted",
        revision_count = new_rev
      )))
    }
  }

  # ── dedup check ──
  hash <- .obs_hash(title, type, project, scope)
  dup <- DBI::dbGetQuery(.con(),
    "SELECT id, duplicate_count FROM observations
      WHERE normalized_hash = ?
        AND deleted_at IS NULL
      ORDER BY created_at DESC
      LIMIT 1",
    list(hash)
  )
  if (nrow(dup) > 0L) {
    new_dup <- dup$duplicate_count[1L] + 1L
    DBI::dbExecute(.con(),
      "UPDATE observations
          SET duplicate_count = ?,
              last_seen_at    = strftime('%Y-%m-%dT%H:%M:%SZ', 'now')
        WHERE id = ?",
      list(new_dup, dup$id[1L])
    )
    return(invisible(list(
      id              = dup$id[1L],
      action          = "deduped",
      duplicate_count = new_dup
    )))
  }

  # ── insert ──
  DBI::dbExecute(.con(),
    "INSERT INTO observations
       (session_id, type, title, content, tool_name, project, scope,
        topic_key, normalized_hash)
     VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)",
    list(if (is.null(session_id)) NA_character_ else session_id,
         type, title, content, tool_name,
         project, scope, topic_key, hash)
  )
  id <- DBI::dbGetQuery(.con(), "SELECT last_insert_rowid() AS id")$id

  invisible(list(id = id, action = "inserted"))
}

#' Update an existing observation
#'
#' @param id Observation ID (integer).
#' @param title New title (or `NULL` to keep current).
#' @param content New content (or `NULL` to keep current).
#' @param type New type (or `NULL` to keep current).
#'
#' @return Invisibly returns `TRUE`.
#' @export
mem_update <- function(id, title = NULL, content = NULL, type = NULL) {
  existing <- DBI::dbGetQuery(.con(),
    "SELECT title, content, type FROM observations WHERE id = ? AND deleted_at IS NULL",
    list(as.integer(id))
  )
  if (nrow(existing) == 0L) stop("Observation ", id, " not found.", call. = FALSE)

  new_title   <- title   %||% existing$title[1L]
  new_content <- content %||% existing$content[1L]
  new_type    <- type    %||% existing$type[1L]

  DBI::dbExecute(.con(),
    "UPDATE observations
        SET title      = ?,
            content    = ?,
            type       = ?,
            updated_at = strftime('%Y-%m-%dT%H:%M:%SZ', 'now')
      WHERE id = ?",
    list(new_title, new_content, new_type, as.integer(id))
  )
  invisible(TRUE)
}

#' Soft-delete an observation
#'
#' Sets `deleted_at` on the row. The observation is excluded from all search
#' and retrieval functions but remains in the database for auditing.
#' Use `hard = TRUE` to permanently remove the row.
#'
#' @param id Observation ID (integer).
#' @param hard If `TRUE`, permanently deletes the row. Default `FALSE`.
#'
#' @return Invisibly returns `TRUE`.
#' @export
mem_delete <- function(id, hard = FALSE) {
  id <- as.integer(id)
  if (hard) {
    DBI::dbExecute(.con(), "DELETE FROM observations WHERE id = ?", list(id))
  } else {
    DBI::dbExecute(.con(),
      "UPDATE observations
          SET deleted_at = strftime('%Y-%m-%dT%H:%M:%SZ', 'now')
        WHERE id = ?",
      list(id)
    )
  }
  invisible(TRUE)
}

#' Get a single observation by ID
#'
#' @param id Observation ID (integer).
#' @return A one-row data frame, or `NULL` if not found / soft-deleted.
#' @export
mem_get <- function(id) {
  res <- DBI::dbGetQuery(.con(),
    "SELECT * FROM observations WHERE id = ? AND deleted_at IS NULL",
    list(as.integer(id))
  )
  if (nrow(res) == 0L) NULL else res
}
