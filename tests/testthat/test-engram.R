library(testthat)
library(DBI)
library(RSQLite)

# ── Store / connect ───────────────────────────────────────────────────────────
test_that("engram_connect creates tables", {
  fresh_db()
  tables <- DBI::dbListTables(.engram_env$con)
  expect_true("observations"      %in% tables)
  expect_true("sessions"          %in% tables)
  expect_true("observations_fts"  %in% tables)
  expect_true("user_prompts"      %in% tables)
})

# ── Sessions ──────────────────────────────────────────────────────────────────
test_that("session_start returns an id and is retrievable", {
  fresh_db()
  sid <- session_start("test-project", "/tmp")
  expect_type(sid, "character")
  row <- session_get(sid)
  expect_equal(row$project, "test-project")
  expect_equal(row$status, "active")
})

test_that("session_end sets status and summary", {
  fresh_db()
  sid <- session_start("test-project", "/tmp")
  session_end(sid, summary = "All done")
  row <- session_get(sid)
  expect_equal(row$status, "completed")
  expect_equal(row$summary, "All done")
  expect_false(is.na(row$ended_at))
})

test_that("session_list filters by project", {
  fresh_db()
  session_start("alpha")
  session_start("alpha")
  session_start("beta")
  alpha <- session_list("alpha")
  expect_equal(nrow(alpha), 2L)
  beta <- session_list("beta")
  expect_equal(nrow(beta), 1L)
})

# ── mem_save / mem_get ────────────────────────────────────────────────────────
test_that("mem_save inserts and mem_get retrieves", {
  fresh_db()
  res <- mem_save("My Title", "My content", type = "note", project = "proj1")
  expect_equal(res$action, "inserted")
  expect_true(res$id > 0L)

  row <- mem_get(res$id)
  expect_equal(row$title, "My Title")
  expect_equal(row$type, "note")
  expect_equal(row$content, "My content")
})

test_that("mem_save deduplicates identical observations", {
  fresh_db()
  r1 <- mem_save("Dup Title", "content", type = "note", project = "proj")
  r2 <- mem_save("Dup Title", "content", type = "note", project = "proj")
  expect_equal(r1$action, "inserted")
  expect_equal(r2$action, "deduped")
  expect_equal(r2$id, r1$id)
  expect_equal(r2$duplicate_count, 1L)
})

test_that("mem_save upserts when topic_key matches", {
  fresh_db()
  r1 <- mem_save("Auth v1", "First version", topic_key = "arch/auth", project = "proj")
  r2 <- mem_save("Auth v2", "Second version", topic_key = "arch/auth", project = "proj")
  expect_equal(r1$action, "inserted")
  expect_equal(r2$action, "upserted")
  expect_equal(r2$id, r1$id)
  expect_equal(r2$revision_count, 1L)

  row <- mem_get(r1$id)
  expect_equal(row$title, "Auth v2")
  expect_equal(row$content, "Second version")
})

test_that("different topic_keys do not collide", {
  fresh_db()
  r1 <- mem_save("Alpha", "a", topic_key = "key/one", project = "proj")
  r2 <- mem_save("Beta",  "b", topic_key = "key/two", project = "proj")
  expect_equal(r1$action, "inserted")
  expect_equal(r2$action, "inserted")
  expect_false(r1$id == r2$id)
})

# ── mem_update ────────────────────────────────────────────────────────────────
test_that("mem_update changes title and content", {
  fresh_db()
  id <- mem_save("Old", "old content", project = "proj")$id
  mem_update(id, title = "New", content = "new content")
  row <- mem_get(id)
  expect_equal(row$title, "New")
  expect_equal(row$content, "new content")
})

# ── mem_delete ────────────────────────────────────────────────────────────────
test_that("mem_delete soft-deletes", {
  fresh_db()
  id <- mem_save("Doomed", "bye", project = "proj")$id
  mem_delete(id)
  expect_null(mem_get(id))
})

test_that("mem_delete hard=TRUE removes permanently", {
  fresh_db()
  id <- mem_save("Gone", "poof", project = "proj")$id
  mem_delete(id, hard = TRUE)
  raw <- DBI::dbGetQuery(.engram_env$con,
    "SELECT id FROM observations WHERE id = ?", list(id))
  expect_equal(nrow(raw), 0L)
})

# ── mem_search ────────────────────────────────────────────────────────────────
test_that("mem_search finds by title keyword", {
  fresh_db()
  mem_save("Cache invalidation bug",  "FTS5 test", type = "bugfix",  project = "proj")
  mem_save("Auth middleware refactor", "FTS5 test", type = "pattern", project = "proj")
  res <- mem_search("cache", project = "proj")
  expect_true(nrow(res) >= 1L)
  expect_true(any(grepl("Cache", res$title, ignore.case = TRUE)))
})

test_that("mem_search filters by type", {
  fresh_db()
  mem_save("Bug one",  "x", type = "bugfix",   project = "p")
  mem_save("Dec one",  "y", type = "decision",  project = "p")
  res <- mem_search("one", project = "p", type = "bugfix")
  expect_true(all(res$type == "bugfix"))
})

test_that("mem_search all_projects=TRUE ignores project filter", {
  fresh_db()
  mem_save("Alpha note", "in alpha", project = "alpha")
  mem_save("Beta note",  "in beta",  project = "beta")
  res <- mem_search("note", all_projects = TRUE)
  expect_true(nrow(res) >= 2L)
})

# ── mem_context ───────────────────────────────────────────────────────────────
test_that("mem_context returns recent observations", {
  fresh_db()
  for (i in seq_len(5)) {
    mem_save(paste("Obs", i), paste("content", i), project = "ctx-proj")
  }
  res <- mem_context("ctx-proj", limit = 3L)
  expect_equal(nrow(res), 3L)
})

# ── mem_timeline ─────────────────────────────────────────────────────────────
test_that("mem_timeline returns neighbours", {
  fresh_db()
  sid <- session_start("tl-proj")
  ids <- integer(5)
  for (i in seq_len(5)) {
    ids[i] <- mem_save(paste("TL obs", i), "x", project = "tl-proj",
                        session_id = sid)$id
  }
  tl <- mem_timeline(ids[3L], window = 2L)
  expect_true(ids[3L] %in% tl$id)
  expect_true(ids[1L] %in% tl$id)
  expect_true(ids[5L] %in% tl$id)
})

# ── mem_stats ─────────────────────────────────────────────────────────────────
test_that("mem_stats returns correct totals", {
  fresh_db()
  mem_save("S1", "x", type = "bugfix",   project = "stats-p")
  mem_save("S2", "y", type = "bugfix",   project = "stats-p")
  mem_save("S3", "z", type = "decision", project = "stats-p")
  st <- mem_stats("stats-p")
  expect_equal(st$total_observations, 3L)
  expect_true(any(st$by_type$type == "bugfix"))
})
