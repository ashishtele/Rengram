library(engram)

fresh_db <- function() {
  engram_connect(":memory:")
}
