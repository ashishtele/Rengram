# Rengram <img src="https://img.shields.io/badge/R-package-blue" align="right"/>

> Persistent memory store with SQLite + FTS5, inspired by [Gentleman-Programming/engram](https://github.com/Gentleman-Programming/engram)

A pure-R implementation of Engram's **core memory store** — SQLite with FTS5
full-text search, session tracking, topic-key upserts, and deduplication.
No Go binary, no Docker, no external services.

---

## Installation

```r
# Install from GitHub
install.packages("remotes")  # or devtools
remotes::install_github("YOUR_GITHUB_USERNAME/engram")
```

Or clone and install locally:

```r
# From a local clone
install.packages(".", repos = NULL, type = "source")
```

Dependencies: `DBI`, `RSQLite` (both on CRAN). `jsonlite` is optional — only
needed for `engram_export()` / `engram_import()`.

---

## Quick start

```r
library(engram)

# 1. Connect (creates ~/.engram/engram.db on first run)
engram_connect()

# 2. Start a session (groups related memories)
sid <- session_start("my-analysis")

# 3. Save memories as you work
mem_save(
  title      = "Use data.table for large joins",
  content    = "What: switched user_events join to data.table.
Why: 10x faster than dplyr on 50M rows.
Where: analysis/etl.R line 88.
Learned: always set keys before the join.",
  type       = "decision",
  project    = "churn-model",
  session_id = sid
)

mem_save(
  title   = "Outlier in age column — row 42",
  content = "age = 999, clearly a data entry error. Removed before modelling.",
  type    = "bugfix",
  project = "churn-model"
)

# 4. End the session with a summary
session_end(sid, summary = "Cleaned data, chose data.table, baseline model done.")

# --- Next R session ---

# 5. Search for context
mem_search("cache OR join", project = "churn-model")

# 6. Get recent context dump (inject into prompts, notes, etc.)
mem_context("churn-model", limit = 5)
```

---

## Core API

### Connection

| Function | Description |
|---|---|
| `engram_connect(path)` | Open/create the SQLite database. Defaults to `~/.engram/engram.db`. |
| `engram_disconnect()` | Close the connection. |

### Sessions

| Function | Description |
|---|---|
| `session_start(project, directory, id)` | Start a new session, returns session ID. |
| `session_end(session_id, summary)` | Mark a session as completed. |
| `session_list(project, limit)` | List recent sessions. |
| `session_get(session_id)` | Get a single session by ID. |

### Memories (observations)

| Function | Description |
|---|---|
| `mem_save(title, content, type, project, scope, topic_key, session_id, tool_name)` | Save a memory. Upserts on `topic_key`, deduplicates on hash. |
| `mem_get(id)` | Retrieve a single observation by ID. |
| `mem_update(id, title, content, type)` | Update an existing observation. |
| `mem_delete(id, hard)` | Soft-delete (default) or hard-delete an observation. |

### Search & retrieval

| Function | Description |
|---|---|
| `mem_search(query, project, scope, type, limit, all_projects)` | FTS5 full-text search. Supports `AND`, `OR`, `title:`, column filters. |
| `mem_context(project, limit, scope)` | Most recent observations for a project. |
| `mem_timeline(id, window)` | Chronological neighbours of an observation within its session. |
| `mem_stats(project)` | Total counts, by-type breakdown, by-project breakdown. |

### Import / export

| Function | Description |
|---|---|
| `engram_export(path, project)` | Export to JSON (compatible with Go binary format). Requires `jsonlite`. |
| `engram_import(path)` | Import from a JSON export (skip-on-conflict). Requires `jsonlite`. |

---

## Memory types

There are no enforced types — use whatever makes sense for your workflow.
Common conventions from Engram:

| Type | When to use |
|---|---|
| `"decision"` | Architecture or approach choices |
| `"bugfix"` | Bugs found and how they were fixed |
| `"pattern"` | Recurring patterns worth remembering |
| `"learning"` | New things discovered |
| `"note"` | General observations (default) |
| `"architecture"` | System-level design decisions |

---

## Topic keys and upserts

A `topic_key` turns saves into **upserts** — if a memory with the same
`topic_key + project + scope` already exists, it is updated in place and
`revision_count` is incremented. This is ideal for evolving decisions:

```r
# First session
mem_save("Auth strategy", "Using JWT", topic_key = "arch/auth", project = "api")

# Later session — updates the same row, no duplicate
mem_save("Auth strategy", "Switched to opaque tokens (audit trail)", 
         topic_key = "arch/auth", project = "api")
```

---

## Deduplication

Without a `topic_key`, engram computes a hash from `(title, type, project, scope)`.
If an identical observation already exists, `duplicate_count` is incremented
and no new row is inserted. This prevents noise from re-running the same code.

---

## SQLite configuration

The database is opened with:
- **WAL mode** — concurrent reads while writing
- **Busy timeout 5 000 ms** — graceful handling of contention
- **Synchronous NORMAL** — fast writes, safe on crash
- **Foreign keys ON**

The FTS5 virtual table (`observations_fts`) is kept in sync via SQLite
triggers on insert, update, and soft-delete.

---

## Database schema (abbreviated)

```
sessions        id, project, directory, started_at, ended_at, summary, status
observations    id, session_id, type, title, content, tool_name, project,
                scope, topic_key, normalized_hash, revision_count,
                duplicate_count, created_at, updated_at, deleted_at
observations_fts  FTS5 virtual table (title, content, tool_name, type, project)
user_prompts    id, session_id, content, project, created_at
```

---

## License

MIT. Inspired by [Gentleman-Programming/engram](https://github.com/Gentleman-Programming/engram) (MIT).
