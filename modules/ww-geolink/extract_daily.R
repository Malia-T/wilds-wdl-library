#!/usr/bin/env Rscript
# Daily wildfire-smoke extraction for ONE dataset and ONE year, following the wildfire section of
# Output is a long CSV that compute_wf_metrics.R reads.
#   ECHO (vector_grid):   one daily GeoPackage per date, rasterized onto a fixed template
#   QFED (yearly_raster): one multi-layer raster per year, layers ordered by day
library(optparse)
library(terra)
library(sf)
library(data.table)
library(lubridate)
library(stringr)

option_list <- list(
  make_option("--points", dest="points", type="character", help="Points CSV (patientID, longitude, latitude)"),
  make_option("--dataset", dest="dataset", type="character", help="Dataset label, e.g. echo_wfpm25 or qfed_wfpm25"),
  make_option("--input_type", dest="input_type", type="character", help="vector_grid (ECHO) or yearly_raster (QFED)"),
  make_option("--year", dest="year", type="integer", help="Year to process"),
  make_option("--inputs", dest="inputs", type="character", default="",
              help="Comma-separated input files for this year (ECHO: daily .gpkg files; QFED: the yearly raster)"),
  make_option("--input_dir", dest="input_dir", type="character", default="",
              help="Alternative to --inputs. ECHO: <input_dir>/<year>/**.gpkg. QFED: <input_dir>/<qfed_pattern>"),
  make_option("--qfed_pattern", dest="qfed_pattern", type="character", default="qfed_%d.tif", help="Yearly file name; %d is replaced by the year"),
  make_option("--field", dest="field", type="character", default="smokePM_pred", help="ECHO attribute to rasterize"),
  make_option("--resolution_m", dest="resolution_m", type="numeric", default=10000, help="ECHO template resolution"),
  make_option("--template", dest="template", type="character", default="",
              help="ECHO file that defines the grid. Pass the same file to every year; default is the first input"),
  make_option("--start_date", dest="start_date", type="character", default="", help="First valid date of the dataset (QFED: 2000-04-01)"),
  make_option("--use_raster_dates", dest="use_raster_dates", type="logical", default=FALSE,
              help="QFED: take dates from raster time metadata instead of assuming Jan 1 start"),
  make_option("--buffers", dest="buffers", type="character", default="", help="Comma-separated buffer radii in meters (empty = none)"),
  make_option("--stats", dest="stats", type="character", default="mean,min,max,sd,median,iqr", help="Buffer statistics"),
  make_option("--point", dest="point", type="logical", default=TRUE, help="Also extract at the point"),
  make_option("--out", dest="out", type="character", help="Output CSV path")
)
opt <- parse_args(OptionParser(option_list=option_list))

ALBERS <- "ESRI:102003"
FUNS <- list(mean = base::mean, min = base::min, max = base::max, sd = stats::sd,
             median = stats::median, iqr = stats::IQR)

# ECHO daily files are named like wildfire_pm25_1_1_2006.gpkg (..._<month>_<day>_<year>)
get_date_filename <- function(x) {
  stem <- tools::file_path_sans_ext(basename(x))
  m <- str_match(stem, "(?:^|_)(\\d{1,2})_(\\d{1,2})_(\\d{4})$")
  as.Date(make_date(as.integer(m[, 4]), as.integer(m[, 2]), as.integer(m[, 3])))
}

# ---- points ---------------------------------------------------------------
df <- fread(opt$points)
df$patientID <- as.character(df$patientID)
pts_sf <- st_transform(st_as_sf(df, coords = c("longitude", "latitude"), remove = FALSE, crs = 4326), ALBERS)
points_v <- terra::vect(pts_sf[, "patientID"])
ids <- df$patientID

# ---- build the year stack (one layer per day) ------------------------------
year <- opt$year
input_files <- trimws(unlist(strsplit(opt$inputs, ",")))
input_files <- input_files[nzchar(input_files)]

