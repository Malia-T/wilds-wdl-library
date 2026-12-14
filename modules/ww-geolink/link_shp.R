#!/usr/bin/env Rscript
# Direct overlay of patient points on a polygon layer (RUCA, WUI flags, drinking water, hospital tracts, ...).
library(optparse)
library(terra)
library(sf)
library(data.table)
library(dplyr)
library(tidyr)

option_list <- list(
  make_option("--points", dest="points", type="character", help="Path to points CSV (patientID, longitude, latitude)"),
   make_option("--layer", dest="layer", type="character", help="Shapefile / GeoPackage path"),
  make_option("--layer_name", dest="layer_name", type="character", default="", help="Layer inside a GeoPackage (optional)"),
  make_option("--fields", dest="fields", type="character", default="", help="Comma-separated attribute fields to keep (default: all)"),
  make_option("--rename", dest="rename", type="character", default="", help="Comma-separated old=new output names, e.g. Rrl.cac=ruca_1990"),
  make_option("--dataset", dest="dataset", type="character", default="shp"),
  make_option("--year", dest="year", type = "character", default=NA, help="Comma-separated list of years"),
  make_option("--multi", dest="multi", type="character", default="first", help="Several polygons per patient: first | collapse"),
  make_option("--out", dest="out", type="character", help="Output CSV path")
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

pts <- read_points(opt$points)
layer <- if (nzchar(opt$layer_name)) st_read(opt$layer, layer = opt$layer_name, quiet = TRUE) else st_read(opt$layer, quiet = TRUE)
layer <- st_transform(layer, st_crs(pts))

geom <- attr(layer, "sf_column")
fields <- if (nzchar(opt$fields)) trimws(strsplit(opt$fields, ",")[[1]]) else setdiff(names(layer), geom)
missing_f <- setdiff(fields, names(layer))
if (length(missing_f) > 0) stop("Fields not found in layer: ", paste(missing_f, collapse = ", "))
layer <- layer[, fields]

joined <- st_join(pts["patientID"], layer, join = st_intersects, left = TRUE) |>
  st_drop_geometry() |>
  mutate(across(all_of(fields), as.character))

joined <- if (opt$multi == "collapse") {
  joined |> group_by(patientID) |>
    summarise(across(all_of(fields), ~ { u <- unique(na.omit(.x)); if (length(u) == 0) NA_character_ else paste(u, collapse = ";") }),
              .groups = "drop")
              } else {
  joined |> group_by(patientID) |> slice(1) |> ungroup()
}

new_names <- setNames(fields, fields)
if (nzchar(opt$rename)) {
  kv <- strsplit(trimws(strsplit(opt$rename, ",")[[1]]), "=")
  for (p in kv) new_names[p[1]] <- p[2]
}

long <- joined |>
  pivot_longer(all_of(fields), names_to = "variable", values_to = "value") |>
  mutate(dataset = opt$dataset,
         year = suppressWarnings(as.integer(opt$year)),
         buffer_m = 0,
         col_name = unname(new_names[variable]))

write_long(long, opt$out)
