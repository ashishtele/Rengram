#' @import DBI RSQLite
NULL

# ── Internal state ──────────────────────────────────────────────────────────

.engram_env <- new.env(parent = emptyenv())
.engram_env$con <- NULL
.engram_env$db_path <- NULL

# ── Schema ───────────────────────────────────────────────────────────────────

.schema_sql <- list(
  pragma_wal          = "PRAGMA journal_mode = WAL;",
  pragma_sync         = "PRAGMA synchronous = NORMAL;",
  pragma_busy         = "PRAGMA busy_timeout = 5000;",
  pragma_fk           = "PRAGMA foreign_keys = ON;",

  create_sessions = "
    CREATE TABLE IF NOT EXISTS sessions (
      id          TEXT PRIMARY KEY,
      project     TEXT NOT NULL DEFAULT '',
      directory   TEXT NOT NULL DEFAULT '',
      started_at  TEXT NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%SZ', 'now')),
      ended_at    TEXT,
      summary     TEXT,
      status      TEXT NOT NULL DEFAULT 'active'
    );",

  create_observations = "
    CREATE TABLE IF NOT EXISTS observations (
      id              INTEGER PRIMARY KEY AUTOINCREMENT,
      session_id      TEXT REFERENCES sessions(id),
      type            TEXT NOT NULL DEFAULT 'note',
      title           TEXT NOT NULL,
      content         TEXT NOT NULL DEFAULT '',
      tool_name       TEXT NOT NULL DEFAULT '',
      project         TEXT NOT NULL DEFAULT '',
      scope           TEXT NOT NULL DEFAULT 'project',
      topic_key       TEXT NOT NULL DEFAULT '',
      normalized_hash TEXT NOT NULL DEFAULT '',
      revision_count  INTEGER NOT NULL DEFAULT 0,
      duplicate_count INTEGER NOT NULL DEFAULT 0,
      last_seen_at    TEXT NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%SZ', 'now')),
      created_at      TEXT NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%SZ', 'now')),
      updated_at      TEXT NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%SZ', 'now')),
      deleted_at      TEXT
    );",

  create_obs_fts = "
    CREATE VIRTUAL TABLE IF NOT EXISTS observations_fts USING fts5(
      title, content, tool_name, type, project,
      content='observations', content_rowid='id'
    );",

  fts_insert_trigger = "
    CREATE TRIGGER IF NOT EXISTS obs_fts_insert
    AFTER INSERT ON observations BEGIN
      INSERT INTO observations_fts(rowid, title, content, tool_name, type, project)
      VALUES (new.id, new.title, new.content, new.tool_name, new.type, new.project);
    END;",

  fts_delete_trigger = "
    CREATE TRIGGER IF NOT EXISTS obs_fts_delete
    AFTER UPDATE OF deleted_at ON observations
    WHEN new.deleted_at IS NOT NULL BEGIN
      INSERT INTO observations_fts(observations_fts, rowid, title, content, tool_name, type, project)
      VALUES ('delete', old.id, old.title, old.content, old.tool_name, old.type, old.project);
    END;",

  fts_update_trigger = "
    CREATE TRIGGER IF NOT EXISTS obs_fts_update
    AFTER UPDATE ON observations
    WHEN new.deleted_at IS NULL BEGIN
      INSERT INTO observations_fts(observations_fts, rowid, title, content, tool_name, type, project)
      VALUES ('delete', old.id, old.title, old.content, old.tool_name, old.type, old.project);
      INSERT INTO observations_fts(rowid, title, content, tool_name, type, project)
      VALUES (new.id, new.title, new.content, new.tool_name, new.type, new.project);
    END;",

  create_user_prompts = "
    CREATE TABLE IF NOT EXISTS user_prompts (
      id         INTEGER PRIMARY KEY AUTOINCREMENT,
      session_id TEXT REFERENCES sessions(id),
      content    TEXT NOT NULL,
      project    TEXT NOT NULL DEFAULT '',
      created_at TEXT NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%SZ', 'now'))
    );",

  create_prompts_fts = "
    CREATE VIRTUAL TABLE IF NOT EXISTS prompts_fts USING fts5(
      content, project,
      content='user_prompts', content_rowid='id'
    );"
)

# ── Connection ────────────────────────────────────────────────────────────────

#' Connect to (or create) an engram database
#'
#' Opens a SQLite database at `path`, creates all tables and FTS5 virtual tables
#' if they do not exist, and stores the connection for use by all other functions.
#' Call this once at the start of your session.
#'
#' @param path Path to the SQLite file. Defaults to `~/.engram/engram.db`.
#'   Pass `":memory:"` for a temporary in-memory database.
#'
#' @return Invisibly returns the DBI connection object.
#' @export
#' @examples
#' \dontrun{
#' engram_connect()                            # default path
#' engram_connect(":memory:")                  # temporary, for testing
#' engram_connect("~/projects/myproject.db")   # custom path
#' }
engram_connect <- function(path = NULL) {
  if (is.null(path)) {
    dir <- path.expand("~/.engram")
    if (!dir.exists(dir)) dir.create(dir, recursive = TRUE)
    path <- file.path(dir, "engram.db")
  }

  if (!is.null(.engram_env$con)) {
    tryCatch(DBI::dbDisconnect(.engram_env$con), error = function(e) NULL)
  }

  con <- DBI::dbConnect(RSQLite::SQLite(), path)
  .engram_env$con <- con
  .engram_env$db_path <- path

  for (sql in .schema_sql) {
    DBI::dbExecute(con, sql)
  }

  invisible(con)
}

#' Disconnect from the engram database
#'
#' Closes the active database connection. Safe to call even if not connected.
#'
#' @return Invisibly returns `TRUE`.
#' @export
engram_disconnect <- function() {
  if (!is.null(.engram_env$con)) {
    tryCatch(DBI::dbDisconnect(.engram_env$con), error = function(e) NULL)
    .engram_env$con <- NULL
    .engram_env$db_path <- NULL
  }
  invisible(TRUE)
}

#' Return the active engram connection
#'
#' Used internally by all store functions. Raises an error if not connected.
#'
#' @return The active DBI connection.
#' @keywords internal
.con <- function() {
  if (is.null(.engram_env$con)) {
    stop("Not connected. Call engram_connect() first.", call. = FALSE)
  }
  .engram_env$con
}
