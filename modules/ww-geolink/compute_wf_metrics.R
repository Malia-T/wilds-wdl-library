#!/usr/bin/env Rscript
library(optparse)
library(dplyr)
library(lubridate)
library(stringr)
library(readr)
library(purrr)
library(tidyr)

option_list <- list(
  make_option("--inputs", dest="inputs", type="character", help="Comma-separated list of daily extract CSVs"),
  make_option("--pctile", dest="pctile", type="numeric", default=0.90, help="Percentile for smoke-wave threshold"),
  make_option("--min_days", dest="min_days", type="integer", default=2, help="Min days for smoke wave"),
  make_option("--weekly_threshold", dest="weekly_threshold", type="numeric", default=5, help="Weekly mean threshold for counting high-exposure weeks"),
  make_option("--lag_years", dest="lag_years", type="integer", default=3, help="Number of prior years averaged for the lagged annual mean"),
  make_option("--dataset", dest="dataset", type="character", default=NULL, help="Only process this dataset (optional)"),
  make_option("--stat", dest="stat", type="character", default=NULL, help="Only process this summary statistic (optional)"),
  make_option("--buffer_m", dest="buffer_m", type="numeric", default=NULL, help="Only process this buffer distance (optional)"),
  make_option("--out", dest="out", type="character", help="Output CSV path")
)
opt <- parse_args(OptionParser(option_list=option_list))

# helper: parse date from raster <anything>_<month>_<day>_<year>, else YYYY-MM-DD/YYYYMMDD
parse_raster_date <- function(x) {
  stem <- tools::file_path_sans_ext(basename(x))

  m <- str_match(stem, "(?:^|_)(\\d{1,2})_(\\d{1,2})_(\\d{4})$")
  d1 <- suppressWarnings(as.Date(paste(m[,4], m[, 2], m[, 3], sep = "-"), format = "%Y-%m-%d"))

  s <- str_extract(stem, "[0-9]{4}-?[0-9]{2}-?[0-9]{2}")
  d2 <- suppressWarnings(as.Date(gsub("-", "", s), format = "%Y%m%d"))

  dplyr::coalesce(d1, d2)
}

# Helper: count smoke waves (runs of at least min_days consecutive days above threshold)
count_smoke_waves <- function(date, exposure, threshold, min_days) {
  x <- data.frame(date = as.Date(date), exposure = as.numeric(exposure)) %>%
    dplyr::arrange(date)
  if (nrow(x) == 0 || is.na(threshold)) return(NA_integer_)

  x$high_day <- !is.na(x$exposure) & x$exposure > threshold
  x$new_run <- c(TRUE, diff(x$date) != 1 | x$high_day[-1] != x$high_day[-nrow(x)])
  x$run_id <- cumsum(x$new_run)

  x %>%
    dplyr::group_by(run_id, high_day) %>%
    dplyr::summarise(run_length = dplyr::n(), .groups = "drop") %>%
    dplyr::summarise(n_smoke_waves = sum(high_day & run_length >= min_days)) %>%
    dplyr::pull(n_smoke_waves)
}

