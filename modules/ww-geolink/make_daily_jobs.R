#!/usr/bin/env Rscript
# Builds the daily_jobs input (one entry per dataset and year) for ww-exposure.wdl from manifest.tsv for ECHO and QFED data
# Usage: Rscript make_daily_jobs.R <manifest.tsv> <data_root> <daily_jobs.json>
suppressPackageStartupMessages({library(dplyr); library(readr); library(stringr); library(jsonlite)})

args <- commandArgs(trailingOnly = TRUE)
manifest_path <- args[1]; out_path <- args[2]
data_root <- if (length(args) >= 3) sub("/$", "", args[3]) else ""

m <- read_tsv(manifest_path, col_types = cols(.default = col_character()), na = character())
full_path <- function(f) {
  gsub("/{2,}", "/", full_path_raw(f))
}
full_path_raw <- function(f) {
  f <- trimws(f)
  out <- f
  rel_old   <- grepl("^\\.\\./data/raster/", f)
  home_like <- grepl("^/?(fh|home|mnt)/", f)
  already   <- nzchar(data_root) & startsWith(f, paste0(data_root, "/"))
  if (nzchar(data_root)) out <- file.path(data_root, sub("^/", "", f))
  out[home_like] <- paste0("/", sub("^/", "", f[home_like]))
  out[already]   <- f[already]
  out[rel_old]   <- file.path(data_root, sub("^\\.\\./data/raster/", "", f[rel_old]))
  out
}
get_param <- function(p, key) {
  hit <- str_match(p, paste0("(?:^|;)", key, "=([^;]*)"))[, 2]
  hit[!is.na(hit) & hit == "NA"] <- NA
  hit
}

# type names are matched loosely (the underscores in the type column are not relied on)
daily <- m %>% filter(grepl("vector", type, ignore.case = TRUE) | grepl("multilayer", type, ignore.case = TRUE))
if (nrow(daily) == 0) stop("No daily vector-grid or multilayer-raster rows found in the manifest")

echo_template <- NULL
echo_rows <- daily %>% filter(grepl("vector", type, ignore.case = TRUE))
if (nrow(echo_rows) > 0) {
  first_file <- echo_rows %>% mutate(d = as.Date(get_param(params, "date"))) %>% arrange(d) %>% slice(1) %>% pull(file)
  echo_template <- full_path(first_file)
}

jobs <- daily %>%
  group_by(dataset, type, year) %>%
  group_modify(~ {
    is_echo <- grepl("vector", .y$type, ignore.case = TRUE)
    bufs <- if (is_echo) {
      b <- unlist(strsplit(get_param(.x$params[1], "buffers_m"), "[|,]"))
      b <- as.numeric(b); b[!is.na(b) & b > 0]
    } else {
      b <- as.numeric(.x$buffer_m); unique(b[!is.na(b) & b > 0])
    }
    stats <- unique(.x$stat[!is.na(.x$stat) & .x$stat != "NA"])
    start <- get_param(.x$params[1], "start_date")
    tibble(files = list(unique(full_path(.x$file))),
           buffers = paste(sort(bufs), collapse = ","),
           stats = if (length(stats)) paste(stats, collapse = ",") else "mean",
           start_date = if (!is.na(start)) start else if (!is_echo) "2000-04-01" else "")
  }) %>% ungroup()

out <- lapply(seq_len(nrow(jobs)), function(i) {
  j <- jobs[i, ]
  is_echo <- grepl("vector", j$type, ignore.case = TRUE)
  entry <- list(dataset = j$dataset, input_type = if (is_echo) "vector_grid" else "yearly_raster",
                year = as.integer(j$year), files = as.list(j$files[[1]]), buffers = j$buffers,
                stats = j$stats, start_date = j$start_date)
  if (is_echo) entry$template <- echo_template
  entry
})
write(toJSON(list(`exposure_linkage.daily_jobs` = out), auto_unbox = TRUE, pretty = TRUE), out_path)
message("Wrote ", length(out), " daily jobs to ", out_path)