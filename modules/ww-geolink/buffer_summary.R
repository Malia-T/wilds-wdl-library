#!/usr/bin/env Rscript
# Counts of point facilities within distance of each patient.
#   --mode landfill : open/close-year logic from the landfill section of original script
#   --mode hzw      : TRI hazardous-waste facilities, ever and yearly counts
#   --mode generic  : plain count of distinct features (not taken from the original script)
#   --mode lf_hzw         landfill + hazardous waste summed into km<d>_fac_<flag> (--layer landfill, --layer2 hazardous waste)
#   --mode count          count of features in a buffer, columns <prefix>_<d>km  (chrome plating, brownfields)
#   --mode military       counts by SITEREPORT branch and total, columns n_<branch>_<d>km, n_total_military_<d>km
#   --mode microplastics  microplastics observations and coastal flag, columns *_<d>km, plus dist_to_coast_m

library(optparse)
library(sf)
library(dplyr)
library(tidyr)
library(data.table)

option_list <- list(
  make_option("--points", dest="points", type="character"),
  make_option("--layer", dest="layer", type="character", help="Main facility layer"),
  make_option("--layer2", dest="layer2", type="character", default="", help="lf_hzw: hazardous-waste layer"),
  make_option("--mode", dest="mode", type="character", default="landfill"),
  make_option("--dists_km", dest="dists", type="character", default="2,5,10,15,20"),
  make_option("--first_year", dest="first_year", type="integer", default=2000L),
  make_option("--last_year", dest="last_year", type="integer", default=2017L),
  make_option("--id_field", dest="id_field", type="character", default="REGISTR", help="count: field whose non-missing values are counted"),
  make_option("--prefix", dest="prefix", type="character", default="n_facs", help="count: column prefix, e.g. n_chrome_facs or n_bf"),
  make_option("--hzw_id_field", dest="hzw_id_field", type="character", default="X2_TRIFD"),
  make_option("--hzw_year_field", dest="hzw_year_field", type="character", default="X1_.YEAR"),
  make_option("--coast", dest="coast", type="character", default="", help="microplastics: coastline shapefile"),
  make_option("--dataset", dest="dataset", type="character", default=""),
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

dists <- split_num(opt$dists)
yrs <- opt$first_year:opt$last_year
pts <- read_points(opt$points)
pts$row_id <- seq_len(nrow(pts))
read_layer <- function(path) st_transform(st_read(path, quiet = TRUE), st_crs(pts))

# st_is_within_distance joins (landfills, hazardous waste); buffer + intersects joins (everything else)
within_join <- function(d_km, y) st_join(pts["row_id"], y, join = st_is_within_distance, dist = d_km * 1000) |> st_drop_geometry()
buffer_join <- function(d_km, y) st_join(st_buffer(pts["row_id"], d_km * 1000), y, join = st_intersects) |> st_drop_geometry()

pre_nm <- paste0("ever_pre", opt$last_year)
rng_nm <- paste0("ever_", opt$first_year, "_", opt$last_year)

landfill_long <- function(path) {
  lf <- read_layer(path) |> filter(YrLndfO <= opt$last_year) |>
    mutate(open_yr = as.numeric(YrLndfO), close_yr = as.numeric(LndflCY),
           new_startY = if_else(is.na(open_yr), opt$first_year, pmax(open_yr, opt$first_year)),
           new_closeY = case_when(
             CrrntLS == "Open" ~ opt$last_year,
             CrrntLS == "Closed" & !is.na(close_yr) ~ pmin(close_yr, opt$last_year),
             CrrntLS == "Unknown" & !is.na(open_yr) & is.na(close_yr) ~ opt$last_year,
             TRUE ~ NA_real_),
           keep = !is.na(new_closeY) & new_startY <= opt$last_year & new_closeY >= opt$first_year,
           fac_id = row_number())
  lf[[pre_nm]] <- TRUE
  lf[[rng_nm]] <- lf$keep
  for (y in yrs) lf[[paste0("yr", y)]] <- lf$keep & lf$new_startY <= y & lf$new_closeY >= y
  flag_cols <- c(pre_nm, rng_nm, paste0("yr", yrs))
  bind_rows(lapply(dists, function(d) {
    within_join(d, lf[, c("fac_id", flag_cols)]) |>
      group_by(row_id) |>
      summarise(across(all_of(flag_cols), ~ n_distinct(fac_id[.x %in% TRUE])), .groups = "drop") |>
      pivot_longer(-row_id, names_to = "flag", values_to = "value") |>
      mutate(buffer_m = d * 1000, col_name = paste0("km", d, "_fac_", flag))
  }))
}

hzw_long <- function(path, prefix = "hzw", add_pre = FALSE) {
  hzw <- read_layer(path) |>
    mutate(trifd = .data[[opt$hzw_id_field]], year = as.numeric(.data[[opt$hzw_year_field]])) |>
    select(trifd, year) |> distinct(trifd, year, .keep_all = TRUE)
  bind_rows(lapply(dists, function(d) {
    joined <- within_join(d, hzw)
    n_ever <- joined |> group_by(row_id) |> summarise(value = n_distinct(trifd, na.rm = TRUE), .groups = "drop") |>
      mutate(flag = rng_nm)
    n_year <- joined |> filter(!is.na(trifd)) |> distinct(row_id, trifd, year) |> count(row_id, year) |>
      complete(row_id = unique(joined$row_id), year = yrs, fill = list(n = 0)) |>
      transmute(row_id, flag = paste0("yr", year), value = n)
    out <- bind_rows(n_ever, n_year)
    if (add_pre) out <- bind_rows(out, mutate(n_ever, flag = pre_nm))   # intended: pre-2017 HZW count = 2000-2017 count
    mutate(out, buffer_m = d * 1000, col_name = paste0("km", d, "_", prefix, "_", flag))
  }))
}

if (opt$mode == "landfill") {
  res <- landfill_long(opt$layer)
} else if (opt$mode == "hzw") {
  res <- hzw_long(opt$layer, "hzw")
} else if (opt$mode == "lf_hzw") {
  res <- bind_rows(landfill_long(opt$layer), hzw_long(opt$layer2, "fac", add_pre = TRUE)) |>
    group_by(row_id, buffer_m, col_name) |> summarise(value = sum(value, na.rm = TRUE), .groups = "drop")
} else if (opt$mode == "count") {
  lyr <- read_layer(opt$layer)
  lyr$.id <- lyr[[opt$id_field]]
  res <- bind_rows(lapply(dists, function(d) {
    buffer_join(d, lyr[, ".id"]) |> group_by(row_id) |>
      summarise(value = sum(!is.na(.id)), .groups = "drop") |>
      mutate(buffer_m = d * 1000, col_name = paste0(opt$prefix, "_", d, "km"))
  }))
} else if (opt$mode == "military") {
  lyr <- read_layer(opt$layer)
  cats <- c(usar = "usar", usa = "usa", armyNatlGuard = "armyNationalGuard", afr = "afr", usaf = "usaf",
            airNatlGuard = "airNationalGuard", usmc = "usmc", usn = "usn", usnr = "usnr", whs = "whs", other = "other")
  res <- bind_rows(lapply(dists, function(d) {
    joined <- buffer_join(d, lyr[, "SITEREPORT"])
    per_cat <- bind_rows(lapply(names(cats), function(nm) {
      cv <- cats[[nm]]
      joined |> group_by(row_id) |> summarise(value = sum(SITEREPORT == cv, na.rm = TRUE), .groups = "drop") |>
        mutate(col_name = paste0("n_", nm, "_", d, "km"))
    }))
    total <- per_cat |> group_by(row_id) |> summarise(value = sum(value), .groups = "drop") |>
      mutate(col_name = paste0("n_total_military_", d, "km"))
    bind_rows(per_cat, total) |> mutate(buffer_m = d * 1000)
  }))
} else if (opt$mode == "microplastics") {
  lyr <- read_layer(opt$layer)
  lyr$.lat <- lyr[["Latitude__"]]; lyr$.conc <- lyr[["Concentr_1"]]; lyr$.samp <- lyr[["Sampling_M"]]
  coast <- read_layer(opt$coast)
  dist_m <- as.numeric(st_distance(pts, coast[st_nearest_feature(pts, coast), ], by_element = TRUE))
  coastal <- dist_m <= 100000                      # 80 km (NOAA) is contained in 100 km (FAO)
  res <- bind_rows(lapply(dists, function(d) {
    agg <- buffer_join(d, lyr[, c(".lat", ".conc", ".samp")]) |> group_by(row_id) |>
      summarise(has_microplastics_data = any(!is.na(.lat)),
                n_mplast_very_low = sum(.conc == "Very Low", na.rm = TRUE),
                n_mplast_low = sum(.conc == "Low", na.rm = TRUE),
                n_mplast_medium = sum(.conc == "Medium", na.rm = TRUE),
                n_mplast_high = sum(.conc == "High", na.rm = TRUE),
                n_mplast_very_high = sum(.conc == "Very High", na.rm = TRUE),
                n_capture_hand_picking = sum(.samp == "Hand picking", na.rm = TRUE),
                n_capture_net = sum(.samp == "Neuston net", na.rm = TRUE), .groups = "drop") |>
      mutate(coastal_micro_flag = case_when(
        !coastal[row_id] ~ 0L,
        coastal[row_id] & !has_microplastics_data ~ 1L,
        coastal[row_id] & has_microplastics_data ~ 2L,
        TRUE ~ NA_integer_))
    agg |> mutate(across(-row_id, as.character)) |>
      pivot_longer(-row_id, names_to = "var", values_to = "value") |>
      mutate(buffer_m = d * 1000, col_name = paste0(var, "_", d, "km")) |> select(-var)
  }))
  res <- bind_rows(res, tibble(row_id = pts$row_id, value = as.character(dist_m), buffer_m = NA_real_, col_name = "dist_to_coast_m"))
} else {
  stop("Unknown --mode: ", opt$mode)
}

long <- res |>
  mutate(value = as.character(value)) |>
  left_join(st_drop_geometry(pts)[, c("row_id", "patientID")], by = "row_id") |>
  mutate(dataset = ifelse(nzchar(opt$dataset), opt$dataset, opt$mode), variable = col_name) |>
  select(-any_of("flag"), -row_id)
write_long(long, opt$out)