#' engram: Persistent Memory Store with Full-Text Search
#'
#' A persistent memory store backed by SQLite with FTS5 full-text search,
#' inspired by the Engram project
#' (\url{https://github.com/Gentleman-Programming/engram}).
#'
#' Use [engram_connect()] to open a database, [session_start()] /
#' [session_end()] to group related work, [mem_save()] to record
#' observations, and [mem_search()] / [mem_context()] / [mem_timeline()] to
#' retrieve them later.
#'
#' @section Core functions:
#' \describe{
#'   \item{Connection}{[engram_connect()], [engram_disconnect()]}
#'   \item{Sessions}{[session_start()], [session_end()], [session_list()], [session_get()]}
#'   \item{Memories}{[mem_save()], [mem_get()], [mem_update()], [mem_delete()]}
#'   \item{Search}{[mem_search()], [mem_context()], [mem_timeline()], [mem_stats()]}
#'   \item{Import/Export}{[engram_export()], [engram_import()]}
#' }
#'
#' @keywords internal
"_PACKAGE"
