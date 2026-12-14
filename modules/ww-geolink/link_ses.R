#!/usr/bin/env Rscript
# Neighborhood SES: assign tracts for each boundary vintage, then attach SES values for every period.

library(optparse)
library(sf)
library(dplyr)
library(tidyr)
library(stringr)
library(purrr)
library(data.table)

option_list <- list(
  make_option("--points", dest="points", type="character"),
  make_option("--boundaries", dest="boundaries", type="character", help="tract_boundaries_1970_2020_albers.gpkg"),
  make_option("--ses", dest="ses", type="character", help="ses_tract_period_1970_2024.rds"),
  make_option("--max_snap_m", dest="max_snap_m", type="numeric", default=500),
  make_option("--out", dest="out", type="character")
)
opt <- parse_args(OptionParser(option_list=option_list))

ALBERS <- "ESRI:102003"
LONG_COLS <- c("patientID", "dataset", "variable", "raster", "year", "month", "day", "period",
               "stat", "buffer_m", "value", "col_name")

read_points <- function(path) {
  df <- data.table::fread(path)
  df$patientID <- as.character(df$patientID)
  sf::st_transform(sf::st_as_sf(df, coords = c("longitude", "latitude"), remove = FALSE, crs = 4326), ALBERS)
}

write_long <- function(df, out) {
  df <- as.data.frame(df)
  for (nm in setdiff(LONG_COLS, names(df))) df[[nm]] <- NA
  data.table::fwrite(df[, LONG_COLS], out)
}

split_num <- function(x) as.numeric(trimws(strsplit(x, ",")[[1]]))
chunk_ids <- function(n, size) split(seq_len(n), ceiling(seq_len(n) / size))

gpkg <- opt$boundaries
ses <- readRDS(opt$ses)
max_snap_m <- opt$max_snap_m

df <- fread(opt$points)
df$patientID <- as.character(df$patientID)
df <- df[!is.na(df$latitude) & !is.na(df$longitude), ]
pts <- st_as_sf(df, coords = c("longitude", "latitude"), crs = 4326) |> select(patient_id = patientID)

assign_tract <- function(lyr) {
  polys <- st_read(gpkg, layer = lyr, quiet = TRUE)
  p <- st_transform(pts, st_crs(polys))
  hit <- st_join(p, polys["tract_id"]) |> st_drop_geometry() |> distinct(patient_id, .keep_all = TRUE)
  miss <- is.na(hit$tract_id)
  if (any(miss)) {
    pm <- p[match(hit$patient_id[miss], p$patient_id), ]
    idx <- st_nearest_feature(pm, polys)
    d <- as.numeric(st_distance(pm, polys[idx, ], by_element = TRUE))
    hit$tract_id[miss] <- if_else(d <= max_snap_m, polys$tract_id[idx], NA_character_)
  }
  hit |> mutate(boundary = str_remove(lyr, "^tracts_"))
}

tracts_pt <- map_dfr(st_layers(gpkg)$name, assign_tract)
ct <- tracts_pt |> filter(boundary == "2022ct") |> select(patient_id, tract_ct = tract_id)

ses_vars <- c("edu_pct_lt9", "edu_pct_college", "income_nominal",
              grep("^income_\\d{4}usd$", names(ses), value = TRUE), "pov_rate")

ses_long <- ses |>
  mutate(period = str_replace(as.character(period), "-", "_")) |>
  select(period, boundary, link_id, all_of(ses_vars))
ses_key <- paste(ses_long$period, ses_long$link_id)

patient_ses_long <- tracts_pt |>
  filter(boundary != "2022ct") |>
  inner_join(distinct(ses_long, period, boundary), by = "boundary", relationship = "many-to-many") |>
  left_join(ct, by = "patient_id") |>
  mutate(link_id = if_else(boundary == "2020" & !is.na(tract_ct) & !paste(period, tract_id) %in% ses_key,
                           tract_ct, tract_id)) |>
  left_join(ses_long, by = c("period", "boundary", "link_id"))

# Names are <variable>_<period>, e.g. pov_rate_2006_2010 and income_2024usd_1970
long <- patient_ses_long |>
  select(patientID = patient_id, period, all_of(ses_vars)) |>
  pivot_longer(all_of(ses_vars), names_to = "variable", values_to = "value") |>
  mutate(dataset = "ses", col_name = paste0(variable, "_", period))

write_long(long, opt$out)