# ── Internal utilities ────────────────────────────────────────────────────────

# NULL-coalescing operator
`%||%` <- function(x, y) if (is.null(x) || (length(x) == 1L && is.na(x))) y else x

# Generate a random UUID-style ID
.new_id <- function() {
  paste0(
    format(Sys.time(), "%Y%m%d%H%M%S"),
    "-",
    paste(sample(c(letters, 0:9), 8, replace = TRUE), collapse = "")
  )
}

# Normalize project name: lowercase, replace spaces with dashes
.norm_project <- function(project) {
  gsub("[[:space:]]+", "-", tolower(trimws(project)))
}

# Compute a deduplication hash for an observation
.obs_hash <- function(title, type, project, scope) {
  key <- paste(tolower(trimws(title)), type, .norm_project(project), scope, sep = "|")
  tmp <- tempfile()
  on.exit(unlink(tmp))
  writeLines(key, tmp, useBytes = TRUE)
  as.character(tools::md5sum(tmp))
}

# Convert NA to NULL for DBI params
.null_na <- function(x) {
  if (length(x) == 0L) return(NULL)
  if (is.na(x)) return(NULL)
  as.character(x)
}

.int_or_null <- function(x) {
  if (length(x) == 0L || is.na(x)) return(NULL)
  as.integer(x)
}
