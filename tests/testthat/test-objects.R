test_that("pdf_objects() lists every object with type, subtype and length", {
  pdf <- pdf_open(minimal_pdf(text = c("a", "b"), info = c(Title = "T")))
  withr::defer(pdf_close(pdf))
  o <- pdf_objects(pdf)
  expect_named(o, c("number", "generation", "type", "subtype", "length"))
  expect_identical(o$number, 1:8)
  expect_identical(o$generation, rep(0L, 8))
  expect_identical(o$type[1:4], c("Catalog", "Pages", "Font", "Page"))
  expect_identical(o$subtype[[3]], "Type1")
  # Content streams are objects 5 and 7; the rest have no stream.
  expect_identical(!is.na(o$length), c(rep(FALSE, 4), TRUE, FALSE, TRUE, FALSE))
  expect_identical(o$length[[5]], nchar("BT /F1 12 Tf 72 720 Td (a) Tj ET"))
})

test_that("pdf_object() reads a dictionary with references and names", {
  pdf <- pdf_open(minimal_pdf())
  withr::defer(pdf_close(pdf))
  cat <- pdf_object(pdf, 1)
  expect_identical(names(cat), c("Pages", "Type"))
  expect_s3_class(cat$Type, "pdf_name")
  expect_identical(unclass(cat$Type), "Catalog")
  expect_s3_class(cat$Pages, "pdf_ref")
  expect_identical(as.integer(unclass(cat$Pages)), 2L)
  expect_identical(attr(cat$Pages, "generation"), 0L)
  expect_identical(format(cat$Pages), "2 0 R")
  expect_identical(format(cat$Type), "/Catalog")
})

test_that("pdf_object() reads an object that is not a dictionary", {
  pdf <- pdf_open(stream_pdf(raw(), value = "[1 2.5 (s) /N true null]"))
  withr::defer(pdf_close(pdf))
  v <- pdf_object(pdf, 5)
  expect_identical(v[[1]], 1L)
  expect_identical(v[[2]], 2.5)
  expect_identical(v[[3]], "s")
  expect_identical(unclass(v[[4]]), "N")
  expect_true(v[[5]])
  expect_null(v[[6]])
})

test_that("an unknown object number or a bad n is an invalid argument", {
  pdf <- pdf_open(minimal_pdf())
  withr::defer(pdf_close(pdf))
  expect_zupdf_error(pdf_object(pdf, 99), "zupdf_invalid_argument", arg = "n")
  for (bad in list(0, -1, 1.5, NA, "1", c(1, 2), Inf)) {
    expect_zupdf_error(
      pdf_object(pdf, bad),
      "zupdf_invalid_argument",
      arg = "n"
    )
  }
})

test_that("pdf_object() bounds nesting by max_depth", {
  pdf <- pdf_open(stream_pdf(raw(), value = nested_array(10)), max_depth = 5)
  withr::defer(pdf_close(pdf))
  expect_zupdf_error(
    pdf_object(pdf, 5),
    "zupdf_limit_error",
    limit = "max_depth",
    limit_value = 5
  )
  pdf2 <- pdf_open(stream_pdf(raw(), value = nested_array(10)), max_depth = 10)
  withr::defer(pdf_close(pdf2))
  expect_type(pdf_object(pdf2, 5), "list")
})

# ---- streams ----------------------------------------------------------------

test_that("pdf_stream() returns a content stream's bytes", {
  pdf <- pdf_open(minimal_pdf(text = "Hello"))
  withr::defer(pdf_close(pdf))
  s <- pdf_stream(pdf, 5)
  expect_identical(
    rawToChar(as.vector(s)),
    "BT /F1 12 Tf 72 720 Td (Hello) Tj ET"
  )
  expect_true(attr(s, "decoded"))
  expect_identical(attr(s, "filter"), character())
})

