#!/usr/bin/env Rscript
# Adds a `col_name` column to manifest.tsv that reproduces the wide column names of create_dataset_script.R
# for the monthly/yearly raster rows (type == "raster"). Rows without a matching rule get an empty col_name,
# and join_all.R falls back to <dataset>_<variable>_<year>_<month>_buf<N>m for them.
# Usage: Rscript add_col_names.R manifest.tsv manifest_with_colnames.tsv
suppressPackageStartupMessages({library(readr); library(dplyr)})

args <- commandArgs(trailingOnly = TRUE)
m <- read_tsv(args[1], col_types = cols(.default = col_character()), na = character())

# pattern (on the lower-case dataset name without underscores) -> raw template, buffered template
# placeholders: {pol} {year} {MON} (JAN) {MM} (01) {M} (1) {km}
rules <- data.frame(
  pattern = c("^nonwild.*qfed.*merra", "^nonwild.*echo.*wustl",
              "^wustl(.+)$", "^merra(.+)$", "^no2$", "^o3conus$", "^o3ak$",
              "tmean.*ak$|^uaftmean", "^prism.*tmean",
              "rh.*ak$|^ak.*rh", "^prism.*rh",
              "precip.*ak$|^ak.*precip", "^prism.*precip"),
  raw = c("qfed_merra_nonwildfire_pm25_{MM}_{year}", "echo_wustl_nonwildfire_pm25_{MM}_{year}",
          "wustl_{pol}_{year}_{MON}", "merra_{pol}_{year}_{MM}", "no2_raw_{year}_{MM}",
          "o3_raw_{year}_{MM}", "o3_AK_raw_{year}_{M}",
          "ak_temp_{year}", "meantemp_{year}",
          "AK_rhmean_{year}", "rhmean_{year}",
          "AK_precip_{year}", "precip_{year}"),
  buf = c("mean_qfed_merra_nonwild_pm25_{year}_{MM}_buffer_{km}km", "mean_echo_wustl_nonwild_pm25_{year}_{MM}_buffer_{km}km",
          "mean_wustl_{pol}_{year}_{MON}_buffer_{km}km", "mean_merra_{pol}_{year}_{MM}_buffer_{km}km", "mean__no2_{year}_{MM}_buffer_{km}km",
          NA, NA,
          "mean_AK_mean_temp_{year}__buffer_{km}km", "mean_prism_mean_temp_{year}__buffer_{km}km",
          "mean_ERA5_rh_AK_{year}__buffer_{km}km", "mean_prism_rh_{year}__buffer_{km}km",
          "mean_AK_precip_{year}__buffer_{km}km", "mean_prism_precip_{year}__buffer_{km}km"),
  stringsAsFactors = FALSE)

fill_one <- function(tpl, year, month, km, pol) {
  mi <- suppressWarnings(as.integer(month))
  vals <- list(year = year,
               MON = if (is.na(mi)) "" else toupper(month.abb[mi]),
               MM  = if (is.na(mi)) "" else sprintf("%02d", mi),
               M   = if (is.na(mi)) "" else as.character(mi),
               km  = km, pol = pol)
  for (k in names(vals)) tpl <- gsub(paste0("{", k, "}"), vals[[k]], tpl, fixed = TRUE)
  tpl
}

ds_key <- gsub("_", "", tolower(m$dataset))
rule_idx <- vapply(ds_key, function(d) { h <- which(vapply(rules$pattern, grepl, NA, x = d)); if (length(h)) h[1] else NA_integer_ }, 1L)

col_name <- rep("", nrow(m))
for (i in seq_len(nrow(m))) {
  if (m$type[i] != "raster" || is.na(rule_idx[i])) next
  r <- rules[rule_idx[i], ]
  buf <- suppressWarnings(as.numeric(m$buffer_m[i]))
  pol <- sub(r$pattern, "\\1", ds_key[i])
  tpl <- if (is.na(buf) || buf == 0) r$raw else r$buf
  if (is.na(tpl)) next
  nm <- fill_one(tpl, m$year[i], m$month[i], format(buf / 1000, scientific = FALSE), pol)
  st <- tolower(m$stat[i])
  if (!is.na(buf) && buf > 0 && !st %in% c("", "na", "mean")) nm <- sub("^mean_", paste0(st, "_"), nm)
  col_name[i] <- nm
}
m$col_name <- col_name

is_raster <- m$type == "raster"
cat("Raster rows:", sum(is_raster), "| with col_name:", sum(is_raster & nzchar(col_name)), "\n")
unmatched <- m %>% filter(is_raster, !nzchar(col_name)) %>% count(dataset)
if (nrow(unmatched) > 0) { cat("Datasets without a naming rule (add one to `rules`):\n"); print(as.data.frame(unmatched)) }
dups <- m %>% filter(nzchar(col_name)) %>% count(col_name) %>% filter(n > 1)
if (nrow(dups) > 0) { cat("WARNING: col_name used by more than one row, e.g.:\n"); print(head(as.data.frame(dups))) }

write_tsv(m, args[2], na = "")