if (opt$input_type == "vector_grid") {
  if (length(input_files) == 0 && nzchar(opt$input_dir)) {
    input_files <- list.files(file.path(opt$input_dir, as.character(year)), pattern = "\\.gpkg$",
                              full.names = TRUE, recursive = TRUE, ignore.case = TRUE)
  }
  if (length(input_files) == 0) stop("No ECHO input files for year ", year)
  
  file_dates <- get_date_filename(input_files)
  if (anyNA(file_dates)) stop("Could not parse a date from: ", paste(head(input_files[is.na(file_dates)], 3), collapse = ", "))
  keep <- year(file_dates) == year
  input_files <- input_files[keep]; file_dates <- file_dates[keep]
  ord <- order(file_dates); input_files <- input_files[ord]; year_dates <- file_dates[ord]
  if (length(input_files) == 0) stop("No ECHO files fall in year ", year)
  
  template_file <- if (nzchar(opt$template)) opt$template else input_files[1]
  template_v <- terra::vect(template_file)
  r_template <- terra::rast(terra::ext(template_v), resolution = opt$resolution_m, crs = terra::crs(template_v))
  rm(template_v)
  
  daily <- lapply(input_files, function(f) {
    v_day <- terra::vect(f)
    if (!terra::same.crs(v_day, r_template)) v_day <- terra::project(v_day, terra::crs(r_template))
    terra::rasterize(x = v_day, y = r_template, field = opt$field, fun = "mean", na.rm = TRUE, background = NA)
  })
  r_year <- terra::rast(daily)
  rm(daily)
  
} else if (opt$input_type == "yearly_raster") {
  qfile <- if (length(input_files) > 0) input_files[1] else file.path(opt$input_dir, sprintf(opt$qfed_pattern, year))
  r_year <- terra::rast(qfile)
  
  if (isTRUE(opt$use_raster_dates)) {
    year_dates <- as.Date(terra::time(r_year))
  } else {
    year_start <- as.Date(paste0(year, "-01-01"))
    if (nzchar(opt$start_date)) year_start <- max(year_start, as.Date(opt$start_date))
    year_dates <- seq.Date(from = year_start, to = as.Date(paste0(year, "-12-31")), by = "day")
  }
} else {
  stop("--input_type must be vector_grid or yearly_raster")
}

# Prevent incorrect layer/date assignments
if (terra::nlyr(r_year) != length(year_dates)) {
  stop(opt$dataset, " / ", year, ": raster has ", terra::nlyr(r_year), " layers but ", length(year_dates), " daily dates")
}
names(r_year) <- format(year_dates, "%Y-%m-%d")
terra::time(r_year) <- year_dates

# ---- extraction -----------------------------------------------------------
to_long <- function(ext, stat, buffer_m) {
  m <- as.matrix(ext[, -1, drop = FALSE])
  data.table(patientID = rep(ids, times = length(year_dates)),
             date = rep(year_dates, each = length(ids)),
             stat = stat, buffer_m = buffer_m,
             value = as.vector(m))
}

out <- list()

if (isTRUE(opt$point)) {
  points_year <- terra::project(points_v, terra::crs(r_year))
  ext <- terra::extract(r_year, points_year, ID = TRUE, method = "simple")
  out[[length(out) + 1]] <- to_long(ext, NA_character_, 0)
}

buffer_distances <- if (nzchar(opt$buffers)) as.numeric(trimws(strsplit(opt$buffers, ",")[[1]])) else numeric(0)
stat_names <- tolower(trimws(strsplit(opt$stats, ",")[[1]]))
bad_stats <- setdiff(stat_names, names(FUNS))
if (length(bad_stats) > 0) stop("Unknown statistic(s): ", paste(bad_stats, collapse = ", "))

for (d in buffer_distances) {
  buffers_year <- terra::project(terra::buffer(points_v, width = d), terra::crs(r_year))
  for (s in stat_names) {
    message("  ", opt$dataset, " ", year, ": buffer ", d, " m, ", s)
    ext <- terra::extract(r_year, buffers_year, fun = FUNS[[s]], na.rm = TRUE,
                          exact = s %in% c("mean", "min", "max"), ID = TRUE)
    out[[length(out) + 1]] <- to_long(ext, s, d)
  }
}

res <- rbindlist(out)
res[, `:=`(dataset = opt$dataset, variable = "wf_pm25",
           year = year(date), month = month(date), day = mday(date))]
setcolorder(res, c("patientID", "dataset", "variable", "date", "year", "month", "day", "stat", "buffer_m", "value"))
fwrite(res, opt$out)