test_that("pdf_stream() decodes FlateDecode, or returns it as stored", {
  data <- charToRaw(strrep("zupdf ", 100))
  pdf <- pdf_open(stream_pdf(flate(data), "/Filter /FlateDecode"))
  withr::defer(pdf_close(pdf))
  s <- pdf_stream(pdf, 4)
  expect_identical(as.vector(s), data)
  expect_true(attr(s, "decoded"))
  expect_identical(attr(s, "filter"), "FlateDecode")
  stored <- pdf_stream(pdf, 4, decode = FALSE)
  expect_identical(as.vector(stored), flate(data))
  expect_false(attr(stored, "decoded"))
})

test_that("a filter pdfio cannot decode comes back as stored", {
  for (f in c("DCTDecode", "ASCIIHexDecode")) {
    data <- as.raw(c(0xff, 0xd8, 0xff, 0x00, 0x41))
    pdf <- pdf_open(stream_pdf(data, paste0("/Filter /", f)))
    withr::defer(pdf_close(pdf))
    s <- pdf_stream(pdf, 4)
    expect_identical(as.vector(s), data, label = f)
    expect_false(attr(s, "decoded"))
    expect_identical(attr(s, "filter"), f)
  }
})

test_that("a filter array is reported in order", {
  data <- as.raw(1:4)
  pdf <- pdf_open(stream_pdf(data, "/Filter [/ASCII85Decode /DCTDecode]"))
  withr::defer(pdf_close(pdf))
  s <- pdf_stream(pdf, 4)
  expect_identical(attr(s, "filter"), c("ASCII85Decode", "DCTDecode"))
  expect_false(attr(s, "decoded"))
})

test_that("filter names that are not UTF-8 are read as PDFDocEncoding", {
  for (dict in c("/Filter /#82#A0", "/Filter [/#82#A0]")) {
    pdf <- pdf_open(stream_pdf(as.raw(1:4), dict))
    s <- pdf_stream(pdf, 4)
    pdf_close(pdf)
    expect_identical(attr(s, "filter"), "\u2021\u20ac", label = dict)
  }
})

test_that("an object without a stream is refused", {
  pdf <- pdf_open(minimal_pdf())
  withr::defer(pdf_close(pdf))
  expect_zupdf_error(pdf_stream(pdf, 1), "zupdf_invalid_argument", arg = "n")
  expect_zupdf_error(pdf_stream(pdf, 99), "zupdf_invalid_argument", arg = "n")
  expect_zupdf_error(
    pdf_stream(pdf, 5, decode = NA),
    "zupdf_invalid_argument",
    arg = "decode"
  )
})

test_that("max_stream stops a Flate bomb", {
  # 16 MiB of zeros compress to about 16 KiB.
  bomb <- flate(raw(16 * 1024^2))
  expect_lt(length(bomb), 100000)
  pdf <- pdf_open(stream_pdf(bomb, "/Filter /FlateDecode"), max_stream = 1e6)
  withr::defer(pdf_close(pdf))
  expect_zupdf_error(
    pdf_stream(pdf, 4),
    "zupdf_limit_error",
    limit = "max_stream",
    limit_value = 1e6
  )
  # The stored bytes are within the limit.
  expect_length(pdf_stream(pdf, 4, decode = FALSE), length(bomb))
})

test_that("the default max_stream stops a large Flate bomb", {
  skip_heavy()
  bomb <- flate(raw(300 * 1024^2))
  pdf <- pdf_open(stream_pdf(bomb, "/Filter /FlateDecode"))
  withr::defer(pdf_close(pdf))
  expect_zupdf_error(
    pdf_stream(pdf, 4),
    "zupdf_limit_error",
    limit = "max_stream"
  )
})

test_that("every afl-input case lists its pinned objects", {
  pins <- corpus_pins()
  for (f in afl_files()) {
    pdf <- suppressWarnings(pdf_open(f))
    withr::defer(pdf_close(pdf))
    o <- suppressWarnings(pdf_objects(pdf))
    expect_identical(
      nrow(o),
      pins$objects[pins$file == basename(f)],
      label = basename(f)
    )
    expect_false(anyDuplicated(o$number) > 0L, label = basename(f))
  }
})

