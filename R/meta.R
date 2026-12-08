#' Document metadata
#'
#' Reads the document's version, page count, information dictionary,
#' identifier, encryption and permissions.
#'
#' Strings are returned as UTF-8: pdfio converts UTF-16 strings as it reads
#' them, and a string that is not valid UTF-8 is read as PDFDocEncoding.
#'
#' @param pdf A `pdf_file` from [pdf_open()].
#' @return A list with elements:
#'   * `version`: the PDF version, such as `"1.7"`.
#'   * `pages`: the page count.
#'   * `title`, `author`, `subject`, `keywords`, `creator`, `producer`,
#'     `language`: strings, `NA` where absent.
#'   * `created`, `modified`: `POSIXct` in UTC, `NA` where absent.
#'   * `id`: the file identifier, two hexadecimal strings, or `character()`.
#'   * `encryption`: one of `"none"`, `"rc4-40"`, `"rc4-128"`, `"aes-128"`,
#'     `"aes-256"`.
#'   * `permissions`: what the file allows, a subset of `"print"`,
#'     `"modify"`, `"copy"`, `"annotate"`, `"forms"`, `"reading"`,
#'     `"assemble"`, `"print_high"`.
#' @export
#' @examples
#' pdf <- pdf_open(system.file("examples", "hello.pdf", package = "zupdf"))
#' pdf_meta(pdf)
#' pdf_close(pdf)
pdf_meta <- function(pdf) {
  call <- sys.call()
  zpd_check_open(pdf, call = call)
  v <- zpd_unwrap(
    .Call(zupdf_meta, pdf),
    "Cannot read the metadata",
    call = call
  )
  utc <- function(t) .POSIXct(t, tz = "UTC")
  info <- zpd_info_strings(pdf, v)
  list(
    version = v$version,
    pages = zpd_count(v$pages),
    title = info$title,
    author = info$author,
    subject = info$subject,
    keywords = info$keywords,
    creator = info$creator,
    producer = info$producer,
    language = v$language,
    created = utc(v$created),
    modified = utc(v$modified),
    id = v$id,
    encryption = zpd_encryption_names[[v$encryption + 1L]],
    permissions = zpd_permission_names(v$permissions)
  )
}

# The Info strings. pdfio's getters return C strings, which end at a
# U+0000 in a UTF-16 string, so a string the Info dictionary holds directly
# is taken from zupdf's own conversion, which maps U+0000 to U+FFFD (design
# section 6, #86). Anything else (absent, indirect, a name) keeps pdfio's
# value.
zpd_info_strings <- function(pdf, v) {
  keys <- c(
    title = "Title",
    author = "Author",
    subject = "Subject",
    keywords = "Keywords",
    creator = "Creator",
    producer = "Producer"
  )
  info <- zpd_doc_dict(pdf, "info")
  out <- v[names(keys)]
  for (k in names(keys)) {
    x <- info[[keys[[k]]]]
    if (is.character(x) && length(x) == 1L && identical(class(x), "character")) {
      out[[k]] <- x
    }
  }
  out
}

# pdfio_encryption_t, in enumerator order.
zpd_encryption_names <- c("none", "rc4-40", "rc4-128", "aes-128", "aes-256")

# pdfio_permission_t's bits (PDF 2.0, table 22).
zpd_permission_bits <- c(
  print = 0x0004,
  modify = 0x0008,
  copy = 0x0010,
  annotate = 0x0020,
  forms = 0x0100,
  reading = 0x0200,
  assemble = 0x0400,
  print_high = 0x0800
)

zpd_permission_names <- function(bits) {
  set <- bitwAnd(bits, zpd_permission_bits) != 0L
  names(zpd_permission_bits)[set]
}

# A count as an integer where it fits, a double beyond.
zpd_count <- function(n) {
  if (n <= .Machine$integer.max) as.integer(n) else n
}