# Calculate annual metrics for a single buffer distance
calc_annual_metrics <- function(data, pctile = 0.90, min_days = 2L, weekly_threshold = 5, lag_years = 3L) {
  data <- data %>%
    mutate(date = as.Date(date), year = year(date), week = isoweek(date), isoyear = isoyear(date), value = as.numeric(value)) %>%
    arrange(patientID, date)

  # Weekly mean
  weekly <- data %>%
    group_by(patientID, year, isoyear, week) %>%
    summarise(mean_val = mean(value, na.rm = TRUE), .groups = "drop")

  # 1. Weeks with mean above the weekly threshold
  w_gt5 <- weekly %>%
    group_by(patientID, year) %>%
    summarise(n_weeks_above_threshold = sum(mean_val > weekly_threshold, na.rm = TRUE), .groups = "drop")

  # 2. Days > 0
  d_gt0 <- data %>%
    group_by(patientID, year) %>%
    summarise(n_days_gt0 = sum(value > 0, na.rm = TRUE), .groups = "drop")

  # 3. Peak week mean
  peak_w <- weekly %>%
    group_by(patientID, year) %>%
    summarise(peak_week_mean = max(mean_val, na.rm = TRUE), .groups = "drop")

  # 4. Smoke waves
  yearly_p90 <- data %>%
    group_by(year) %>%
    summarise(p90 = quantile(value, probs = pctile, na.rm = TRUE), .groups = "drop")

  swaves <- data %>%
    left_join(yearly_p90, by = "year") %>%
    group_by(patientID, year) %>%
    group_modify(~ {
      x <- arrange(.x, date)
      p90_val <- first(.x$p90)
      tibble(n_smoke_waves = count_smoke_waves(.x$date, .x$value, p90_val, min_days))
    }) %>%
    ungroup()

  # 5. Annual mean with lag (mean of the previous lag_years annual means)
  annual_mean <- data %>%
    group_by(patientID, year) %>%
    summarise(mean_daily = mean(value, na.rm = TRUE), .groups = "drop") %>%
    arrange(patientID, year) %>%
    group_by(patientID) %>%
    mutate(mean_lagged = rowMeans(do.call(cbind, lapply(seq_len(lag_years), function(k) lag(mean_daily, k))), na.rm = FALSE)) %>%
    ungroup()

  # Merge all
  out <- annual_mean %>%
    left_join(w_gt5, by = c("patientID", "year")) %>%
    left_join(d_gt0, by = c("patientID", "year")) %>%
    left_join(peak_w, by = c("patientID", "year")) %>%
    left_join(swaves, by = c("patientID", "year")) %>% 
    group_by(patientID) %>% 
    arrange(year, .by_group = TRUE) %>% 
    mutate(mean_lag = rowMeans(do.call(cbind, lapply(seq_len(lag_years), function(k) dplyr::lag(mean_daily, k))), na.rm = FALSE)) %>% 
    ungroup() %>% 
    arrange(patientID, year)
  
  out %>% rename(
    !!paste0("n_weeks_mean_gt", format(weekly_threshold)) := n_weeks,
    n_days_wf_pm25_gt0 = n_days,
    peak_week_mean_daily_wf_pm25 = peak_week,
    mean_daily_wf_pm25 = mean_daily,
    !!paste0("mean_wf_pm25_", lag_years, "ylag") := mean_lag
  ) %>%
    select(patientID, year, mean_daily_wf_pm25, n_nonmissing_days_year,
           starts_with("n_weeks_mean_gt"), n_days_wf_pm25_gt0, peak_week_mean_daily_wf_pm25,
           smoke_wave_p90_threshold, n_smoke_waves, starts_with("mean_wf_pm25_"))
}

# Load all extracts; the date is parsed from the raster name (YYYY-MM-DD or YYYYMMDD)
input_files <- trimws(unlist(strsplit(opt$inputs, ",")))
input_files <- input_files[nzchar(input_files)]
daily_df <- map_df(input_files, function(f) read_csv(f, show_col_types = FALSE))

for (nm in c("dataset", "raster", "stat", "buffer_m", "date")) if (!nm %in% names(daily_df)) daily_df[[nm]] <- NA_character_
daily_df <- daily_df %>%
  mutate(dataset  = coalesce(dataset, raster, "wildfire"),
         buffer_m = coalesce(as.numeric(buffer_m), 0),
         stat     = if_else(buffer_m == 0, NA_character_, stat),    # point extractions have no summary statistic
         value    = as.numeric(value))

if (!is.null(opt$dataset))  daily_df <- filter(daily_df, dataset == opt$dataset)
if (!is.null(opt$stat))     daily_df <- filter(daily_df, is.na(stat) | stat == opt$stat)
if (!is.null(opt$buffer_m)) daily_df <- filter(daily_df, buffer_m == opt$buffer_m)

# Date: use the `date` column when present, otherwise parse it from the raster name
for (nm in c("year", "month", "day")) if (!nm %in% names(daily)) daily[[nm]] <- NA_character_
from_cols <- suppressWarnings(lubridate::make_date(as.integer(daily$year), as.integer(daily$month), as.integer(daily$day)))
daily$date <- coalesce(suppressWarnings(as.Date(daily$date)), from_cols, parse_raster_date(daily$raster))
bad <- unique(daily$raster[is.na(daily$date)])
if (length(bad) > 0 || any(is.na(daily$date))) {
  stop("Could not determine a date for ", sum(is.na(daily$date)), " row(s), e.g. ",
       paste(head(bad, 3), collapse = ", "),
       ". Provide a `date` column or raster names like <name>_<month>_<day>_<year> or YYYY-MM-DD.")
}

# Metrics are computed separately for each buffer distance
final_metrics <- daily_df %>%
  group_by(dataset, stat, buffer_m)  %>% 
  group_modify(~calc_annual_metrics(.x[, c("patientID", "date", "value")],
  pctile = opt$pctile, min_days = opt$min_days, 
  weekly_threshold = opt$weekly_threshold, lag_years = opt$lag_years))  %>% 
  ungroup()  %>% 
  mutate(dataset_label = sub("_wfpm25$", "", dataset))  %>% 
  relocate(dataset_label, .after = dataset)

write_csv(final_metrics, opt$out)
