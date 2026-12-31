#!/usr/bin/env Rscript
# Monthly burned-area metrics (events and prop. burned) within buffers, from MTBS perimeters
library(optparse)
library(sf)
library(dplyr)
library(tidyr)
library(lubridate)
library(data.table)

ALBERS <- "ESRI:102003"
LONG_COLS <- c("patientID", "dataset", "variable", "raster", "year", "month", "day", "period",
               "stat", "buffer_m", "value", "col_name")

option_list <- list(
  make_option("--points", dest="points", type="character"),
  make_option("--burns", dest="burns", type="character", help="mtbs_perims_DD_projected.shp"),
  make_option("--buffers", dest="buffers", type="character", default="10000,20000,50000,75000", help="Buffer radii in meters"),
  make_option("--start_month", dest="start_month", type="character", default="2000-01-01"),
  make_option("--end_month", dest="end_month", type="character", default="2017-12-31"),
  make_option("--fire_id", dest="fire_id", type="character", default="Event_ID"),
  make_option("--date_col", dest="date_col", type="character", default="Ig_Date"),
  make_option("--chunk", dest="chunk", type="integer", default=2000),
  make_option("--point", dest="point", action="store_true", default=FALSE, help="Also compute n_burn_events at the geocode (no buffer)"),
  make_option("--out", dest="out", type="character")
)
opt <- parse_args(OptionParser(option_list=option_list))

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

months <- seq.Date(as.Date(floor_date(as.Date(opt$start_month), "month")),
                   as.Date(floor_date(as.Date(opt$end_month), "month")), by = "month")

burns_all <- st_read(opt$burns, quiet = TRUE) |>
  select(all_of(c(opt$fire_id, opt$date_col))) |>
  rename(fire_id = all_of(opt$fire_id), burn_date = all_of(opt$date_col)) |>
  mutate(burn_date = as.Date(burn_date), month = as.Date(floor_date(burn_date, "month")))
stopifnot(!anyNA(burns_all$fire_id), !anyNA(burns_all$month))
burns_all <- burns_all |> filter(month %in% months) |> select(fire_id, month) |>
  st_transform(ALBERS) |> st_make_valid()

burn_point_metrics <- function(p) {
  hits <- st_join(p, burns_all, join = st_intersects, left = FALSE) |> st_drop_geometry()
  counts <- hits |> group_by(patientID, month) |> summarise(n_burn_events = n_distinct(fire_id), .groups = "drop")
  expand_grid(patientID = p$patientID, month = months) |>
    left_join(counts, by = c("patientID", "month")) |>
    mutate(n_burn_events = replace_na(n_burn_events, 0L))
}

burn_metrics <- function(buffers) {
  buffers_area <- buffers |> select(buffer_id = patientID) |> st_transform(ALBERS) |> st_make_valid()
  stopifnot(!anyNA(buffers_area$buffer_id), !anyDuplicated(buffers_area$buffer_id))
  buffer_areas <- buffers_area |> mutate(buffer_area_m2 = as.numeric(st_area(geometry))) |> st_drop_geometry()
  stopifnot(all(buffer_areas$buffer_area_m2 > 0))
  
  burns_sub <- st_filter(burns_all, buffers_area)
  pieces <- st_intersection(buffers_area, burns_sub) |>
    mutate(piece_area_m2 = as.numeric(st_area(geometry))) |>
    filter(piece_area_m2 > 0)
  
  fire_counts <- pieces |> st_drop_geometry() |>
    group_by(buffer_id, month) |>
    summarise(n_burn_events = n_distinct(fire_id), .groups = "drop")
  
  burned_areas <- pieces |> select(buffer_id, month) |>
    group_by(buffer_id, month) |>
    summarise(do_union = TRUE, .groups = "drop") |>
    mutate(burned_area_m2 = as.numeric(st_area(geometry))) |>
    st_drop_geometry()
  
  expand_grid(buffer_id = buffer_areas$buffer_id, month = months) |>
    left_join(fire_counts, by = c("buffer_id", "month")) |>
    left_join(burned_areas, by = c("buffer_id", "month")) |>
    left_join(buffer_areas, by = "buffer_id") |>
    mutate(n_burn_events = replace_na(n_burn_events, 0L),
           burned_area_m2 = replace_na(burned_area_m2, 0),
           prop_burned = burned_area_m2 / buffer_area_m2)
}

pts <- read_points(opt$points)
out <- list()

if (isTRUE(opt$point)) {
  for (idx in chunk_ids(nrow(pts), opt$chunk)) {
    out[[length(out) + 1]] <- burn_point_metrics(pts[idx, "patientID"]) |>
      mutate(ym = format(month, "%Y_%m"), buffer_m = 0, variable = "n_burn_events", value = n_burn_events,
             col_name = paste0("n_burn_events_", ym, "_point"),
             year = as.integer(substr(ym, 1, 4)), month = as.integer(substr(ym, 6, 7)), dataset = "mtbs_burn") |>
      select(patientID, year, month, buffer_m, variable, value, col_name, dataset)
  }
}

for (d in split_num(opt$buffers)) {
  lab <- paste0(d / 1000, "km")
  for (idx in chunk_ids(nrow(pts), opt$chunk)) {
    res <- burn_metrics(st_buffer(pts[idx, "patientID"], dist = d))
    out[[length(out) + 1]] <- res |>
      mutate(year_month = format(month, "%Y_%m"), buffer_m = d, lab = lab) |>
      select(patientID = buffer_id, year_month, buffer_m, lab, n_burn_events, prop_burned) |>
      pivot_longer(c(n_burn_events, prop_burned), names_to = "variable", values_to = "value") |>
      mutate(col_name = paste0(variable, "_", year_month, "_", lab),
             year = as.integer(substr(year_month, 1, 4)), month = as.integer(substr(year_month, 6, 7)),
             dataset = "mtbs_burn")
  }
}

write_long(bind_rows(out) |> select(-any_of(c("year_month", "lab"))), opt$out)