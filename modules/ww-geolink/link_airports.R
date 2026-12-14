#!/usr/bin/env Rscript
# Airport counts and fire-event counts within buffers.

library(optparse)
library(sf)
library(dplyr)
library(tidyr)
library(data.table)

option_list <- list(
  make_option("--points", dest="points", type="character"),
  make_option("--airports", dest="airports", type="character", help="final_part139airport_event_polygon_na.shp"),
  make_option("--dists_km", dest="dists", type="character", default="2,5,10,15,20"),
  make_option("--first_year", dest="first_year", type="integer", default=2000L),
  make_option("--last_year", dest="last_year", type="integer", default=2017L),
  make_option("--prefix", dest="prefix", type="character", default="pfas_airport"),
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

dists <- split_num(opt$dists)
yrs <- opt$first_year:opt$last_year
cut_yr <- opt$last_year; range_min <- opt$first_year; range_max <- opt$last_year

pts <- read_points(opt$points)
pts$row_id <- seq_len(nrow(pts))

airports <- st_read(opt$airports, quiet = TRUE) |>
  st_transform(st_crs(pts)) |>
  mutate(frst_yr = as.numeric(frst_yr), last_yr = as.numeric(last_yr))

y_cols <- grep("^Y\\d{4}_G\\d+$", names(airports), value = TRUE)
col_yr <- as.numeric(sub("^Y(\\d{4})_.*$", "\\1", y_cols))
col_g  <- sub("^Y\\d{4}_(G\\d+)$", "\\1", y_cols)
groups <- sort(unique(col_g))

# values outside the airport's active period become NA
airports <- airports |> mutate(across(all_of(y_cols), ~ {
  yr <- as.numeric(sub("^Y(\\d{4})_.*$", "\\1", cur_column()))
  if_else(yr < frst_yr | yr > last_yr, NA, .x)
}))

ever_pre_nm <- paste0("ever_pre", cut_yr)
ever_rng_nm <- paste0("ever_", range_min, "_", range_max)
airports[[ever_pre_nm]] <- airports$frst_yr <= cut_yr
airports[[ever_rng_nm]] <- airports$frst_yr <= range_max & airports$last_yr >= range_min
for (y in yrs) airports[[paste0("yr", y)]] <- airports$frst_yr <= y & airports$last_yr >= y
flag_cols <- c(ever_pre_nm, ever_rng_nm, paste0("yr", yrs))

sum_or_na <- function(x) if (all(is.na(x))) NA_real_ else sum(x, na.rm = TRUE)
rowsum_or_na <- function(df) {
  m <- as.matrix(df)
  rs <- rowSums(m, na.rm = TRUE)
  rs[rowSums(!is.na(m)) == 0] <- NA
  rs
}

air_df <- st_drop_geometry(airports)
for (g in groups) {
  pre_cols <- y_cols[col_g == g & col_yr <= cut_yr]
  mid_cols <- y_cols[col_g == g & col_yr >= range_min & col_yr <= range_max]
  airports[[paste0("fire_pre", cut_yr, "_", g)]] <- rowsum_or_na(air_df[pre_cols])
  airports[[paste0("fire_", range_min, "_", range_max, "_", g)]] <- rowsum_or_na(air_df[mid_cols])
  for (y in yrs) airports[[paste0("fire_", y, "_", g)]] <- air_df[[paste0("Y", y, "_", g)]]
}
fire_cols <- grep("^fire_", names(airports), value = TRUE)

link_airports <- function(dist_km) {
  st_join(pts["row_id"], airports |> select(ID, all_of(flag_cols), all_of(fire_cols)),
          join = st_is_within_distance, dist = dist_km * 1000) |>
    st_drop_geometry() |>
    distinct(row_id, ID, .keep_all = TRUE) |>
    group_by(row_id) |>
    summarise(n_airport = n_distinct(ID, na.rm = TRUE),
              across(all_of(flag_cols), ~ n_distinct(ID[.x %in% TRUE])),
              across(all_of(fire_cols), sum_or_na),
              .groups = "drop") |>
    pivot_longer(-row_id, names_to = "variable", values_to = "value") |>
    mutate(buffer_m = dist_km * 1000, col_name = paste0(opt$prefix, "_km", dist_km, "_", variable))
}

long <- bind_rows(lapply(dists, link_airports)) |>
  left_join(st_drop_geometry(pts)[, c("row_id", "patientID")], by = "row_id") |>
  mutate(dataset = "airport") |>
  select(-row_id)
write_long(long, opt$out)