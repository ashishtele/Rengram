# ── Search & Retrieval ────────────────────────────────────────────────────────

#' Full-text search over memories
#'
#' Uses the FTS5 virtual table for fast, ranked full-text search across
#' `title`, `content`, `type`, `tool_name`, and `project`.
#'
#' @param query Search query. Supports FTS5 syntax: `"auth AND middleware"`,
#'   `"bugfix OR regression"`, `title:cache`, etc.
#' @param project Filter by project. `NULL` searches all projects.
#' @param scope Filter by scope (`"project"`, `"personal"`, or `NULL` for all).
#' @param type Filter by observation type (e.g. `"bugfix"`). `NULL` for all.
#' @param limit Maximum results to return (default 20).
#' @param all_projects If `TRUE`, ignore `project` and search every project.
#'
#' @return A data frame with columns: `id`, `project`, `type`, `title`,
#'   `content`, `scope`, `topic_key`, `revision_count`, `created_at`,
#'   `updated_at`, `rank` (FTS5 BM25 score, lower = more relevant).
#' @export
#' @examples
#' \dontrun{
#' engram_connect(":memory:")
#' mem_save("Cache invalidation bug", "Fixed stale cache on user update", type = "bugfix")
#' mem_search("cache")
#' mem_search("bug", type = "bugfix", limit = 5)
#' }
mem_search <- function(query,
                       project     = NULL,
                       scope       = NULL,
                       type        = NULL,
                       limit       = 20L,
                       all_projects = FALSE) {
  if (is.null(project) && !all_projects) project <- basename(getwd())

  # Build WHERE clauses
  wheres <- character(0)
  params <- list(query)                        # $1 = FTS query

  if (!all_projects && !is.null(project)) {
    wheres <- c(wheres, "LOWER(o.project) = LOWER(?)")
    params <- c(params, list(project))
  }
  if (!is.null(scope)) {
    wheres <- c(wheres, "o.scope = ?")
    params <- c(params, list(scope))
  }
  if (!is.null(type)) {
    wheres <- c(wheres, "o.type = ?")
    params <- c(params, list(type))
  }
  wheres <- c(wheres, "o.deleted_at IS NULL")

  where_sql <- if (length(wheres) > 0L)
    paste("AND", paste(wheres, collapse = " AND "))
  else ""

  params <- c(params, list(as.integer(limit)))

  sql <- sprintf(
    "SELECT o.id, o.project, o.type, o.title, o.content,
            o.scope, o.topic_key, o.revision_count,
            o.created_at, o.updated_at,
            fts.rank AS rank
       FROM observations_fts fts
       JOIN observations o ON o.id = fts.rowid
      WHERE observations_fts MATCH ?
        %s
      ORDER BY rank
      LIMIT ?",
    where_sql
  )

  DBI::dbGetQuery(.con(), sql, params)
}

#' Get recent context from previous sessions
#'
#' Returns the most recently created observations for a project, useful for
#' injecting context at the start of a new session.
#'
#' @param project Project name. Defaults to current directory basename.
#' @param limit Number of observations to return (default 10).
#' @param scope Filter by scope, or `NULL` for all.
#'
#' @return A data frame ordered by `created_at DESC`.
#' @export
mem_context <- function(project = NULL, limit = 10L, scope = NULL) {
  if (is.null(project)) project <- basename(getwd())

  params <- list(.norm_project(project))
  scope_sql <- ""
  if (!is.null(scope)) {
    scope_sql <- "AND scope = ?"
    params <- c(params, list(scope))
  }
  params <- c(params, list(as.integer(limit)))

  DBI::dbGetQuery(.con(),
    sprintf(
      "SELECT id, project, type, title, content, scope, topic_key,
              revision_count, created_at, updated_at
         FROM observations
        WHERE LOWER(project) = LOWER(?)
          AND deleted_at IS NULL
          %s
        ORDER BY created_at DESC
        LIMIT ?",
      scope_sql
    ),
    params
  )
}

#' Chronological context around an observation
#'
#' Returns the observations immediately before and after the given observation
#' within the same session, useful for understanding what was happening at the
#' time a memory was created.
#'
#' @param id Observation ID (integer).
#' @param window Number of observations before/after to fetch (default 3).
#'
#' @return A data frame ordered by `id`. The target row is included.
#' @export
mem_timeline <- function(id, window = 3L) {
  id <- as.integer(id)

  # Get session_id of the target observation
  target <- DBI::dbGetQuery(.con(),
    "SELECT session_id FROM observations WHERE id = ? AND deleted_at IS NULL",
    list(id)
  )
  if (nrow(target) == 0L) {
    stop("Observation ", id, " not found.", call. = FALSE)
  }
  sid <- target$session_id[1L]

  if (is.na(sid) || is.null(sid)) {
    # No session — return neighbours by raw id in same project
    proj <- DBI::dbGetQuery(.con(),
      "SELECT project FROM observations WHERE id = ?", list(id)
    )$project[1L]
    DBI::dbGetQuery(.con(),
      "SELECT id, type, title, content, scope, created_at
         FROM observations
        WHERE LOWER(project) = LOWER(?)
          AND deleted_at IS NULL
          AND id BETWEEN ? AND ?
        ORDER BY id",
      list(proj, id - window, id + window)
    )
  } else {
    DBI::dbGetQuery(.con(),
      "SELECT id, type, title, content, scope, created_at
         FROM observations
        WHERE session_id = ?
          AND deleted_at IS NULL
          AND id BETWEEN ? AND ?
        ORDER BY id",
      list(sid, id - as.integer(window), id + as.integer(window))
    )
  }
}

#' Memory statistics
#'
#' @param project Project name, or `NULL` for all projects.
#' @return A named list with counts and breakdowns.
#' @export
mem_stats <- function(project = NULL) {
  if (!is.null(project)) project <- .norm_project(project)

  proj_filter <- if (!is.null(project))
    "AND LOWER(project) = LOWER(?)" else ""
  params <- if (!is.null(project)) list(project) else list()

  total <- DBI::dbGetQuery(.con(),
    paste("SELECT COUNT(*) AS n FROM observations WHERE deleted_at IS NULL", proj_filter),
    params
  )$n

  by_type <- DBI::dbGetQuery(.con(),
    paste("SELECT type, COUNT(*) AS n FROM observations
           WHERE deleted_at IS NULL", proj_filter,
          "GROUP BY type ORDER BY n DESC"),
    params
  )

  by_project <- DBI::dbGetQuery(.con(),
    "SELECT project, COUNT(*) AS n FROM observations
      WHERE deleted_at IS NULL
      GROUP BY project ORDER BY n DESC"
  )

  sessions_n <- DBI::dbGetQuery(.con(), "SELECT COUNT(*) AS n FROM sessions")$n

  list(
    total_observations = total,
    total_sessions     = sessions_n,
    by_type            = by_type,
    by_project         = by_project
  )
}
