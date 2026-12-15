#!/usr/bin/env Rscript
# extract_batch.R
# Extract values for many rasters, buffers and statistics in one run (one batch of manifest rows).
# Each raster is read once and each buffer is built once, instead of one process per manifest row.
suppressPackageStartupMessages({library(optparse); library(terra); library(sf); library(data.table)})

option_list <- list(
  make_option("--points", dest="points", type="character", help="Points CSV (patientID, longitude, latitude)"),
  make_option("--slice", dest="slice", type="character", help="Manifest rows for this batch (TSV)"),
  make_option("--rasters", dest="rasters", type="character", help="Text file with one raster path per line"),
  make_option("--out", dest="out", type="character", help="Output CSV path")
)
opt <- parse_args(OptionParser(option_list=option_list))

ALBERS <- "ESRI:102003"
FUNS <- list(mean = base::mean, min = base::min, max = base::max, sd = stats::sd,
             median = stats::median, iqr = stats::IQR)
na_if_blank <- function(x) ifelse(is.na(x) | x %in% c("", "NA"), NA_character_, x)
to_int <- function(x) suppressWarnings(as.integer(na_if_blank(x)))

df <- fread(opt$points)
df$patientID <- as.character(df$patientID)
pts_proj <- st_transform(st_as_sf(df, coords = c("longitude", "latitude"), remove = FALSE, crs = 4326), ALBERS)

slice <- fread(opt$slice, colClasses = "character", na.strings = character(0))
needed <- c("file_name", "dataset", "variable", "year", "month", "day", "buffer_m", "stat", "project_albers")
if (length(setdiff(needed, names(slice))) > 0) stop("Slice is missing columns: ", paste(setdiff(needed, names(slice)), collapse = ", "))
if (!"col_name" %in% names(slice)) slice$col_name <- ""

paths <- readLines(opt$rasters)
paths <- paths[nzchar(paths)]
path_by_name <- setNames(paths, basename(paths))
if (anyDuplicated(names(path_by_name))) stop("Two rasters in this batch share a file name")
unknown <- setdiff(unique(slice$file_name), names(path_by_name))
if (length(unknown) > 0) stop("Rasters listed in the slice but not provided: ", paste(head(unknown, 3), collapse = ", "))

buffer_cache <- list()
get_buffer <- function(d) {
  key <- as.character(d)
  if (is.null(buffer_cache[[key]])) buffer_cache[[key]] <<- st_buffer(pts_proj, dist = d)
  buffer_cache[[key]]
}

results <- list()
for (fn in unique(slice$file_name)) {
  r <- rast(path_by_name[[fn]])
  r_albers <- NULL
  vec_cache <- list()
  rows <- slice[slice$file_name == fn, ]
  raster_name <- tools::file_path_sans_ext(fn)
  
  for (i in seq_len(nrow(rows))) {
    row <- rows[i, ]
    buf <- suppressWarnings(as.numeric(row$buffer_m))
    if (is.na(buf)) buf <- 0
    use_albers <- isTRUE(toupper(row$project_albers) == "TRUE")
    if (use_albers && is.null(r_albers)) r_albers <- terra::project(r, ALBERS)
    rr <- if (use_albers) r_albers else r
    
    key <- paste(buf, use_albers)
    if (is.null(vec_cache[[key]])) {
      obj <- if (buf > 0) get_buffer(buf) else pts_proj
      vec_cache[[key]] <- terra::vect(st_transform(obj, crs = terra::crs(rr)))
    }
    vec <- vec_cache[[key]]
    
    if (buf > 0) {
      fun_name <- tolower(na_if_blank(row$stat))
      if (is.na(fun_name)) fun_name <- "mean"
      if (!fun_name %in% names(FUNS)) stop("Unknown statistic: ", fun_name)
      res <- terra::extract(rr, vec, fun = FUNS[[fun_name]], na.rm = TRUE, exact = fun_name %in% c("mean", "min", "max"))
      stat_val <- fun_name
    } else {
      res <- terra::extract(rr, vec)
      stat_val <- NA_character_
    }
    
    ds <- na_if_blank(row$dataset)
    results[[length(results) + 1]] <- data.table(
      patientID = df$patientID,
      dataset   = if (is.na(ds)) raster_name else ds,
      variable  = na_if_blank(row$variable),
      raster    = raster_name,
      year      = to_int(row$year),
      month     = to_int(row$month),
      day       = to_int(row$day),
      period    = NA_character_,
      stat      = stat_val,
      buffer_m  = buf,
      value     = res[, 2],
      col_name  = na_if_blank(row$col_name)
    )
  }
  rm(r, r_albers, vec_cache)
  invisible(gc())
}

fwrite(rbindlist(results), opt$out)