# ---- objects and streams pdfio cannot read ----------------------------------

test_that("an object pdfio cannot parse is a parse error with pdfio's detail", {
  pdf <- pdf_open(page_pdf("", extra = list(">> ]")))
  withr::defer(pdf_close(pdf))
  err <- expect_zupdf_error(pdf_object(pdf, 5), "zupdf_parse_error")
  expect_type(err$detail, "character")
  expect_zupdf_error(pdf_stream(pdf, 5), "zupdf_invalid_argument", arg = "n")
})

test_that("a Flate stream with no data cannot be opened", {
  pdf <- pdf_open(stream_pdf(raw(), "/Filter /FlateDecode"))
  withr::defer(pdf_close(pdf))
  err <- expect_zupdf_error(pdf_stream(pdf, 4), "zupdf_parse_error")
  expect_type(err$detail, "character")
  expect_length(pdf_stream(pdf, 4, decode = FALSE), 0L)
})

test_that("damaged Flate data warns and gives the bytes decoded before it", {
  good <- flate(charToRaw(strrep("zupdf ", 2000)))
  # The zlib header kept, the deflate data after it replaced by garbage.
  bad <- c(good[1:2], as.raw(rep(0xff, 64)))
  pdf <- pdf_open(stream_pdf(bad, "/Filter /FlateDecode"))
  withr::defer(pdf_close(pdf))
  w <- expect_warning(s <- pdf_stream(pdf, 4), class = "zupdf_warning")
  expect_identical(w$count, 1L)
  expect_true(attr(s, "decoded"))
  expect_lt(length(s), 12000L)
})

test_that("max_stream keeps the warnings pdfio gave reading the object", {
  # A duplicate key in the stream's dictionary is a pdfio warning, given
  # when pdf_stream() first reads the object.
  pdf <- pdf_open(
    stream_pdf(flate(raw(1e5)), "/Filter /FlateDecode /X 1 /X 2"),
    max_stream = 1000
  )
  withr::defer(pdf_close(pdf))
  w <- NULL
  withCallingHandlers(
    expect_zupdf_error(
      pdf_stream(pdf, 4),
      "zupdf_limit_error",
      limit = "max_stream"
    ),
    zupdf_warning = function(cnd) {
      w <<- cnd
      invokeRestart("muffleWarning")
    }
  )
  expect_s3_class(w, "zupdf_warning")
  expect_identical(w$count, 1L)
})

test_that("a /Length of 2^64 reads as no data, direct or indirect (#97)", {
  # pdfio 1.6.7 bounds a length with <= (double)SIZE_MAX, which rounds up to
  # 2^64, so 2^64 itself reached a cast to size_t (undefined behaviour, seen
  # by the UBSan legs); patches 0007 and 0018 make the bound strict. A
  # length one below the data reads the stream, so the refusal is the
  # bound's, not the file's.
  length_pdf <- function(len, extra = NULL) {
    objs <- list(
      "<< /Type /Catalog /Pages 2 0 R >>",
      "<< /Type /Pages /Kids [3 0 R] /Count 1 >>",
      "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] /Contents 4 0 R >>",
      sprintf("<< /Length %s >>\nstream\nBT ET\nendstream", len)
    )
    if (!is.null(extra)) {
      objs[[5L]] <- extra
    }
    build_pdf(objs)
  }
  read_len <- function(len, extra = NULL) {
    pdf <- pdf_open(length_pdf(len, extra))
    withr::defer(pdf_close(pdf))
    as.vector(pdf_stream(pdf, 4))
  }
  huge <- "18446744073709551616"
  direct <- read_len(huge)
  expect_identical(direct, raw())
  expect_warning(indirect <- read_len("5 0 R", huge), class = "zupdf_warning")
  expect_identical(indirect, raw())
  expect_identical(read_len("5"), charToRaw("BT ET"))
  expect_identical(read_len("5 0 R", "5"), charToRaw("BT ET"))
})
