#!/usr/bin/env Rscript
# extract values from raster
library(optparse)
library(terra)
library(sf)
library(data.table)

option_list <- list(
  make_option("--points", dest="points", type="character", help="Path to points CSV (patientID, longitude, latitude)"),
  make_option("--raster", dest="raster", type="character", help="Path to raster TIF"),
  make_option("--buffer", dest="buffer", type="numeric", default=0.0, help="Buffer distance in meters"),
  make_option("--fun", dest="fun", type="character", default="mean", help="Summary function"),
  make_option("--dataset", dest="dataset", type="character", default = "", help="Dataset label (e.g., wustl_pm25). Defaults to raster file name"),
  make_option("--variable", dest="variable", type="character", default="", help="Variable label from the manifest"),
  make_option("--year", dest="year", type="character", help="Year the raster represents; NA if not applicable"),
  make_option("--month", dest="month", type="character", help="Month (1-12) the raster represents; NA if not applicable"),
  make_option("--day", dest="day", type="character", help="Day of month the raster represents: NA if not applicable"),
  make_option("--col_name", dest="col_name", type="character", default="", help="Optional final colun name used by join_all.R"),
  make_option("--albers", dest="project", type="boolean", help="Whether to project to albers before extraction (usually not necessary)"),
  make_option("--out", dest="out", type="character", help="Output CSV path")
)
opt <- parse_args(OptionParser(option_list=option_list))

# Equal-area projection (meters) used for buffering
ALBERS <- "ESRI:102003"
na_if_blank <- function(x) if (is.null(x) || is.na(x) || x %in% c("", "NA")) NA_character_ else x
to_int <- function(x) { x <- na_if_blank(x); if (is.na(x)) NA_integer_ else as.integer(x) }
FUNS <- list(mean = base::mean, min = base::min, max = base::max, sd = stats::sd,
             median = stats::median, iqr = stats::IQR)

# 1. Load data
df <- fread(opt$points)
df$patientID <- as.character(df$patientID)
r <- rast(opt$raster)
if (isTRUE(opt$project)) r <- terra::project(r, ALBERS)

# 2. Create spatial object (input coordinates are assumed to be WGS84, EPSG:4326)
pts <- st_as_sf(df, coords = c("longitude", "latitude"), remove = FALSE, crs = 4326)
pts_proj <- st_transform(pts, crs = ALBERS)

# 3. Handle buffering
if (opt$buffer > 0) {
  spatial_obj <- st_buffer(pts_proj, dist = opt$buffer)
} else {
  spatial_obj <- pts_proj
}

# 4. Project into the raster's CRS (no-op if already matching)
spatial_obj <- st_transform(spatial_obj, crs = terra::crs(r))
spatial_vect <- terra::vect(spatial_obj)

# 5. Extract (summary function only applies to buffered polygons)
if (opt$buffer > 0) {
  fun_name <- tolower(opt$fun)
  res <- terra::extract(r, spatial_vect, fun = match.fun(opt$fun), na.rm = TRUE,
  exact = fun_name %in% c("mean", "min", "max"))
} else {
  res <- terra::extract(r, spatial_vect)
}

# 6. Save, recording which raster and buffer each value came from
raster_name <- tools::file_path_sans_ext(basename(opt$raster))
ds <- na_if_blank(opt$dataset)
output <- data.frame(
  patientID = df$patientID,
  dataset = ifelse(is.na(ds), raster_name, ds),
  variable = na_if_blank(opt$variable),
  raster = raster_name,
  year = to_int(opt$year),
  month = to_int(opt$month),
  day = to_int(opt$day),
  period = NA_character_,
  stat = if(opt$buffer > 0) fun_name else NA_character_,
  buffer_m = opt$buffer,
  value = res[, 2],
  col_name = na_if_blank(opt$col_name)
)
fwrite(output, opt$out)
